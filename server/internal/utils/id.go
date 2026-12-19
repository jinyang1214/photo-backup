package utils

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"math/big"
)

// mustBytes 从 crypto/rand 取 n 字节。失败意味着系统熵源不可用，直接终止请求处理。
func mustBytes(n int) []byte {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic("crypto/rand unavailable: " + err.Error())
	}
	return b
}

// NewID 生成带业务前缀的随机 ID，如 d-、a-、r-、u- 由调用方指定。
func NewID(prefix string) string {
	return prefix + "-" + hex.EncodeToString(mustBytes(8))
}

// NewToken 生成 256 位 opaque Bearer token（URL-safe base64）。
// 明文仅在配对响应出现一次，服务端只存 SHA-256。
func NewToken() string {
	return base64.RawURLEncoding.EncodeToString(mustBytes(32))
}

// NewSixDigitCode 生成 6 位一次性配对码，前导零保留。
func NewSixDigitCode() string {
	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		panic("crypto/rand unavailable: " + err.Error())
	}
	return fmt.Sprintf("%06d", n.Int64())
}
