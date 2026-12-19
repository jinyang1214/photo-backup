// 公共测试工具（不属于任何 AC，仅供本包其他 _test.go 复用）
// 注意：断言期望值一律由本文件的"独立实现"计算，不调用被测业务代码，避免同义测试。
package contract_test

import (
	"crypto/sha256"
	"encoding/hex"
	"sort"
)

// sha256Hex 对字符串取 SHA-256 返回 64 位小写 hex。测试侧独立实现（标准库）。
func sha256Hex(s string) string {
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:])
}

// assetSHAOf 按 Spec 定义计算资产级摘要：必需资源 sha 字典序拼接后再 SHA-256。
// 依据 database.md §2.2 / §4.2 步骤4。测试侧独立实现，用于校验被测实现输出。
func assetSHAOf(shas ...string) string {
	sorted := append([]string(nil), shas...)
	sort.Strings(sorted)
	joined := ""
	for _, s := range sorted {
		joined += s
	}
	return sha256Hex(joined)
}
