# 回滚与数据恢复

状态：操作步骤文档，不是已演练的记录。所有命令必须在用户自己的 NAS（或可访问 NAS 的开发机 bash）上执行。本资产的编写环境是 Windows，未连接 NAS、未运行 Docker，以下回滚、恢复、校验全部未实测，不得声称回滚成功或数据已恢复。

关联：deploy/README.md 第 4 至 6 节（部署、回滚摘要、备份策略）、deploy/VERIFY-DEPLOY.sh（自检）、docs/openapi.yaml（manifest 与 stats 契约）、server/internal/db/db.go（WAL 与迁移）、server/internal/storage/blob_store.go（内容寻址与 staging 提升）。

## 1. 回滚原则与触发条件

1. 镜像版本回退与数据恢复是两条独立路径。先判断数据有没有损，多数升级异常只需回退镜像，不要动 SQLite 与 blob。
2. 当前数据库只有 `server/internal/db/schema/001_init.sql`，`user_version=1`，没有破坏性迁移。已入库 blob 内容寻址且不再改写，所以纯代码回退不需要改数据格式。
3. `resources.storage_path` 指向 `blobs/<sha前2位>/<sha>.bin`，`upload_sessions` 指向 `blobs/staging/<tusId>.part`。staging 是临时状态，可丢弃；恢复后客户端 HEAD 得到 404 时按契约重新登记资源再续传。
4. 触发条件：升级后 healthcheck 持续不健康、`VERIFY-DEPLOY.sh` 硬断言失败、`/api/v1/stats` 的 assetCount 或 sizeBytes 与升级前明显不一致、complete 出现 42200 校验失败或 promote 失败、NAS 资源被服务挤占。
5. 任何写操作前先停服并做一次一致性备份，避免把可回退问题变成数据丢失。

## 2. 回退前先留痕（在 NAS 上执行）

```bash
cd /volume1/docker/photobackup/deploy
docker compose ps
docker images iphone-photo-backup
docker inspect --format '{{.Image}}' iphone-photo-backup
grep -E '^(IMAGE_TAG|PUID|PGID|NAS_SSD_DATA_PATH|NAS_RAID_BLOB_PATH)=' .env
curl -sS -H "Authorization: Bearer $TOKEN" http://127.0.0.1:8080/api/v1/stats > /volume1/docker/photobackup/backups/pre-rollback-stats.json
```

把镜像 TAG 或 digest、`.env` 里生效的 `IMAGE_TAG`、stats 的 assetCount 与 sizeBytes 记进部署记录，作为回退前后比对基线。`TOKEN` 来自 iPhone 配对后的 Keychain，或临时用一次性配对码重新换一个（会新增一条 devices 记录，不影响历史资产）。

## 3. 场景 A：镜像版本回退（数据未损）

1. 停服并做一致性备份（命令见 deploy/README.md 第 6 节的 `backup-daily.sh`，也可直接执行该脚本一次）。
2. 编辑 `deploy/.env`，把 `IMAGE_TAG` 改成上一个已验证版本，例如从 `1.0.1` 改回 `1.0.0`。旧 tag 镜像必须仍保留在 NAS 本地镜像库，不要提前执行 `docker image prune`。
3. 启动旧版本：

```bash
cd /volume1/docker/photobackup/deploy
docker compose up -d
```

不要加 `--build`，否则会按当前源码重新构建成新镜像，回退失效。若旧 tag 镜像已被清理，从备份的镜像 tar 导入：

```bash
docker load -i /volume1/docker/photobackup/backups/iphone-photo-backup-1.0.0.tar
docker images iphone-photo-backup
```

4. 验证：

```bash
docker compose ps
docker inspect --format '{{.State.Health.Status}}' iphone-photo-backup
curl -fsS http://127.0.0.1:8080/api/v1/health
TOKEN=<已有token> BASE_URL=http://127.0.0.1:8080/api/v1 ./VERIFY-DEPLOY.sh
curl -sS -H "Authorization: Bearer $TOKEN" http://127.0.0.1:8080/api/v1/stats
```

