package core

import (
	"encoding/json"
	"testing"
	"time"

	"navigator/core/internal/model"
)

func TestMergeTaskFieldLevelLWW(t *testing.T) {
	a := model.Task{
		ID:        "t_merge",
		Title:     "Old Title",
		Notes:     "New Notes",
		Flagged:   false,
		UpdatedAt: 200,
		Stamps: map[string]int64{
			"title":   100,
			"notes":   200,
			"flagged": 100,
		},
	}
	b := model.Task{
		ID:        "t_merge",
		Title:     "New Title",
		Notes:     "Old Notes",
		Flagged:   true,
		UpdatedAt: 180,
		Stamps: map[string]int64{
			"title":   180,
			"notes":   120,
			"flagged": 170,
		},
	}

	m1 := model.MergeTask(a, b)
	m2 := model.MergeTask(b, a)

	if m1.Title != "New Title" || m1.Notes != "New Notes" || !m1.Flagged {
		t.Fatalf("unexpected LWW merge result: %+v", m1)
	}
	if m1.Title != m2.Title || m1.Notes != m2.Notes || m1.Flagged != m2.Flagged {
		t.Fatalf("MergeTask must be commutative: %+v vs %+v", m1, m2)
	}
}

func TestCompleteRepeatingTaskClonesSubtasks(t *testing.T) {
	dir := t.TempDir()
	eng, err := Open(dir)
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	defer eng.Close()

	due := time.Now().Add(2 * time.Hour).Format("2006-01-02T15:04")
	parent := model.Task{
		ID:         "t_parent",
		Title:      "每日复盘",
		Status:     model.StatusTodo,
		ListID:     model.DefaultListID,
		DueAt:      due,
		RepeatRule: model.RepeatDaily,
		Rank:       1000,
	}
	rawParent, _ := json.Marshal(parent)
	if _, err := eng.SaveTaskJSON(string(rawParent)); err != nil {
		t.Fatalf("SaveTaskJSON parent failed: %v", err)
	}

	child := model.Task{
		ID:       "t_child",
		Title:    "检查 K 线",
		Status:   model.StatusDone,
		ListID:   model.DefaultListID,
		ParentID: "t_parent",
		Rank:     1100,
	}
	rawChild, _ := json.Marshal(child)
	if _, err := eng.SaveTaskJSON(string(rawChild)); err != nil {
		t.Fatalf("SaveTaskJSON child failed: %v", err)
	}

	savedRaw, err := eng.CompleteTask("t_parent", true)
	if err != nil {
		t.Fatalf("CompleteTask failed: %v", err)
	}
	var saved []model.Task
	if err := json.Unmarshal([]byte(savedRaw), &saved); err != nil {
		t.Fatalf("unmarshal saved: %v", err)
	}
	// Expect: completed parent + spawned next parent + cloned child
	if len(saved) != 3 {
		t.Fatalf("expected 3 saved tasks (done parent, next parent, cloned child), got %d", len(saved))
	}

	var nextParent, clonedChild *model.Task
	for i := range saved {
		if saved[i].ID != "t_parent" && saved[i].ParentID == "" {
			nextParent = &saved[i]
		}
		if saved[i].ParentID != "" {
			clonedChild = &saved[i]
		}
	}
	if nextParent == nil || nextParent.Status != model.StatusTodo || nextParent.DueAt == due {
		t.Fatalf("expected advanced next repeating occurrence, got %+v", nextParent)
	}
	if clonedChild == nil || clonedChild.ParentID != nextParent.ID || clonedChild.Status != model.StatusTodo {
		t.Fatalf("expected cloned child bound to nextParent in todo status, got %+v", clonedChild)
	}
}

func TestClearCompletedAndSoftDelete(t *testing.T) {
	dir := t.TempDir()
	eng, err := Open(dir)
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	defer eng.Close()

	t1, _ := json.Marshal(model.Task{ID: "t_1", Title: "Done A", Status: model.StatusDone, ListID: "list_a"})
	t2, _ := json.Marshal(model.Task{ID: "t_2", Title: "Done B", Status: model.StatusDone, ListID: "list_b"})
	t3, _ := json.Marshal(model.Task{ID: "t_3", Title: "Todo A", Status: model.StatusTodo, ListID: "list_a"})
	_, _ = eng.SaveTaskJSON(string(t1))
	_, _ = eng.SaveTaskJSON(string(t2))
	_, _ = eng.SaveTaskJSON(string(t3))

	clearedRaw, err := eng.ClearCompleted("list_a")
	if err != nil {
		t.Fatalf("ClearCompleted failed: %v", err)
	}
	var cleared []model.Task
	_ = json.Unmarshal([]byte(clearedRaw), &cleared)
	if len(cleared) != 1 || cleared[0].ID != "t_1" || !cleared[0].Deleted {
		t.Fatalf("expected only t_1 cleared, got %+v", cleared)
	}

	// Undo soft delete
	if err := eng.DeleteTask("t_1", false); err != nil {
		t.Fatalf("undelete failed: %v", err)
	}
	boardRaw, _ := eng.LoadJSON()
	var board model.BoardState
	_ = json.Unmarshal([]byte(boardRaw), &board)
	for _, item := range board.Tasks {
		if item.ID == "t_1" && item.Deleted {
			t.Fatalf("expected t_1 restored after undelete")
		}
	}
}

func TestAssetDedup(t *testing.T) {
	dir := t.TempDir()
	eng, err := Open(dir)
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	defer eng.Close()

	payload := []byte("fake-png-bytes-12345")
	name1, err := eng.SaveAsset(payload, "png")
	if err != nil {
		t.Fatalf("SaveAsset 1 failed: %v", err)
	}
	name2, err := eng.SaveAsset(payload, "png")
	if err != nil {
		t.Fatalf("SaveAsset 2 failed: %v", err)
	}
	if name1 == "" || name1 != name2 {
		t.Fatalf("expected content-addressed dedup, got %q vs %q", name1, name2)
	}
}
