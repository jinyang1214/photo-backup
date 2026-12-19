// 单元 + 契约测试：资产汇总态派生（partial 重算）—— 零丢失命门
// 依据：database.md §3 状态语义 / §4.2 上传完成事务；openapi.yaml AssetStatus；SPEC AC-09 / AC-10；
//       UIUX.md 七态权威表（客户端派生，见 ios/StateDerivationTests.swift）
//
// ─────────────────────────────────────────────────────────────────────────────
// 【被测接口契约 — 后端须提供，签名不符时仅需调整本节适配包装】
//   package service
//   // RecomputeAssetStatus 依据该资产下"全部必需资源"的状态，派生 assets.status。
//   //   - required 为空        -> pending（空必需集绝不 ready；变异加固点）
//   //   - 全部 ready           -> ready，并返回资产级 sha256（必需资源 sha 字典序拼接后再哈希）
//   //   - 部分 ready           -> partial
//   //   - 一个 ready 都没有    -> pending
//   // 可选资源（isRequired=false）不得参与本计算（AC-10）。
//   func RecomputeAssetStatus(required []ResourceSnapshot) (status string, assetSHA256 string)
//   type ResourceSnapshot struct { Status string; SHA256 string; IsRequired bool }
// ─────────────────────────────────────────────────────────────────────────────
//
// 断言值全部来自 Spec/database.md 定义，非实现输出。零 skip / 零 xfail / 零 .only。
package contract_test

import (
	"testing"

	"server/internal/service"
)

func rs(status, sha string) service.ResourceSnapshot {
	return service.ResourceSnapshot{Status: status, SHA256: sha, IsRequired: true}
}

func opt(status, sha string) service.ResourceSnapshot {
	return service.ResourceSnapshot{Status: status, SHA256: sha, IsRequired: false}
}

// BE-STATUS-01 全部必需资源 ready -> ready；资产摘要 = 必需资源 sha 字典序拼接后再哈希。
// 依据 database.md §4.2 步骤4；AC-01（SHA-256 一致）。
func TestBE_STATUS_01_AllRequiredReadyYieldsReady(t *testing.T) {
	// Spec 定义：两个必需资源 sha 字典序拼接 = "aaa...bbb..."，再 SHA-256 = assetSHA。
	// 期望值由测试按 Spec 算法独立计算，不取自实现返回值。
	gotStatus, gotSHA := service.RecomputeAssetStatus([]service.ResourceSnapshot{
		rs("ready", "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"),
		rs("ready", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
	})
	if gotStatus != "ready" {
		t.Fatalf("BE-STATUS-01: status = %q, want %q (database.md §4.2 / AC-01)", gotStatus, "ready")
	}
	// 字典序拼接后哈希，独立算期望
	want := assetSHAOf("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")
	if gotSHA != want {
		t.Fatalf("BE-STATUS-01: asset sha256 = %q, want %q", gotSHA, want)
	}
}

// BE-STATUS-02 Live Photo 只到齐一必需资源（photo ready / pairedVideo pending）-> partial。
// 依据 database.md §3、§4.2；SPEC AC-09（禁止静默降级静态图/全绿）。
func TestBE_STATUS_02_OneOfTwoReadyYieldsPartial(t *testing.T) {
	gotStatus, gotSHA := service.RecomputeAssetStatus([]service.ResourceSnapshot{
		rs("ready", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
		rs("pending", "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"),
	})
	if gotStatus != "partial" {
		t.Fatalf("BE-STATUS-02: status = %q, want %q (AC-09)", gotStatus, "partial")
	}
	if gotSHA != "" {
		t.Fatalf("BE-STATUS-02: 未全齐时不得写资产级 sha256, got %q", gotSHA)
	}
}

// BE-STATUS-03 无任何必需资源 ready -> pending（一个都没有，不写 sha）。
// 依据 database.md §3。
func TestBE_STATUS_03_NoneReadyYieldsPending(t *testing.T) {
	gotStatus, _ := service.RecomputeAssetStatus([]service.ResourceSnapshot{
		rs("pending", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
		rs("uploading", "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"),
	})
	if gotStatus != "pending" {
		t.Fatalf("BE-STATUS-03: status = %q, want %q", gotStatus, "pending")
	}
}

// BE-STATUS-04 【变异加固点】空必需资源集合绝不 ready。
// 若实现写成 required_ready >= required_total（0>=0 成立）会误判 ready —— 本用例必须变红抓到。
func TestBE_STATUS_04_EmptyRequiredSetNeverReady(t *testing.T) {
	gotStatus, _ := service.RecomputeAssetStatus(nil)
	if gotStatus != "pending" {
		t.Fatalf("BE-STATUS-04: 空必需集 status = %q, want %q（禁止 ready 假象）", gotStatus, "pending")
	}
}

// BE-STATUS-05 必需资源 failed 时不得标 ready；其余必需仍 pending/failed -> 保持 partial 或 pending，
// 且必须把 failed 信息留给客户端派生错误态（AC-10 只由必需 failed 冒泡）。
func TestBE_STATUS_05_RequiredFailedNeverReady(t *testing.T) {
	gotStatus, _ := service.RecomputeAssetStatus([]service.ResourceSnapshot{
		rs("ready", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
		rs("failed", "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"),
	})
	if gotStatus == "ready" {
		t.Fatalf("BE-STATUS-05: 存在必需资源 failed 时 status 不得为 ready（AC-09/10）")
	}
}

// BE-STATUS-06 【AC-10 核心】仅可选资源 failed，不得影响汇总态：必需全 ready 仍为 ready。
// 若实现把可选资源纳入计算会误判 partial/pending —— 必须变红。
func TestBE_STATUS_06_OptionalFailedDoesNotAffectStatus(t *testing.T) {
	gotStatus, gotSHA := service.RecomputeAssetStatus([]service.ResourceSnapshot{
		rs("ready", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
		opt("failed", "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"),
		opt("failed", "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"),
	})
	if gotStatus != "ready" {
		t.Fatalf("BE-STATUS-06: 仅可选资源 failed 时 status = %q, want %q（AC-10）", gotStatus, "ready")
	}
	want := assetSHAOf("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
	if gotSHA != want {
		t.Fatalf("BE-STATUS-06: 资产摘要不应包含可选资源 sha, got %q want %q", gotSHA, want)
	}
}

// BE-STATUS-07 普通照片（单必需 .photo ready）-> ready；视频（单必需 .video）同理。
func TestBE_STATUS_07_SingleRequiredReadyYieldsReady(t *testing.T) {
	gotStatus, _ := service.RecomputeAssetStatus([]service.ResourceSnapshot{
		rs("ready", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
	})
	if gotStatus != "ready" {
		t.Fatalf("BE-STATUS-07: 单必需资源 ready 应为 ready, got %q", gotStatus)
	}
}
