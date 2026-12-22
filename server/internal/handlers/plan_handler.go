package handlers

import (
	"github.com/gin-gonic/gin"

	"backupserver/internal/apperror"
	"backupserver/internal/middleware"
	"backupserver/internal/models"
	"backupserver/internal/response"
	"backupserver/internal/services"
)

// BackupPlan 处理 POST /backup/plan：客户端上报本地元数据，服务端返回对账结论。
func BackupPlan(svc *services.PlanService) gin.HandlerFunc {
	return func(c *gin.Context) {
		var req models.BackupPlanRequest
		if err := c.ShouldBindJSON(&req); err != nil {
			response.WriteAppError(c, apperror.BadRequest("invalid backup plan request: %s", err.Error()))
			return
		}
		data, appErr := svc.Plan(c.Request.Context(), middleware.DeviceID(c), &req)
		if appErr != nil {
			response.WriteAppError(c, appErr)
			return
		}
		response.OK(c, data)
	}
}
