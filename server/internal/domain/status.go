// Package domain 是与存储/传输无关的纯业务规则，位于 services 与 repositories 之下。
// 汇总态派生与上传校验只有这一份实现，避免 service 与 repository 逻辑漂移。
package domain

import (
	"errors"
	"sort"

	"backupserver/internal/utils"
)

// ResourceSnapshot 是汇总态计算所需的资源最小视图。
// IsRequired=false 的资源完全不参与 status 与 assetSHA 计算（AC-10）。
type ResourceSnapshot struct {
	Status     string
	SHA256     string
	IsRequired bool
}

// ErrChecksumMismatch 表示 size 或 sha256 与登记值不符，统一映射为 HTTP 422 / code 42200。
var ErrChecksumMismatch = errors.New("checksum or size mismatch")

// RecomputeAssetStatus 按 database.md §4.2 步骤 4 派生资产汇总态。
// 规则：
//   - 必需资源为空 → pending（绝不 ready，变异加固点）
//   - 全部 ready   → ready，assetSHA = 必需资源 sha 字典序拼接后再 SHA-256
//   - 部分 ready   → partial，不写 assetSHA
//   - 零个 ready   → pending，不写 assetSHA
func RecomputeAssetStatus(required []ResourceSnapshot) (status, assetSHA string) {
	ready := 0
	shas := make([]string, 0, len(required))
	for _, r := range required {
		if !r.IsRequired {
			continue
		}
		if r.Status == "ready" {
			ready++
			shas = append(shas, r.SHA256)
		}
	}
	total := 0
	for _, r := range required {
		if r.IsRequired {
			total++
		}
	}
	if total == 0 || ready == 0 {
		return "pending", ""
	}
	if ready < total {
		return "partial", ""
	}
	sort.Strings(shas)
	joined := ""
	for _, s := range shas {
		joined += s
	}
	return "ready", utils.SHA256Hex([]byte(joined))
}

// VerifyUpload 校验客户端上报的 uploadedSize / checksum 与登记值是否一致。
// 两类不一致都返回 ErrChecksumMismatch，禁止静默通过。
func VerifyUpload(expectedSize int64, expectedSHA string, uploadedSize int64, checksum string) error {
	if uploadedSize != expectedSize || checksum != expectedSHA {
		return ErrChecksumMismatch
	}
	return nil
}
