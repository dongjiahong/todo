package syncer

import (
	"context"
	"encoding/xml"
	"io"
	"net/http"
	"net/http/httptest"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"navigator/core/internal/model"
	"navigator/core/internal/store"
)

type mockS3Server struct {
	mu      sync.Mutex
	objects map[string][]byte
	bucket  string
}

func newMockS3(t *testing.T, bucket string) (*mockS3Server, *httptest.Server) {
	t.Helper()
	m := &mockS3Server{
		objects: make(map[string][]byte),
		bucket:  bucket,
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Verify SigV4 headers are present on every request.
		if !strings.HasPrefix(r.Header.Get("Authorization"), "AWS4-HMAC-SHA256 Credential=") {
			http.Error(w, "missing sigv4", http.StatusForbidden)
			return
		}
		if r.Header.Get("x-amz-date") == "" || r.Header.Get("x-amz-content-sha256") == "" {
			http.Error(w, "missing amz headers", http.StatusForbidden)
			return
		}

		prefixPath := "/" + m.bucket
		if !strings.HasPrefix(r.URL.Path, prefixPath) {
			http.Error(w, "bucket not found", http.StatusNotFound)
			return
		}
		key := strings.TrimPrefix(strings.TrimPrefix(r.URL.Path, prefixPath), "/")

		// ListObjectsV2
		if r.Method == http.MethodGet && key == "" && r.URL.Query().Get("list-type") == "2" {
			pfx := r.URL.Query().Get("prefix")
			startAfter := r.URL.Query().Get("start-after")
			m.mu.Lock()
			keys := make([]string, 0, len(m.objects))
			for k := range m.objects {
				if pfx != "" && !strings.HasPrefix(k, pfx) {
					continue
				}
				if startAfter != "" && k <= startAfter {
					continue
				}
				keys = append(keys, k)
			}
			m.mu.Unlock()
			sort.Strings(keys)
			type xmlContent struct {
				Key string `xml:"Key"`
			}
			type xmlResp struct {
				XMLName     xml.Name     `xml:"ListBucketResult"`
				IsTruncated bool         `xml:"IsTruncated"`
				Contents    []xmlContent `xml:"Contents"`
			}
			out := xmlResp{IsTruncated: false}
			for _, k := range keys {
				out.Contents = append(out.Contents, xmlContent{Key: k})
			}
			w.Header().Set("Content-Type", "application/xml")
			_ = xml.NewEncoder(w).Encode(out)
			return
		}

		switch r.Method {
		case http.MethodPut:
			body, err := io.ReadAll(r.Body)
			if err != nil {
				http.Error(w, "read err", http.StatusBadRequest)
				return
			}
			m.mu.Lock()
			m.objects[key] = body
			m.mu.Unlock()
			w.WriteHeader(http.StatusOK)
		case http.MethodHead:
			m.mu.Lock()
			_, ok := m.objects[key]
			m.mu.Unlock()
			if !ok {
				w.WriteHeader(http.StatusNotFound)
				return
			}
			w.WriteHeader(http.StatusOK)
		case http.MethodGet:
			m.mu.Lock()
			data, ok := m.objects[key]
			m.mu.Unlock()
			if !ok {
				w.WriteHeader(http.StatusNotFound)
				return
			}
			w.WriteHeader(http.StatusOK)
			_, _ = w.Write(data)
		case http.MethodDelete:
			m.mu.Lock()
			delete(m.objects, key)
			m.mu.Unlock()
			w.WriteHeader(http.StatusNoContent)
		default:
			w.WriteHeader(http.StatusMethodNotAllowed)
		}
	}))
	t.Cleanup(srv.Close)
	return m, srv
}

