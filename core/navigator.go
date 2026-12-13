package core

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"strings"
	"sync"
	"time"

	"runtime"

	"navigator/core/internal/model"
	"navigator/core/internal/store"
	"navigator/core/internal/syncer"
)

// Engine is the single entry point used by both macOS (CGo) and Android (gomobile).
type Engine struct {
	mu     sync.Mutex
	store  *store.Store
	syncer *syncer.Syncer
}

func Open(dataDir string) (*Engine, error) {
	st, err := store.Open(dataDir)
	if err != nil {
		return nil, err
	}
	devID := st.GetMeta("sync_device_id")
	if devID == "" {
		devID = newID("dev")
		_ = st.SetMeta("sync_device_id", devID)
	}
	devName := st.GetMeta("sync_device_name")
	if devName == "" {
		if runtime.GOOS == "android" {
			devName = "Android 手机"
		} else {
			devName = "Mac 桌面端"
		}
		_ = st.SetMeta("sync_device_name", devName)
	}
	sy := syncer.New(st, devID, devName)

	eng := &Engine{store: st, syncer: sy}
	eng.ensureDefaultListsAndMigrate()
	_, _ = st.SnapshotDaily()
	go func() { _ = st.PruneOrphanAssets(24 * time.Hour) }()
	return eng, nil
}

func (e *Engine) Close() error {
	return e.store.Close()
}

func (e *Engine) SetEventListener(fn func(string)) {
	e.syncer.SetListener(fn)
}

func (e *Engine) LoadJSON() (string, error) {
	state, err := e.store.LoadAll()
	if err != nil {
		return "", err
	}
	raw, err := json.Marshal(state)
	return string(raw), err
}

func (e *Engine) SaveTaskJSON(taskJSON string) (string, error) {
	var t model.Task
	if err := json.Unmarshal([]byte(taskJSON), &t); err != nil {
		return "", err
	}
	now := time.Now().UnixMilli()
	if t.ID == "" {
		t.ID = newID("t")
	}
	if t.CreatedAt == 0 {
		t.CreatedAt = now
	}
	if t.UpdatedAt == 0 {
		t.UpdatedAt = now
	}
	t.Normalize()
	merged, _, _, err := e.store.Upsert([]model.Task{t}, nil, nil)
	if err != nil {
		return "", err
	}
	e.syncer.NotifyLocalWrite()
	if len(merged) == 0 {
		return taskJSON, nil
	}
	raw, err := json.Marshal(merged[0])
	return string(raw), err
}

// CompleteTask toggles a task between done and todo.
// When completing a repeating task, automatically spawns the next occurrence in todo.
func (e *Engine) CompleteTask(taskID string, done bool) (string, error) {
	target, found, err := e.store.GetTask(taskID)
	if err != nil {
		return "", err
	}
	if !found {
		return "", fmt.Errorf("task not found: %s", taskID)
	}

	now := time.Now().UnixMilli()
	toSave := make([]model.Task, 0, 2)

	updated := target
	if done {
		updated.Status = model.StatusDone
		updated.CompletedAt = now
	} else {
		updated.Status = model.StatusTodo
		updated.CompletedAt = 0
	}
	updated.UpdatedAt = now
	if updated.Stamps == nil {
		updated.Stamps = map[string]int64{}
	}
	updated.Stamps["status"] = now
	updated.Stamps["completedAt"] = now
	toSave = append(toSave, updated)

	if done && target.RepeatRule != model.RepeatNone && target.DueAt != "" {
		nextDue := model.AdvanceDue(target.DueAt, target.RepeatRule)
		next := model.Task{
			ID:         newID("t"),
			Title:      target.Title,
			Notes:      target.Notes,
			Status:     model.StatusTodo,
			ListID:     target.ListID,
			Flagged:    target.Flagged,
			Priority:   target.Priority,
			URL:        target.URL,
			TagIDs:     append([]string(nil), target.TagIDs...),
			DueAt:      nextDue,
			RepeatRule: target.RepeatRule,
			Rank:       target.Rank + 1000,
			CreatedAt:  now,
			UpdatedAt:  now,
		}
		next.Normalize()
		toSave = append(toSave, next)

		// Clone tree subtasks (parentId == target.ID) for the next repeating occurrence.
		if state, loadErr := e.store.LoadAll(); loadErr == nil {
			for _, child := range state.Tasks {
				if child.Deleted || child.ParentID != target.ID {
					continue
				}
				clonedChild := model.Task{
					ID:         newID("t"),
					Title:      child.Title,
					Notes:      child.Notes,
					Status:     model.StatusTodo,
					ListID:     next.ListID,
					ParentID:   next.ID,
					Flagged:    child.Flagged,
					Priority:   child.Priority,
					URL:        child.URL,
					TagIDs:     append([]string(nil), child.TagIDs...),
					DueAt:      "",
					RepeatRule: model.RepeatNone,
					Rank:       child.Rank,
					CreatedAt:  now,
					UpdatedAt:  now,
				}
				clonedChild.Normalize()
				toSave = append(toSave, clonedChild)
			}
		}
	}

	saved, _, _, err := e.store.Upsert(toSave, nil, nil)
	if err != nil {
		return "", err
	}
	e.syncer.NotifyLocalWrite()
	raw, err := json.Marshal(saved)
	return string(raw), err
}

