// Package models 定义领域数据结构与请求/响应 DTO。
// JSON 标签与 openapi.yaml 的 schema 逐字对齐（camelCase）。
package models

// assets.status 服务端只给四态；UI 七态由客户端按 technical-research.md §9.5 派生。
const (
	AssetPending = "pending"
	AssetPartial = "partial"
	AssetReady   = "ready"
	AssetDeleted = "deleted"
)

// resources.status 单资源态。
const (
	ResourcePending   = "pending"
	ResourceUploading = "uploading"
	ResourceReady     = "ready"
	ResourceFailed    = "failed"
)

// 资源类型。必需类型 = photo / pairedVideo / video（openapi ResourceType）。
const (
	TypePhoto               = "photo"
	TypePairedVideo         = "pairedVideo"
	TypeVideo               = "video"
	TypeAlternatePhoto      = "alternatePhoto"
	TypeAudio               = "audio"
	TypeFullSizePhoto       = "fullSizePhoto"
	TypeFullSizePairedVideo = "fullSizePairedVideo"
	TypeAdjustmentData      = "adjustmentData"
)

// IsRequiredType 判定资源是否为必需资源。
// 仅 photo / pairedVideo / video 参与汇总态计算与错误态冒泡（AC-10）。
func IsRequiredType(t string) bool {
	return t == TypePhoto || t == TypePairedVideo || t == TypeVideo
}

// Device 对应 devices 表， token_hash 只存哈希不存明文。
type Device struct {
	ID           string
	PairCodeHash string
	Name         string
	TokenHash    string
	CreatedAt    string
	LastSeenAt   *string
}

// Asset 对应 assets 表，JSON 字段与 openapi Asset 一致。
type Asset struct {
	ID                string  `json:"id"`
	DeviceID          string  `json:"deviceId"`
	LocalIdentifier   string  `json:"localIdentifier"`
	Status            string  `json:"status"`
	IsLive            bool    `json:"isLive"`
	CreationDate      *string `json:"creationDate"`
	Location          *string `json:"location"`
	ExifJSON          *string `json:"exifJson"`
	ContentIdentifier *string `json:"contentIdentifier"`
	SHA256            *string `json:"sha256"`
	UpdatedAt         string  `json:"updatedAt"`
	// Fingerprint 客户端本地照片指纹（modificationDate+尺寸+资源类型），用于对账识别内容变化；旧资产可为空。
	Fingerprint *string `json:"fingerprint,omitempty"`
	// OwnerName 上传该资产的设备名（家庭共享库用于区分“谁传的”）；仅读取时由 devices 表联查填充。
	OwnerName string `json:"ownerName,omitempty"`
}

// Resource 对应 resources 表，JSON 字段与 openapi Resource 一致。
type Resource struct {
	ID          string  `json:"id"`
	AssetID     string  `json:"assetId"`
	Type        string  `json:"type"`
	Size        int64   `json:"size"`
	SHA256      string  `json:"sha256"`
	Status      string  `json:"status"`
	Offset      int64   `json:"offset"`
	StoragePath *string `json:"storagePath"`
	IsRequired  bool    `json:"isRequired"`
}

// UploadSession 对应 upload_sessions 表。
type UploadSession struct {
	ID         string
	ResourceID string
	TusID      string
	Offset     int64
	ExpiresAt  string
}
