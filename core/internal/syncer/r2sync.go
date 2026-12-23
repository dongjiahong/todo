package syncer

import (
	"bytes"
	"compress/gzip"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"sort"
	"strconv"
	"strings"
	"time"

	"navigator/core/internal/model"
	"navigator/core/internal/store"
)

const (
	metaCloudConfig         = "cloud_sync_config"
	metaCloudLastPushedAt   = "cloud_last_pushed_at"
	metaCloudLocalDirtyAt   = "cloud_local_dirty_at"
	metaCloudCursors        = "cloud_cursors"
	metaCloudUploadedAssets = "cloud_uploaded_assets"
	metaCloudDeltaCount     = "cloud_delta_count"

	e2eMagicHeader        = "TDE1"
	compactDeltaThreshold = 50
	defaultCloudProxyURL  = "127.0.0.1:7890"
)

type cloudDeltaPayload struct {
	DeviceID  string           `json:"deviceId"`
	CreatedAt int64            `json:"createdAt"`
	Tasks     []model.Task     `json:"tasks,omitempty"`
	Tags      []model.Tag      `json:"tags,omitempty"`
	Lists     []model.TaskList `json:"lists,omitempty"`
}

type cloudSyncResult struct {
	MergedTasks []model.Task
	MergedTags  []model.Tag
	MergedLists []model.TaskList
	Pushed      bool
	Pulled      bool
	At          int64
}

func normalizeCloudConfig(cfg model.CloudSyncConfig) model.CloudSyncConfig {
	cfg.Endpoint = strings.TrimRight(strings.TrimSpace(cfg.Endpoint), "/")
	cfg.Bucket = strings.Trim(strings.TrimSpace(cfg.Bucket), "/")
	cfg.Prefix = strings.Trim(strings.TrimSpace(cfg.Prefix), "/")
	if cfg.Prefix == "" {
		cfg.Prefix = "todo"
	}
	cfg.Region = strings.TrimSpace(cfg.Region)
	if cfg.Region == "" {
		cfg.Region = "auto"
	}
	cfg.AccessKeyID = strings.TrimSpace(cfg.AccessKeyID)
	cfg.SecretAccessKey = strings.TrimSpace(cfg.SecretAccessKey)
	cfg.Passphrase = strings.TrimSpace(cfg.Passphrase)
	cfg.ProxyURL = strings.TrimSpace(cfg.ProxyURL)
	if cfg.ProxyURL == "" {
		cfg.ProxyURL = defaultCloudProxyURL
	}
	return cfg
}

func activeCloudProxyURL(cfg model.CloudSyncConfig) string {
	if !cfg.ProxyEnabled {
		return ""
	}
	return cfg.ProxyURL
}

func loadCloudConfig(st *store.Store) model.CloudSyncConfig {
	raw := st.GetMeta(metaCloudConfig)
	if raw == "" {
		return model.CloudSyncConfig{
			Enabled:  false,
			Prefix:   "todo",
			Region:   "auto",
			ProxyURL: defaultCloudProxyURL,
		}
	}
	var cfg model.CloudSyncConfig
	if err := json.Unmarshal([]byte(raw), &cfg); err != nil {
		return model.CloudSyncConfig{
			Enabled:  false,
			Prefix:   "todo",
			Region:   "auto",
			ProxyURL: defaultCloudProxyURL,
		}
	}
	return normalizeCloudConfig(cfg)
}

func saveCloudConfig(st *store.Store, cfg model.CloudSyncConfig) (model.CloudSyncConfig, error) {
	prev := loadCloudConfig(st)
	cfg = normalizeCloudConfig(cfg)
	if cfg.ProxyEnabled {
		if _, err := parseProxyURL(cfg.ProxyURL); err != nil {
			return cfg, err
		}
	}
	raw, err := json.Marshal(cfg)
	if err != nil {
		return cfg, err
	}
	if err := st.SetMeta(metaCloudConfig, string(raw)); err != nil {
		return cfg, err
	}
	// If destination bucket/endpoint/prefix changed, reset cloud cursors so the new target syncs cleanly.
	if prev.Endpoint != cfg.Endpoint || prev.Bucket != cfg.Bucket || prev.Prefix != cfg.Prefix {
		_ = st.SetMeta(metaCloudLastPushedAt, "0")
		_ = st.SetMeta(metaCloudCursors, "{}")
		_ = st.SetMeta(metaCloudUploadedAssets, "{}")
		_ = st.SetMeta(metaCloudDeltaCount, "0")
	}
	return cfg, nil
}

