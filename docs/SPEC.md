# Spec - 个人 iPhone 相册备份系统 v1.0

> 生成日期：2026-12-19
> 基于：PRD v2.1 + 架构文档 v1.0 + UIUX 文档 v1.0（三文档已于 2026-12-19 经用户确认通过）
> 状态：已确认（唯一交互点已通过）
> 性质：规格即契约。此后所有开发以本 Spec 为唯一依据。

---

## 1. 产品定义

- **一句话描述**：个人自用的 iPhone 相册备份系统，把实况照片当作不可分割的原子单元，在家用 NAS 上做零丢失备份与还原。
- **目标用户**：30-45 岁 iPhone 重度用户/家庭摄影师，照片库 50-500GB，家里有 NAS/常开电脑，技术中等，追求数据自主、拒绝月费。
- **核心问题**：现有方案在实况照片上系统性失效——云端转静态、NAS 一分为二、文件级搬运拆散配对；用户往往删原图数月后才发现，不可逆。

## 2. MVP 范围（锁定——不在此列表的功能一律不做）

| 优先级 | 功能 | 验收标准摘要 | RICE |
|--------|------|-------------|------|
| P0 | F3 完整性校验与还原验证 | SHA-256 + EXIF/MakerNote/QuickTime 配对字段比对 + 还原长按验证引导 + 可归档报告 | 6.75 |
| P0 | F1 实况原子化备份与还原 | HEIC+MOV+配对编号三位一体，EXIF 原样；下载回 iPhone 仍是实况 | 5.00 |
| P0 | F2 一键批量+增量+断点续传 | 50-500GB 前台分段可暂停续跑；中断从分片续；再次只传增量 | 5.00 |
| P0 | F4 内网/外网双通道（传输前提） | 局域网直连优先、Tailscale 外网安全连接，不直暴 NAS 端口 | 3.20 |

**范围口径补充（ADR-012，不改变上表锁定范围）**：`resources.type` 中的 `video` 是合法必需资源类型，独立视频资产（`mediaType == .video`）由既有 F2「一键批量+增量+断点续传」覆盖，其备份/还原与实况共用同一条原始字节红线。视频的上传、tus 分片、四态派生、Range 下载、SHA-256 校验均为服务端既有能力，本次不新增端点、不改 schema、不改四态/七态契约；仅在客户端补齐视频还原、播放预览与展示口径，并在 `tests/e2e/verify.sh` 以 `VIDEO-01~09` 固化实测证据。

## 3. 明确不做（Out-of-Scope — 锁定）

| 不做的功能 | 原因 | 何时考虑 |
|------------|------|----------|
| 双向同步语义 | 会把误删扩散到所有端，与"备份"定位冲突 | 永不（产品设计红线） |
| AI 人脸/语义搜索 | 需 ML 容器 6-8GB 内存 + 索引数天，与轻量备份定位冲突 | v2.0 |
| 多用户/家庭共享 + 公开分享链接 | 与个人自用/私密定位冲突 | v2.0 |
| Android 动态照片兼容 | 配对机制不同，MVP 聚焦 iPhone | v2.0 |
| iCloud/Google Photos 数据迁入 | 服务端迁移会把实况转静态，无法保证零丢失 | 有可靠无损方案后 |
| 在线转码/压缩 | 重编码必损画质与 EXIF，违反零丢失硬指标 | 永不（技术红线） |
| 第三方云托管 | 数据在别人手里，与数据自主定位冲突 | 永不 |
| 后台静默全量备份 | iOS 无无条件后台无限上传，承诺了也交付不了 | Phase 2（受系统限制） |
| 编辑态 Live Photo / 连拍分组还原 | iOS 非破坏性编辑历史不随资源导出 | Phase 2 |
| 播放偏好还原（循环/音量） | 实况是否循环等偏好元数据不随资源导出 | Phase 2 |
| 端到端加密 + 恢复密钥 | 复杂度高，与恢复密钥丢失风险并存 | Phase 2 |
| 异地加密副本导出 | 3-2-1 第二份，MVP 先做好单份 | P1 |
| 按相册/日期选择性备份 | 依赖选择性资源枚举 | P1 |
| 释放本机空间 | 需在校验通过后安全执行 | P1 |

## 4. 技术架构（锁定 — 含版本锚定）