5. 比对 stats 的 assetCount、livePhotoCount、readyCount、sizeBytes 与第 2 节基线。任一值下降说明数据路径有问题，转入场景 B 与第 5 节完整性校验。
6. 回退成功后，在部署记录里写明触发原因、回退前后 tag、执行时间与验证输出。

## 4. 场景 B：SQLite 备份恢复

只在 DB 损坏、误删或 schema 不兼容时使用。SQLite 是 WAL 模式，主库 `backup.db` 与 `backup.db-wal`、`backup.db-shm` 必须来自同一备份目录，混用不同时间点的文件等于破坏数据。

1. 停服：

```bash
cd /volume1/docker/photobackup/deploy
docker compose stop backup
```

2. 先把当前目录另存，避免恢复动作覆盖可诊断的现场：

```bash
DBROOT=/volume1/docker/photobackup/db
cp -a "$DBROOT" /volume1/docker/photobackup/backups/db-before-restore-$(date +%Y%m%d_%H%M%S)
```

3. 选定备份目录（例如 `/volume1/docker/photobackup/backups/20261219_030000`），把三文件一次性拷回：

```bash
DEST=/volume1/docker/photobackup/backups/20261219_030000
for f in backup.db backup.db-wal backup.db-shm; do
  if [ -f "$DEST/db/$f" ]; then cp -a "$DEST/db/$f" "$DBROOT/"; fi
done
chown -R <PUID>:<PGID> "$DBROOT"
```

4. 完整性检查。NAS 上有 sqlite3 时：

```bash
sqlite3 "$DBROOT/backup.db" "PRAGMA integrity_check;"
# 期望输出 ok
```

NAS 无 sqlite3 时，不要在运行中的容器里装包（镜像刻意保持极小），用一次性容器只读挂载检查：

```bash
docker run --rm -v /volume1/docker/photobackup/db:/check:ro alpine:3.20 \
  sh -c 'apk add --no-cache sqlite >/dev/null && sqlite3 /check/backup.db "PRAGMA integrity_check;"'
```

该命令需要 NAS 能拉取 apk 包。若完全离线，改用功能校验：起服务后跑 `VERIFY-DEPLOY.sh`，并用 `/api/v1/manifest` 逐页导出清单确认资产与资源行可读，见第 5 节。

5. 用与备份同一时间点的 blob 分片恢复（方案 B 的 `cp -al` 硬链接分片目录，方案 A 的 NAS 快照整目录恢复）：

```bash
BLOBS=/volume1/docker/photobackup/blobs
for d in "$DEST"/blobs/[0-9a-f][0-9a-f]; do
  if [ -d "$d" ]; then cp -al "$d" "$BLOBS/"; fi
done
```

只恢复分片目录，不恢复 staging。DB 与 blob 必须来自同一备份目录，否则会出现 DB 引用了不存在的 blob。

6. 启动并验证：

```bash
docker compose start backup
docker inspect --format '{{.State.Health.Status}}' iphone-photo-backup
TOKEN=<已有token> BASE_URL=http://127.0.0.1:8080/api/v1 ./VERIFY-DEPLOY.sh
```

注意：旧备份里的 `devices` 表可能不含当前 iPhone 的 token，起服务后若 40100，重新用一次性配对码配对即可，历史资产按 `device_id` 归旧设备记录，不影响 blob 与 manifest。

## 5. blob 完整性校验

blob 文件名就是内容 SHA-256，因此校验不需要数据库参与：

```bash
BLOBS=/volume1/docker/photobackup/blobs
BAD=0
COUNT=0
for f in "$BLOBS"/[0-9a-f][0-9a-f]/*.bin; do
  [ -f "$f" ] || continue
  COUNT=$((COUNT + 1))
  GOT=$(sha256sum "$f" | awk '{print $1}')
  WANT=$(basename "$f" .bin)
  if [ "$GOT" != "$WANT" ]; then
    echo "MISMATCH $f got=$GOT want=$WANT"
    BAD=$((BAD + 1))
  fi
done
echo "CHECKED=$COUNT BAD=$BAD"
```