func testCloudConnection(ctx context.Context, cfg model.CloudSyncConfig) error {
	cfg = normalizeCloudConfig(cfg)
	client, err := newS3Client(cfg.Endpoint, cfg.Bucket, cfg.Region, cfg.AccessKeyID, cfg.SecretAccessKey, activeCloudProxyURL(cfg))
	if err != nil {
		return err
	}
	if _, err := client.ListObjects(ctx, cfg.Prefix+"/", ""); err != nil {
		return fmt.Errorf("读取 Bucket 失败: %w", err)
	}
	probeKey := fmt.Sprintf("%s/.probe-%s", cfg.Prefix, randomHex(6))
	if err := client.PutObject(ctx, probeKey, []byte("ok"), "text/plain"); err != nil {
		return fmt.Errorf("写入权限校验失败: %w", err)
	}
	_ = client.DeleteObject(ctx, probeKey)
	return nil
}

func (s *Syncer) runCloudSyncOnce(ctx context.Context) (cloudSyncResult, error) {
	var res cloudSyncResult
	cfg := loadCloudConfig(s.store)
	if !cfg.Enabled {
		return res, nil
	}
	client, err := newS3Client(cfg.Endpoint, cfg.Bucket, cfg.Region, cfg.AccessKeyID, cfg.SecretAccessKey, activeCloudProxyURL(cfg))
	if err != nil {
		return res, err
	}

	s.mu.Lock()
	myID := s.deviceID
	s.mu.Unlock()

	// 1. Push local changes first (prevents echoing remote-pulled rows back to our own delta folder).
	pushed, err := s.pushLocalToCloud(ctx, client, cfg, myID)
	if err != nil {
		return res, err
	}
	res.Pushed = pushed

	// 2. Pull unseen deltas/snapshots from other devices and merge idempotently via store.Upsert.
	mTasks, mTags, mLists, pulled, err := s.pullRemoteFromCloud(ctx, client, cfg, myID)
	if err != nil {
		return res, err
	}
	res.MergedTasks = mTasks
	res.MergedTags = mTags
	res.MergedLists = mLists
	res.Pulled = pulled
	res.At = time.Now().UnixMilli()
	return res, nil
}

func (s *Syncer) pushLocalToCloud(ctx context.Context, client *s3Client, cfg model.CloudSyncConfig, myID string) (bool, error) {
	lastPushedAt := parseInt64Meta(s.store.GetMeta(metaCloudLastPushedAt))
	localDirtyAt := parseInt64Meta(s.store.GetMeta(metaCloudLocalDirtyAt))

	var (
		tasks []model.Task
		tags  []model.Tag
		lists []model.TaskList
		err   error
	)

	if lastPushedAt == 0 {
		// First cloud push for this device: upload full current state so remote devices get a complete baseline.
		state, lerr := s.store.LoadAll()
		if lerr != nil {
			return false, lerr
		}
		tasks, tags, lists = state.Tasks, state.Tags, state.Lists
	} else {
		if localDirtyAt > 0 && localDirtyAt <= lastPushedAt {
			return false, nil
		}
		tasks, tags, lists, _, err = s.store.ChangesSince(lastPushedAt + 1)
		if err != nil {
			return false, err
		}
	}

	if len(tasks) == 0 && len(tags) == 0 && len(lists) == 0 {
		if localDirtyAt > lastPushedAt {
			_ = s.store.SetMeta(metaCloudLastPushedAt, strconv.FormatInt(localDirtyAt, 10))
		}
		return false, nil
	}

	// Upload any referenced local image assets before publishing the delta.
	if err := s.uploadMissingCloudAssets(ctx, client, cfg, tasks); err != nil {
		return false, err
	}

	now := time.Now().UnixMilli()
	payload := cloudDeltaPayload{
		DeviceID:  myID,
		CreatedAt: now,
		Tasks:     tasks,
		Tags:      tags,
		Lists:     lists,
	}
	raw, err := encodeCloudPayload(payload, cfg.Passphrase)
	if err != nil {
		return false, err
	}

	deltaKey := fmt.Sprintf("%s/devices/%s/deltas/%013d-%s.json.gz", cfg.Prefix, myID, now, randomHex(3))
	if err := client.PutObject(ctx, deltaKey, raw, "application/octet-stream"); err != nil {
		return false, err
	}

	maxUpdated := lastPushedAt
	for _, t := range tasks {
		if t.UpdatedAt > maxUpdated {
			maxUpdated = t.UpdatedAt
		}
	}
	for _, tg := range tags {
		if tg.UpdatedAt > maxUpdated {
			maxUpdated = tg.UpdatedAt
		}
	}
	for _, l := range lists {
		if l.UpdatedAt > maxUpdated {
			maxUpdated = l.UpdatedAt
		}
	}
	if localDirtyAt > maxUpdated {
		maxUpdated = localDirtyAt
	}
	if maxUpdated == 0 {
		maxUpdated = now
	}
	_ = s.store.SetMeta(metaCloudLastPushedAt, strconv.FormatInt(maxUpdated, 10))

	deltaCount := int(parseInt64Meta(s.store.GetMeta(metaCloudDeltaCount))) + 1
	if deltaCount >= compactDeltaThreshold {
		if err := s.compactOwnCloudDeltas(ctx, client, cfg, myID); err == nil {
			deltaCount = 0
		}
	}
	_ = s.store.SetMeta(metaCloudDeltaCount, strconv.Itoa(deltaCount))
	return true, nil
}