func (e *Engine) DeleteTask(taskID string, deleted bool) error {
	t, found, err := e.store.GetTask(taskID)
	if err != nil || !found {
		return err
	}
	now := time.Now().UnixMilli()
	t.Deleted = deleted
	t.UpdatedAt = now
	if t.Stamps == nil {
		t.Stamps = map[string]int64{}
	}
	t.Stamps["deleted"] = now
	_, _, _, err = e.store.Upsert([]model.Task{t}, nil, nil)
	if err == nil {
		e.syncer.NotifyLocalWrite()
	}
	return err
}

// ClearCompleted soft-deletes completed tasks (all if listID is empty, or only those in listID).
func (e *Engine) ClearCompleted(listID string) (string, error) {
	state, err := e.store.LoadAll()
	if err != nil {
		return "", err
	}
	now := time.Now().UnixMilli()
	var toUpdate []model.Task
	for _, t := range state.Tasks {
		if t.Deleted || t.Status != model.StatusDone {
			continue
		}
		if listID != "" && t.ListID != listID {
			continue
		}
		t.Deleted = true
		t.UpdatedAt = now
		if t.Stamps == nil {
			t.Stamps = map[string]int64{}
		}
		t.Stamps["deleted"] = now
		toUpdate = append(toUpdate, t)
	}
	if len(toUpdate) == 0 {
		return "[]", nil
	}
	saved, _, _, err := e.store.Upsert(toUpdate, nil, nil)
	if err != nil {
		return "", err
	}
	e.syncer.NotifyLocalWrite()
	raw, err := json.Marshal(saved)
	return string(raw), err
}

func (e *Engine) SaveListJSON(listJSON string) (string, error) {
	var list model.TaskList
	if err := json.Unmarshal([]byte(listJSON), &list); err != nil {
		return "", err
	}
	if list.ID == "" {
		list.ID = newID("list")
	}
	list.Normalize()
	list.UpdatedAt = time.Now().UnixMilli()
	_, _, saved, err := e.store.Upsert(nil, nil, []model.TaskList{list})
	if err != nil {
		return "", err
	}
	e.syncer.NotifyLocalWrite()
	if len(saved) == 0 {
		return listJSON, nil
	}
	raw, err := json.Marshal(saved[0])
	return string(raw), err
}

