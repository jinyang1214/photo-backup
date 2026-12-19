package services

import "backupserver/internal/domain"

// ResourceSnapshot 是 QA 契约中的资源快照类型（domain 类型的别名）。
type ResourceSnapshot = domain.ResourceSnapshot

// ErrChecksumMismatch 是 QA 契约中的校验失败哨兵错误（映射 42200）。
var ErrChecksumMismatch = domain.ErrChecksumMismatch

// RecomputeAssetStatus 是 QA 契约中的纯函数入口。
// 与 repository 的 RecomputeAndUpdate 共用 domain 实现，杜绝两份逻辑漂移。
func RecomputeAssetStatus(required []ResourceSnapshot) (status, assetSHA string) {
	return domain.RecomputeAssetStatus(required)
}

// VerifyUpload 是 QA 契约中的校验入口。
func VerifyUpload(expectedSize int64, expectedSHA string, uploadedSize int64, checksum string) error {
	return domain.VerifyUpload(expectedSize, expectedSHA, uploadedSize, checksum)
}
