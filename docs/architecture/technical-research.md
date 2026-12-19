# 个人 iPhone 相册备份系统 - Phase 1 技术调研报告

架构师：高见远
日期：2026-12-19
状态：Phase 1 技术调研完成，供交叉验证

## 0. 结论摘要

| 决策点 | 结论 | 置信度 |
|---|---|---|
| 客户端框架 | SwiftUI 原生 + UIKit(PHLivePhotoView) 桥接 | 确定 |
| Live Photo 零丢失 | 走 PHAssetResource 原始字节透传，禁止 UIImage/AVAssetWriter 重编码 | 确定（Apple 官方背书） |
| 增量同步 | PHPersistentChangeToken（跨启动）+ PHChange 观察者（运行时） | 确定（WWDC22 官方） |
| 服务端部署 | 家庭 NAS + Docker（用户已选 NAS） | 确定 |
| 服务端栈 | Go 单二进制 + SQLite | 推荐 |
| 断点续传 | tus 2.0（上传）+ HTTP Range（下载） | 推荐 |
| 外网访问 | Tailscale（WireGuard mesh）为主，局域网直连跑大流量 | 推荐 |
| 鉴权 | 设备配对一次性码 + Bearer Token + 网络层隔离 | 推荐 |
| 图标 | SF Symbols（Apple 官方矢量符号，可导出 SVG）；禁止 emoji | 锁定 |

**一句话技术路线**：iPhone 端用 SwiftUI + Photos framework 把每个 PHAsset 的底层原始资源（PHAssetResource）按字节导出，通过 tus 分片续传到家里 NAS 的 Go 服务，元数据入 SQLite、文件按 SHA-256 寻址落盘；下载时按 Range 取回原始字节，用 PHAssetCreationRequest 把 .photo + .pairedVideo 原样写回相册，配对标识与 EXIF 因从未重编码而完整保留。

---

## 1. 核心硬指标可行性验证：实况照片端到端零丢失

这是本项目成败的唯一核心，已逐条查 Apple 官方文档验证。

### 1.1 Live Photo 的真实格式（配对原理）

一张实况照片不是单个文件，而是**两个原文件 + 内嵌配对标识**：

- 静态图：HEIC（新机型默认）或 JPG（兼容性最佳设置），全分辨率，携带完整 EXIF/GPS。
- 配套视频：QuickTime .MOV，约 3 秒（快门前后各约 1.5 秒），分辨率低于照片，带声音，H.264 编码。
- 配对标识 Content Identifier：一个 UUID 字符串，**同时写在两个文件的元数据里**：
  - 照片侧：EXIF 的 Apple MakerNote，键 `kCGImagePropertyMakerAppleDictionary["17"]`（LivePhotoVideoIndex）。
  - 视频侧：QuickTime 元数据键 `com.apple.quicktime.content.identifier`（常量 `AVMetadataKey.quickTimeMetadataKeyContentIdentifier`）。
  - 视频侧还有一条定时元数据轨 `com.apple.quicktime.still-image-time`，指示静态帧在视频时间轴的位置。

**官方依据**：AVFoundation 文档 `AVCapturePhotoSettings.livePhotoMovieMetadata` 明确写道："A Live Photo movie always contains a AVMetadataQuickTimeMetadataKeyContentIdentifier key, associating the movie with a similar identifier in the kCGImagePropertyExifMakerNote property of the corresponding still image."

**关键推论**：配对标识在文件字节里，不在文件名里。所以只要原文件字节无损搬运，配对自动成立；一旦重编码就必须手工重写标识，且画质/EXIF 必然损失。

### 1.2 导出路径（上传侧）— 已验证

Apple 官方 `PHAssetResource` 文档原文："Use these objects to work with those resources directly, like when backing up or restoring assets."（官方明确把此类定位为备份/还原用途）

逐步路径：

1. `PHAsset.fetchAssets(with:options:)` 取资产集合，用 `PHAssetMediaSubtype.photoLive` 过滤实况照片。
2. `PHAssetResource.assetResources(for: asset)` 返回 `[PHAssetResource]`：
   - `.type == .photo` → 原始静态图（HEIC/JPG，原始字节，含完整 EXIF/GPS）
   - `.type == .pairedVideo` → 原始配套 MOV
   - 编辑过的资产还会出现 `.fullSizePhoto` / `.fullSizePairedVideo` / `.adjustmentData` / `.adjustmentBasePhoto` 等（见 1.6 约束）