func (e *Engine) DeleteList(listID string) error {
	state, err := e.store.LoadAll()
	if err != nil {
		return err
	}
	now := time.Now().UnixMilli()
	var updatedLists []model.TaskList
	for _, l := range state.Lists {
		if l.ID == listID {
			l.Deleted = true
			l.UpdatedAt = now
			updatedLists = append(updatedLists, l)
		}
	}
	var updatedTasks []model.Task
	for _, t := range state.Tasks {
		if t.Deleted || t.ListID != listID {
			continue
		}
		t.Deleted = true
		t.UpdatedAt = now
		if t.Stamps == nil {
			t.Stamps = map[string]int64{}
		}
		t.Stamps["deleted"] = now
		updatedTasks = append(updatedTasks, t)
	}
	_, _, _, err = e.store.Upsert(updatedTasks, nil, updatedLists)
	if err == nil {
		e.syncer.NotifyLocalWrite()
	}
	return err
}

func (e *Engine) SaveTagJSON(tagJSON string) (string, error) {
	var tag model.Tag
	if err := json.Unmarshal([]byte(tagJSON), &tag); err != nil {
		return "", err
	}
	if tag.ID == "" {
		tag.ID = newID("tag")
	}
	if tag.Hue == "" {
		tag.Hue = model.HueBlue
	}
	tag.UpdatedAt = time.Now().UnixMilli()
	_, saved, _, err := e.store.Upsert(nil, []model.Tag{tag}, nil)
	if err != nil {
		return "", err
	}
	e.syncer.NotifyLocalWrite()
	if len(saved) == 0 {
		return tagJSON, nil
	}
	raw, err := json.Marshal(saved[0])
	return string(raw), err
}

func (e *Engine) DeleteTag(tagID string) error {
	state, err := e.store.LoadAll()
	if err != nil {
		return err
	}
	now := time.Now().UnixMilli()
	var updatedTags []model.Tag
	for _, tg := range state.Tags {
		if tg.ID == tagID {
			tg.Deleted = true
			tg.UpdatedAt = now
			updatedTags = append(updatedTags, tg)
		}
	}
	var updatedTasks []model.Task
	for _, t := range state.Tasks {
		if t.Deleted {
			continue
		}
		kept := make([]string, 0, len(t.TagIDs))
		removed := false
		for _, id := range t.TagIDs {
			if id == tagID {
				removed = true
			} else {
				kept = append(kept, id)
			}
		}
		if removed {
			t.TagIDs = kept
			t.UpdatedAt = now
			if t.Stamps == nil {
				t.Stamps = map[string]int64{}
			}
			t.Stamps["tagIds"] = now
			updatedTasks = append(updatedTasks, t)
		}
	}
	_, _, _, err = e.store.Upsert(updatedTasks, updatedTags, nil)
	if err == nil {
		e.syncer.Nudge()
	}
	return err
}

func (e *Engine) SaveAsset(data []byte, ext string) (string, error) {
	return e.store.SaveAsset(data, ext)
}

func (e *Engine) AssetPath(name string) string {
	return e.store.AssetPath(name)
}

// StartSync launches symmetric LAN discovery + HTTP server on both macOS and Android.
func (e *Engine) StartSync(_ bool, port int) (string, error) {
	st, err := e.syncer.Start(port)
	if err != nil {
		return "", err
	}
	raw, _ := json.Marshal(st)
	return string(raw), nil
}

func (e *Engine) GeneratePairingCode() (string, error) {
	code, _, err := e.syncer.GeneratePairingCode()
	return code, err
}

func (e *Engine) PairWithPeer(ip string, port int, code string) (string, error) {
	peer, err := e.syncer.PairWithPeer(ip, port, code)
	if err != nil {
		return "", err
	}
	raw, _ := json.Marshal(peer)
	return string(raw), nil
}

func (e *Engine) DeletePairedPeer(deviceID string) error {
	return e.syncer.DeletePairedPeer(deviceID)
}

func (e *Engine) SyncWithPeer(deviceID string) error {
	return e.syncer.SyncPeerByID(deviceID)
}

func (e *Engine) SyncNow() {
	e.syncer.Nudge()
}

func (e *Engine) SyncStatusJSON() string {
	raw, _ := json.Marshal(e.syncer.Status())
	return string(raw)
}

func (e *Engine) GetCloudSyncConfigJSON() string {
	raw, _ := json.Marshal(e.syncer.GetCloudConfig())
	return string(raw)
}

