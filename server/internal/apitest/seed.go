// Package apitest 提供 httptest 黑盒测试用的确定性 seed 能力。
// 仅测试使用，不参与生产路由；放在独立包以便外部 contract_test 包导入。
package apitest

import (
	"bytes"
	"context"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"backupserver/internal/api"
	"backupserver/internal/auth"
	"backupserver/internal/config"
	"backupserver/internal/db"
	"backupserver/internal/models"
	"backupserver/internal/repositories"
	"backupserver/internal/storage"
	"backupserver/internal/utils"
)

const (
	testPairCode = "123456"
	testToken    = "contract-test-token"
	testDeviceID = "d-contract-test"
)

var assets = repositories.AssetRepository{}
var resources = repositories.ResourceRepository{}

// NewTestDeps 建临时 SQLite + 临时 blob 目录，返回可直接交给 api.NewRouter 的依赖。
func NewTestDeps(t *testing.T) (api.Deps, func()) {
	t.Helper()
	dir := t.TempDir()
	database, err := db.Open(filepath.Join(dir, "test.db"))
	if err != nil {
		t.Fatalf("open test db: %v", err)
	}
	blobs, err := storage.New(filepath.Join(dir, "blobs"), filepath.Join(dir, "staging"))
	if err != nil {
		t.Fatalf("init test blob store: %v", err)
	}
	cfg := &config.Config{
		ListenAddr:   ":8080",
		TusMaxSize:   1 << 40,
		MaxChunkSize: 16 << 20,
		PageSize:     200,
		CORSOrigins:  []string{"http://localhost:5173"},
	}
	deps := api.Deps{
		Config:    cfg,
		DB:        database,
		Blobs:     blobs,
		PairCodes: auth.New(testPairCode, time.Hour),
	}
	return deps, func() { _ = database.Close(); _ = os.RemoveAll(dir) }
}

// NewTestPairCode 返回一个未使用的一次性配对码。
func NewTestPairCode(t *testing.T) string {
	t.Helper()
	return testPairCode
}

// SeedDevice 建一台已配对设备，返回其 Bearer token。
func SeedDevice(t *testing.T, deps api.Deps) string {
	t.Helper()
	seedDevice(t, deps, testDeviceID, testToken)
	return testToken
}

func seedDevice(t *testing.T, deps api.Deps, id, token string) {
	t.Helper()
	// 幂等：多个 seed 辅助可能被同一个测试先后调用（如 newClientsServer 之后再
	// SeedResourceForUpload），重复设备必须忽略而不是主键冲突。
	err := deps.DB.WithImmediate(context.Background(), func(q db.Querier) error {
		_, err := q.ExecContext(context.Background(), `
			INSERT OR IGNORE INTO devices(id, pair_code_hash, name, token_hash, created_at)
			VALUES(?,?,?,?,?)`,
			id, utils.SHA256String(testPairCode), "contract test device",
			utils.SHA256String(token), utils.NowISO())
		return err
	})
	if err != nil {
		t.Fatalf("seed device: %v", err)
	}
}

// SeedReadyResource 建一条 ready 资源与对应 blob，返回 (resourceID, token, etag)。
func SeedReadyResource(t *testing.T, deps api.Deps, content []byte) (string, string, string) {
	t.Helper()
	token := SeedDevice(t, deps)
	sha := utils.SHA256Hex(content)
	path := storage.RelativePath(sha)
	if err := os.MkdirAll(filepath.Dir(deps.Blobs.FinalPath(sha)), 0o755); err != nil {
		t.Fatalf("seed blob dir: %v", err)
	}
	if err := os.WriteFile(deps.Blobs.FinalPath(sha), content, 0o600); err != nil {
		t.Fatalf("seed blob: %v", err)
	}
	resID := utils.NewID("r")
	err := deps.DB.WithImmediate(context.Background(), func(q db.Querier) error {
		ctx := context.Background()
		if _, err := q.ExecContext(ctx, `
			INSERT INTO assets(id, device_id, local_identifier, status, is_live, updated_at)
			VALUES(?,?,?,'pending',0,?)`, "a-seed-resource", testDeviceID, "seed-resource", utils.NowISO()); err != nil {
			return err
		}
		return resources.Insert(ctx, q, &models.Resource{
			ID: resID, AssetID: "a-seed-resource", Type: models.TypePhoto,
			Size: int64(len(content)), SHA256: sha, Status: models.ResourceReady,
			Offset: int64(len(content)), StoragePath: &path, IsRequired: true,
		})
	})
	if err != nil {
		t.Fatalf("seed ready resource: %v", err)
	}
	return resID, token, `"` + sha + `"`
}

