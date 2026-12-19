// HTTP 集成测试公共夹具（httptest）
// ─────────────────────────────────────────────────────────────────────────────
// 【被测接口契约 — 后端须提供一个测试用依赖装配与 seed 能力】
//   package api
//   type Deps struct { DB *sql.DB; BlobDir string; /* 其他依赖 */ }
//   func NewRouter(deps Deps) http.Handler
//   // 测试 seed：后端可提供 testhelper 构建标签下的导出函数，或由测试直接写临时 SQLite/blob。
//   // 为解耦，本文件约定一个 seedFn（由后端在 server/internal/api 的 _test 导出包提供）：
//   //   func api.SeedReadyResource(t interface{...}, deps Deps, bytes []byte) (resourceID, token, etag string)
// 若后端 seed 方式不同，仅需改写 newTestServer 内部，其他测试用例断言不变。
// ─────────────────────────────────────────────────────────────────────────────
package contract_test

import (
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"

	"server/internal/api"
)

type testFixture struct {
	Server     *httptest.Server
	ResourceID string
	Token      string
	ETag       string
	Bytes      []byte
}

func (f testFixture) SizeString() string { return strconv.Itoa(len(f.Bytes)) }

func newTestServer(t *testing.T) (*httptest.Server, testFixture) {
	t.Helper()
	// 用标准库临时目录 + 内存/临时 SQLite，避免污染真实 NAS 数据。
	deps, cleanup := api.NewTestDeps(t)
	t.Cleanup(cleanup)

	// 夹具需覆盖 bytes=0-1023、bytes=1024-、bytes=-1024 三种真实区间，长度固定 2048。
	base := []byte("LIVE-PHOTO-RAW-BYTES-DO-NOT-REENCODE-")
	content := make([]byte, 2048)
	for i := range content {
		content[i] = base[i%len(base)]
	}
	rid, token, etag := api.SeedReadyResource(t, deps, content)

	srv := httptest.NewServer(api.NewRouter(deps))
	return srv, testFixture{Server: srv, ResourceID: rid, Token: token, ETag: etag, Bytes: content}
}

func itoa(n int64) string { return strconv.FormatInt(n, 10) }

// 供断言信息使用的描述工具
func desc(kv ...string) string {
	s := ""
	for i := 0; i+1 < len(kv); i += 2 {
		s += fmt.Sprintf("%s=%s ", kv[i], kv[i+1])
	}
	return s
}

// mapToJSON 把响应包络序列化为字符串，便于敏感字段扫描断言。
func mapToJSON(v any) string {
	b, _ := json.Marshal(v)
	return string(b)
}

// api_NewPairCode 生成一个未使用的配对码（后端测试夹具契约）。
func api_NewPairCode(t *testing.T) string {
	t.Helper()
	return api.NewTestPairCode(t)
}

// api_SeedOtherDeviceAsset 在另一台设备下建资产，返回 (assetID, 该设备 token)。
// 用于越权测试：用设备 A 的 token 访问设备 B 的资产。
func api_SeedOtherDeviceAsset(t *testing.T, deps api.Deps) (string, string) {
	t.Helper()
	return api.SeedOtherDeviceAsset(t, deps)
}

// raw100 返回一段确定的 100 字节原始内容及其真实 SHA-256。
// complete 用例夹具：服务端 Promote 会对 staging 字节复算 SHA-256（零丢失闸门），
// 登记 sha256 必须等于上传字节的真实哈希，不能用占位 hex。
func raw100() ([]byte, string) {
	c := []byte(strings.Repeat("LIVE-RAW-BYTE-", 8))[:100]
	return c, sha256Hex(string(c))
}

// api_SeedResourceForUpload 建一条 pending 资源供 POST /uploads 绑定（Create 要求资源已存在且属本设备）。
func api_SeedResourceForUpload(t *testing.T, deps api.Deps, id, sha string, size int64) string {
	t.Helper()
	return api.SeedResourceForUpload(t, deps, id, sha, size)
}

// api_PatchUpload 把原始字节按 tus 写满会话（Upload-Offset:0 + application/offset+octet-stream，断言 204）。
func api_PatchUpload(t *testing.T, baseURL, uploadURL, token string, content []byte) {
	t.Helper()
	api.PatchUpload(t, baseURL, uploadURL, token, content)
}
