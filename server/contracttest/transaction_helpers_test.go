// 契约测试公共 HTTP 助手：从 transaction_test.go 拆出以满足单文件 300 行门禁。
// 断言与用例逻辑未改动。
package contract_test

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"

	"backupserver/internal/api"
	"backupserver/internal/apitest"
)

func doJSON(t *testing.T, method, url, token, body string) (*http.Response, map[string]any) {
	t.Helper()
	var reader io.Reader
	if body != "" {
		reader = strings.NewReader(body)
	}
	req, _ := http.NewRequest(method, url, reader)
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	var env map[string]any
	if len(raw) > 0 && strings.HasPrefix(strings.TrimSpace(string(raw)), "{") {
		_ = json.Unmarshal(raw, &env)
	}
	return resp, env
}

func newClientsServer(t *testing.T) (*httptest.Server, api.Deps, string) {
	t.Helper()
	deps, cleanup := apitest.NewTestDeps(t)
	t.Cleanup(cleanup)
	srv := httptest.NewServer(api.NewRouter(deps))
	t.Cleanup(srv.Close)
	token := apitest.SeedDevice(t, deps)
	return srv, deps, token
}

// raw100 返回一段确定的 100 字节原始内容及其真实 SHA-256。
// 用于 complete 用例夹具：服务端 Promote 会对 staging 字节复算 SHA-256（零丢失闸门），
// 因此登记 sha256 必须与上传字节的真实哈希一致，不能用占位 hex。
func raw100() ([]byte, string) {
	c := []byte(strings.Repeat("LIVE-RAW-BYTE-", 8))[:100]
	return c, sha256Hex(string(c))
}

func intFromAny(v any) int {
	switch n := v.(type) {
	case float64:
		return int(n)
	case int:
		return n
	case json.Number:
		i, _ := strconv.Atoi(string(n))
		return i
	}
	return -1
}