| 层 | 技术 | 实际版本 | 锁定原因 |
|----|------|----------|----------|
| 客户端 | SwiftUI 原生 + UIKit 桥接（PHLivePhotoView） | iOS 16+ 部署目标 | 第一方框架，Photos API 全直接可用，无需原生桥接 |
| 图标库 | SF Symbols（Apple 官方矢量符号，可导出 SVG） | 随 iOS 16+ | 零依赖、与系统视觉一致、审核友好；全项目唯一图标库 |
| 服务端 | Go（net/http + gin） | Go 1.22+ | 静态编译单文件、NAS Docker 镜像极小、io.Copy/Range 原生 |
| ORM/数据访问 | database/sql + modernc.org/sqlite（纯 Go，无 CGO） | 最新版本 | NAS Docker 跨平台免 CGO 编译 |
| 数据库 | SQLite（WAL 模式） | 3.x | 单文件、NAS 友好、个人自用足够 |
| 断点续传 | tus 2.0 上传 + HTTP Range 下载 | tus 2.0 | 开放标准、URLSession 直接支持、Go 有 tusd 库 |
| 外网访问 | Tailscale（WireGuard mesh） | 最新稳定版 | 零开放端口、点到点加密、零配置 |
| 部署 | 成品 NAS + Docker（群晖/威联通） | - | 内置 RAID/Btrfs 校验/快照，待机约 6W |
| 鉴权 | 设备配对码 + Bearer Token（存 iOS Keychain）+ Tailscale 网络隔离 | - | 双层防护，不做用户注册系统 |
| 分发 | 免费 Apple ID 侧载（ADR-011） | - | 用户拍板，0 成本，接受 7 天重签 |

## 5. API 端点清单（锁定 — 开发唯一依据，详见 openapi.yaml）

Base path: `/api/v1`

| Method | Path | 功能 | 认证 | 请求体 | 响应体 |
|--------|------|------|------|--------|--------|
| POST | `/auth/pair` | 设备配对码换取 Bearer Token | 配对码 | {pairCode, deviceName} | {token, deviceId} |
| GET | `/assets` | 增量拉取资产清单（变更后） | Bearer | query: since(cursor) | {assets[], nextCursor} |
| GET | `/assets/{assetId}` | 资产详情（含汇总态） | Bearer | - | Asset |
| GET | `/assets/{assetId}/resources` | 资源级清单（七态详情数据源） | Bearer | - | Resource[] |
| POST | `/assets/{assetId}/resources` | 登记资源（tus 上传前） | Bearer | {type, size, sha256} | Resource |
| PATCH | `/resources/{resourceId}/complete` | 分片上传完成，触发校验 | Bearer | {uploadedSize, checksum} | Asset（新汇总态） |
| GET | `/resources/{resourceId}/content` | 下载资源原始字节（支持 Range） | Bearer | Header: Range | 二进制流 + Content-Range |
| GET | `/manifest` | 全量/增量清单导出（还原校验用） | Bearer | query: since | Manifest |
| GET | `/stats` | 备份统计（总数/实况数/通过数/失败项） | Bearer | - | Stats |

## 6. 数据库表清单（锁定）

| 表名 | 核心字段 | 索引 | 关联 |
|------|----------|------|------|
| devices | id, pair_code_hash, name, token_hash, created_at | pair_code_hash | 1:N assets |
| assets | id, device_id, local_identifier, status(pending/partial/ready/deleted), creation_date, location, exif_json, content_identifier, is_live, sha256, updated_at | (device_id, local_identifier) unique, status | 1:N resources |
| resources | id, asset_id, type(.photo/.pairedVideo/.video/fullSizePhoto/...), size, sha256, status(pending/uploading/ready/failed), offset, storage_path, is_required | (asset_id, type) unique, status | N:1 assets |
| upload_sessions | id, resource_id, tus_id, offset, expires_at | tus_id | N:1 resources |
| backup_sessions | id, device_id, started_at, finished_at, item_count, success_count, failed_count, size_bytes | device_id | N:1 devices |
| feature_flags | key, value, enabled | key | - |

**关键约束**：Live Photo 强制 assets 一行 + resources 两行（.photo + .pairedVideo），资产未凑齐两资源时 status=partial，禁止标记 ready。

## 7. 页面清单（锁定）

