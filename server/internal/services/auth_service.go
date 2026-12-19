// Package services 承载全部业务规则：事务编排、状态机、校验与授权。
// 本包禁止 import net/http 或 gin。
package services

import (
	"context"

	"backupserver/internal/apperror"
	"backupserver/internal/auth"
	"backupserver/internal/db"
	"backupserver/internal/models"
	"backupserver/internal/repositories"
	"backupserver/internal/utils"
)

// AuthService 处理设备配对。
type AuthService struct {
	db        *db.DB
	devices   repositories.DeviceRepository
	pairCodes *auth.PairCodeManager
}

// NewAuthService 构造配对服务。
func NewAuthService(database *db.DB, pairCodes *auth.PairCodeManager) *AuthService {
	return &AuthService{db: database, pairCodes: pairCodes}
}

// Pair 用一次性配对码换长期 token。
// 配对码与 token 都只存 SHA-256；明文 token 仅通过返回值出站一次。
func (s *AuthService) Pair(ctx context.Context, req *models.PairRequest) (*models.PairData, *apperror.AppError) {
	if !s.pairCodes.Consume(req.PairCode) {
		return nil, apperror.PairFailed()
	}

	deviceID := utils.NewID("d")
	token := utils.NewToken()
	now := utils.NowISO()
	device := &models.Device{
		ID:           deviceID,
		PairCodeHash: utils.SHA256String(req.PairCode),
		Name:         req.DeviceName,
		TokenHash:    utils.SHA256String(token),
		CreatedAt:    now,
	}

	err := s.db.WithImmediate(ctx, func(q db.Querier) error {
		return s.devices.Create(ctx, q, device)
	})
	if err != nil {
		return nil, apperror.Internal(err)
	}

	return &models.PairData{Token: token, DeviceID: deviceID}, nil
}
