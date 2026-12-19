// Package response 统一写 {code, message, data} 包络，handler 唯一的出站出口。
package response

import (
	"net/http"

	"github.com/gin-gonic/gin"

	"backupserver/internal/apperror"
)

// Envelope 与 openapi.yaml components.schemas.Envelope 一致。
type Envelope struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    any    `json:"data"`
}

// OK 写 200 成功包络。
func OK(c *gin.Context, data any) {
	c.JSON(http.StatusOK, Envelope{Code: apperror.CodeOK, Message: "ok", Data: data})
}

// Created 写 201 成功包络。
func Created(c *gin.Context, data any) {
	c.JSON(http.StatusCreated, Envelope{Code: apperror.CodeOK, Message: "ok", Data: data})
}

// Fail 写指定 HTTP 状态与业务错误码。
func Fail(c *gin.Context, httpStatus, code int, message string) {
	c.JSON(httpStatus, Envelope{Code: code, Message: message, Data: nil})
}

// WriteAppError 把领域错误映射为响应；401 按规范带 WWW-Authenticate。
func WriteAppError(c *gin.Context, e *apperror.AppError) {
	if e == nil {
		return
	}
	if e.AuthChallenge != "" {
		c.Header("WWW-Authenticate", e.AuthChallenge)
	}
	for k, v := range e.ExtraHeaders {
		c.Header(k, v)
	}
	Fail(c, e.HTTPStatus, e.Code, e.Message)
}