3. `PHAssetResourceManager.default()` 读原始字节，`options.isNetworkAccessAllowed = true` 允许从 iCloud 拉取原图，写入 App 沙盒临时文件并按 SHA-256 命名。
   - 静态图（HEIC/JPG）：`requestData(for:options:dataReceivedHandler:completionHandler:)` 流式回调累积。
   - 视频（MOV，可能 >4GB）：必须用 `writeData(for:toFile:options:completionHandler:)` 直接异步写文件，禁止用 requestData 累积到 NSMutableData（社区示例写法，大文件会 OOM）。
4. 同时读 `PHAsset` 的结构化元数据：`creationDate`、`location`、`mediaType`、`mediaSubtype`、`favorite`、`burstIdentifier` — 存入服务端作为资产级信息。
5. 把静态图 + MOV + 资产元数据作为一个"资产包"上传；服务端不解析、不改写文件字节。

### 1.3 存储路径

- 文件按 `sha256` 寻址落盘（`blobs/<sha前2位>/<sha>.bin`），天然去重、天然校验。
- Live Photo 的三元组关系由 DB 表达：`assets` 一行 + `resources` 两行（`.photo` / `.pairedVideo`），用 `asset_id` 关联。
- 服务端保存每个资源的 `uti`（public.heic / com.apple.quicktime-movie）、`original_filename`、`size_bytes`、`sha256`。
- 暂停/恢复依赖 tus offset，重连后 HEAD 查 offset 续传。

### 1.4 还原路径（下载侧）— 已验证

1. 客户端从服务端拉资产包清单，按资源 download 逐个 Range 下载到沙盒（校验 SHA-256）。
2. 前置检查：`PHAssetCreationRequest.supportsAssetResourceTypes([photo, pairedVideo])`。
3. 在 `PHPhotoLibrary.shared().performChanges` change block 内：
   - `let req = PHAssetCreationRequest.forAsset()`
   - `req.creationDate = 原始 creationDate`；`req.location = 原始 location`（资产级属性显式回写，双保险）
   - `req.addResource(with: .photo, fileURL: 静态图URL, options: opts)`
   - `req.addResource(with: .pairedVideo, fileURL: 视频URL, options: opts)`
4. 因两个原文件内部配对标识一致且从未被改写，Photos 将其识别为一张 Live Photo；EXIF/GPS 因字节未动而完整保留，原图画质零损失。

**官方依据**：`PHAssetCreationRequest` 文档原文："This class works in terms of the raw data resources that together form an asset, so you can use it together with PHAssetResource to perform a complete copy (or backup and restore) of an asset's underlying resources."

### 1.5 反例（必须写进 Spec 禁止）

社区常见的"视频转实况"代码会 `CGImageSourceCreateImageAtIndex` + `CGImageDestinationAddImage` 重编码照片、`AVAssetWriter` 重编码视频，并 `let identifier = UUID().uuidString` 生成**新**配对标识。这条路会：

- 丢失原始 EXIF（除非逐字段搬运）与原图画质（有损重编码）
- 改变配对标识（不再是原照片的那一张 Live Photo）
- 视频仍有声音但画质下降

**Spec 硬约束：禁止任何对 `.photo` / `.pairedVideo` 原始字节的解码再编码。禁止使用 `UIImage` + `JPEGData` 或 `PHImageManager.requestImage` 的产物作为上传源。**

### 1.6 实况照片还原的真实约束（如实告知）

| 场景 | 能否零丢失还原 | 说明 |
|---|---|---|
| 未编辑的 Live Photo | 可以 | 原始 .photo + .pairedVideo 透传，配对与 EXIF 完整 |
| 编辑过（滤镜/裁剪/改封面帧）的 Live Photo | 原片可零丢失还原；**编辑历史不还原** | 需额外备份 `.adjustmentData` / `.fullSizePhoto` / `.fullSizePairedVideo`，Photos 对第三方重建非破坏性编辑的支持有限。MVP 先保证原片零丢失，编辑态列为 Phase 2 |
| 从 iCloud 未下载到本地的原图 | 可以，但慢 | 需 `isNetworkAccessAllowed = true`，首次备份会触发大量下载 |
| 连拍（burst） | 资产级可还原；连拍序列关系不还原 | `burstIdentifier` 可存，但重建连拍分组 API 受限，MVP 作为独立照片存 |
| Live Photo 的"静音"开关/播放循环设置 | 不还原 | 属 Photos App 内部展示偏好，无公开 API |

### 1.7 端到端验证步骤（Spec 收尾验收）

1. 在 iPhone 拍一张 Live Photo（开定位），确认相册里长按能动、有声音。
2. 用 `PHAssetResource.assetResources(for:)` 导出两个文件，记录各自 SHA-256 与 EXIF 中的 contentIdentifier。
3. 走 tus 上传到 NAS，确认服务端两资源 sha 与本地一致。
4. 从另一台设备/删除本地后，走 Range 下载回两个文件，校验 SHA-256 一致。
5. 用 `PHAssetCreationRequest` 写回相册，打开照片确认：长按有动态和声音（配对成功）、"信息"里 GPS 与拍摄时间一致（EXIF 保留）、原图分辨率一致。
6. 关键错误流：只上传静态图不传 MOV，服务端应拒绝标记该资产为 ready；客户端还原时应提示缺少配对视频，不得静默生成静态图冒充成功。

