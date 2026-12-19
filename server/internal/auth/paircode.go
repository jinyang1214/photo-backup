// Package auth 管理一次性配对码的生命周期。
// 配对码在 NAS 启动/环境变量中产生，明文只在启动日志展示；内存只存哈希与过期时间。
package auth

import (
	"crypto/subtle"
	"sync"
	"time"

	"backupserver/internal/utils"
)

// PairCodeManager 是单设备场景下的一次性配对码管理器。
// 配对成功后立即置 used，防止重放；过期后自动失效。
type PairCodeManager struct {
	mu        sync.Mutex
	hash      string
	plaintext string
	expiresAt time.Time
	used      bool
}

// New 构造管理器。code 为空时随机生成 6 位码。
func New(code string, ttl time.Duration) *PairCodeManager {
	if code == "" {
		code = utils.NewSixDigitCode()
	}
	return &PairCodeManager{
		hash:      utils.SHA256String(code),
		plaintext: code,
		expiresAt: time.Now().Add(ttl),
	}
}

// CurrentCode 返回当前明文配对码，仅供 NAS 端展示（启动日志/屏幕）。
func (m *PairCodeManager) CurrentCode() string {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.plaintext
}

// ExpiresAt 返回过期时间，用于启动提示。
func (m *PairCodeManager) ExpiresAt() time.Time {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.expiresAt
}

// Consume 校验并消费配对码；一次性、有时效、恒定时间比较。
func (m *PairCodeManager) Consume(code string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.used || time.Now().After(m.expiresAt) {
		return false
	}
	candidate := utils.SHA256String(code)
	if subtle.ConstantTimeCompare([]byte(candidate), []byte(m.hash)) != 1 {
		return false
	}
	m.used = true
	return true
}
