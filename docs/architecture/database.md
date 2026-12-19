# 数据库设计 - 个人 iPhone 相册备份系统（Phase 2 可建表版）

> 与 docs/SPEC.md 第 6 节表清单逐字一致。Phase 2 后端据此直接建表。
> 存储引擎：SQLite 3.x，WAL 模式，驱动 modernc.org/sqlite（纯 Go 无 CGO）。
> 数据文件必须放 NAS 的 SSD/本地卷，禁止放网络挂载（NFS/SMB），避免 SQLite 文件锁失效。
> 大文件 blob 不入库，按 SHA-256 落盘到 RAID 存储池：`blobs/<sha前2位>/<sha>.bin`。

## 1. ER 关系（ASCII）

```
devices 1 ──── * backup_sessions
   │
   └──── * assets * ──── * resources
                 ▲            │
                 │            │ 1
            (asset_id)         ▼
                        1 upload_sessions

feature_flags (独立)
```

卡片数：devices 1:N assets 1:N resources 1:1 upload_sessions（活跃会话期间）。

## 2. 表结构（与 SPEC §6 逐字一致）

### 2.1 devices（已配对设备）
SPEC §6 字段：id, pair_code_hash, name, token_hash, created_at

| 字段 | 类型 | 约束 | 说明 |
|---|---|---|---|
| id | TEXT | PK | 设备 ID（如 `d-8f3a2c1e`） |
| pair_code_hash | TEXT | NOT NULL | 一次性配对码的 SHA-256；配对成功后置 NULL 防重放 |
| name | TEXT | NOT NULL | 设备名（如 "我的 iPhone 15"） |
| token_hash | TEXT | NOT NULL UNIQUE | Bearer token 的 SHA-256；不存明文 |
| created_at | TEXT | NOT NULL | ISO8601 UTC |
| last_seen_at | TEXT | | 最后活跃（运维辅助，SPEC §6 未列但无害） |

索引：`UNIQUE(token_hash)`，配对查找走全表扫描（设备数=1，可接受）。

### 2.2 assets（资产级元数据）
SPEC §6 字段：id, device_id, local_identifier, status, creation_date, location, exif_json, content_identifier, is_live, sha256, updated_at

| 字段 | 类型 | 约束 | 说明 |
|---|---|---|---|
| id | TEXT | PK | 客户端生成 UUID（建议 PHAsset.localIdentifier 的确定性 UUID） |
| device_id | TEXT | NOT NULL FK→devices.id | 所属设备 |
| local_identifier | TEXT | NOT NULL | iOS PHAsset.localIdentifier（明文，仅本机与自有 NAS 可见） |
| status | TEXT | NOT NULL DEFAULT 'pending' CHECK IN ('pending','partial','ready','deleted') | 汇总态，由资源状态派生 |
| creation_date | TEXT | | 拍摄时间 ISO8601，来自 PHAsset.creationDate |
| location | TEXT | | JSON 字符串 `{"lat":..,"lng":..}`；来自 PHAsset.location |
| exif_json | TEXT | | EXIF/MakerNote/QuickTime 配对字段快照 JSON（F3 校验用） |
| content_identifier | TEXT | | 实况配对编号 UUID（MakerNote 键17 与 QuickTime content.identifier） |
| is_live | INTEGER | NOT NULL DEFAULT 0 CHECK IN (0,1) | 1=Live Photo，必需资源为 photo+pairedVideo |
| sha256 | TEXT | | 资产级摘要：必需资源 sha256 字典序拼接后再 SHA-256（全 ready 时写入） |
| updated_at | TEXT | NOT NULL | ISO8601 UTC |

索引：`UNIQUE(device_id, local_identifier)`（幂等键），`idx_assets_status(status)`，`idx_assets_updated(updated_at)`（增量游标）。

### 2.3 resources（底层资源，Live Photo 为两行）
SPEC §6 字段：id, asset_id, type, size, sha256, status, offset, storage_path, is_required

