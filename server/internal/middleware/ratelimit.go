package middleware

import (
	"sync"
	"time"

	"github.com/gin-gonic/gin"

	"backupserver/internal/apperror"
	"backupserver/internal/response"
)

type window struct {
	count int
	reset time.Time
}

// RateLimiter 是基于客户端 IP 的固定窗口限流，用于配对等敏感端点。
type RateLimiter struct {
	mu     sync.Mutex
	items  map[string]*window
	limit  int
	period time.Duration
}

// NewRateLimiter 构造限流器：period 内最多 limit 次。
func NewRateLimiter(limit int, period time.Duration) *RateLimiter {
	return &RateLimiter{items: make(map[string]*window), limit: limit, period: period}
}

// Limit 返回 gin 中间件。
func (r *RateLimiter) Limit() gin.HandlerFunc {
	return func(c *gin.Context) {
		key := c.ClientIP()
		now := time.Now()
		r.mu.Lock()
		w := r.items[key]
		if w == nil || now.After(w.reset) {
			w = &window{reset: now.Add(r.period)}
			r.items[key] = w
		}
		w.count++
		blocked := w.count > r.limit
		r.mu.Unlock()

		if blocked {
			response.WriteAppError(c, apperror.RateLimited())
			c.Abort()
			return
		}
		c.Next()
	}
}
