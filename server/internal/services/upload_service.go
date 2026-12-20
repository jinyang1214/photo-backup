package services

import (
	"context"
	"encoding/base64"
	"io"
	"log/slog"
	"strings"
	"time"

	"backupserver/internal/apperror"
	"backupserver/internal/db"
	"backupserver/internal/models"
	"backupserver/internal/repositories"
	"backupserver/internal/storage"
	"backupserver/internal/utils"
)

// Capabilities 是 tus OPTIONS 能力探测响应。
type Capabilities struct {
	TusResumable string
	TusVersion   string
	TusMaxSize   int64
	TusExtension string
}

// SessionInfo 是 tus HEAD 响应。
type SessionInfo struct {
	Offset       int64
	Length       int64
	TusResumable string
}

// UploadService 实现 tus 2.0 会话创建、偏移查询与分片追加。
type UploadService struct {
	db        *db.DB
	uploads   repositories.UploadRepository
	resources repositories.ResourceRepository
	assets    repositories.AssetRepository
	blobs     *storage.BlobStore
	maxSize   int64
	maxChunk  int64
}

// NewUploadService 构造上传服务。
func NewUploadService(database *db.DB, blobs *storage.BlobStore, maxSize, maxChunk int64) *UploadService {
	return &UploadService{
		db: database, blobs: blobs, maxSize: maxSize, maxChunk: maxChunk,
	}
}

// Options 返回 tus 2.0 能力声明。
func (s *UploadService) Options() *Capabilities {
	return &Capabilities{
		TusResumable: "2.0.0",
		TusVersion:   "2.0.0",
		TusMaxSize:   s.maxSize,
		TusExtension: "creation,creation-defer-length,expiration",
	}
}

// ParseMetadata 解析 Upload-Metadata: key base64value,key2 base64value2。
func ParseMetadata(value string) (map[string]string, error) {
	result := make(map[string]string)
	for _, pair := range strings.Split(value, ",") {
		fields := strings.Fields(strings.TrimSpace(pair))
		if len(fields) == 0 {
			continue
		}
		if len(fields) == 1 {
			result[fields[0]] = ""
			continue
		}
		decoded, err := base64.StdEncoding.DecodeString(fields[1])
		if err != nil {
			return nil, err
		}
		result[fields[0]] = string(decoded)
	}
	return result, nil
}

// checkOwnership 防止跨设备操作他人的上传资源。
func (s *UploadService) checkOwnership(ctx context.Context, q db.Querier, deviceID, resourceID string) *apperror.AppError {
	res, err := s.resources.GetByID(ctx, q, resourceID)
	if err != nil {
		return apperror.Internal(err)
	}
	if res == nil {
		return apperror.NotFound("resource %s not found", resourceID)
	}
	asset, err := s.assets.GetByID(ctx, q, res.AssetID)
	if err != nil {
		return apperror.Internal(err)
	}
	if asset == nil || asset.DeviceID != deviceID {
		return apperror.Forbidden("resource %s does not belong to this device", resourceID)
	}
	return nil
}

// Create 创建 tus 会话（兼容 tus 客户端；推荐路径仍是资源登记返回 uploadUrl）。
func (s *UploadService) Create(ctx context.Context, deviceID string, uploadLength int64, meta map[string]string) (string, *apperror.AppError) {
	resourceID := meta["resourceId"]
	sha := meta["sha256"]
	if resourceID == "" || !utils.IsSHA256Hex(sha) {
		return "", apperror.BadRequest("Upload-Metadata requires resourceId and 64-hex sha256")
	}
	if uploadLength <= 0 || uploadLength > s.maxSize {
		return "", apperror.TooLarge("Upload-Length %d exceeds limit %d", uploadLength, s.maxSize)
	}

	var tusID string
	var ownErr *apperror.AppError
	err := s.db.WithImmediate(ctx, func(q db.Querier) error {
		if e := s.checkOwnership(ctx, q, deviceID, resourceID); e != nil {
			ownErr = e
			return nil
		}
		res, err := s.resources.GetByID(ctx, q, resourceID)
		if err != nil {
			return err
		}
		if res == nil {
			return nil // 由 tusID 空值在下方判定
		}
		if res.Status != models.ResourcePending || res.Size != uploadLength || res.SHA256 != sha {
			return nil
		}
		existing, err := s.uploads.GetByResourceID(ctx, q, resourceID)
		if err != nil {
			return err
		}
		if existing != nil {
			return nil
		}
		tusID = utils.NewID("u")
		return s.uploads.Insert(ctx, q, &models.UploadSession{
			ID: utils.NewID("s"), ResourceID: resourceID, TusID: tusID,
			Offset: 0, ExpiresAt: utils.FormatISO(time.Now().Add(uploadSessionTTL)),
		})
	})
	if err != nil {
		return "", apperror.Internal(err)
	}
	if ownErr != nil {
		return "", ownErr
	}
	if tusID == "" {
		return "", apperror.Conflict("resource already ready or metadata mismatch")
	}
	return tusID, nil
}