---

## 2. 技术选型对比矩阵

评分 1-5，权重按 MVP 决策矩阵（学习成本/生态/部署成本/扩展性/团队熟悉度）。

### 2.1 客户端框架

| 方案 | Photos/PHLivePhoto 深度集成 | 后台上传能力 | MVP 速度 | 评分 |
|---|---|---|---|---|
| SwiftUI 原生 + UIKit 桥接 | 5（第一方框架，所有 API 直接可用） | 5（可用 iOS 后台上传扩展） | 4 | **5 推荐** |
| Flutter | 2（必须写 MethodChannel 原生插件，每个 Photos API 都要桥） | 3 | 3 | 3 |
| React Native | 2（同需原生模块，PHLivePhotoView 无现成组件） | 3 | 3 | 3 |

结论：本项目 80% 的技术风险在 Photos framework，跨端框架只会把原生 API 全部重写一遍桥接层，毫无收益。**锁定 SwiftUI 原生，Live Photo 播放用 UIViewRepresentable 包 PHLivePhotoView。** 最低支持 iOS 16（结构化并发 + 现代 Photos API）。

### 2.2 服务端部署

| 方案 | 数据保护(RAID/快照) | 算力/RAM | 功耗 | 运维复杂度 | 评分 |
|---|---|---|---|---|---|
| 成品 NAS + Docker（群晖/威联通） | 5（内置 RAID/Btrfs 校验/快照） | 3（4 核、内存上限低） | 5（待机约 6W） | 2（套件化，Docker 版本受厂商约束） | **4.5 推荐** |
| 迷你主机/N100 + Linux + Docker | 2（需自配 RAID，SQLite 必须放本地 NVMe） | 5 | 4 | 4（自己维护 OS/备份） | 4 |
| 裸机常开 PC | 2 | 5 | 2（50-60W） | 4 | 3 |
| 云服务器 | 1（需另购存储） | 4 | 不适用 | 3 | 2（500GB  ingress/egress 成本高，违背家庭 NAS 定位） |

结论：用户已选家庭 NAS，且本服务是 I/O 密集而非算力密集，NAS 的 CPU 短板不构成瓶颈。**锁定 NAS + Docker 容器部署**；DB 与索引放 NAS 的 SSD 卷（避免 SQLite 跑网络挂载），大 blob 放 RAID 存储池。

### 2.3 服务端技术栈

| 方案 | 单二进制部署(NAS 友好) | 大文件流式传输 | 内存占用 | 评分 |
|---|---|---|---|---|
| Go（net/http + gin） | 5（静态编译单文件，NAS Docker 镜像极小） | 5（io.Copy/Range 原生） | 5 | **5 推荐** |
| Node/NestJS | 3 | 4 | 3 | 3.5 |
| Python/FastAPI | 3 | 3（异步流式可行但更绕） | 3 | 3 |

结论：NAS 环境内存与 CPU 有限，Go 单二进制 + SQLite 是最省心的组合。**锁定 Go 1.22+ / SQLite（WAL 模式）**。

### 2.4 断点续传协议

| 方案 | 标准程度 | iOS 客户端实现 | 服务端实现 | 并发分片 | 评分 |
|---|---|---|---|---|---|
| tus 2.0 | 5（开放标准，tusd 成熟） | 4（HEAD 查 offset + PATCH 追加，URLSession 直接支持） | 4（Go 有 tusd 库） | 5 | **5 推荐** |
| S3 分片上传（自建 MinIO） | 4 | 3（需引入 MinIO SDK） | 3（多一个 MinIO 服务） | 5 | 4 |
| 自研 HTTP Range/PATCH | 2 | 3（全自己写状态机） | 2（全自己写合并） | 3 | 2 |
| IETF Resumable Uploads（OPTIONS + 104） | 5（Apple 后台上传扩展用这个） | 5（系统自动续传） | 3（需自定义 104 响应，Go 支持有限） | 3 | 3（Phase 2） |

结论：MVP 用 **tus 2.0**（HEAD / PATCH / Upload-Offset），下载用标准 **HTTP Range (206)**。分片 8-16MB，并发 4 路（家庭 Wi-Fi 最优）。服务端额外预留 IETF resumable（OPTIONS + 104）接口位，作为 Phase 2 接 iOS 系统级后台上传扩展的钩子，MVP 不实现。

### 2.5 外网访问