// SeedOtherDeviceAsset 在另一台设备下建资产，用于越权测试。
func SeedOtherDeviceAsset(t *testing.T, deps api.Deps) (string, string) {
	t.Helper()
	tokenB := "contract-test-token-b"
	seedDevice(t, deps, "d-contract-test-b", tokenB)
	assetID := "a-other-device"
	err := deps.DB.WithImmediate(context.Background(), func(q db.Querier) error {
		return assets.Insert(context.Background(), q, &models.Asset{
			ID: assetID, DeviceID: "d-contract-test-b", LocalIdentifier: "other-device-asset",
			Status: models.AssetPending, UpdatedAt: utils.NowISO(),
		})
	})
	if err != nil {
		t.Fatalf("seed other device asset: %v", err)
	}
	return assetID, tokenB
}

// SeedManifestAsset 预置一条含 EXIF / contentIdentifier 的 ready 资产。
func SeedManifestAsset(t *testing.T, deps api.Deps) {
	t.Helper()
	exif := `{"MakerNote":{"17":"A1B2C3"}}`
	cid := "A1B2C3-1111-2222-3333-444455556666"
	err := deps.DB.WithImmediate(context.Background(), func(q db.Querier) error {
		ctx := context.Background()
		if _, err := q.ExecContext(ctx, `
			INSERT INTO assets(id, device_id, local_identifier, status, exif_json,
			                   content_identifier, is_live, updated_at)
			VALUES(?,?,?,'ready',?,?,1,?)`,
			"a-seed-manifest", testDeviceID, "seed-manifest", exif, cid, utils.NowISO()); err != nil {
			return err
		}
		return resources.Insert(ctx, q, &models.Resource{
			ID: utils.NewID("r"), AssetID: "a-seed-manifest", Type: models.TypePhoto,
			Size: 64, SHA256: strings.Repeat("a", 64), Status: models.ResourceReady,
			Offset: 64, IsRequired: true,
		})
	})
	if err != nil {
		t.Fatalf("seed manifest asset: %v", err)
	}
}

// SeedFailedResource 预置一条 failed 资源，isRequired 决定其是否参与错误态冒泡。
func SeedFailedResource(t *testing.T, deps api.Deps, resourceType string, isRequired bool) {
	t.Helper()
	assetID := "a-seed-failed-" + resourceType
	err := deps.DB.WithImmediate(context.Background(), func(q db.Querier) error {
		ctx := context.Background()
		if _, err := q.ExecContext(ctx, `
			INSERT OR IGNORE INTO assets(id, device_id, local_identifier, status, updated_at)
			VALUES(?,?,?,'pending',?)`, assetID, testDeviceID, assetID, utils.NowISO()); err != nil {
			return err
		}
		return resources.Insert(ctx, q, &models.Resource{
			ID: utils.NewID("r"), AssetID: assetID, Type: resourceType,
			Size: 100, SHA256: strings.Repeat("f", 64), Status: models.ResourceFailed,
			IsRequired: isRequired,
		})
	})
	if err != nil {
		t.Fatalf("seed failed resource: %v", err)
	}
}

// SeedResourceForUpload 建一条 pending 资源但不建 tus 会话，供 POST /uploads 用例使用。
func SeedResourceForUpload(t *testing.T, deps api.Deps, id, sha string, size int64) string {
	t.Helper()
	SeedDevice(t, deps)
	err := deps.DB.WithImmediate(context.Background(), func(q db.Querier) error {
		ctx := context.Background()
		if _, err := q.ExecContext(ctx, `
			INSERT OR IGNORE INTO assets(id, device_id, local_identifier, status, updated_at)
			VALUES(?,?,?,'pending',?)`, "a-seed-upload", testDeviceID, "seed-upload", utils.NowISO()); err != nil {
			return err
		}
		return resources.Insert(ctx, q, &models.Resource{
			ID: id, AssetID: "a-seed-upload", Type: models.TypePhoto,
			Size: size, SHA256: sha, Status: models.ResourcePending, IsRequired: true,
		})
	})
	if err != nil {
		t.Fatalf("seed resource for upload: %v", err)
	}
	return testToken
}

// PatchUpload 把原始字节按 tus 协议写满一个会话，供 complete 用例的夹具使用。
func PatchUpload(t *testing.T, baseURL, uploadURL, token string, content []byte) {
	t.Helper()
	req, err := http.NewRequest("PATCH", baseURL+uploadURL, bytes.NewReader(content))
	if err != nil {
		t.Fatalf("build patch request: %v", err)
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Content-Type", "application/offset+octet-stream")
	req.Header.Set("Upload-Offset", "0")
	req.Header.Set("Content-Length", strconv.Itoa(len(content)))
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("patch upload: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("patch upload status=%d want 204", resp.StatusCode)
	}
}
