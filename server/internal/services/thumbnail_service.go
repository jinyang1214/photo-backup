// Package services 中的缩略图服务：只读取离线预生成的 640px JPEG，不做任何图片解码或备份数据写入。
package services

import (
	"context"
	"os"
	"path/filepath"
	"regexp"

	"backupserver/internal/apperror"
	"backupserver/internal/db"
	"backupserver/internal/models"
	"backupserver/internal/repositories"
)

var thumbnailSHAPattern = regexp.MustCompile(`^[0-9a-f]{64}$`)

// ThumbnailService 为手机网格/看图提供小图：
// 归属校验沿用资产表 device_id（共享库模式允许同服务端设备互读），未生成时返回 404，客户端自行回退原图下载。
type ThumbnailService struct {
	db        db.Querier
	assets    repositories.AssetRepository
	resources repositories.ResourceRepository
	root      string
	shared    bool
}

func NewThumbnailService(database db.Querier, thumbRoot string, shared bool) *ThumbnailService {
	return &ThumbnailService{db: database, root: thumbRoot, shared: shared}
}

// Get 返回 assetID 对应静态照片的预生成缩略图字节。
func (s *ThumbnailService) Get(ctx context.Context, deviceID, assetID string) ([]byte, *apperror.AppError) {
	asset, err := s.assets.GetByID(ctx, s.db, assetID)
	if err != nil {
		return nil, apperror.Internal(err)
	}
	if asset == nil {
		return nil, apperror.NotFound("asset %s not found", assetID)
	}
	if !s.shared && asset.DeviceID != deviceID {
		return nil, apperror.Forbidden("asset %s does not belong to this device", assetID)
	}

	list, err := s.resources.ListByAsset(ctx, s.db, assetID)
	if err != nil {
		return nil, apperror.Internal(err)
	}
	sha := ""
	for _, r := range list {
		if r.Type == models.TypePhoto && r.Status == models.ResourceReady && r.SHA256 != "" {
			sha = r.SHA256
			break
		}
	}
	if !thumbnailSHAPattern.MatchString(sha) {
		return nil, apperror.NotFound("thumbnail for %s not found", assetID)
	}

	data, err := os.ReadFile(filepath.Join(s.root, sha+".jpg"))
	if err != nil {
		if os.IsNotExist(err) {
			return nil, apperror.NotFound("thumbnail for %s not found", assetID)
		}
		return nil, apperror.Internal(err)
	}
	return data, nil
}