| 方案 | 公网攻击面 | CGNAT 可用 | 大流量性能 | 配置复杂度 | 评分 |
|---|---|---|---|---|---|
| Tailscale（WireGuard mesh） | 5（零开放端口，点到点加密） | 5（STUN 穿透，中继兜底） | 4（直连快，中继慢） | 5（零配置） | **5 推荐** |
| 原生 WireGuard | 5 | 3（需公网 IP/DDNS） | 5（内核级最快） | 3（手动管密钥/peer） | 4 |
| 反向代理 + DDNS + 端口转发 | 2（暴露端口，招扫描） | 2 | 4 | 2 | 2 |
| 云中继（FRP/Cloudflare Tunnel） | 3 | 5 | 2（流量绕第三方，500GB 慢且可能违 TOS） | 3 | 3 |

结论：**锁定 Tailscale**（个人免费、MFA、设备级 ACL、无公网端口）。策略：家里 Wi-Fi 直连跑 500GB 首备，外网 Tailscale 直连跑增量小包；中继只兜底，需在 UI 提示"当前走中继，速度受限"。

### 2.6 认证与安全（个人自用）

| 方案 | 实现成本 | 安全性 | 适用 |
|---|---|---|---|
| 设备配对码 + Bearer Token（存 Keychain）+ Tailscale 网络隔离 | 低 | 高（双层：网络层只有已入网设备可达，应用层 token 校验） | **推荐** |
| 完整用户注册/登录（OAuth/邮箱） | 高 | 高 | 过度设计，个人自用不需要 |
| 仅靠 Tailscale，无应用层鉴权 | 极低 | 中（入网设备可任意调 API） | 不推荐 |

结论：**锁定设备配对模型**：首次在 NAS 生成一个一次性配对码（二维码/短码），App 输入后换取长期 token 存 Keychain；API 全量 `Authorization: Bearer <token>`；服务只监听 Tailscale IP + LAN，不暴露公网。TLS 全链路（Tailscale 已加密，局域网补自签 CA 的 HTTPS）。blob 落盘可选 AES-256 静态加密（MVP 先靠 NAS 磁盘加密，Phase 2 加客户端加密）。

---

## 3. 新增技术不可行警告（必须让用户知道）

| # | 限制 | 真实情况 | 影响与对策 |
|---|---|---|---|
| W1 | iOS 无"无条件后台无限上传" | UIBackgroundModes 的 fetch/remote-notification 只给"一小段时间"，系统调度不保证立即/持续执行 | **一键批量备份必须前台进行**（屏幕亮、App 在前台）才能保证跑完。不能承诺"锁屏后自动全量备份" |
| W2 | 系统级后台上传扩展门槛高 | Apple 新 PHBackgroundResourceUploadJobExtension 需 iOS 27+（iOS 26.1 有旧版已废弃）、真机、full library access、服务端实现 IETF resumable（OPTIONS + 104） | MVP 不做；列为 Phase 2 增强，届时可实现"隐式后台增量上传"，但仍由系统调度，不保证即时 |
| W3 | 编辑历史/连拍关系不还原 | 见 1.6 | MVP 保证原片零丢失，编辑态/连拍组列 Phase 2 |
| W4 | 完整备份需"所有照片"权限 | iOS 14+ 有限照片库（Limited）只给选中资产，无法覆盖全库 | 首次必须引导用户选"所有照片"，否则备份不完整 |
| W5 | 个人自用 App 的分发签名 | 不上架则：免费 Apple ID 侧载 7 天过期、最多 3 App；$99/年开发者账号可 365 天 | 需用户决策：付费开发者账号（推荐，省心）或接受每周重签。上架 App Store 与个人自用定位冲突，不建议 |
| W6 | 500GB 外网首备不现实 | 家宽上传带宽通常 30-100Mbps，500GB 需数天，且 Tailscale 中继更慢 | 首备必须局域网；外网只做增量。UI 区分"局域网/外网"模式 |
| W7 | iCloud 原图首次备份触发大量下载 | 未本地化的原图需 isNetworkAccessAllowed 拉回 | 首次备份时长不可控，需进度持久化与断点续传 |

---

## 4. SVG 图标库锁定（P0 规则）

**锁定：SF Symbols**（Apple 官方矢量符号库，SF Symbols App 可导出 SVG 源文件）。

- 全项目统一使用 SF Symbols，禁止引入第二套图标库，禁止任何 emoji 作为功能图标。
- 代码中用 `Image(systemName: "photo.on.rectangle.angled")` 形式，语义命名，不硬编码图形。
- 图标颜色使用语义色（SwiftUI `Color.accentColor` / `.primary`），禁止硬编码色值（#fff/#000 除外）。
- 不采用紫→粉渐变配色方案。
- 服务端 OpenAPI/API 文档中不使用 emoji。