func (e *Engine) SaveCloudSyncConfigJSON(raw string) (string, error) {
	var cfg model.CloudSyncConfig
	if err := json.Unmarshal([]byte(raw), &cfg); err != nil {
		return "", err
	}
	saved, err := e.syncer.SaveCloudConfig(cfg)
	if err != nil {
		return "", err
	}
	out, err := json.Marshal(saved)
	return string(out), err
}

func (e *Engine) TestCloudSyncJSON(raw string) error {
	var cfg model.CloudSyncConfig
	if err := json.Unmarshal([]byte(raw), &cfg); err != nil {
		return err
	}
	return e.syncer.TestCloudConfig(cfg)
}

func (e *Engine) SyncCloudNow() error {
	return e.syncer.SyncCloudNow()
}

func (e *Engine) FlushBeforeSleep() error {
	return e.syncer.FlushBeforeSleep()
}

func (e *Engine) ExportMarkdown() (string, error) {
	state, err := e.store.LoadAll()
	if err != nil {
		return "", err
	}
	tagMap := make(map[string]string, len(state.Tags))
	for _, tg := range state.Tags {
		if !tg.Deleted {
			tagMap[tg.ID] = tg.Label
		}
	}

	writeTask := func(b *strings.Builder, t model.Task, indent string) {
		mark := "[ ]"
		if t.Status == model.StatusDone {
			mark = "[x]"
		}
		prio := ""
		switch t.Priority {
		case 1:
			prio = "! "
		case 2:
			prio = "!! "
		case 3:
			prio = "!!! "
		}
		b.WriteString(fmt.Sprintf("%s- %s %s**%s**", indent, mark, prio, t.Title))
		if t.Flagged {
			b.WriteString(" 🚩")
		}
		if t.DueAt != "" {
			b.WriteString(fmt.Sprintf(" (`%s`)", strings.ReplaceAll(t.DueAt, "T", " ")))
		}
		for _, tid := range t.TagIDs {
			if lbl, ok := tagMap[tid]; ok {
				b.WriteString(" #" + lbl)
			}
		}
		b.WriteString("\n")
		if strings.TrimSpace(t.URL) != "" {
			b.WriteString(fmt.Sprintf("%s  - %s\n", indent, strings.TrimSpace(t.URL)))
		}
		if strings.TrimSpace(t.Notes) != "" {
			for _, line := range strings.Split(strings.TrimSpace(t.Notes), "\n") {
				b.WriteString(indent + "  > " + line + "\n")
			}
		}
	}

	var b strings.Builder
	b.WriteString("# TODO 提醒事项导出\n\n")

	activeLists := make([]model.TaskList, 0, len(state.Lists))
	for _, l := range state.Lists {
		if !l.Deleted {
			activeLists = append(activeLists, l)
		}
	}
	for _, list := range activeLists {
		var listTasks []model.Task
		for _, t := range state.Tasks {
			if !t.Deleted && t.Status != model.StatusDone && t.ListID == list.ID {
				listTasks = append(listTasks, t)
			}
		}
		if len(listTasks) == 0 {
			continue
		}
		present := make(map[string]bool, len(listTasks))
		for _, t := range listTasks {
			present[t.ID] = true
		}
		children := make(map[string][]model.Task)
		var topLevel []model.Task
		for _, t := range listTasks {
			if t.ParentID != "" && present[t.ParentID] {
				children[t.ParentID] = append(children[t.ParentID], t)
			} else {
				topLevel = append(topLevel, t)
			}
		}
		b.WriteString("## " + list.Name + "\n\n")
		for _, t := range topLevel {
			writeTask(&b, t, "")
			for _, child := range children[t.ID] {
				writeTask(&b, child, "  ")
			}
		}
		b.WriteString("\n")
	}

	var doneTasks []model.Task
	for _, t := range state.Tasks {
		if !t.Deleted && t.Status == model.StatusDone {
			doneTasks = append(doneTasks, t)
		}
	}
	if len(doneTasks) > 0 {
		b.WriteString("## 已完成\n\n")
		for _, t := range doneTasks {
			writeTask(&b, t, "")
		}
		b.WriteString("\n")
	}
	return b.String(), nil
}