| 页面 | 路由/Tab | 核心组件 | 对应 API | 设计 Token 主题 |
|------|----------|----------|----------|-----------------|
| P0 首次连接/Onboarding | 首次启动 | NAS 地址输入 + 配对码 + 连接测试 | POST /auth/pair | 跟随系统深浅色 |
| P1 照片时间线 | Tab 照片（默认） | 日期分组网格 + 常驻备份状态条 + 七态角标 + Live 徽章 | GET /assets | 跟随系统 |
| P2 备份状态/任务队列 | Tab 备份 | 进度环 + 队列列表 + 失败重试 + 仅 WiFi 开关 | GET /stats, /assets | 跟随系统 |
| P3 相簿/智能相册 | Tab 相簿 | 相簿列表 + 智能分类 + 封面九宫格 | GET /assets | 跟随系统 |
| P4 照片详情 | 时间线点按 | 大图 + Live 播放 + EXIF 面板 + 资源级清单 + 下载原图 | GET /assets/{id}, /resources | 跟随系统 |
| P5 批量下载/恢复 | 多选触发 | 下载队列 + 暂停/恢复/重试 | GET /resources/{id}/content | 跟随系统 |
| P6 设置 | Tab 设置 | NAS 配置 + 备份范围 + 存储缓存 + 关于 | - | 跟随系统 |

## 8. 设计 Token（锁定）

> 设计师 Phase 2 产出 design-tokens.json + design-tokens.md，前端/客户端 import 引用。

- **主色/强调色**：#0A7CFF（深底）/ #0062CC（浅底），深青蓝，每屏 ≤2 处
- **中性色**：深色 #0B0C0E/#16181C/#1C1E22 + #F5F6F7/#8E9199；浅色 #F7F8FA/#FFFFFF + #16181C/#6B7280
- **语义色**（走系统语义色，非硬编码）：success 绿 / warn 橙 / danger 红 / info 蓝；告警优先黄橙，红色仅留严重错误
- **字体**：SF Pro Display（标题）+ SF Pro Text（正文）+ SF Mono（数据），中文 PingFang SC，全部 Dynamic Type
- **图标库**：SF Symbols（唯一，16/20/24pt）；核心语义映射见 UIUX.md 第六节
- **主题**：跟随系统深浅色，两套都精致；Liquid Glass 由系统组件自动适配，不自建
- **对标品牌**：Apple Photos（时间线）+ Synology Photos（备份状态）+ Linear（工具美学）
- **七态颜色映射**：错误 .red / 未备份 .gray/.secondary / 已完成 .green / 部分备份 .yellow / 备份中 .blue / 等待 .yellow / 不会备份 .secondary（权威表见 UIUX.md）

## 9. 验收标准（锁定 — QA 唯一依据，EARS 格式）

| 编号 | 功能 | EARS 格式验收标准 | 优先级 |
|------|------|-------------------|--------|
| AC-01 | 备份 | When 用户一键备份带声音实况照片到 NAS，系统必须保证 HEIC 与 MOV 配对编号一致、EXIF 逐字段相同、SHA-256 一致 | P0 |
| AC-02 | 还原 | When 用户从 App 下载已备份实况回 iPhone 并长按，系统必须显示一张实况（非静态图+独立视频），动态与声音正常、CreationDate/location 正确、哈希一致 | P0 |
| AC-03 | 断点续传 | If 上传到 30GB 网络中断，When 恢复后重开 App，系统必须从中断分片续传、已完成不重传、最终校验通过 | P0 |
| AC-04 | 增量 | When 再次备份无变化的 50GB 库，系统必须仅传新增项 | P0 |
| AC-05 | 内网直连 | When 家里 WiFi 备份 100GB，系统必须全程走局域网、不经外网或第三方 | P0 |
| AC-06 | 外网 | When 外网通过 Tailscale 下载照片，系统必须从家里 NAS 取回原件并校验通过 | P0 |
| AC-07 | 编辑态 | When 备份编辑过的实况，系统必须明确提示"只还原原片、不还原编辑态" | P0 |
| AC-08 | 校验报告 | When 查看校验报告，系统必须展示总数/实况数/通过数/失败清单，失败项可一键重传 | P0 |
| AC-09 | 部分备份 | If 实况照片必需资源只到齐一部分，When 查看备份状态，系统必须显示"部分备份"态（.yellow + photo.stack.badge.questionmark），禁止静默降级为静态图或显示全绿 | P0 |
| AC-10 | 错误态边界 | If 仅可选资源 failed，When 查看资产状态，系统不得标记为错误态（不整条标红）；错误态仅由必需资源 failed 触发 | P0 |
| AC-11 | MOV 缺失 | If 单张 MOV 缺失/损坏，When 备份该实况，系统必须提示"不保证还原为实况"，不静默跳过 | P0 |
| AC-12 | 有限权限 | If 用户授予"有限照片"权限，When 备份，系统必须提示覆盖不全并提供跳转设置入口 | P0 |
| AC-13 | 零丢失禁止项 | 系统必须禁止使用 UIImage/JPEGData 或 PHImageManager.requestImage 产物作上传源，禁止解码再编码 | P0 |
| AC-14 | 前台约束 | When 执行一键批量备份，系统必须前台运行、可暂停续跑；不得承诺锁屏后台全量自动完成 | P0 |

