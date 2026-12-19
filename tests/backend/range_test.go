// 集成测试（httptest 黑盒）：GET /resources/{id}/content 的 Range 语义 —— AC-02 / AC-03
// 依据：openapi.yaml /resources/{resourceId}/content 描述（§206/416/304/Accept-Ranges/ETag）；
//       SPEC §12 步骤5；technical-research §7.3 code 41600。
//
// ─────────────────────────────────────────────────────────────────────────────
// 【被测接口契约 — 后端须提供】
//   package api
//   func NewRouter(deps Deps) http.Handler   // 装配全部路由，测试用 httptest.NewServer(NewRouter(...))
//   （依赖注入 Deps 由后端定义；测试仅需一个已 seed 一条 ready 资源的 router）
// 本文件用 newTestServer(t) 适配器获取 *httptest.Server + 预置资源 ID/字节/ETag，见 helpers_http_test.go。
// ─────────────────────────────────────────────────────────────────────────────
package contract_test

import (
	"io"
	"net/http"
	"strings"
	"testing"
)

// BE-RANGE-01 合法定长 Range bytes=0-1023 -> 206 + Content-Range + Accept-Ranges + ETag + Content-Length。
// 依据 openapi 206 响应；SPEC §12 步骤5。
func TestBE_RANGE_01_FixedRangeReturns206(t *testing.T) {
	srv, fx := newTestServer(t)
	defer srv.Close()

	req, _ := http.NewRequest("GET", srv.URL+"/api/v1/resources/"+fx.ResourceID+"/content", nil)
	req.Header.Set("Authorization", "Bearer "+fx.Token)
	req.Header.Set("Range", "bytes=0-1023")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusPartialContent {
		t.Fatalf("BE-RANGE-01: status = %d, want 206", resp.StatusCode)
	}
	wantCR := "bytes 0-1023/" + fx.SizeString()
	if got := resp.Header.Get("Content-Range"); got != wantCR {
		t.Fatalf("BE-RANGE-01: Content-Range = %q, want %q", got, wantCR)
	}
	if got := resp.Header.Get("Accept-Ranges"); got != "bytes" {
		t.Fatalf("BE-RANGE-01: Accept-Ranges = %q, want bytes", got)
	}
	if got := resp.Header.Get("ETag"); got != fx.ETag {
		t.Fatalf("BE-RANGE-01: ETag = %q, want %q（资源 sha256 加双引号）", got, fx.ETag)
	}
	body, _ := io.ReadAll(resp.Body)
	if len(body) != 1024 {
		t.Fatalf("BE-RANGE-01: body len = %d, want 1024", len(body))
	}
	if string(body) != string(fx.Bytes[0:1024]) {
		t.Fatalf("BE-RANGE-01: 返回字节与原文件 0-1023 不一致（零丢失红线）")
	}
}

// BE-RANGE-02 开区间 Range bytes=1048576- -> 206，从偏移读到末尾（断点续传下载）。
func TestBE_RANGE_02_OpenEndedRange(t *testing.T) {
	srv, fx := newTestServer(t)
	defer srv.Close()

	start := int64(1024) // fixture 长度内，避免依赖大数据文件
	req, _ := http.NewRequest("GET", srv.URL+"/api/v1/resources/"+fx.ResourceID+"/content", nil)
	req.Header.Set("Authorization", "Bearer "+fx.Token)
	req.Header.Set("Range", "bytes="+itoa(start)+"-")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != 206 {
		t.Fatalf("BE-RANGE-02: status = %d, want 206", resp.StatusCode)
	}
	wantCR := "bytes " + itoa(start) + "-" + itoa(int64(len(fx.Bytes))-1) + "/" + fx.SizeString()
	if got := resp.Header.Get("Content-Range"); got != wantCR {
		t.Fatalf("BE-RANGE-02: Content-Range = %q, want %q", got, wantCR)
	}
	body, _ := io.ReadAll(resp.Body)
	if string(body) != string(fx.Bytes[start:]) {
		t.Fatalf("BE-RANGE-02: 续传区间字节不一致")
	}
}