---

## 5. 初步 API 端点清单（详见 openapi.yaml）

统一响应：`{ "code": 0, "data": {}, "message": "" }`，全部带 `/api/v1` 前缀。鉴权 `Authorization: Bearer <token>`。

| Method | Path | 用途 |
|---|---|---|
| POST | /api/v1/auth/pair | 用一次性配对码换长期 token |
| GET | /api/v1/assets | 资产列表（分页/增量 since） |
| GET | /api/v1/assets/{assetId} | 资产详情（含资源清单） |
| POST | /api/v1/assets | 创建/ upsert 资产元数据（幂等键 localIdentifierHash） |
| PATCH | /api/v1/assets/{assetId} | 更新资产元数据/软删标记 |
| POST | /api/v1/assets/{assetId}/resources | 声明资源意图，返回 tus 上传 URL + 去重结果 |
| GET | /api/v1/assets/{assetId}/resources | 列出资源及状态 |
| POST | /api/v1/resources/{resourceId}/complete | 资源上传完成，校验 sha/size 后转 ready |
| GET | /api/v1/resources/{resourceId}/content | 下载资源（支持 Range 206） |
| GET | /api/v1/manifest | 增量同步清单（since cursor） |
| GET | /api/v1/stats | 存储用量/资产数 |
| OPTIONS/POST/HEAD/PATCH | /api/v1/uploads/... | tus 2.0 协议端点 |

错误码：0 成功；40100 未授权；40300 token 无效；40400 资源不存在；40900 幂等冲突；41300 分片过大；42200 校验失败（sha/size 不符）；42900 限流；50000 内部错误。

## 6. 初步数据库表清单（详见 architecture/database.md）

| 表 | 主键 | 关键字段 | 说明 |
|---|---|---|---|
| devices | id | name, token_hash, paired_at, last_seen_at | 已配对设备 |
| assets | id | local_identifier_hash(唯一), media_type, media_subtype, creation_date, latitude, longitude, favorite, burst_identifier, status, deleted_at | 资产级元数据 |
| resources | id | asset_id(FK), type(photo/pairedVideo/video...), uti, original_filename, size_bytes, sha256(唯一), storage_path, status | 底层资源，Live Photo 两行 |
| upload_sessions | id | resource_id(FK), tus_id, offset, size_bytes, expires_at | tus 会话状态 |
| backup_sessions | id | device_id(FK), started_at, finished_at, assets_new, assets_updated, bytes_uploaded, status | 备份批次统计 |
| feature_flags | key | enabled, rollouts(JSON), updated_at | 灰度开关（MVP 预留） |

索引：assets.local_identifier_hash(唯一)、assets.status、assets.creation_date；resources.asset_id、resources.sha256(唯一)、resources.status；upload_sessions.tus_id(唯一)、expires_at。

---

## 7. 代码组织约束（后端，遵循 code-organization.md）

```
server/
├── cmd/server/main.go          # 入口：只装配（初始化+路由+启动），<100 行
├── internal/
│   ├── api/                    # handler：参数校验→调 service→组装响应
│   │   ├── auth.go  assets.go  resources.go  upload.go  manifest.go
│   ├── service/                # 业务逻辑
│   │   ├── asset_service.go  upload_service.go  restore_service.go
│   ├── repository/             # SQLite 数据访问
│   │   ├── asset_repo.go  resource_repo.go  device_repo.go
│   ├── storage/                # blob 落盘/读取（SHA 寻址）
│   │   └── blob_store.go
│   ├── model/                  # 数据结构
│   ├── config/                 # 配置加载
│   └── middleware/             # 鉴权/限流/错误恢复
└── go.mod
```

铁律：handler 不碰 DB；service 不 import HTTP 对象；单文件 ≤ 300 行；按资源分包。

### 7.1 SPEC §11 五条预防性已知坑的代码级落地约束

> 以下为 SPEC.md 第 11 节五条已知坑在开发阶段的强制落地约束。Phase 3 开发必须逐条满足，QA 按此验收。