| 字段 | 类型 | 约束 | 说明 |
|---|---|---|---|
| id | TEXT | PK | 资源 ID（如 `r-video-01`） |
| asset_id | TEXT | NOT NULL FK→assets.id | 所属资产 |
| type | TEXT | NOT NULL CHECK IN (...) | photo/pairedVideo/video/alternatePhoto/audio/fullSizePhoto/fullSizePairedVideo/adjustmentData |
| size | INTEGER | NOT NULL CHECK(size>0) | 字节数（int64，支持 >4GB） |
| sha256 | TEXT | NOT NULL CHECK(length(sha256)=64) | 内容寻址与校验；重复 sha 秒传去重 |
| status | TEXT | NOT NULL DEFAULT 'pending' CHECK IN ('pending','uploading','ready','failed') | 单资源态 |
| offset | INTEGER | NOT NULL DEFAULT 0 | 已上传字节偏移，断点续传与 partial 判定用 |
| storage_path | TEXT | | blob 相对路径；ready 后必填 |
| is_required | INTEGER | NOT NULL CHECK IN (0,1) | 1=必需（photo/pairedVideo/video），0=可选（其余） |

索引：`UNIQUE(asset_id, type)`（登记幂等键），`idx_resources_sha(sha256)`（秒传查找），`idx_resources_status(status)`，`idx_resources_asset(asset_id)`。

### 2.4 upload_sessions（tus 会话）
SPEC §6 字段：id, resource_id, tus_id, offset, expires_at

| 字段 | 类型 | 约束 | 说明 |
|---|---|---|---|
| id | TEXT | PK | |
| resource_id | TEXT | NOT NULL FK→resources.id | 对应资源 |
| tus_id | TEXT | NOT NULL UNIQUE | tus 会话 URL 尾段 |
| offset | INTEGER | NOT NULL DEFAULT 0 | 服务端权威 offset（HEAD 返回此值） |
| expires_at | TEXT | NOT NULL | ISO8601 UTC；定时清理过期会话 |

索引：`UNIQUE(tus_id)`，`idx_upload_expires(expires_at)`。

### 2.5 backup_sessions（备份批次）
SPEC §6 字段：id, device_id, started_at, finished_at, item_count, success_count, failed_count, size_bytes

| 字段 | 类型 | 约束 | 说明 |
|---|---|---|---|
| id | TEXT | PK | |
| device_id | TEXT | NOT NULL FK→devices.id | |
| started_at | TEXT | NOT NULL | ISO8601 UTC |
| finished_at | TEXT | | 未完成为 NULL |
| item_count | INTEGER | NOT NULL DEFAULT 0 | 本批次处理资产数 |
| success_count | INTEGER | NOT NULL DEFAULT 0 | 成功数 |
| failed_count | INTEGER | NOT NULL DEFAULT 0 | 失败数 |
| size_bytes | INTEGER | NOT NULL DEFAULT 0 | 本批次上传字节数 |

### 2.6 feature_flags（灰度开关，MVP 预留）
SPEC §6 字段：key, value, enabled

| 字段 | 类型 | 约束 | 说明 |
|---|---|---|---|
| key | TEXT | PK | 如 `background_upload` |
| value | TEXT | NOT NULL DEFAULT '{}' | JSON 配置（rollouts 等） |
| enabled | INTEGER | NOT NULL DEFAULT 0 CHECK IN (0,1) | 全局开关 |

## 3. 状态语义与派生规则（七态唯一契约）

服务端 assets.status 只给四态（pending/partial/ready/deleted）；UI 七态由客户端按 technical-research.md §9.5 优先级派生，服务端不产生"七态"字段。

- 必需资源：Live Photo = `.photo` + `.pairedVideo`；普通照片 = `.photo`；视频 = `.video`。
- `assets.status=ready` 当且仅当：所有 `is_required=1` 的资源均 `status=ready`。
- 至少一个必需资源 ready 但未全齐 → `partial`；一个都没有 → `pending`。
- 禁止：任一必需资源未 ready 时标 ready；缺配对视频时静默降级为静态图。
- 错误态口径（AC-10）：仅必需资源 failed 冒泡为资产级错误；可选资源 failed 只记录在 resources 表与详情清单，不改 assets.status 为错误（四态里没有 error，错误由客户端按 §9.5 优先级 1 派生）。

## 4. 原子提交事务边界（确保 partial 态正确）

