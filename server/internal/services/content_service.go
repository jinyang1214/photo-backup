package services

import (
	"context"
	"fmt"
	"net/http"
	"os"
	"strings"

	"backupserver/internal/apperror"
	"backupserver/internal/db"
	"backupserver/internal/models"
	"backupserver/internal/repositories"
	"backupserver/internal/storage"
)

// ContentResult 是下载响应的完整描述；File 由调用方负责 Close。
type ContentResult struct {
	Status       int
	ETag         string
	ContentRange string
	Length       int64
	Offset       int64
	AcceptRanges string
	File         *os.File
}

// ContentService 提供原始字节下载与 HTTP Range 语义。
type ContentService struct {
	db        *db.DB
	assets    repositories.AssetRepository
	resources repositories.ResourceRepository
	blobs     *storage.BlobStore
	shared    bool
}

// NewContentService 构造下载服务。shared=true（家庭共享库）时允许读取同服务端其他设备上传的资源字节。
func NewContentService(database *db.DB, blobs *storage.BlobStore, shared bool) *ContentService {
	return &ContentService{db: database, blobs: blobs, shared: shared}
}

// Content 解析 Range / If-None-Match，返回可流式写出的文件区间。
func (s *ContentService) Content(ctx context.Context, deviceID, resourceID, rangeHeader, ifNoneMatch string) (*ContentResult, *apperror.AppError) {
	res, err := s.resources.GetByID(ctx, s.db, resourceID)
	if err != nil {
		return nil, apperror.Internal(err)
	}
	if res == nil {
		return nil, apperror.NotFound("resource %s not found", resourceID)
	}
	asset, err := s.assets.GetByID(ctx, s.db, res.AssetID)
	if err != nil {
		return nil, apperror.Internal(err)
	}
	if asset == nil {
		return nil, apperror.NotFound("asset %s not found", res.AssetID)
	}
	if !s.shared && asset.DeviceID != deviceID {
		return nil, apperror.Forbidden("resource %s does not belong to this device", resourceID)
	}
	if res.Status != models.ResourceReady || res.StoragePath == nil {
		return nil, apperror.NotFound("resource %s content is not ready", resourceID)
	}

	etag := `"` + res.SHA256 + `"`
	if etagMatches(ifNoneMatch, etag) {
		return &ContentResult{
			Status: http.StatusNotModified, ETag: etag, AcceptRanges: "bytes",
		}, nil
	}

	file, total, err := s.blobs.Open(res.SHA256)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, apperror.NotFound("blob for resource %s is missing", resourceID)
		}
		return nil, apperror.Internal(err)
	}

	spec, unsatisfiable := ParseRange(rangeHeader, total)
	if unsatisfiable {
		file.Close()
		e := apperror.RangeNotSatisfiable(total)
		e.ExtraHeaders = map[string]string{
			"Content-Range": fmt.Sprintf("bytes */%d", total),
			"Accept-Ranges": "bytes",
		}
		return nil, e
	}

	result := &ContentResult{
		Status:       http.StatusOK,
		ETag:         etag,
		AcceptRanges: "bytes",
		Offset:       0,
		Length:       total,
		File:         file,
	}
	if spec != nil {
		result.Status = http.StatusPartialContent
		result.ContentRange = spec.ContentRange
		result.Offset = spec.Start
		result.Length = spec.Length
	}
	if _, err = file.Seek(result.Offset, 0); err != nil {
		file.Close()
		return nil, apperror.Internal(err)
	}
	return result, nil
}

// etagMatches 处理 If-None-Match 的逗号列表与通配符。
func etagMatches(header, etag string) bool {
	if strings.TrimSpace(header) == "" {
		return false
	}
	for _, item := range strings.Split(header, ",") {
		v := strings.TrimSpace(item)
		if v == "*" || v == etag {
			return true
		}
	}
	return false
}