func (e *Engine) ImportJSON(raw string) error {
	var state model.BoardState
	if err := json.Unmarshal([]byte(raw), &state); err != nil {
		return err
	}
	_, _, _, err := e.store.Upsert(state.Tasks, state.Tags, state.Lists)
	if err == nil {
		e.syncer.NotifyLocalWrite()
	}
	return err
}

func (e *Engine) ensureDefaultListsAndMigrate() {
	state, err := e.store.LoadAll()
	if err != nil {
		return
	}
	now := time.Now().UnixMilli()

	// Ensure at least one default list ("提醒") exists.
	hasActiveList := false
	for _, l := range state.Lists {
		if !l.Deleted {
			hasActiveList = true
			break
		}
	}
	var seedLists []model.TaskList
	if !hasActiveList {
		seedLists = []model.TaskList{
			{ID: model.DefaultListID, Name: "提醒", Color: "orange", Icon: "list", Order: 0, UpdatedAt: now},
		}
	}

	var seedTags []model.Tag
	if !state.Seeded && len(state.Tags) == 0 {
		seedTags = []model.Tag{
			{ID: "work", Label: "工作", Hue: model.HueBlue, Order: 0, UpdatedAt: now},
			{ID: "study", Label: "学习", Hue: model.HueGreen, Order: 1, UpdatedAt: now},
			{ID: "life", Label: "生活", Hue: model.HueRed, Order: 2, UpdatedAt: now},
		}
	}

	// One-time migration for legacy v2 databases: persist normalized tasks (doing->flagged, default listId).
	var migratedTasks []model.Task
	if e.store.GetMeta("migrated_reminders_v1") != "1" {
		for _, t := range state.Tasks {
			t.Normalize()
			t.UpdatedAt = now
			if t.Stamps == nil {
				t.Stamps = map[string]int64{}
			}
			t.Stamps["status"] = now
			t.Stamps["flagged"] = now
			t.Stamps["listId"] = now
			migratedTasks = append(migratedTasks, t)
		}
		_ = e.store.SetMeta("migrated_reminders_v1", "1")
	}

	// One-time migration: convert legacy nested subtasks[] into first-class parentId tree child tasks.
	if e.store.GetMeta("migrated_subtasks_to_tree_v1") != "1" {
		for _, t := range state.Tasks {
			if t.Deleted || len(t.Subtasks) == 0 {
				continue
			}
			for i, st := range t.Subtasks {
				title := strings.TrimSpace(st.Title)
				if title == "" {
					continue
				}
				status := model.StatusTodo
				var completedAt int64
				if st.Done {
					status = model.StatusDone
					completedAt = now
				}
				child := model.Task{
					ID:          newID("t"),
					Title:       title,
					Status:      status,
					ListID:      t.ListID,
					ParentID:    t.ID,
					Rank:        t.Rank + float64(i+1)*10,
					CompletedAt: completedAt,
					CreatedAt:   now,
					UpdatedAt:   now,
				}
				child.Normalize()
				migratedTasks = append(migratedTasks, child)
			}
			t.Subtasks = nil
			t.UpdatedAt = now
			if t.Stamps == nil {
				t.Stamps = map[string]int64{}
			}
			t.Stamps["subtasks"] = now
			migratedTasks = append(migratedTasks, t)
		}
		_ = e.store.SetMeta("migrated_subtasks_to_tree_v1", "1")
	}

	if len(migratedTasks) > 0 || len(seedTags) > 0 || len(seedLists) > 0 {
		_, _, _, _ = e.store.Upsert(migratedTasks, seedTags, seedLists)
	}
}

func newID(prefix string) string {
	var b [6]byte
	_, _ = rand.Read(b[:])
	return fmt.Sprintf("%s_%s", prefix, hex.EncodeToString(b[:]))
}
