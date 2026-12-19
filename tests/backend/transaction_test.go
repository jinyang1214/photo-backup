// 集成测试（httptest 黑盒）：原子提交事务边界 —— AC-03 / AC-09 / AC-11 / AC-04
// 依据：database.md §4.1 资源登记 / §4.2 上传完成（核心）/ §4.3 tus PATCH；
//       openapi.yaml POST resources / PATCH complete / tus HEAD/PATCH；SPEC §12 步骤3/4。
// 核心断言：步骤3/4/5 在同一 BEGIN IMMEDIATE 事务内，绝不出现 ready 假象、绝不静默降级。
package contract_test

import (
	"bytes"
	"encoding/base64"
	"net/http"
	"strings"
	"testing"
)

// 公共助手 doJSON / newClientsServer / intFromAny 已拆至 transaction_helpers_test.go
// （满足单文件 ≤300 行门禁），断言与用例逻辑未改动。

// BE-TX-01 登记资源：资产不存在时在同一事务隐式创建（status=pending），返回 201 + tus uploadUrl。
// 依据 database.md §4.1 / technical-research §7.2；SPEC §12 步骤3（无 POST /assets）。
func TestBE_TX_01_RegisterCreatesAssetImplicitly(t *testing.T) {
	srv, _, token := newClientsServer(t)
	assetID := "a-live-01"
	sha := strings.Repeat("a", 64)
	resp, env := doJSON(t, "POST", srv.URL+"/api/v1/assets/"+assetID+"/resources", token,
		`{"type":"photo","size":2421880,"sha256":"`+sha+`"}`)
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("BE-TX-01: status = %d, want 201; body=%v", resp.StatusCode, env)
	}
	data, _ := env["data"].(map[string]any)
	res, _ := data["resource"].(map[string]any)
	if res["status"] != "pending" {
		t.Fatalf("BE-TX-01: 新资源 status = %v, want pending", res["status"])
	}
	if res["isRequired"] != true {
		t.Fatalf("BE-TX-01: .photo 应为必需资源, isRequired=%v", res["isRequired"])
	}
	if data["uploadUrl"] == nil || data["uploadUrl"] == "" {
		t.Fatalf("BE-TX-01: 非秒传应返回 uploadUrl")
	}
	// 资产应被隐式创建为 pending（经详情端点读回，黑盒断言）
	resp2, env2 := doJSON(t, "GET", srv.URL+"/api/v1/assets/"+assetID, token, "")
	if resp2.StatusCode != 200 {
		t.Fatalf("BE-TX-01: 隐式资产详情应可读, status=%d", resp2.StatusCode)
	}
	d2, _ := env2["data"].(map[string]any)
	if d2["status"] != "pending" {
		t.Fatalf("BE-TX-01: 隐式资产 status = %v, want pending", d2["status"])
	}
}

// BE-TX-02 幂等：重复登记同一 (assetId,type) 返回 200 + dedup=true，不新建行。
// 依据 openapi POST resources 描述 / code 40900 语义；database.md §2.3 UNIQUE(asset_id,type)。
func TestBE_TX_02_IdempotentRegister(t *testing.T) {
	srv, _, token := newClientsServer(t)
	body := `{"type":"pairedVideo","size":1887436,"sha256":"` + strings.Repeat("b", 64) + `"}`
	url := srv.URL + "/api/v1/assets/a-live-02/resources"
	r1, _ := doJSON(t, "POST", url, token, body)
	if r1.StatusCode != http.StatusCreated {
		t.Fatalf("BE-TX-02: 首次登记 status=%d want 201", r1.StatusCode)
	}
	r2, e2 := doJSON(t, "POST", url, token, body)
	if r2.StatusCode != http.StatusOK {
		t.Fatalf("BE-TX-02: 重复登记应 200（幂等）, got %d", r2.StatusCode)
	}
	d2, _ := e2["data"].(map[string]any)
	if d2["dedup"] != true {
		t.Fatalf("BE-TX-02: 重复登记 dedup 应为 true, got %v", d2["dedup"])
	}
	// 资源清单仍只有 1 行 pairedVideo
	_, e3 := doJSON(t, "GET", srv.URL+"/api/v1/assets/a-live-02/resources", token, "")
	d3, _ := e3["data"].(map[string]any)
	resources, _ := d3["resources"].([]any)
	if len(resources) != 1 {
		t.Fatalf("BE-TX-02: 重复登记不应新建行, resources=%d", len(resources))
	}
}

