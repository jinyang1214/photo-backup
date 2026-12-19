// 契约测试公共 HTTP 助手：从 transaction_test.go 拆出以满足单文件 ≤300 行门禁。
// 断言与用例逻辑未改动；与后端镜像版 server/contracttest/transaction_helpers_test.go 拆法一致。
package contract_test

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"

	"server/internal/api"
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
	deps, cleanup := api.NewTestDeps(t)
	t.Cleanup(cleanup)
	srv := httptest.NewServer(api.NewRouter(deps))
	t.Cleanup(srv.Close)
	token := api.SeedDevice(t, deps)
	return srv, deps, token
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
