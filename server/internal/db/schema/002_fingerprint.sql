-- 002：assets 增加本地指纹列（客户端 PHAsset.modificationDate + 尺寸/时长/资源类型摘要）
-- 用途：/api/v1/backup/plan 对账时识别「同一 localIdentifier 内容是否被编辑过」。
-- 纯新增可空列，不动既有数据与约束。
ALTER TABLE assets ADD COLUMN fingerprint TEXT;

PRAGMA user_version = 2;
