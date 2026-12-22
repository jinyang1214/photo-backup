package models

// PairRequest 对应 openapi PairRequest。
type PairRequest struct {
	PairCode   string `json:"pairCode" binding:"required,len=6"`
	DeviceName string `json:"deviceName" binding:"required,min=1,max=64"`
	// DeviceID 可选：客户端已有设备身份时传入，服务端沿用同一设备并轮换 token，
	// 避免"重新配对"被当成新设备而看不到历史备份。不传则创建新设备（向后兼容）。
	DeviceID string `json:"deviceId"`
}

// PairData 对应 openapi PairData。token 明文仅此一次返回。
type PairData struct {
	Token    string `json:"token"`
	DeviceID string `json:"deviceId"`
}

// RegisterRequest 对应 openapi ResourceRegister。
// 扩展字段（localIdentifier / isLive / creationDate / location / exifJson /
// contentIdentifier）为可选，用于给隐式创建的资产写入 F3 校验所需元数据；
// 不传时服务端用 assetId 兜底 localIdentifier、按资源类型推断 isLive。
// 这是向后兼容的超集，核心三字段与锁定契约逐字一致。
type RegisterRequest struct {
	Type            string `json:"type" binding:"required,oneof=photo pairedVideo video alternatePhoto audio fullSizePhoto fullSizePairedVideo adjustmentData"`
	Size            int64  `json:"size" binding:"required,gt=0"`
	SHA256          string `json:"sha256" binding:"required,len=64"`
	LocalIdentifier string `json:"localIdentifier,omitempty"`
	// IsLive 为指针以区分"未传"与"显式 false"。
	// 未传且登记 .photo 时服务端按 Live Photo 保守处理（保持 partial），
	// 静态照片必须显式传 false 才能在单 .photo ready 后转 ready。
	IsLive            *bool  `json:"isLive,omitempty"`
	CreationDate      string `json:"creationDate,omitempty"`
	Location          string `json:"location,omitempty"`
	ExifJSON          string `json:"exifJson,omitempty"`
	ContentIdentifier string `json:"contentIdentifier,omitempty"`
	// Fingerprint 客户端本地照片指纹（modificationDate+尺寸+资源类型），落库供 /backup/plan 识别编辑；可选。
	Fingerprint string `json:"fingerprint,omitempty"`
}

// RegisterResult 对应 openapi RegisterResult。
type RegisterResult struct {
	Resource  *Resource `json:"resource"`
	Dedup     bool      `json:"dedup"`
	UploadURL *string   `json:"uploadUrl"`
}

// CompleteRequest 对应 openapi CompleteRequest。
type CompleteRequest struct {
	UploadedSize int64  `json:"uploadedSize" binding:"gte=0"`
	Checksum     string `json:"checksum" binding:"required,len=64"`
}

// AssetListData 对应 openapi AssetListData。
type AssetListData struct {
	Assets     []Asset `json:"assets"`
	NextCursor string  `json:"nextCursor"`
}

// ManifestResource 是 ManifestItem 内的资源摘要。
type ManifestResource struct {
	Type   string `json:"type"`
	Size   int64  `json:"size"`
	SHA256 string `json:"sha256"`
	Status string `json:"status"`
}

// ManifestItem 对应 openapi ManifestItem。
type ManifestItem struct {
	AssetID           string             `json:"assetId"`
	Status            string             `json:"status"`
	IsLive            bool               `json:"isLive"`
	ContentIdentifier *string            `json:"contentIdentifier"`
	CreationDate      *string            `json:"creationDate"`
	ExifJSON          *string            `json:"exifJson"`
	SHA256            *string            `json:"sha256"`
	Resources         []ManifestResource `json:"resources"`
}

// ManifestData 对应 openapi ManifestData。
type ManifestData struct {
	NextCursor string         `json:"nextCursor"`
	Items      []ManifestItem `json:"items"`
}

// FailedItem 对应 openapi StatsData.failedItems[]。
type FailedItem struct {
	AssetID      string `json:"assetId"`
	Reason       string `json:"reason"`
	ResourceType string `json:"resourceType"`
}

// StatsData 对应 openapi StatsData。
type StatsData struct {
	AssetCount     int64        `json:"assetCount"`
	LivePhotoCount int64        `json:"livePhotoCount"`
	ReadyCount     int64        `json:"readyCount"`
	PartialCount   int64        `json:"partialCount"`
	FailedCount    int64        `json:"failedCount"`
	SizeBytes      int64        `json:"sizeBytes"`
	FailedItems    []FailedItem `json:"failedItems"`
}

// ResourceListData 是 GET /assets/{assetId}/resources 的 data 部分。
type ResourceListData struct {
	Resources []Resource `json:"resources"`
}

// BackupPlanItem 是客户端上报的单张本地照片元数据（不导出原图、不算 SHA 即可生成）。
type BackupPlanItem struct {
	AssetID string `json:"assetId" binding:"required"`
	// Fingerprint 本地指纹（修改时间/尺寸/时长/资源类型）；为空则不做指纹比对。
	Fingerprint string   `json:"fp,omitempty"`
	IsLive      bool     `json:"live,omitempty"`
	Types       []string `json:"types,omitempty"`
}

// BackupPlanRequest 是 POST /api/v1/backup/plan 的请求体。
type BackupPlanRequest struct {
	Items []BackupPlanItem `json:"items"`
}

// BackupPlanUpload 是服务端判定「还需要上传」的资产及缺失资源类型。
// MissingTypes 为必需资源类型（photo/pairedVideo/video），客户端只导出这些类型。
type BackupPlanUpload struct {
	AssetID      string   `json:"assetId"`
	MissingTypes []string `json:"missingTypes"`
}

// BackupPlanResponse 是 POST /api/v1/backup/plan 的 data 部分。
// 恒有 Checked == Skipped + len(Uploads)；客户端据此校验响应完整性（不完整则回退全量）。
type BackupPlanResponse struct {
	Checked int                `json:"checked"`
	Skipped int                `json:"skipped"`
	Uploads []BackupPlanUpload `json:"uploads"`
}
