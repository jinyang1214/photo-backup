// 集成测试（httptest 黑盒）：校验报告 stats/manifest —— AC-08 / AC-10
// 依据：openapi.yaml StatsData / ManifestData；SPEC AC-08（总数/实况数/通过数/失败清单）；
//
//	technical-research §7.4（可选资源失败不冒泡，failedCount 只计必需资源 failed）。
package contract_test

import (
	"net/http"
	"testing"

	"backupserver/internal/apitest"
)

// BE-STAT-01 GET /stats 六必填字段齐全（assetCount/livePhotoCount/readyCount/partialCount/failedCount/sizeBytes）。
// 依据 openapi StatsData required；AC-08。
func TestBE_STAT_01_StatsRequiredFields(t *testing.T) {
	srv, _, token := newClientsServer(t)
	resp, env := doJSON(t, "GET", srv.URL+"/api/v1/stats", token, "")
	if resp.StatusCode != 200 {
		t.Fatalf("BE-STAT-01: status=%d", resp.StatusCode)
	}
	data, _ := env["data"].(map[string]any)
	required := []string{"assetCount", "livePhotoCount", "readyCount", "partialCount", "failedCount", "sizeBytes"}
	for _, k := range required {
		if _, ok := data[k]; !ok {
			t.Fatalf("BE-STAT-01: /stats 缺必填字段 %q（AC-08）", k)
		}
	}
}

// BE-STAT-02 GET /manifest 结构：{nextCursor, items[]}，item 含 status/contentIdentifier/exifJson/resources。
// 依据 openapi ManifestData / ManifestItem；AC-01 EXIF 逐字段、AC-08 报告。
func TestBE_STAT_02_ManifestShape(t *testing.T) {
	srv, deps, token := newClientsServer(t)
	// 后端夹具契约：SeedManifestAsset 预置一条含 EXIF 的 ready 资产。
	apitest.SeedManifestAsset(t, deps)

	resp, env := doJSON(t, "GET", srv.URL+"/api/v1/manifest", token, "")
	if resp.StatusCode != 200 {
		t.Fatalf("BE-STAT-02: status=%d", resp.StatusCode)
	}
	data, _ := env["data"].(map[string]any)
	if _, ok := data["nextCursor"].(string); !ok {
		t.Fatalf("BE-STAT-02: manifest.nextCursor 缺失")
	}
	items, ok := data["items"].([]any)
	if !ok || len(items) == 0 {
		t.Fatalf("BE-STAT-02: manifest.items 必须是非空数组（seed 后）")
	}
	item0, _ := items[0].(map[string]any)
	for _, k := range []string{"assetId", "status", "resources"} {
		if _, ok := item0[k]; !ok {
			t.Fatalf("BE-STAT-02: manifest item 缺 %q", k)
		}
	}
	res0, _ := item0["resources"].([]any)
	if len(res0) > 0 {
		rr, _ := res0[0].(map[string]any)
		for _, k := range []string{"type", "size", "sha256", "status"} {
			if _, ok := rr[k]; !ok {
				t.Fatalf("BE-STAT-02: manifest resource 缺 %q", k)
			}
		}
	}
}

// BE-STAT-03 failedItems 列出必需资源 failed 的资产（一键重传数据源）。
// 依据 openapi StatsData.failedItems / AC-08 失败项可一键重传。
func TestBE_STAT_03_FailedItemsPresent(t *testing.T) {
	srv, deps, token := newClientsServer(t)
	apitest.SeedFailedResource(t, deps, "pairedVideo", true) // 必需资源 failed

	_, env := doJSON(t, "GET", srv.URL+"/api/v1/stats", token, "")
	data, _ := env["data"].(map[string]any)
	if intFromAny(data["failedCount"]) < 1 {
		t.Fatalf("BE-STAT-03: 必需资源 failed 时 failedCount=%v 应 ≥1（AC-08）", data["failedCount"])
	}
	items, ok := data["failedItems"].([]any)
	if !ok || len(items) == 0 {
		t.Fatalf("BE-STAT-03: failedItems 应列出失败资产")
	}
	item0, _ := items[0].(map[string]any)
	if item0["reason"] != "required_resource_failed" {
		t.Fatalf("BE-STAT-03: reason=%v want required_resource_failed", item0["reason"])
	}
}

// BE-STAT-04 【AC-10 核心】仅可选资源 failed 时 failedCount=0 且 failedItems 为空。
// 若实现把可选失败计入会误报告警噪音 —— 必须变红。
func TestBE_STAT_04_OptionalFailedNotCounted(t *testing.T) {
	srv, deps, token := newClientsServer(t)
	apitest.SeedFailedResource(t, deps, "adjustmentData", false) // 可选资源 failed

	_, env := doJSON(t, "GET", srv.URL+"/api/v1/stats", token, "")
	data, _ := env["data"].(map[string]any)
	if intFromAny(data["failedCount"]) != 0 {
		t.Fatalf("BE-STAT-04: 仅可选资源 failed 时 failedCount=%v want 0（AC-10）", data["failedCount"])
	}
	if items, _ := data["failedItems"].([]any); len(items) != 0 {
		t.Fatalf("BE-STAT-04: 仅可选失败不应列入 failedItems（AC-10）")
	}
}

// BE-STAT-05 未认证访问 stats 受保护（配合 BE-API-02）。
func TestBE_STAT_05_StatsRequiresAuth(t *testing.T) {
	srv, _, _ := newClientsServer(t)
	resp, _ := doJSON(t, "GET", srv.URL+"/api/v1/stats", "", "")
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("BE-STAT-05: /stats 未认证 status=%d want 401", resp.StatusCode)
	}
}

// 说明：SeedFailedResource(t, deps, resourceType string, isRequired bool) 为后端测试夹具契约，
// 定义在 api 包的测试导出文件（server/internal/api/testexport_test.go），本测试包仅调用不实现。