### 4.1 资源登记（POST /assets/{assetId}/resources）
单事务，`BEGIN IMMEDIATE`（WAL 下串行化写者，避免并发登记竞态）：
```
BEGIN IMMEDIATE;
  -- 1. 资产不存在则隐式创建（SPEC §5 无 POST /assets）
  INSERT OR IGNORE INTO assets(id, device_id, local_identifier, status, is_live, updated_at)
    VALUES(:assetId, :deviceId, :localIdentifier, 'pending', :isLive, :now);
  -- 2. 幂等登记资源
  INSERT OR IGNORE INTO resources(id, asset_id, type, size, sha256, status, offset, is_required)
    VALUES(:resourceId, :assetId, :type, :size, :sha, 'pending', 0, :isRequired);
  -- 3. 创建 tus 会话（若非秒传）
  INSERT INTO upload_sessions(id, resource_id, tus_id, offset, expires_at) VALUES(...);
COMMIT;
```
任何一步失败 → ROLLBACK，不留下半登记资产。

### 4.2 上传完成（PATCH /resources/{resourceId}/complete）— 核心
```
BEGIN IMMEDIATE;
  -- 1. 锁读资源
  SELECT asset_id, size, sha256, status, is_required FROM resources WHERE id=:rid;
  IF status == 'ready' AND sha256 == :checksum:  -- 幂等
      COMMIT; RETURN current_asset;
  -- 2. 校验：uploadedSize 与 size 一致、checksum 与 sha256 一致
  IF :uploadedSize != size OR :checksum != sha256:
      UPDATE resources SET status='failed', updated_at=:now WHERE id=:rid;
      COMMIT; RETURN 42200;
  -- 3. blob 落盘确认后，提交资源为 ready
  UPDATE resources SET status='ready', offset=size, storage_path=:path, updated_at=:now WHERE id=:rid;
  -- 4. 在同一事务内按必需资源重算汇总态（禁止跨事务，否则出现 ready 假象）
  required_total  = SELECT COUNT(*) FROM resources WHERE asset_id=:aid AND is_required=1;
  required_ready  = SELECT COUNT(*) FROM resources WHERE asset_id=:aid AND is_required=1 AND status='ready';
  IF required_ready == required_total AND required_total > 0:
      asset_sha = sha256(concat(sorted(required_resources.sha256)));
      UPDATE assets SET status='ready', sha256=:asset_sha, updated_at=:now WHERE id=:aid;
  ELSE:
      UPDATE assets SET status='partial', updated_at=:now WHERE id=:aid;  -- 含至少一个 ready；否则 pending 由登记时保持
  -- 5. 清理会话
  DELETE FROM upload_sessions WHERE resource_id=:rid;
COMMIT;
RETURN SELECT * FROM assets WHERE id=:aid;  -- 响应新汇总态
```
关键：步骤 3/4/5 在同一 `BEGIN IMMEDIATE...COMMIT` 内；不允许"先标资源 ready、稍后异步算汇总态"——那会让客户端在两个事务之间读到 ready 假象。

### 4.3 tus PATCH 追加分片
```
BEGIN IMMEDIATE;
  SELECT offset, size FROM upload_sessions WHERE tus_id=:tid;
  IF :clientOffset != offset: ROLLBACK; RETURN 409;  -- 必须重新 HEAD 对齐
  IF offset + len(:chunk) > size: ROLLBACK; RETURN 413;
  append(:chunk) TO blob staging file at :offset;
  UPDATE upload_sessions SET offset=offset+len(:chunk) WHERE tus_id=:tid;
  UPDATE resources SET status='uploading', offset=offset+len(:chunk) WHERE id=:resourceId;
COMMIT;
RETURN 204 + Upload-Offset;
```
注意：分片追加只写 staging 文件，不入库 blob；complete 校验通过后才原子 rename 到 `blobs/<sha前2>/<sha>.bin`。

## 5. 完整迁移脚本 schema/001_init.sql

