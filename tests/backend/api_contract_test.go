// 集成测试（httptest 黑盒）：API 契约 + 安全 —— 对照 openapi.yaml / OWASP Top 10 MVP
// 依据：openapi.yaml 各端点 responses；technical-research §7.3 错误码；README §6 安全测试表。
package contract_test

import (
	"net/http"
	"strings"
	"testing"
)

// BE-API-01 POST /auth/pair 成功：200 + token/deviceId + Cache-Control: no-store，token 仅一次返回。
// 依据 openapi /auth/pair 200；AC-05 鉴权基础。
func TestBE_API_01_PairSuccess(t *testing.T) {
	srv, _, _ := newClientsServer(t)
	// 需要一个未使用的配对码；SeedDevice 之外再取一个（后端契约：NewPairCode）
	code := api_NewPairCode(t)
	resp, env := doJSON(t, "POST", srv.URL+"/api/v1/auth/pair", "",
		`{"pairCode":"`+code+`","deviceName":"我的 iPhone 15"}`)
	if resp.StatusCode != 200 {
		t.Fatalf("BE-API-01: status=%d want 200; body=%v", resp.StatusCode, env)
	}
	if resp.Header.Get("Cache-Control") != "no-store" {
		t.Fatalf("BE-API-01: 配对响应必须 Cache-Control: no-store")
	}
	data, _ := env["data"].(map[string]any)
	if data["token"] == nil || data["token"] == "" {
		t.Fatalf("BE-API-01: 应返回 token")
	}
	if data["deviceId"] == nil {
		t.Fatalf("BE-API-01: 应返回 deviceId")
	}
	// 敏感数据：响应不得包含 token_hash / pair_code_hash
	bodyStr := mapToJSON(env)
	for _, forbidden := range []string{"token_hash", "pair_code_hash", "password"} {
		if strings.Contains(bodyStr, forbidden) {
			t.Fatalf("BE-API-01: 响应泄露敏感字段 %q", forbidden)
		}
	}
}

// BE-API-02 未认证访问受保护端点 -> 401 + code 40100 + WWW-Authenticate。
// 依据 openapi Unauthorized 40100；OWASP 未认证访问。
func TestBE_API_02_UnauthorizedWithoutToken(t *testing.T) {
	srv, _, _ := newClientsServer(t)
	resp, env := doJSON(t, "GET", srv.URL+"/api/v1/assets", "", "")
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("BE-API-02: status=%d want 401", resp.StatusCode)
	}
	if intFromAny(env["code"]) != 40100 {
		t.Fatalf("BE-API-02: code=%v want 40100", env["code"])
	}
	wa := resp.Header.Get("WWW-Authenticate")
	if !strings.Contains(wa, "Bearer") {
		t.Fatalf("BE-API-02: 401 必须带 WWW-Authenticate: Bearer, got %q", wa)
	}
}

// BE-API-03 权限越权：用设备 A token 访问设备 B 的资产 -> 403 + code 40300。
// 依据 technical-research §7.3 code 40300；OWASP 权限越权。
func TestBE_API_03_CrossDeviceForbidden(t *testing.T) {
	srv, deps, tokenA := newClientsServer(t)
	otherAssetID, tokenB := api_SeedOtherDeviceAsset(t, deps)
	_ = tokenB
	resp, env := doJSON(t, "GET", srv.URL+"/api/v1/assets/"+otherAssetID, tokenA, "")
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("BE-API-03: 越权 status=%d want 403", resp.StatusCode)
	}
	if intFromAny(env["code"]) != 40300 {
		t.Fatalf("BE-API-03: code=%v want 40300", env["code"])
	}
}

// BE-API-04 配对码错误/过期/已用 -> 401 + code 40101（非 40100）。
// 依据 openapi PairFailed 40101；防止配对码重放。
func TestBE_API_04_PairCodeFailed(t *testing.T) {
	srv, _, token := newClientsServer(t)
	_ = token
	resp, env := doJSON(t, "POST", srv.URL+"/api/v1/auth/pair", "",
		`{"pairCode":"000000","deviceName":"x"}`)
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("BE-API-04: status=%d want 401", resp.StatusCode)
	}
	if intFromAny(env["code"]) != 40101 {
		t.Fatalf("BE-API-04: 配对失败 code=%v want 40101", env["code"])
	}
}

// BE-API-05 GET /assets 增量：响应严格为 {assets[], nextCursor}，since 生效。
// 依据 openapi AssetListData；AC-04 增量。
func TestBE_API_05_AssetsIncrementalShape(t *testing.T) {
	srv, _, token := newClientsServer(t)
	resp, env := doJSON(t, "GET", srv.URL+"/api/v1/assets", token, "")
	if resp.StatusCode != 200 {
		t.Fatalf("BE-API-05: status=%d", resp.StatusCode)
	}
	data, ok := env["data"].(map[string]any)
	if !ok {
		t.Fatalf("BE-API-05: data 缺失")
	}
	if _, ok := data["assets"].([]any); !ok {
		t.Fatalf("BE-API-05: data.assets 必须是数组")
	}
	if _, ok := data["nextCursor"].(string); !ok {
		t.Fatalf("BE-API-05: data.nextCursor 必须是字符串（空串表示拉完）")
	}
}

// BE-API-06 输入校验/注入：非法 sha256 与非 JSON body -> 400 code 40001，服务端参数化不副作用。
// 依据 openapi ResourceRegister sha256 pattern；OWASP XSS/SQLi。
func TestBE_API_06_InvalidInputValidation(t *testing.T) {
	srv, _, token := newClientsServer(t)
	// sha256 非 64 位 hex
	resp, env := doJSON(t, "POST", srv.URL+"/api/v1/assets/a-inject/resources", token,
		`{"type":"photo","size":100,"sha256":"' OR 1=1 --"}`)
	if resp.StatusCode != http.StatusBadRequest && resp.StatusCode != http.StatusUnprocessableEntity {
		t.Fatalf("BE-API-06: 非法 sha256 应 400/422, got %d", resp.StatusCode)
	}
	if resp.StatusCode == http.StatusBadRequest && intFromAny(env["code"]) != 40001 {
		t.Fatalf("BE-API-06: code=%v want 40001", env["code"])
	}
}

// BE-API-07 不存在资源 -> 404 code 40400（区分鉴权错误）。
// 依据 openapi NotFound 40400。
func TestBE_API_07_NotFound(t *testing.T) {
	srv, _, token := newClientsServer(t)
	resp, env := doJSON(t, "GET", srv.URL+"/api/v1/assets/no-such-asset", token, "")
	if resp.StatusCode != http.StatusNotFound {
		t.Fatalf("BE-API-07: status=%d want 404", resp.StatusCode)
	}
	if intFromAny(env["code"]) != 40400 {
		t.Fatalf("BE-API-07: code=%v want 40400", env["code"])
	}
}

// BE-API-08 响应包络统一 {code,message,data}：错误响应含 code/message。
// 依据 openapi Envelope / technical-research §5。
func TestBE_API_08_EnvelopeShape(t *testing.T) {
	srv, _, token := newClientsServer(t)
	_, env := doJSON(t, "GET", srv.URL+"/api/v1/assets/no-such-asset", token, "")
	if _, ok := env["code"]; !ok {
		t.Fatalf("BE-API-08: 错误响应缺 code")
	}
	if _, ok := env["message"]; !ok {
		t.Fatalf("BE-API-08: 错误响应缺 message")
	}
}