要求 `BAD=0`。NAS 无 `sha256sum` 时在开发机挂载同一目录执行，Mac 用 `shasum -a 256`。500GB 全量哈希耗时可能数小时，首次放在夜间，之后每月抽查。

DB 与 blob 的一致性交叉检查（在开发机执行，需 jq；manifest 分页要走到 nextCursor 为空）：

```bash
BASE=http://192.168.1.10:8080/api/v1
TOKEN=<已有token>
BLOBS=/volume1/docker/photobackup/blobs
CURSOR=""
: > /tmp/wanted.txt
while :; do
  URL="$BASE/manifest"
  if [ -n "$CURSOR" ]; then URL="$URL?since=$CURSOR"; fi
  R=$(curl -sS -H "Authorization: Bearer $TOKEN" "$URL")
  printf '%s' "$R" | jq -r '.data.items[].resources[] | select(.status=="ready") | .sha256' >> /tmp/wanted.txt
  CURSOR=$(printf '%s' "$R" | jq -r '.data.nextCursor // empty')
  if [ -z "$CURSOR" ]; then break; fi
done
sort -u /tmp/wanted.txt -o /tmp/wanted.txt
while read -r sha; do
  if [ ! -f "$BLOBS/${sha:0:2}/$sha.bin" ]; then echo "MISSING $sha"; fi
done < /tmp/wanted.txt
```

只检查 `status=="ready"` 的资源，因为 pending 与 uploading 的资源本就还没有最终 blob。输出 `MISSING` 的 sha 从备份的对应分片目录拷回即可，不要改数据库。若某 blob 哈希不符，恢复该文件，或让客户端对该资源重传，`complete` 时服务端会再算一次 SHA-256，不符返回 42200（openapi.yaml 校验失败契约）。

## 6. 恢复场景矩阵

| 场景 | 处理路径 |
|---|---|
| 升级后接口异常，stats 与基线一致 | 场景 A 镜像回退，不动数据 |
| DB 报错或 integrity_check 非 ok | 场景 B，DB 与 blob 取同一备份目录，再按场景 A 回退镜像 |
| 误删少量 blob | 第 5 节定位缺口，从备份硬链接分片目录 `cp` 回原路径 |
| blob 位衰减，哈希与文件名不符 | 从备份恢复该 `.bin`；无法恢复则客户端重传该资源 |
| staging 残留 `.part` 占空间 | 停服后清理 `blobs/staging/`，客户端 HEAD 得到 404 会重新登记资源续传 |
| NAS 整机迁移 | 停服拷 `db` 与 `blobs` 到新 NAS 同路径，改 `PUID`/`PGID`，用同一 `IMAGE_TAG` 起服务，跑 `VERIFY-DEPLOY.sh` 并比对 stats |
| iPhone 上 App 被删或签名过期 | 与 NAS 数据无关，按 SIDELOAD-GUIDE.md 重签并按需重新配对 |

## 7. 演练、保留期与检查清单

- 每日 3:00 执行 `backup-daily.sh`，保留 7 天；每月 1 次随机取一个备份目录做恢复演练（第 4 节步骤 4 的 integrity_check 加第 5 节抽查哈希），演练结果留痕。
- 镜像版本回退至少演练一次：起一个旧 tag、跑 `VERIFY-DEPLOY.sh`、比对 stats，再回当前版本。
- 检查清单：旧 tag 镜像仍在本地、备份目录可读、PUID/PGID 与目录属主一致、DB 三文件同备份、blob 与 DB 同备份、staging 未混入恢复、回退后 stats 与基线一致、`VERIFY-DEPLOY.sh` 无 FAIL 项。

## 8. 未实测清单

本环境未执行：镜像 tag 回退、docker load 导入、`PRAGMA integrity_check`、SQLite 三文件恢复、blob 硬链接恢复、`sha256sum` 全量校验、`/api/v1/manifest` 分页交叉检查、NAS 快照回滚、整机迁移、回滚与恢复演练。以上必须由用户在自己的 NAS 上执行并留存输出。