| # | 坑（SPEC §11） | 代码级硬约束 | 落地位置 | 违反判定 |
|---|---|---|---|---|
| 1 | 实况变静态图 | iOS 上传源只能用 `PHAssetResourceManager.requestData(for:options:)`（静态图流式回调）/ `writeData(for:toFile:options:)`（视频直接落盘）。**禁止**出现 `PHImageManager.requestImage`、`UIImage/jpegData`、`PHPickerViewController` 的 `NSItemProvider.loadObject(ofClass: UIImage.self)` 作为上传源 | 客户端 Photos 读取层 | 代码 review + grep 检查这些 API 名；AC-13 直接失败 |
| 2 | 配对编号丢失 | 从 PHAssetResource 读出的字节**一个字节不改**直接上传；服务端禁止任何解码/转码/重编码组件（不引入 AVFoundation/ImageIO 转码代码路径）；blob 按 SHA-256 原样落盘 | client 导出层 + server storage 层 | 服务端比对上传前后 SHA-256 必须相同；AC-01 失败 |
| 3 | Synology 式一分为二 | DB 强制 assets 一行 + resources 两行（.photo + .pairedVideo）用 asset_id 绑定；`PATCH /resources/{id}/complete` 在单 `BEGIN IMMEDIATE` 事务内按必需资源重算汇总态；必需资源未齐时禁止标 ready（见 database.md §4.2） | server service 层 + SQLite 事务 | AC-09 / SPEC §12 E2E 步骤 4 直接失败 |
| 4 | 可选资源失败误报为错误 | `is_required` 字段驱动：仅必需资源 failed 冒泡为资产级错误；可选资源 failed 只写 resources 行、显示在详情清单，不改 assets.status。`/stats` 的 failedCount 只计必需资源 failed | server service 层 + 客户端状态派生 | AC-10 失败 |
| 5 | 后台全量备份承诺落空 | 客户端备份流程必须在前台执行、可暂停续跑；禁止声明 UIBackgroundModes 的 fetch/remote-notification 来做全量上传；UI 文案不得出现"锁屏自动备份""后台静默全量" | 客户端备份编排层 + UI 文案 | AC-14 失败 |

### 7.2 资产创建折叠进资源登记的决策说明

SPEC §5 端点清单无 `POST /assets`，但 E2E 验证（SPEC §12 步骤 3）直接用 `POST /assets/{assetId}/resources`。为避免后端实现时卡在"资产从哪来"，本设计裁定：**资产创建折叠进 `POST /assets/{assetId}/resources`，在单事务内 `INSERT OR IGNORE assets` 后登记资源**（见 database.md §4.1）。assetId 由客户端生成确定性 UUID（建议用 PHAsset.localIdentifier 派生），作为幂等键。此裁定不新增端点，与 SPEC §5 逐字一致。

### 7.3 错误码规范（openapi.yaml 全局）

统一响应包络 `{code: int, message: string, data: any}`，code=0 成功。

| HTTP | code | 含义 | 处理约定 |
|---|---|---|---|
| 400 | 40001 | 请求体/参数非法 | 客户端不重试，修请求 |
| 401 | 40100 | 缺少/无效 Bearer token | 客户端清 token 回 Onboarding 重新配对 |
| 401 | 40101 | 配对码错误/过期/已使用 | 用户重新获取配对码 |
| 403 | 40300 | token 有效但越权（非本设备资产） | 客户端不重试，报安全异常 |
| 404 | 40400 | 资产/资源不存在 | 客户端核对本地清单 |
| 409 | 40900 | 幂等冲突/tus offset 不匹配 | tus 场景重新 HEAD 对齐后重试 |
| 413 | 41300 | 文件/分片超限 | 检查 Tus-Max-Size，缩小分片 |
| 416 | 41600 | Range 不可满足 | 客户端重发无 Range 请求 |
| 422 | 42200 | SHA-256/size 校验失败 | 删除本地缓存重传，不静默通过 |
| 429 | 42900 | 限流 | 指数退避重试 |
| 500 | 50000 | 内部错误 | 记录日志，指数退避重试 |

鉴权 Header 规范：`Authorization: Bearer <token>`；401 响应带 `WWW-Authenticate: Bearer error="invalid_token"`。

## 8. 开发成本估算（参考 development-costs.md，AI 辅助）

| 模块 | 周期（AI 辅助） | 说明 |
|---|---|---|
| iOS 客户端（Photos 集成+上传+还原） | 3-4 周 | 核心风险区，Live Photo 往返需充分真机测试 |
| Go 服务端（API+tus+SQLite+blob） | 2-3 周 | |
| Tailscale/鉴权/部署联调 | 1 周 | |
| 端到端验证（零丢失回归） | 1-2 周 | 必须真机多轮 |
| 合计 | 7-10 周 | 比常规 Web MVP 高，因 Photos 深集成无法取巧 |

隐性成本：Apple 开发者账号 $99/年（W5）；NAS 与硬盘（用户自备）；无云服务月费（Tailscale 个人免费）。

---

## 9. 补充验证（应 team-lead / PM / 设计师请求，2026-12-19 追加）

### 9.1 两条质量路径验证：Photos framework vs 文件级导出（PM 核心断言成立）

PM 的断言正确，Apple 官方文档可证。PHAssetResourceManager 文档原文把两条路径明确区分：

