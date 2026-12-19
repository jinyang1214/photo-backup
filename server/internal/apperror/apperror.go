// Package apperror 定义全站统一错误码（docs/architecture/technical-research.md §7.3）。
// 分层约定：repository 只返回 Go error；service 把 Go error 翻译为 AppError；handler 只写响应。
package apperror

import (
	"errors"
	"fmt"
	"net/http"
)

// 业务错误码，与 openapi.yaml 及 technical-research.md §7.3 逐字一致。
const (
	CodeOK                  = 0
	CodeBadRequest          = 40001
	CodeUnauthorized        = 40100
	CodePairFailed          = 40101
	CodeForbidden           = 40300
	CodeNotFound            = 40400
	CodeConflict            = 40900
	CodeTooLarge            = 41300
	CodeRangeNotSatisfiable = 41600
	CodeValidationFailed    = 42200
	CodeRateLimited         = 42900
	CodeInternal            = 50000
)

// AppError 是可直接映射为 HTTP 响应包络的领域错误。
type AppError struct {
	HTTPStatus    int
	Code          int
	Message       string
	AuthChallenge string
	ExtraHeaders  map[string]string
}

func (e *AppError) Error() string { return e.Message }

// New 构造一个带格式化消息的 AppError。
func New(httpStatus, code int, format string, args ...any) *AppError {
	return &AppError{
		HTTPStatus: httpStatus,
		Code:       code,
		Message:    fmt.Sprintf(format, args...),
	}
}

// 常用构造器。消息为纯文本，不含 emoji，不含空洞占位。
func BadRequest(format string, args ...any) *AppError {
	return New(http.StatusBadRequest, CodeBadRequest, format, args...)
}

func Unauthorized() *AppError {
	return &AppError{
		HTTPStatus:    http.StatusUnauthorized,
		Code:          CodeUnauthorized,
		Message:       "missing or invalid bearer token",
		AuthChallenge: `Bearer error="invalid_token"`,
	}
}

func PairFailed() *AppError {
	return &AppError{
		HTTPStatus:    http.StatusUnauthorized,
		Code:          CodePairFailed,
		Message:       "pair code is invalid, expired or already used",
		AuthChallenge: `Bearer error="invalid_pair_code"`,
	}
}

func Forbidden(format string, args ...any) *AppError {
	return New(http.StatusForbidden, CodeForbidden, format, args...)
}

func NotFound(format string, args ...any) *AppError {
	return New(http.StatusNotFound, CodeNotFound, format, args...)
}

func Conflict(format string, args ...any) *AppError {
	return New(http.StatusConflict, CodeConflict, format, args...)
}

func TooLarge(format string, args ...any) *AppError {
	return New(http.StatusRequestEntityTooLarge, CodeTooLarge, format, args...)
}

func RangeNotSatisfiable(total int64) *AppError {
	return New(http.StatusRequestedRangeNotSatisfiable, CodeRangeNotSatisfiable,
		"range not satisfiable for %d bytes", total)
}

func ValidationFailed(format string, args ...any) *AppError {
	return New(http.StatusUnprocessableEntity, CodeValidationFailed, format, args...)
}

func RateLimited() *AppError {
	return New(http.StatusTooManyRequests, CodeRateLimited, "too many attempts, retry later")
}

func Internal(err error) *AppError {
	return New(http.StatusInternalServerError, CodeInternal, "internal server error")
}

// ErrorCodeForHTTP 返回 HTTP 状态对应的默认业务码（technical-research.md §7.3 全表）。
// 200 成功返回 0；未知状态归为 50000，不暴露细节。
func ErrorCodeForHTTP(httpStatus int) int {
	switch httpStatus {
	case http.StatusOK, http.StatusCreated, http.StatusNoContent:
		return CodeOK
	case http.StatusBadRequest:
		return CodeBadRequest
	case http.StatusUnauthorized:
		return CodeUnauthorized
	case http.StatusForbidden:
		return CodeForbidden
	case http.StatusNotFound:
		return CodeNotFound
	case http.StatusConflict:
		return CodeConflict
	case http.StatusRequestEntityTooLarge:
		return CodeTooLarge
	case http.StatusRequestedRangeNotSatisfiable:
		return CodeRangeNotSatisfiable
	case http.StatusUnprocessableEntity:
		return CodeValidationFailed
	case http.StatusTooManyRequests:
		return CodeRateLimited
	default:
		return CodeInternal
	}
}

// As 把任意 error 归一为 AppError；非 AppError 一律归为 50000，不暴露内部细节。
func As(err error) *AppError {
	if err == nil {
		return nil
	}
	var ae *AppError
	if errors.As(err, &ae) {
		return ae
	}
	return Internal(err)
}