func (s *Syncer) compactOwnCloudDeltas(ctx context.Context, client *s3Client, cfg model.CloudSyncConfig, myID string) error {
	deltasPrefix := fmt.Sprintf("%s/devices/%s/deltas/", cfg.Prefix, myID)
	existingDeltas, err := client.ListObjects(ctx, deltasPrefix, "")
	if err != nil {
		return err
	}
	state, err := s.store.LoadAll()
	if err != nil {
		return err
	}
	payload := cloudDeltaPayload{
		DeviceID:  myID,
		CreatedAt: time.Now().UnixMilli(),
		Tasks:     state.Tasks,
		Tags:      state.Tags,
		Lists:     state.Lists,
	}
	raw, err := encodeCloudPayload(payload, cfg.Passphrase)
	if err != nil {
		return err
	}
	snapKey := fmt.Sprintf("%s/devices/%s/snapshot.json.gz", cfg.Prefix, myID)
	if err := client.PutObject(ctx, snapKey, raw, "application/octet-stream"); err != nil {
		return err
	}
	for _, k := range existingDeltas {
		_ = client.DeleteObject(ctx, k)
	}
	return nil
}

func (s *Syncer) pullRemoteFromCloud(ctx context.Context, client *s3Client, cfg model.CloudSyncConfig, myID string) ([]model.Task, []model.Tag, []model.TaskList, bool, error) {
	devicesPrefix := cfg.Prefix + "/devices/"
	keys, err := client.ListObjects(ctx, devicesPrefix, "")
	if err != nil {
		return nil, nil, nil, false, err
	}

	type remoteDeviceFiles struct {
		snapshotKey string
		deltaKeys   []string
	}
	byDevice := make(map[string]*remoteDeviceFiles)
	for _, k := range keys {
		rel := strings.TrimPrefix(k, devicesPrefix)
		slashIdx := strings.IndexByte(rel, '/')
		if slashIdx <= 0 {
			continue
		}
		devID := rel[:slashIdx]
		if devID == "" || devID == myID {
			continue
		}
		rest := rel[slashIdx+1:]
		entry, ok := byDevice[devID]
		if !ok {
			entry = &remoteDeviceFiles{}
			byDevice[devID] = entry
		}
		if rest == "snapshot.json.gz" {
			entry.snapshotKey = k
		} else if strings.HasPrefix(rest, "deltas/") && strings.HasSuffix(rest, ".json.gz") {
			entry.deltaKeys = append(entry.deltaKeys, k)
		}
	}

	cursors := loadStringMapMeta(s.store.GetMeta(metaCloudCursors))
	var (
		allTasks []model.Task
		allTags  []model.Tag
		allLists []model.TaskList
		pulled   bool
	)

	devIDs := make([]string, 0, len(byDevice))
	for id := range byDevice {
		devIDs = append(devIDs, id)
	}
	sort.Strings(devIDs)

	for _, devID := range devIDs {
		entry := byDevice[devID]
		lastCursor := cursors[devID]

		// First time seeing this remote device: load its snapshot if available.
		if lastCursor == "" && entry.snapshotKey != "" {
			data, exists, gerr := client.GetObject(ctx, entry.snapshotKey)
			if gerr != nil {
				return nil, nil, nil, pulled, gerr
			}
			if exists {
				p, derr := decodeCloudPayload(data, cfg.Passphrase)
				if derr != nil {
					return nil, nil, nil, pulled, derr
				}
				mt, mg, ml, uerr := s.store.Upsert(p.Tasks, p.Tags, p.Lists)
				if uerr != nil {
					return nil, nil, nil, pulled, uerr
				}
				allTasks = append(allTasks, mt...)
				allTags = append(allTags, mg...)
				allLists = append(allLists, ml...)
				pulled = true
			}
		}

		sort.Strings(entry.deltaKeys)
		for _, dk := range entry.deltaKeys {
			if dk <= lastCursor {
				continue
			}
			data, exists, gerr := client.GetObject(ctx, dk)
			if gerr != nil {
				return nil, nil, nil, pulled, gerr
			}
			if !exists {
				continue
			}
			p, derr := decodeCloudPayload(data, cfg.Passphrase)
			if derr != nil {
				return nil, nil, nil, pulled, derr
			}
			mt, mg, ml, uerr := s.store.Upsert(p.Tasks, p.Tags, p.Lists)
			if uerr != nil {
				return nil, nil, nil, pulled, uerr
			}
			allTasks = append(allTasks, mt...)
			allTags = append(allTags, mg...)
			allLists = append(allLists, ml...)
			lastCursor = dk
			cursors[devID] = lastCursor
			pulled = true
		}

		// Record sentinel if only snapshot existed so we don't re-download snapshot every cycle.
		if lastCursor == "" && entry.snapshotKey != "" {
			cursors[devID] = fmt.Sprintf("%s/devices/%s/deltas/", cfg.Prefix, devID)
		}
	}

	if pulled {
		saveStringMapMeta(s.store, metaCloudCursors, cursors)
		s.downloadMissingCloudAssets(ctx, client, cfg, allTasks)
	}
	return allTasks, allTags, allLists, pulled, nil
}