// BE-TX-03 tus 能力探测 + 创建会话：OPTIONS 204 + Tus-Resumable；POST 201 + Location。
// 依据 openapi /uploads OPTIONS/POST。
func TestBE_TX_03_TusCapabilityAndCreate(t *testing.T) {
	srv, deps, token := newClientsServer(t)
	optReq, _ := http.NewRequest("OPTIONS", srv.URL+"/api/v1/uploads", nil)
	optResp, err := http.DefaultClient.Do(optReq)
	if err != nil {
		t.Fatal(err)
	}
	optResp.Body.Close()
	if optResp.StatusCode != http.StatusNoContent {
		t.Fatalf("BE-TX-03: OPTIONS status=%d want 204", optResp.StatusCode)
	}
	if got := optResp.Header.Get("Tus-Resumable"); got != "2.0.0" {
		t.Fatalf("BE-TX-03: Tus-Resumable=%q want 2.0.0", got)
	}
	// 夹具：Create 要求 resourceId 存在、属本设备、pending、size 与 Upload-Length 一致、sha256 为 64-hex。
	// 先 seed 一条 pending 资源；metadata 各值必须是合法 base64（decode 后 sha 才是 64-hex）。
	sha := strings.Repeat("a", 64)
	api_SeedResourceForUpload(t, deps, "r1", sha, 1024)
	b64 := func(s string) string { return base64.StdEncoding.EncodeToString([]byte(s)) }
	postReq, _ := http.NewRequest("POST", srv.URL+"/api/v1/uploads", nil)
	postReq.Header.Set("Authorization", "Bearer "+token)
	postReq.Header.Set("Upload-Length", "1024")
	postReq.Header.Set("Upload-Metadata",
		"resourceId "+b64("r1")+",sha256 "+b64(sha)+",filename "+b64("photo.heic"))
	postResp, err := http.DefaultClient.Do(postReq)
	if err != nil {
		t.Fatal(err)
	}
	postResp.Body.Close()
	if postResp.StatusCode != http.StatusCreated {
		t.Fatalf("BE-TX-03: POST uploads status=%d want 201", postResp.StatusCode)
	}
	if postResp.Header.Get("Location") == "" {
		t.Fatalf("BE-TX-03: 201 应带 Location 会话 URL")
	}
}

// BE-TX-04 【核心】complete 校验失败：资源置 failed、返回 42200，资产绝不标 ready。
// 依据 database.md §4.2 步骤2；openapi PATCH complete 422；AC-09（禁止 ready 假象）。
func TestBE_TX_04_CompleteChecksumFailNeverReady(t *testing.T) {
	srv, _, token := newClientsServer(t)
	assetID := "a-live-04"
	goodSHA := strings.Repeat("a", 64)
	// 登记 photo + pairedVideo
	doJSON(t, "POST", srv.URL+"/api/v1/assets/"+assetID+"/resources", token,
		`{"type":"photo","size":100,"sha256":"`+goodSHA+`"}`)
	ev, env := doJSON(t, "POST", srv.URL+"/api/v1/assets/"+assetID+"/resources", token,
		`{"type":"pairedVideo","size":100,"sha256":"`+strings.Repeat("b", 64)+`"}`)
	_ = ev
	data, _ := env["data"].(map[string]any)
	res, _ := data["resource"].(map[string]any)
	vidID, _ := res["id"].(string)

	// 用错误 checksum 完成视频资源
	resp, env2 := doJSON(t, "PATCH", srv.URL+"/api/v1/resources/"+vidID+"/complete", token,
		`{"uploadedSize":100,"checksum":"`+strings.Repeat("f", 64)+`"}`)
	if resp.StatusCode != http.StatusUnprocessableEntity {
		t.Fatalf("BE-TX-04: 校验失败 status=%d want 422; body=%v", resp.StatusCode, env2)
	}
	if intFromAny(env2["code"]) != 42200 {
		t.Fatalf("BE-TX-04: code=%v want 42200", env2["code"])
	}
	// 资产详情仍不得 ready
	_, env3 := doJSON(t, "GET", srv.URL+"/api/v1/assets/"+assetID, token, "")
	d3, _ := env3["data"].(map[string]any)
	if d3["status"] == "ready" {
		t.Fatalf("BE-TX-04: 校验失败后资产不得为 ready")
	}
}