// Head 查询服务端权威 offset；过期会话返回 404 并清理。
func (s *UploadService) Head(ctx context.Context, deviceID, tusID string) (*SessionInfo, *apperror.AppError) {
	var info *SessionInfo
	var ownErr *apperror.AppError
	err := s.db.WithImmediate(ctx, func(q db.Querier) error {
		session, err := s.uploads.GetByTusID(ctx, q, tusID)
		if err != nil {
			return err
		}
		if session == nil {
			return nil
		}
		if session.ExpiresAt < utils.NowISO() {
			if err = s.uploads.Delete(ctx, q, tusID); err != nil {
				return err
			}
			return nil
		}
		if e := s.checkOwnership(ctx, q, deviceID, session.ResourceID); e != nil {
			ownErr = e
			return nil
		}
		res, err := s.resources.GetByID(ctx, q, session.ResourceID)
		if err != nil {
			return err
		}
		if res == nil {
			return nil
		}
		info = &SessionInfo{Offset: session.Offset, Length: res.Size, TusResumable: "2.0.0"}
		return nil
	})
	if err != nil {
		return nil, apperror.Internal(err)
	}
	if ownErr != nil {
		return nil, ownErr
	}
	if info == nil {
		return nil, apperror.NotFound("upload session %s not found or expired", tusID)
	}
	return info, nil
}

// countingReader 记录实际从请求体读到的字节数，用于定位分片中断点。
type countingReader struct {
	r io.Reader
	n int64
}

func (c *countingReader) Read(p []byte) (int, error) {
	n, err := c.r.Read(p)
	c.n += int64(n)
	return n, err
}

// Patch 追加分片。客户端 offset 必须与服务端精确一致，否则 409。
func (s *UploadService) Patch(ctx context.Context, deviceID, tusID string, clientOffset, chunkLen int64, chunk io.Reader) (int64, *apperror.AppError) {
	if chunkLen <= 0 || chunkLen > s.maxChunk || chunkLen > s.maxSize {
		return 0, apperror.TooLarge("chunk size %d exceeds limit %d", chunkLen, s.maxChunk)
	}

	var newOffset int64
	var appErr *apperror.AppError
	reader := &countingReader{r: chunk}
	started := time.Now()
	var appendDur time.Duration
	var appendOK bool
	var dbStage string
	err := s.db.WithImmediate(ctx, func(q db.Querier) error {
		session, err := s.uploads.GetByTusID(ctx, q, tusID)
		if err != nil {
			dbStage = "get session"
			return err
		}
		if session == nil || session.ExpiresAt < utils.NowISO() {
			appErr = apperror.NotFound("upload session %s not found or expired", tusID)
			return nil
		}
		if e := s.checkOwnership(ctx, q, deviceID, session.ResourceID); e != nil {
			appErr = e
			return nil
		}
		if clientOffset != session.Offset {
			appErr = apperror.Conflict("upload offset mismatch: client=%d server=%d", clientOffset, session.Offset)
			return nil
		}
		res, err := s.resources.GetByID(ctx, q, session.ResourceID)
		if err != nil {
			dbStage = "get resource"
			return err
		}
		if res == nil {
			appErr = apperror.NotFound("resource %s not found", session.ResourceID)
			return nil
		}
		if session.Offset+chunkLen > res.Size {
			appErr = apperror.TooLarge("chunk would exceed resource size %d", res.Size)
			return nil
		}
		appendStart := time.Now()
		if err = s.blobs.Append(tusID, session.Offset, chunkLen, reader); err != nil {
			dbStage = "append staging"
			appendDur = time.Since(appendStart)
			return err
		}
		appendDur = time.Since(appendStart)
		appendOK = true
		newOffset = session.Offset + chunkLen
		if err = s.uploads.Advance(ctx, q, tusID, newOffset); err != nil {
			dbStage = "advance session"
			return err
		}
		if err = s.resources.MarkUploading(ctx, q, res.ID, newOffset); err != nil {
			dbStage = "mark uploading"
			return err
		}
		return nil
	})
	if err != nil {
		slog.Error("upload patch failed",
			"tus_id", tusID, "client_offset", clientOffset, "chunk_len", chunkLen,
			"bytes_read", reader.n, "append_ok", appendOK,
			"append_ms", appendDur.Milliseconds(), "total_ms", time.Since(started).Milliseconds(),
			"stage", dbStage, "ctx_err", ctx.Err(), "error", err)
		return 0, apperror.Internal(err)
	}
	if appErr != nil {
		return 0, appErr
	}
	return newOffset, nil
}