- PHImageManager：提供并缓存资产的主要表示（缩略图、image 对象、video 对象）——这是给"显示"用的，产物经渲染/缓存，不是原始字节。
- PHAssetResourceManager：直接访问底层数据资源（underlying data resources）——这才是给"备份/还原"用的原始字节。

从相册离开 Live Photo 的八条路径中，只有"Export Unmodified Original"（Mac 照片，两个原文件）和 Photos framework 的 PHAssetResource 能同时保住静态图+视频；分享到 LIVE 关、邮件、"存储为视频"、导出 GIF、导出为静态图、HEIC→JPG 转换都会丢失配对或动态部分。

**Spec 硬约束（锁死）**：本系统上传源只能是 Photos framework 的 PHAssetResourceManager 原始字节流。禁止用 PHPickerViewController 的 NSItemProvider 加载 UIImage/PHLivePhoto 后重新编码上传；禁止走文件 App / 分享面板 / 相册"导出"产物。这条已写入 ADR-002。

### 9.2 竞品失败模式规避映射

| 竞品失败模式 | 根因 | 本方案规避设计 |
|---|---|---|
| Synology Photos 实况"一分为二"丢配对编号 | 把静态图和 MOV 当两个独立文件存，未把配对标识作为绑定元数据 | DB 用 assets 一行 + resources 两行（.photo/.pairedVideo）强制绑定；资产未凑齐两资源时 status=partial，禁止标记 ready |
| Google Photos 服务器端把实况转静态图 | 服务端重编码/转码，破坏配对标识 | 服务端永不解析、不改写 blob 字节；按 SHA-256 寻址原样存；禁止引入任何转码组件 |
| iCloud 优化储存本机只有缩略图 | 原件未本地化，读到的是低清派生图 | isNetworkAccessAllowed=true 强制拉原图；导出后校验 PixelWidth/PixelHeight 与 PHAsset 原始尺寸一致，不一致则判为未本地化并提示用户先下载原件 |

### 9.3 边界情况结论

| 边界 | 结论 |
|---|---|
| iCloud 优化储存，原件未下载 | 可解：isNetworkAccessAllowed=true 触发下载；首次备份可能很慢（W7）。校验尺寸防误备份缩略图。 |
| 编辑过的实况照片 | 原片可零丢失还原；编辑历史不还原，列 Phase 2。备份时 .photo/.pairedVideo 为原片，.fullSizePhoto/.fullSizePairedVideo/.adjustmentData 可另存但不参与 MVP 还原。 |
| 配对编号重复 | 极低概率（正常拍摄 UUID 唯一）。去重键用文件字节 SHA-256，不用 contentIdentifier，避免把 HEIC 与其转出的 JPG 误合并。上传前校验同资产两资源的 contentIdentifier 一致，不一致则拒绝标记 ready 并报错，不静默生成"图+无关视频"。 |
| 单文件 > 4GB | 支持。PHAssetResourceManager 提供 writeData(for:toFile:options:) 直接异步写本地文件，避免 requestData 累积到内存导致 OOM（社区示例代码用 NSMutableData 累积，>4GB 会崩，禁止用于视频）。tus offset 与 SQLite INTEGER 均为 64 位；分片 8-16MB，4GB 约 250-500 片。上传前确认 NAS 文件系统非 FAT32（ext4/btrfs/ZFS 均支持）。 |

### 9.4 最低版本确认

fetchPersistentChanges(since:) 与 PHPersistentChangeToken 官方标注 iOS 16.0+（token 可序列化供跨启动使用，过期抛 persistentChangeTokenExpired）。PHAssetResource / PHAssetCreationRequest 为 iOS 9+。**确认 PRD 最低支持 iOS 16+ / Swift 5.9+ 成立**，且 iOS 16 正是增量同步 API 的门槛，不建议再降。

### 9.5 备份状态机映射（七态，已与设计师对齐，为前后端唯一契约）

设计师参考 Synology Photos 提出六态并建议新增第七态 partial，已采纳。以下映射为**权威版本**，替换此前六态草案。注意设计师原提案中"准备备份=asset.ready+resource.pending""备份中=asset.ready+resource.uploading"两处 asset 状态有误——按本数据模型定义，只要有资源未 ready，asset 就不可能是 ready；已修正为 pending/partial。

**数据模型状态定义（不可混淆）**：
- assets.status 是服务端维护的汇总态：pending（已登记未上传）/ partial（必需资源部分到齐）/ ready（必需资源全部到齐）/ deleted（软删或排除）。
- resources.status 是单资源态：pending / uploading / ready（sha+size 校验通过）/ failed。
- 必需资源：Live Photo = .photo + .pairedVideo 两者；普通照片 = .photo；视频 = .video。

