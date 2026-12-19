-- 个人 iPhone 相册备份系统 - 初始迁移
-- 来源：docs/architecture/database.md §5（可建表版），逐字一致
-- 执行：首次启动由 internal/db 读取并一次性执行；PRAGMA user_version 记录版本

PRAGMA journal_mode=WAL;
PRAGMA foreign_keys=ON;
PRAGMA busy_timeout=5000;

CREATE TABLE IF NOT EXISTS devices (
  id             TEXT PRIMARY KEY,
  pair_code_hash TEXT NOT NULL,
  name           TEXT NOT NULL,
  token_hash     TEXT NOT NULL UNIQUE,
  created_at     TEXT NOT NULL,
  last_seen_at   TEXT
);

CREATE TABLE IF NOT EXISTS assets (
  id                 TEXT PRIMARY KEY,
  device_id          TEXT NOT NULL REFERENCES devices(id),
  local_identifier   TEXT NOT NULL,
  status             TEXT NOT NULL DEFAULT 'pending'
                     CHECK(status IN ('pending','partial','ready','deleted')),
  creation_date      TEXT,
  location           TEXT,
  exif_json          TEXT,
  content_identifier TEXT,
  is_live            INTEGER NOT NULL DEFAULT 0 CHECK(is_live IN (0,1)),
  sha256             TEXT,
  updated_at         TEXT NOT NULL,
  UNIQUE(device_id, local_identifier)
);
CREATE INDEX IF NOT EXISTS idx_assets_status  ON assets(status);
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
CREATE INDEX IF NOT EXISTS idx_resources_sha    ON resources(sha256);
CREATE INDEX IF NOT EXISTS idx_resources_status ON resources(status);
CREATE INDEX IF NOT EXISTS idx_resources_asset  ON resources(asset_id);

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