## 10. 边界与约束

- 最低 iOS 16+；服务端成品 NAS + Docker
- 首备必须局域网，外网只做增量（500GB 外网首备不现实）
- 局域网上传吞吐 ≥30MB/s；10 万项增量扫描 <5min；首屏 <2s
- 单文件 >4GB、文件名冲突、配对编号重复需正确处理
- App 分发：免费 Apple ID 侧载，7 天重签一次（附操作指引）
- 不做双向同步；数据只在用户自己 NAS；传输 TLS + 凭据存 Keychain

## 11. 内嵌已知坑（从项目记忆拉取）

> 项目首次建立，pitfalls.jsonl 暂无历史记录。以下是从 Phase 1 调研中提炼的"预防性已知坑"，Phase 3 开发时应纳入。

| 坑 | 技术栈指纹 | 根因 | 修法 |
|----|------------|------|------|
| 实况变静态图 | iOS Photos framework | 用 PHImageManager.requestImage 取图后上传，只拿到解码后的静态帧 | 只用 PHAssetResourceManager.requestData 流式读原始字节 |
| 配对编号丢失 | Live Photo | 重编码 HEIC/MOV 破坏 MakerNote 键"17"与 QuickTime content.identifier | 原始字节透传，一个字节不改 |
| Synology 式一分为二 | 服务端存储 | 把静态图和 MOV 存成两个独立无关联文件 | assets 一行 + resources 两行强制绑定，partial 态禁止标 ready |
| 可选资源失败误报为错误 | 七态状态机 | 可选资源 failed 冒泡为资产级错误，制造告警噪音 | 错误态仅由必需资源 failed 触发，可选资源失败只在详情清单显示 |
| 后台全量备份承诺落空 | iOS 系统限制 | 假设 App 可后台无限上传 | MVP 前台运行 + 暂停续跑，不承诺锁屏后台全量 |

## 12. 端到端验证步骤（Spec 锁定最后一项）

```bash
# 1. 启动服务端（NAS Docker）
docker compose up -d
curl -f http://localhost:8080/api/v1/health   # 断言 200

# 2. 设备配对
curl -X POST http://localhost:8080/api/v1/auth/pair \
  -H "Content-Type: application/json" \
  -d '{"pairCode":"123456","deviceName":"iPhone"}'   # 断言 200 + token

# 3. 核心成功流：登记实况双资源并上传
curl -X POST http://localhost:8080/api/v1/assets/1/resources \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"type":"pairedVideo","size":1234567,"sha256":"..."}'   # 断言 201
# 使用 tus 客户端上传 .photo 与 .pairedVideo 原始字节
# 断言：两资源 ready 前 asset.status=partial；两资源 ready 后 =ready

# 4. 关键错误流：只传静态图不传视频
# 断言：asset.status 保持 partial，UI 显示"部分备份"态，不标记 ready

# 5. 还原流
curl -H "Authorization: Bearer $TOKEN" -H "Range: bytes=0-1023" \
  http://localhost:8080/api/v1/resources/1/content   # 断言 206 + Content-Range
# App 端用 PHAssetCreationRequest + addResource 写回，长按验证仍是实况

# 6. 校验报告
curl -H "Authorization: Bearer $TOKEN" http://localhost:8080/api/v1/stats
# 断言：总数/实况数/通过数/失败项齐全
```

## 13. 变更记录

| 日期 | 变更内容 | 原因 | 影响范围 |
|------|----------|------|----------|
| 2026-12-19 | v1.0 初始锁定 | 三文档经用户确认 + 交叉验证通过 | 全项目 |
| 2026-12-19 | 落档 ADR-011 免费 Apple ID 侧载 | 用户拍板 W5 | 分发层，附侧载指引 |
| 2026-12-19 | §5 补注 /health 运维端点 | §12 E2E 步骤 1 引用但 §5 清单未列，架构师细化时发现。/health 属运维健康检查非业务端点，补注消除歧义，不新增业务功能、不改变核心流程 | 仅 openapi.yaml 补注，业务端点 9 个不变 |