**UI 七态派生规则（客户端按此优先级计算，handler 只组装不产生新状态）**：

| 优先级 | 用户可见状态 | 派生条件（按序命中即停） | assets.status | resources 聚合 | SF Symbols 图标 | 语义色 |
|---|---|---|---|---|---|---|
| 1 | 错误（点击展开详情+重试） | 任一**必需**资源 failed | 任意 | 含必需资源 failed | exclamationmark.triangle.fill | .red |
| 2 | 不会备份（重复/被排除） | asset 被软删或排除 | deleted | 任意 | minus.circle | .gray |
| 3 | 已完成（数秒后消失） | 必需资源全部 ready | ready | 全部 ready | cloud.checkmark.fill | .green |
| 4 | 部分备份（零丢失核心可视化） | asset.partial 且无资源 uploading | partial | 部分 ready、其余 pending/failed | photo.stack.badge.questionmark | .yellow |
| 5 | 备份中 | 任一资源 uploading 且 offset>0，无必需资源 failed | pending 或 partial | 含 uploading | cloud.upload | .blue（与 tint 一致） |
| 6 | 准备备份 | 已创建 tus 会话但 offset=0 | pending | 全部 pending | clock | .orange |
| 7 | 侦测中/未备份 | 服务端无此资产或刚登记未建会话 | pending | 全部 pending | cloud.slash | .secondary |

**可选资源失败的判定口径**（消除与 PRD v2.1 的措辞歧义）：错误态（优先级 1）仅由**必需资源** failed 触发。可选资源（fullSizePhoto / fullSizePairedVideo / adjustmentData / alternatePhoto 等）上传失败时，记入 resources 表并显示在资源级详情清单中供用户重试，但不得把整个资产标记为错误——因为 MVP 还原只依赖必需资源，可选资源失败不影响"实况照片回来还是实况"这个零丢失硬指标。此口径与 PRD v2.1"任一必需资源 failed"的写法一致。

**关于第七态 partial**：这是零丢失硬指标的核心可视化点，asset.partial 必须作为独立 UI 态暴露给客户端，不得并入"备份中"。点击详情展示资源级清单（如"照片已传 / 视频未传"），让用户直观确认实况照片回来后仍是实况。资源级清单由 GET /api/v1/assets/{assetId}/resources 提供。

**字体与强调色（采纳设计师方案）**：
- 系统文字样式 .largeTitle/.title2/.headline/.body/.footnote/.caption + Dynamic Type，不写死 pt。
- EXIF 数据用 Font.system(.footnote, design: .monospaced) 或 .monospacedDigit()，保证数字对齐。
- 强调色用 Asset Catalog 的 AccentColor（深青蓝方向，Any/Dark 两套），代码一律 Color.accentColor / .tint，不出现十六进制。列为 Asset Catalog 待填项（设计交付物）。
- 状态条常驻时间线顶部、可直达任务队列的交互采纳。

所有图标用 SF Symbols 语义名，状态色用 SwiftUI 语义色（.red/.gray/.green/.yellow/.blue/.orange/.secondary，均为系统语义色非硬编码值），禁 emoji/硬编码色值/紫粉渐变。

### 9.6 参考来源补充
- Apple: PHAssetResourceManager（writeData:toFile 大文件 API；PHImageManager vs PHAssetResourceManager 定位区分）
- Apple: fetchPersistentChanges(since:) iOS 16.0+ / PHPersistentChangeToken 可序列化 / persistentChangeTokenExpired
- Apple: assetResources(for:) 文档——"使用此方法来导出构成实况照片的底层资源…社交网络 App 可检索这些数据文件上传到服务器"
- heic.fyi 八条导出路径矩阵（2026-10-11 核对，逐条引 Apple Support）
- Apple StackExchange / 社区工具：配对编号冲突与重复检测实践

## 10. 参考来源（可追溯）

- Apple: PHAssetResource / PHAssetResourceType / PHAssetCreationRequest / PHImageManager.requestLivePhoto / PHLivePhoto.request(withResourceFileURLs:) / AVCapturePhotoSettings.livePhotoMovieMetadata
- Apple: Uploading asset resources in the background（PHAssetResourceUploadJob, IETF resumable OPTIONS+104）
- Apple: WWDC22 "Explore PhotoKit changes" — PHPersistentChangeToken
- Apple: PHPhotoLibraryChangeObserver / PHChange（观察者 API）
- Apple Archive: InfoPlistKeyReference UIBackgroundModes（后台限制）
- tus 2.0 协议 / tusd；S3 multipart 对比资料
- tailscale.com/use-cases/homelab；selfhosting.sh 远程访问指南
- LLLLLayer/Live-Photos（Live Photo 分解/合成实操，用于反例分析）
