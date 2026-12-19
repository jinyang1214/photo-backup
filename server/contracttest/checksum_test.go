// 单元 + 契约测试：SHA-256 校验与资产级摘要 —— AC-01 / AC-02 零丢失核心
// 依据：SPEC AC-01（HEIC/MOV SHA-256 一致）、AC-02（下载哈希一致）；
//
//	database.md §2.2（资产级摘要=必需资源 sha 字典序拼接后再 SHA-256）、§4.2 步骤4；
//	openapi.yaml Resource.sha256 pattern ^[a-f0-9]{64}$、42200 校验失败。
//
// ─────────────────────────────────────────────────────────────────────────────
// 【被测接口契约 — 后端须提供】
//
//	package service
//	// VerifyUpload 校验客户端上报的 uploadedSize/checksum 与登记值是否一致。
//	func VerifyUpload(expectedSize int64, expectedSHA string, uploadedSize int64, checksum string) error
//	//   - 全部一致 -> nil
//	//   - 不一致   -> service.ErrChecksumMismatch（服务层映射为 HTTP 422 / code 42200）
//	var ErrChecksumMismatch error
//
// ─────────────────────────────────────────────────────────────────────────────
package contract_test

import (
	"errors"
	"strings"
	"testing"

	service "backupserver/internal/services"
)

// BE-CHK-01 资产级摘要算法：字典序拼接后 SHA-256（与实现解耦，测试独立算期望）。
// 依据 database.md §2.2 / §4.2；AC-01。
func TestBE_CHK_01_AssetDigestAlgorithm(t *testing.T) {
	shaA := strings.Repeat("a", 64)
	shaB := strings.Repeat("b", 64)
	got := assetSHAOf(shaA, shaB)
	// 期望：对 (shaA+shaB) 直接取 SHA-256，算法由 Spec 固定
	want := sha256Hex(shaA + shaB)
	if got != want {
		t.Fatalf("BE-CHK-01: 资产摘要算法不符, got %q want %q", got, want)
	}
	// 顺序无关：字典序拼接，交换入参结果应相同
	gotRev := assetSHAOf(shaB, shaA)
	if gotRev != want {
		t.Fatalf("BE-CHK-01: 摘要应顺序无关（字典序拼接）, got %q want %q", gotRev, want)
	}
}

// BE-CHK-02 顺序一致性：不同顺序的必需资源列表，资产摘要相同（验证排序步骤存在）。
func TestBE_CHK_02_DigestOrderIndependent(t *testing.T) {
	a := assetSHAOf(strings.Repeat("a", 64), strings.Repeat("c", 64), strings.Repeat("b", 64))
	b := assetSHAOf(strings.Repeat("b", 64), strings.Repeat("a", 64), strings.Repeat("c", 64))
	if a != b {
		t.Fatalf("BE-CHK-02: 摘要必须按字典序拼接以顺序无关, %q != %q", a, b)
	}
}

// BE-CHK-03 checksum 与 size 全部一致 -> nil（正常路径）。
func TestBE_CHK_03_VerifyUploadOK(t *testing.T) {
	sha := strings.Repeat("e", 64)
	if err := service.VerifyUpload(1024, sha, 1024, sha); err != nil {
		t.Fatalf("BE-CHK-03: 合法上传校验应通过, got %v", err)
	}
}

// BE-CHK-04 checksum 不符 -> ErrChecksumMismatch（映射 42200）。
// 依据 openapi.yaml ValidationFailed / technical-research §7.3 code 42200。
func TestBE_CHK_04_ChecksumMismatch(t *testing.T) {
	err := service.VerifyUpload(1024, strings.Repeat("e", 64), 1024, strings.Repeat("f", 64))
	if !errors.Is(err, service.ErrChecksumMismatch) {
		t.Fatalf("BE-CHK-04: checksum 不符应返回 ErrChecksumMismatch(42200), got %v", err)
	}
}

// BE-CHK-05 uploadedSize 不符 -> ErrChecksumMismatch（同样映射 42200，禁止静默通过）。
func TestBE_CHK_05_SizeMismatch(t *testing.T) {
	sha := strings.Repeat("e", 64)
	err := service.VerifyUpload(1024, sha, 1000, sha)
	if !errors.Is(err, service.ErrChecksumMismatch) {
		t.Fatalf("BE-CHK-05: size 不符应返回 ErrChecksumMismatch(42200), got %v", err)
	}
}

// BE-CHK-06 校验失败后资源必须置 failed 而非 ready（配合 BE-TX-04 事务用例）。
// 依据 database.md §4.2 步骤2。
func TestBE_CHK_06_MismatchResourceMarkedFailed(t *testing.T) {
	// 本用例在集成层 BE-TX-04 通过 DB 断言；此处仅确认错误类型可被识别映射。
	err := service.VerifyUpload(10, strings.Repeat("a", 64), 11, strings.Repeat("a", 64))
	if err == nil {
		t.Fatalf("BE-CHK-06: 校验失败必须返回错误，禁止静默通过")
	}
	if !errors.Is(err, service.ErrChecksumMismatch) {
		t.Fatalf("BE-CHK-06: 错误类型应为 ErrChecksumMismatch, got %v", err)
	}
}