// BE-RANGE-03 后缀 Range bytes=-1024 -> 206，返回末尾 1024 字节。
func TestBE_RANGE_03_SuffixRange(t *testing.T) {
	srv, fx := newTestServer(t)
	defer srv.Close()

	req, _ := http.NewRequest("GET", srv.URL+"/api/v1/resources/"+fx.ResourceID+"/content", nil)
	req.Header.Set("Authorization", "Bearer "+fx.Token)
	req.Header.Set("Range", "bytes=-1024")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != 206 {
		t.Fatalf("BE-RANGE-03: status = %d, want 206", resp.StatusCode)
	}
	total := len(fx.Bytes)
	wantCR := "bytes " + itoa(int64(total-1024)) + "-" + itoa(int64(total-1)) + "/" + fx.SizeString()
	if got := resp.Header.Get("Content-Range"); got != wantCR {
		t.Fatalf("BE-RANGE-03: Content-Range = %q, want %q", got, wantCR)
	}
}

// BE-RANGE-04 越界 Range bytes=999999999- -> 416 + Content-Range: bytes */total + code 41600。
// 依据 openapi 416 / technical-research §7.3 code 41600。
func TestBE_RANGE_04_OutOfRangeReturns416(t *testing.T) {
	srv, fx := newTestServer(t)
	defer srv.Close()

	req, _ := http.NewRequest("GET", srv.URL+"/api/v1/resources/"+fx.ResourceID+"/content", nil)
	req.Header.Set("Authorization", "Bearer "+fx.Token)
	req.Header.Set("Range", "bytes=999999999-")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusRequestedRangeNotSatisfiable {
		t.Fatalf("BE-RANGE-04: status = %d, want 416", resp.StatusCode)
	}
	want := "bytes */" + fx.SizeString()
	if got := resp.Header.Get("Content-Range"); got != want {
		t.Fatalf("BE-RANGE-04: Content-Range = %q, want %q", got, want)
	}
}

// BE-RANGE-05 If-None-Match 命中 ETag -> 304 无体。
// 依据 openapi 304 / ETag=资源 sha256 加双引号。
func TestBE_RANGE_05_ETagHitReturns304(t *testing.T) {
	srv, fx := newTestServer(t)
	defer srv.Close()

	req, _ := http.NewRequest("GET", srv.URL+"/api/v1/resources/"+fx.ResourceID+"/content", nil)
	req.Header.Set("Authorization", "Bearer "+fx.Token)
	req.Header.Set("If-None-Match", fx.ETag)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusNotModified {
		t.Fatalf("BE-RANGE-05: status = %d, want 304", resp.StatusCode)
	}
	body, _ := io.ReadAll(resp.Body)
	if len(body) != 0 {
		t.Fatalf("BE-RANGE-05: 304 必须无体, got %d bytes", len(body))
	}
}

// BE-RANGE-06 多段 Range bytes=0-99,200-299 -> 按整文件 200 处理（openapi 明确）。
func TestBE_RANGE_06_MultiRangeFallsBackTo200(t *testing.T) {
	srv, fx := newTestServer(t)
	defer srv.Close()

	req, _ := http.NewRequest("GET", srv.URL+"/api/v1/resources/"+fx.ResourceID+"/content", nil)
	req.Header.Set("Authorization", "Bearer "+fx.Token)
	req.Header.Set("Range", "bytes=0-99,200-299")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		t.Fatalf("BE-RANGE-06: 多段 Range 应回退 200, got %d", resp.StatusCode)
	}
	body, _ := io.ReadAll(resp.Body)
	if !strings.EqualFold(string(body), string(fx.Bytes)) {
		t.Fatalf("BE-RANGE-06: 回退 200 应返回完整字节")
	}
}
