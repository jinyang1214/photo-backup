package utils

import (
	"crypto/sha256"
	"encoding/hex"
	"io"
	"regexp"
)

var sha256Pattern = regexp.MustCompile(`^[a-f0-9]{64}$`)

// SHA256Hex 返回字节序列的小写 hex SHA-256。
func SHA256Hex(b []byte) string {
	sum := sha256.Sum256(b)
	return hex.EncodeToString(sum[:])
}

// SHA256String 返回字符串的 SHA-256（用于 token / 配对码哈希）。
func SHA256String(s string) string {
	return SHA256Hex([]byte(s))
}

// SHA256Reader 流式计算 io.Reader 的 SHA-256，用于大文件校验，不整文件入内存。
func SHA256Reader(r io.Reader) (string, error) {
	h := sha256.New()
	if _, err := io.Copy(h, r); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

// IsSHA256Hex 校验是否为 64 位小写 hex（openapi pattern ^[a-f0-9]{64}$）。
func IsSHA256Hex(s string) bool {
	return sha256Pattern.MatchString(s)
}
