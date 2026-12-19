// Package handlers 只做参数解析、service 调用与响应组装，不接触数据库。
package handlers

import (
	"net/http"

	"github.com/gin-gonic/gin"
)

// Health 健康检查不属于业务包络，按 openapi /health 返回裸对象。
func Health() gin.HandlerFunc {
	return func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{"status": "ok", "version": "1.0.0"})
	}
}