func (s *Syncer) uploadMissingCloudAssets(ctx context.Context, client *s3Client, cfg model.CloudSyncConfig, tasks []model.Task) error {
	uploaded := loadBoolMapMeta(s.store.GetMeta(metaCloudUploadedAssets))
	dirtyCache := false
	for _, t := range tasks {
		for _, name := range t.Attachments {
			if name == "" || uploaded[name] || !s.store.HasAsset(name) {
				continue
			}
			blobKey := fmt.Sprintf("%s/blobs/%s", cfg.Prefix, name)
			exists, err := client.HeadObject(ctx, blobKey)
			if err != nil {
				return err
			}
			if !exists {
				raw, rerr := s.store.ReadAsset(name)
				if rerr != nil {
					continue
				}
				enc, eerr := maybeEncryptBytes(raw, cfg.Passphrase)
				if eerr != nil {
					return eerr
				}
				if perr := client.PutObject(ctx, blobKey, enc, "application/octet-stream"); perr != nil {
					return perr
				}
			}
			uploaded[name] = true
			dirtyCache = true
		}
	}
	if dirtyCache {
		saveBoolMapMeta(s.store, metaCloudUploadedAssets, uploaded)
	}
	return nil
}

func (s *Syncer) downloadMissingCloudAssets(ctx context.Context, client *s3Client, cfg model.CloudSyncConfig, tasks []model.Task) {
	for _, t := range tasks {
		for _, name := range t.Attachments {
			if name == "" || s.store.HasAsset(name) {
				continue
			}
			blobKey := fmt.Sprintf("%s/blobs/%s", cfg.Prefix, name)
			raw, exists, err := client.GetObject(ctx, blobKey)
			if err != nil || !exists {
				continue
			}
			plain, err := maybeDecryptBytes(raw, cfg.Passphrase)
			if err != nil {
				continue
			}
			_ = s.store.WriteAssetRaw(name, plain)
		}
	}
}