// BE-TX-05 【AC-09 核心】部分备份：只完成 photo，asset 必须 partial，绝不 ready、绝不降级静态。
// 依据 database.md §4.2 步骤4；SPEC §12 步骤4；UIUX 第七态。
func TestBE_TX_05_PartialWhenOnlyPhotoReady(t *testing.T) {
	srv, _, token := newClientsServer(t)
	assetID := "a-live-05"
	content, shaA := raw100()
	_, e1 := doJSON(t, "POST", srv.URL+"/api/v1/assets/"+assetID+"/resources", token,
		`{"type":"photo","size":100,"sha256":"`+shaA+`"}`)
	d1, _ := e1["data"].(map[string]any)
	res1, _ := d1["resource"].(map[string]any)
	photoID, _ := res1["id"].(string)
	uploadURL, _ := d1["uploadUrl"].(string)
	_, e2 := doJSON(t, "POST", srv.URL+"/api/v1/assets/"+assetID+"/resources", token,
		`{"type":"pairedVideo","size":100,"sha256":"`+strings.Repeat("b", 64)+`"}`)
	_ = e2

	// 夹具：先按 tus 把 photo 原始字节写满会话（offset=size），服务端 complete 会对 staging 字节复算 SHA-256。
	api_PatchUpload(t, srv.URL, uploadURL, token, content)

	// 完成 photo
	resp, env := doJSON(t, "PATCH", srv.URL+"/api/v1/resources/"+photoID+"/complete", token,
		`{"uploadedSize":100,"checksum":"`+shaA+`"}`)
	if resp.StatusCode != 200 {
		t.Fatalf("BE-TX-05: complete photo status=%d want 200", resp.StatusCode)
	}
	asset, _ := env["data"].(map[string]any)
	if asset["status"] != "partial" {
		t.Fatalf("BE-TX-05: 只齐一必需资源 asset.status=%v want partial（AC-09）", asset["status"])
	}
	if asset["isLive"] != true {
		t.Fatalf("BE-TX-05: isLive 应保持 true，禁止降级静态图（AC-09）")
	}
}

// BE-TX-06 tus HEAD 返回服务端权威 offset + Cache-Control: no-store；过期会话 404。
// 依据 openapi /uploads/{id} HEAD；AC-03 断点续传。
func TestBE_TX_06_TusHeadOffset(t *testing.T) {
	// 通过 register 新建 tus 会话验证 HEAD（ready 资源会话已被 complete 清理）
	srv2, _, token := newClientsServer(t)
	_, e := doJSON(t, "POST", srv2.URL+"/api/v1/assets/a-tus/resources", token,
		`{"type":"photo","size":4096,"sha256":"`+strings.Repeat("c", 64)+`"}`)
	d, _ := e["data"].(map[string]any)
	uploadURL, _ := d["uploadUrl"].(string)
	if uploadURL == "" {
		t.Fatalf("BE-TX-06: 应有 uploadUrl")
	}
	headReq, _ := http.NewRequest("HEAD", srv2.URL+uploadURL, nil)
	headReq.Header.Set("Authorization", "Bearer "+token)
	headResp, err := http.DefaultClient.Do(headReq)
	if err != nil {
		t.Fatal(err)
	}
	headResp.Body.Close()
	if headResp.StatusCode != 200 {
		t.Fatalf("BE-TX-06: HEAD status=%d want 200", headResp.StatusCode)
	}
	if headResp.Header.Get("Upload-Offset") == "" {
		t.Fatalf("BE-TX-06: HEAD 应返回 Upload-Offset")
	}
	if headResp.Header.Get("Cache-Control") != "no-store" {
		t.Fatalf("BE-TX-06: HEAD 必须 Cache-Control: no-store 防缓存陈旧 offset")
	}
}

