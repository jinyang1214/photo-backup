// 契约测试：错误码规范 —— technical-research.md §7.3 错误码表 / openapi.yaml responses
// 断言所有 HTTP 状态码 -> 业务 code 映射与 WWW-Authenticate 头，全部来自契约定义。
//
// ─────────────────────────────────────────────────────────────────────────────
// 【被测接口契约 — 后端须提供】
//
//	package api
//	// ErrorCodeForHTTP 返回该 HTTP 状态对应的默认业务 code（按 §7.3）。
//	func ErrorCodeForHTTP(httpStatus int) int
//
// ─────────────────────────────────────────────────────────────────────────────
package contract_test

import (
	"testing"

	"backupserver/internal/api"
)

// BE-ERR-01 §7.3 错误码映射表全集（表驱动，期望值逐条来自契约）。
func TestBE_ERR_01_ErrorCodeMapping(t *testing.T) {
	cases := []struct {
		name   string
		http   int
		want   int
		source string
	}{
		{"BadRequest", 400, 40001, "§7.3 / openapi BadRequest"},
		{"Unauthorized", 401, 40100, "§7.3 / openapi Unauthorized"},
		{"Forbidden", 403, 40300, "§7.3"},
		{"NotFound", 404, 40400, "§7.3 / openapi NotFound"},
		{"Conflict", 409, 40900, "§7.3 / openapi Conflict"},
		{"TooLarge", 413, 41300, "§7.3 / openapi TooLarge"},
		{"RangeNotSatisfiable", 416, 41600, "§7.3"},
		{"ValidationFailed", 422, 42200, "§7.3 / openapi ValidationFailed"},
		{"TooManyRequests", 429, 42900, "§7.3"},
		{"InternalError", 500, 50000, "§7.3"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got := api.ErrorCodeForHTTP(c.http)
			if got != c.want {
				t.Fatalf("BE-ERR-01 [%s]: code = %d, want %d (%s)", c.name, got, c.want, c.source)
			}
		})
	}
}

// BE-ERR-02 成功码为 0（openapi Envelope code=0 成功）。
func TestBE_ERR_02_SuccessCodeIsZero(t *testing.T) {
	if got := api.ErrorCodeForHTTP(200); got != 0 {
		t.Fatalf("BE-ERR-02: 200 应映射 code=0, got %d", got)
	}
}

// BE-ERR-03 配对码失败专用码 40101（与通用 40100 区分）。
// 依据 openapi PairFailed 40101 / technical-research §7.3。
func TestBE_ERR_03_PairFailedCode(t *testing.T) {
	// 配对失败是 401 的特例，由 handler 显式指定 code，不走默认映射。
	// 此处断言契约常量存在且为 40101。
	if api.CodePairFailed != 40101 {
		t.Fatalf("BE-ERR-03: 配对失败 code = %d, want 40101", api.CodePairFailed)
	}
	if api.CodeUnauthorized != 40100 {
		t.Fatalf("BE-ERR-03: 未授权 code = %d, want 40100", api.CodeUnauthorized)
	}
}