func TestCloudSyncBidirectionalWithAssetsAndE2E(t *testing.T) {
	mock, srv := newMockS3(t, "my-todo-bucket")

	dirA := t.TempDir()
	dirB := t.TempDir()
	stA, err := store.Open(dirA)
	if err != nil {
		t.Fatal(err)
	}
	defer stA.Close()
	stB, err := store.Open(dirB)
	if err != nil {
		t.Fatal(err)
	}
	defer stB.Close()

	cfg := model.CloudSyncConfig{
		Enabled:         true,
		Endpoint:        srv.URL,
		Bucket:          "my-todo-bucket",
		Prefix:          "todo",
		Region:          "auto",
		AccessKeyID:     "AKIA_TEST",
		SecretAccessKey: "SECRET_TEST",
		Passphrase:      "my-secret-passphrase",
	}

	syncA := New(stA, "dev_mac", "MacBook")
	syncB := New(stB, "dev_phone", "Pixel")

	if err := syncA.TestCloudConfig(cfg); err != nil {
		t.Fatalf("TestCloudConfig failed: %v", err)
	}
	if _, err := syncA.SaveCloudConfig(cfg); err != nil {
		t.Fatal(err)
	}
	if _, err := syncB.SaveCloudConfig(cfg); err != nil {
		t.Fatal(err)
	}

	// Device A creates a task with an image attachment before closing lid.
	assetBytes := []byte("fake-webp-image-binary-content")
	assetName, err := stA.SaveAsset(assetBytes, "webp")
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now().UnixMilli()
	_, _, _, err = stA.Upsert([]model.Task{{
		ID:          "t_mac_1",
		Title:       "合盖前写下的待办",
		Status:      model.StatusTodo,
		Attachments: []string{assetName},
		CreatedAt:   now,
		UpdatedAt:   now,
	}}, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	syncA.NotifyLocalWrite()

	// Device A flushes to R2 before sleep.
	if err := syncA.FlushBeforeSleep(); err != nil {
		t.Fatalf("FlushBeforeSleep failed: %v", err)
	}

	// Verify stored objects on R2 are encrypted (start with TDE1 magic header).
	mock.mu.Lock()
	objectCount := len(mock.objects)
	for k, v := range mock.objects {
		if len(v) < 4 || string(v[:4]) != e2eMagicHeader {
			t.Errorf("object %s is not E2E encrypted", k)
		}
	}
	mock.mu.Unlock()
	if objectCount < 2 {
		t.Fatalf("expected at least 2 objects (delta + blob), got %d", objectCount)
	}

	// Device B creates its own offline task while outside, then syncs via R2.
	now2 := now + 100
	_, _, _, err = stB.Upsert([]model.Task{{
		ID:        "t_phone_1",
		Title:     "手机在外面记的待办",
		Status:    model.StatusTodo,
		CreatedAt: now2,
		UpdatedAt: now2,
	}}, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	syncB.NotifyLocalWrite()

	if err := syncB.SyncCloudNow(); err != nil {
		t.Fatalf("syncB.SyncCloudNow failed: %v", err)
	}

	// Verify B received A's task and decrypted image attachment.
	taskOnB, found, err := stB.GetTask("t_mac_1")
	if err != nil || !found {
		t.Fatalf("expected t_mac_1 on device B, found=%v err=%v", found, err)
	}
	if taskOnB.Title != "合盖前写下的待办" {
		t.Fatalf("unexpected title on B: %q", taskOnB.Title)
	}
	gotAsset, err := stB.ReadAsset(assetName)
	if err != nil || string(gotAsset) != string(assetBytes) {
		t.Fatalf("expected decrypted asset on B, got %q err=%v", string(gotAsset), err)
	}

	// Device A wakes up and syncs from R2 -> receives B's task without duplicating its own.
	if err := syncA.SyncCloudNow(); err != nil {
		t.Fatalf("syncA.SyncCloudNow failed: %v", err)
	}
	taskOnA, found, err := stA.GetTask("t_phone_1")
	if err != nil || !found || taskOnA.Title != "手机在外面记的待办" {
		t.Fatalf("expected t_phone_1 on device A, found=%v err=%v", found, err)
	}
}

func TestCloudSyncWrongPassphraseError(t *testing.T) {
	_, srv := newMockS3(t, "bucket-e2e")
	stA, _ := store.Open(t.TempDir())
	defer stA.Close()
	stB, _ := store.Open(t.TempDir())
	defer stB.Close()

	cfgA := model.CloudSyncConfig{
		Enabled: true, Endpoint: srv.URL, Bucket: "bucket-e2e", Prefix: "todo",
		AccessKeyID: "K", SecretAccessKey: "S", Passphrase: "correct-password",
	}
	cfgB := cfgA
	cfgB.Passphrase = "wrong-password"

	syncA := New(stA, "dev_a", "A")
	syncB := New(stB, "dev_b", "B")
	_, _ = syncA.SaveCloudConfig(cfgA)
	_, _ = syncB.SaveCloudConfig(cfgB)

	now := time.Now().UnixMilli()
	_, _, _, _ = stA.Upsert([]model.Task{{ID: "t1", Title: "secret", Status: model.StatusTodo, CreatedAt: now, UpdatedAt: now}}, nil, nil)
	syncA.NotifyLocalWrite()
	if err := syncA.SyncCloudNow(); err != nil {
		t.Fatal(err)
	}

	if err := syncB.SyncCloudNow(); err == nil || !strings.Contains(err.Error(), "口令") {
		t.Fatalf("expected passphrase mismatch error, got: %v", err)
	}
}

func TestCloudSyncCompaction(t *testing.T) {
	mock, srv := newMockS3(t, "bucket-compact")
	stA, _ := store.Open(t.TempDir())
	defer stA.Close()
	cfg := model.CloudSyncConfig{
		Enabled: true, Endpoint: srv.URL, Bucket: "bucket-compact", Prefix: "todo",
		AccessKeyID: "K", SecretAccessKey: "S",
	}
	syncA := New(stA, "dev_a", "A")
	_, _ = syncA.SaveCloudConfig(cfg)
	now := time.Now().UnixMilli()
	_, _, _, _ = stA.Upsert([]model.Task{{ID: "t1", Title: "snap", Status: model.StatusTodo, CreatedAt: now, UpdatedAt: now}}, nil, nil)
	// Simulate 49 prior deltas so next push triggers compaction.
	_ = stA.SetMeta(metaCloudDeltaCount, "49")
	syncA.NotifyLocalWrite()

	client, err := newS3Client(cfg.Endpoint, cfg.Bucket, cfg.Region, cfg.AccessKeyID, cfg.SecretAccessKey, "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := syncA.pushLocalToCloud(context.Background(), client, normalizeCloudConfig(cfg), "dev_a"); err != nil {
		t.Fatal(err)
	}

	mock.mu.Lock()
	_, hasSnap := mock.objects["todo/devices/dev_a/snapshot.json.gz"]
	mock.mu.Unlock()
	if !hasSnap {
		t.Fatalf("expected snapshot.json.gz after compaction")
	}
}

func TestCloudSyncWithProxy(t *testing.T) {
	_, s3Srv := newMockS3(t, "bucket-proxy")

	var proxyHits int
	var mu sync.Mutex
	proxySrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		proxyHits++
		mu.Unlock()
		outReq, err := http.NewRequestWithContext(r.Context(), r.Method, r.RequestURI, r.Body)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		outReq.Header = r.Header.Clone()
		resp, err := http.DefaultTransport.RoundTrip(outReq)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		defer resp.Body.Close()
		for k, vals := range resp.Header {
			for _, v := range vals {
				w.Header().Add(k, v)
			}
		}
		w.WriteHeader(resp.StatusCode)
		_, _ = io.Copy(w, resp.Body)
	}))
	defer proxySrv.Close()

	st, err := store.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	s := New(st, "dev_proxy", "Mac")

	// Verify bare host:port format (without scheme) is accepted and routes via proxy.
	cfg := model.CloudSyncConfig{
		Enabled:         true,
		Endpoint:        s3Srv.URL,
		Bucket:          "bucket-proxy",
		Prefix:          "todo",
		AccessKeyID:     "AK",
		SecretAccessKey: "SK",
		ProxyEnabled:    true,
		ProxyURL:        strings.TrimPrefix(proxySrv.URL, "http://"),
	}
	if err := s.TestCloudConfig(cfg); err != nil {
		t.Fatalf("TestCloudConfig via proxy failed: %v", err)
	}
	mu.Lock()
	hits := proxyHits
	mu.Unlock()
	if hits < 3 {
		t.Fatalf("expected proxy to handle list/put/delete (>=3 hits), got %d", hits)
	}

	// Verify default proxy URL when left empty.
	saved, err := s.SaveCloudConfig(model.CloudSyncConfig{
		Enabled:         false,
		Endpoint:        s3Srv.URL,
		Bucket:          "bucket-proxy",
		AccessKeyID:     "AK",
		SecretAccessKey: "SK",
	})
	if err != nil {
		t.Fatal(err)
	}
	if saved.ProxyURL != defaultCloudProxyURL {
		t.Fatalf("expected default proxy %q, got %q", defaultCloudProxyURL, saved.ProxyURL)
	}

	// Verify unsupported proxy scheme is rejected.
	badCfg := cfg
	badCfg.ProxyURL = "ftp" + "://127.0.0.1:7890"
	if _, err := s.SaveCloudConfig(badCfg); err == nil {
		t.Fatalf("expected error for unsupported proxy scheme")
	}
}