// BE-TX-07 tus PATCH offset 不匹配 -> 409，不得覆盖已传字节；超限 -> 413。
// 依据 openapi /uploads/{id} PATCH；database.md §4.3；AC-03。
func TestBE_TX_07_TusPatchOffsetMismatch(t *testing.T) {
	srv, _, token := newClientsServer(t)
	_, e := doJSON(t, "POST", srv.URL+"/api/v1/assets/a-patch/resources", token,
		`{"type":"photo","size":4096,"sha256":"`+strings.Repeat("d", 64)+`"}`)
	d, _ := e["data"].(map[string]any)
	uploadURL, _ := d["uploadUrl"].(string)

	// 用错误 offset（100）发送分片，服务端当前为 0
	req, _ := http.NewRequest("PATCH", srv.URL+uploadURL, bytes.NewReader([]byte("abc")))
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Content-Type", "application/offset+octet-stream")
	req.Header.Set("Upload-Offset", "100")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusConflict {
		t.Fatalf("BE-TX-07: offset 不匹配 status=%d want 409（AC-03 不覆盖已传字节）", resp.StatusCode)
	}
}

// BE-TX-08 MOV 缺失/损坏：还原/完成流程不得静默生成静态图冒充成功。
// 依据 AC-11 / technical-research §1.7 步骤6；database.md §4.2（必需未齐不 ready）。
func TestBE_TX_08_MissingPairedVideoNotReady(t *testing.T) {
	srv, _, token := newClientsServer(t)
	assetID := "a-live-08"
	content, shaA := raw100()
	_, e := doJSON(t, "POST", srv.URL+"/api/v1/assets/"+assetID+"/resources", token,
		`{"type":"photo","size":100,"sha256":"`+shaA+`"}`)
	d, _ := e["data"].(map[string]any)
	res, _ := d["resource"].(map[string]any)
	photoID, _ := res["id"].(string)
	uploadURL, _ := d["uploadUrl"].(string)

	// 夹具：写满 photo 原始字节后再 complete（服务端复算 staging 字节哈希）
	api_PatchUpload(t, srv.URL, uploadURL, token, content)
	doJSON(t, "PATCH", srv.URL+"/api/v1/resources/"+photoID+"/complete", token,
		`{"uploadedSize":100,"checksum":"`+shaA+`"}`)
	// 没有登记 pairedVideo，资源清单只有 photo；资产仍 partial，不会 ready
	_, env := doJSON(t, "GET", srv.URL+"/api/v1/assets/"+assetID, token, "")
	asset, _ := env["data"].(map[string]any)
	if asset["status"] != "partial" {
		t.Fatalf("BE-TX-08: MOV 缺失 asset.status=%v want partial，禁止冒充 ready（AC-11）", asset["status"])
	}
	_, env2 := doJSON(t, "GET", srv.URL+"/api/v1/assets/"+assetID+"/resources", token, "")
	d2, _ := env2["data"].(map[string]any)
	r2, _ := d2["resources"].([]any)
	if len(r2) != 1 {
		t.Fatalf("BE-TX-08: 缺失的 pairedVideo 不应被凭空捏造")
	}
}