func encodeCloudPayload(payload cloudDeltaPayload, passphrase string) ([]byte, error) {
	jsonBytes, err := json.Marshal(payload)
	if err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	if _, err := gz.Write(jsonBytes); err != nil {
		return nil, err
	}
	if err := gz.Close(); err != nil {
		return nil, err
	}
	return maybeEncryptBytes(buf.Bytes(), passphrase)
}

func decodeCloudPayload(raw []byte, passphrase string) (cloudDeltaPayload, error) {
	var payload cloudDeltaPayload
	plain, err := maybeDecryptBytes(raw, passphrase)
	if err != nil {
		return payload, err
	}
	gz, err := gzip.NewReader(bytes.NewReader(plain))
	if err != nil {
		return payload, fmt.Errorf("解压云端数据失败: %w", err)
	}
	defer gz.Close()
	jsonBytes, err := io.ReadAll(io.LimitReader(gz, 32<<20))
	if err != nil {
		return payload, err
	}
	if err := json.Unmarshal(jsonBytes, &payload); err != nil {
		return payload, fmt.Errorf("解析云端增量数据失败: %w", err)
	}
	return payload, nil
}

func deriveE2EKey(passphrase string) []byte {
	h := sha256.Sum256([]byte("todo-r2-e2e-v1:" + passphrase))
	for i := 0; i < 10000; i++ {
		h = sha256.Sum256(h[:])
	}
	return h[:]
}

func maybeEncryptBytes(plain []byte, passphrase string) ([]byte, error) {
	if passphrase == "" {
		return plain, nil
	}
	block, err := aes.NewCipher(deriveE2EKey(passphrase))
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := io.ReadFull(rand.Reader, nonce); err != nil {
		return nil, err
	}
	out := make([]byte, 0, len(e2eMagicHeader)+len(nonce)+len(plain)+gcm.Overhead())
	out = append(out, e2eMagicHeader...)
	out = append(out, nonce...)
	out = gcm.Seal(out, nonce, plain, nil)
	return out, nil
}

func maybeDecryptBytes(raw []byte, passphrase string) ([]byte, error) {
	if len(raw) >= len(e2eMagicHeader) && string(raw[:len(e2eMagicHeader)]) == e2eMagicHeader {
		if passphrase == "" {
			return nil, errors.New("云端数据已开启端到端加密，请填写一致的加密口令")
		}
		block, err := aes.NewCipher(deriveE2EKey(passphrase))
		if err != nil {
			return nil, err
		}
		gcm, err := cipher.NewGCM(block)
		if err != nil {
			return nil, err
		}
		ns := gcm.NonceSize()
		if len(raw) < len(e2eMagicHeader)+ns {
			return nil, errors.New("加密数据格式损坏")
		}
		nonce := raw[len(e2eMagicHeader) : len(e2eMagicHeader)+ns]
		ciphertext := raw[len(e2eMagicHeader)+ns:]
		plain, err := gcm.Open(nil, nonce, ciphertext, nil)
		if err != nil {
			return nil, errors.New("解密云端数据失败，请检查端到端加密口令是否一致")
		}
		return plain, nil
	}
	return raw, nil
}

func parseInt64Meta(s string) int64 {
	if s == "" {
		return 0
	}
	v, _ := strconv.ParseInt(strings.TrimSpace(s), 10, 64)
	return v
}

func loadStringMapMeta(raw string) map[string]string {
	m := make(map[string]string)
	if raw != "" {
		_ = json.Unmarshal([]byte(raw), &m)
	}
	return m
}

func saveStringMapMeta(st *store.Store, key string, m map[string]string) {
	if b, err := json.Marshal(m); err == nil {
		_ = st.SetMeta(key, string(b))
	}
}

func loadBoolMapMeta(raw string) map[string]bool {
	m := make(map[string]bool)
	if raw != "" {
		_ = json.Unmarshal([]byte(raw), &m)
	}
	return m
}

func saveBoolMapMeta(st *store.Store, key string, m map[string]bool) {
	if b, err := json.Marshal(m); err == nil {
		_ = st.SetMeta(key, string(b))
	}
}