```sql
PRAGMA journal_mode=WAL;
PRAGMA foreign_keys=ON;
PRAGMA busy_timeout=5000;

CREATE TABLE IF NOT EXISTS devices (
  id            TEXT PRIMARY KEY,
  pair_code_hash TEXT NOT NULL,
  name          TEXT NOT NULL,
  token_hash    TEXT NOT NULL UNIQUE,
  created_at    TEXT NOT NULL,
  last_seen_at  TEXT
);

CREATE TABLE IF NOT EXISTS assets (
  id                TEXT PRIMARY KEY,
  device_id         TEXT NOT NULL REFERENCES devices(id),
  local_identifier  TEXT NOT NULL,
  status            TEXT NOT NULL DEFAULT 'pending'
                    CHECK(status IN ('pending','partial','ready','deleted')),
  creation_date     TEXT,
  location          TEXT,
  exif_json         TEXT,
  content_identifier TEXT,
  is_live           INTEGER NOT NULL DEFAULT 0 CHECK(is_live IN (0,1)),
  sha256            TEXT,
  updated_at        TEXT NOT NULL,
  UNIQUE(device_id, local_identifier)
);
CREATE INDEX IF NOT EXISTS idx_assets_status ON assets(status);
CREATE INDEX IF NOT EXISTS idx_assets_updated ON assets(updated_at);

CREATE TABLE IF NOT EXISTS resources (
  id           TEXT PRIMARY KEY,
  asset_id     TEXT NOT NULL REFERENCES assets(id),
  type         TEXT NOT NULL CHECK(type IN
               ('photo','pairedVideo','video','alternatePhoto','audio',
                'fullSizePhoto','fullSizePairedVideo','adjustmentData')),
  size         INTEGER NOT NULL CHECK(size > 0),
  sha256       TEXT NOT NULL CHECK(length(sha256) = 64),
  status       TEXT NOT NULL DEFAULT 'pending'
               CHECK(status IN ('pending','uploading','ready','failed')),
  offset       INTEGER NOT NULL DEFAULT 0,
  storage_path TEXT,
  is_required  INTEGER NOT NULL CHECK(is_required IN (0,1)),
  UNIQUE(asset_id, type)
);
CREATE INDEX IF NOT EXISTS idx_resources_sha ON resources(sha256);
CREATE INDEX IF NOT EXISTS idx_resources_status ON resources(status);
CREATE INDEX IF NOT EXISTS idx_resources_asset ON resources(asset_id);

CREATE TABLE IF NOT EXISTS upload_sessions (
  id          TEXT PRIMARY KEY,
  resource_id TEXT NOT NULL REFERENCES resources(id),
  tus_id      TEXT NOT NULL UNIQUE,
  offset      INTEGER NOT NULL DEFAULT 0,
  expires_at  TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_upload_expires ON upload_sessions(expires_at);

CREATE TABLE IF NOT EXISTS backup_sessions (
  id            TEXT PRIMARY KEY,
  device_id     TEXT NOT NULL REFERENCES devices(id),
  started_at    TEXT NOT NULL,
  finished_at   TEXT,
  item_count    INTEGER NOT NULL DEFAULT 0,
  success_count INTEGER NOT NULL DEFAULT 0,
  failed_count  INTEGER NOT NULL DEFAULT 0,
  size_bytes    INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_backup_device ON backup_sessions(device_id);

CREATE TABLE IF NOT EXISTS feature_flags (
  key     TEXT PRIMARY KEY,
  value   TEXT NOT NULL DEFAULT '{}',
  enabled INTEGER NOT NULL DEFAULT 0 CHECK(enabled IN (0,1))
);

PRAGMA user_version = 1;
```

## 6. 迁移方案
- 首次启动执行 `001_init.sql`，用 `PRAGMA user_version` 记录版本。
- 后续变更按 `002_xxx.sql` 递增，禁止运行时改结构不记版本。
- 迁移必须在单事务内执行；失败回滚到旧 user_version。
- 禁止破坏性迁移（删列/改类型）；如需变更采用"加新列→双写→回填→切读→弃旧列"五步。

## 7. 与 openapi.yaml 字段对照
| API 字段 | 表字段 | 说明 |
|---|---|---|
| Asset.localIdentifier | assets.local_identifier | 明文 |
| Asset.status | assets.status | 四态 |
| Asset.isLive | assets.is_live | 0/1→bool |
| Asset.contentIdentifier | assets.content_identifier | |
| Asset.exifJson | assets.exif_json | |
| Asset.sha256 | assets.sha256 | 资产级摘要 |
| Resource.size | resources.size | 非 size_bytes |
| Resource.offset | resources.offset | |
| Resource.isRequired | resources.is_required | 0/1→bool |
| RegisterResult.uploadUrl | upload_sessions.tus_id | 拼 `/api/v1/uploads/<tus_id>` |
