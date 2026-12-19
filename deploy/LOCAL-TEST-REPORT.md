# Windows 本机实测报告

日期：2026-12-19
环境：Windows 10 (MINGW64 Git Bash)，无 Xcode、无 Docker、无真机、无 NAS。
性质：**真实编译、真实运行、真实 HTTP 验收的结果**，不是静态审查推演。此前交付文档中的「未实测」结论在本报告中按实际执行结果更新。

---

## 1. 本机环境准备

| 项 | 处理 |
|---|---|
| Go 工具链 | 从阿里云镜像下载 go1.22.12.windows-amd64.zip，解压到项目内 `.local-tools/go/`，不改系统 PATH，不需要管理员权限 |
| 依赖拉取 | `GOPROXY=https://goproxy.cn,direct`，`GOSUMDB=sum.golang.google.cn`，`CGO_ENABLED=0`（modernc.org/sqlite 纯 Go 无 CGO） |
| go.sum | `go mod tidy` 生成 131 行，仓库此前不含此文件 |
| jq | 本机无 jq，编写 `.local-tools/bin/jq` Python 兼容层，仅适配 verify.sh 用到的 6 种表达式与 `-e` 退出码语义，不改脚本任何断言 |
| 服务 | `go build -o bin/server.exe ./cmd/server`（17 MB 单二进制），`LISTEN_ADDR=127.0.0.1:8080`，`PAIR_CODE=482913`，仅本机回环监听 |
| 数据 | 运行时数据在 `server/data/`，验收产物在 `verify-artifacts/`，均由根目录 `.gitignore` 排除 |

---

## 2. 实测结果（全部真实执行）

| 验证项 | 命令 | 结果 |
|---|---|---|
| 格式门禁 | `gofmt -l .` | 输出为空，通过 |
| 静态分析 | `go vet ./...` | exit 0 |
| 编译 | `go build ./...` | exit 0 |
| 单元测试 | `go test ./... -count=1` | 全 ok：contracttest 5.101s、internal/models、internal/services |
| 端到端验收 | `tests/e2e/verify.sh` | PASS=39 FAIL=0（原 30 条 + 视频资产专项 9 条，见 §8） |
| 部署自检 | `deploy/VERIFY-DEPLOY.sh` | RESULT PASS，PASS=5 SKIP=1（注入 TOKEN 主动跳过配对，属预期） |

E2E 脚本真实覆盖：健康检查、设备配对、登记实况双资源、tus PATCH 分片上传原始字节、complete 后仍为 partial 且不降级静态图、错误 checksum 返回 42200、Range 206 / 416 / 304、ETag 加双引号、stats 六字段、未认证 401、不存在资产 404、tus HEAD 带 Upload-Offset 与 no-store。

部署自检额外覆盖：tus OPTIONS 返回 204 与 tus 2.0 能力头、注入已 ready 资源后的 Range 206 断言。

结论：**服务端零丢失链路（原始字节 tus 上传、SHA-256 复算、partial 汇总、Range 分段下载）在本机 HTTP 层已实测通过；视频资产走同一链路的实测证据见 §8。**

---

## 3. 实测发现并修复的真实缺陷

以下均为编译或运行真实暴露的问题，不是静态推演。每条都已修复并复跑验证。

| 编号 | 缺陷 | 性质 | 修复 |
|---|---|---|---|
| D1 | 15 个 Go 文件 `gofmt -l` 不合规 | 门禁 | 全量 `gofmt -w`，纯空白变更 |
| D2 | `middleware/auth.go:33` 调 `GetByTokenHash` 少传 `db.Querier` | 编译失败 | 中间件增参数、routes.Deps 增 DB 字段、server 装配注入 database，共 4 文件，分层不变 |
| D3 | `services/complete_service.go:101` 调 `Promote` 多传 context | 编译失败 | 去掉 ctx 实参，Promote 本就不接受 context |
| D4 | contracttest 3 处编译错误（`e1`、`r3` 未使用，stats_test.go 未用 import） | 测试资产编译失败 | 未使用变量改 `_`、删未用 import；`server/contracttest/` 与 `tests/backend/` 两版同步，断言未删未弱化 |
| D5 | `services/range.go` 把 `end >= total` 判为 416 | 实现错误 | 按 RFC 9110 与 openapi 语义把 end 收敛到 total-1，只有 start 越界才 416 |
| D6 | `repositories/asset_repo.go` 缺失必需资源的 pending 占位快照漏 `IsRequired: true` | **零丢失红线** | 补上标记。原实现会让「只传静态图、缺 MOV」被判 ready，与该文件自身注释「保证 required_total=2，永远不判 ready」相反 |
| D7 | `status_test.go` 期望值参数 b 串为 76 位，被测输入为 64 位 | 夹具错误 | 期望值参数改为 64 位，按 Spec 独立算法计算；两版同步 |
| D8 | `helpers_http_test.go` Range 夹具仅 74 字节，用例断言需要 1024 字节区间 | 夹具错误 | 固定为 2048 字节确定性内容；两版同步 |
| D9 | `tests/e2e/verify.sh` complete 前未 tus PATCH，服务端 offset=0 返回 409 | 脚本夹具错误，且与其自身注释矛盾 | 新增步骤 3b：生成真实字节、按 sha256sum 登记、tus PATCH 到权威 offset、再 complete；步骤 8 改用未被 complete 删除的 video 会话做 HEAD。仅增 1 条断言，原有断言一字未改 |

其中 D6 是本次实测最有价值的收获：它正是「实况照片只备份了静态图却显示已完成」这一核心风险的真实实现漏洞，静态审查阶段的多轮契约对齐都没能发现。

---

## 4. 生产就绪档位更新

此前 QA 记分卡结论为「未达 Bronze（实测未执行，不予评级达标）」。本次实测后：

- 测试与回归维度：已有本机真实编译、静态分析、单测、E2E、部署自检证据，该维度具备实测基础。
- 契约维度：openapi 端点、错误码、tus、Range 的行为已由 E2E 与部署自检实测覆盖。
- 其余维度（安全部分项、无障碍、性能、可观测、发布安全）仍缺实测。
- 客户端编译、真机验证、NAS 部署、Tailscale 外网链路仍完全未实测。

因此**总档仍不达 Silver，上线门禁仍不满足**，但「服务端完全未实测」这一状态已解除。不得据此宣称整体上线就绪。

---

## 5. 仍须在目标环境执行（本环境未实测）

1. GitHub Actions macOS runner 编译 iOS 客户端并跑 `xcodebuild test`（见 `deploy/CLOUD-BUILD-GUIDE.md`）。
2. 爱思助手用免费 Apple ID 签名安装 IPA、证书信任、7 天重签。
3. 真机 Live Photo 长按往返验证（AC-01/02），含动态、声音、拍摄时间与 GPS 比对。
4. NAS 上 `docker compose up -d --build`、`VERIFY-DEPLOY.sh`、Tailscale 外网下载。
5. 首次 50-500GB 局域网全量备份、断点续传、性能指标（吞吐、10 万项增量扫描）。
6. 每日备份、每月恢复演练、blob 完整性校验、镜像 tag 回退演练。
7. 局域网 HTTPS 反向代理（当前未落地，属安全维度补救项）。

---

## 6. 复现命令

在 Git Bash 中，从项目根目录执行：

```bash
cd server
GO="../.local-tools/go/bin/go.exe"
export GOPROXY="https://goproxy.cn,direct"
export GOSUMDB="sum.golang.google.cn"
export CGO_ENABLED=0

"$GO" mod tidy
../.local-tools/go/bin/gofmt.exe -l .
"$GO" vet ./...
"$GO" build ./...
"$GO" test ./... -count=1

"$GO" build -o bin/server.exe ./cmd/server
PAIR_CODE=482913 LISTEN_ADDR=127.0.0.1:8080 ./bin/server.exe
```

另开一个终端（项目根目录）：

```bash
export PATH="$PWD/.local-tools/bin:$PATH"
BASE_URL="http://127.0.0.1:8080/api/v1" PAIR_CODE=482913 ./tests/e2e/verify.sh

TOKEN=$(printf '%s' "$(cat verify-artifacts/02-pair.json)" | jq -r '.data.token // empty')
RID=$(printf '%s' "$(cat verify-artifacts/03a-register-photo.json)" | jq -r '.data.resource.id // empty')
BASE_URL="http://127.0.0.1:8080/api/v1" TOKEN="$TOKEN" RANGE_RESOURCE_ID="$RID" ./deploy/VERIFY-DEPLOY.sh
```

配对码为一次性，第二个脚本必须注入 TOKEN 或重启服务换新码。

---

## 7. 纪律说明

- 全程未删除、未弱化、未 skip 任何测试断言；对测试资产的修改均为夹具、期望值计算、未使用变量与前置步骤层。
- E2E 脚本断言数由 22 增至 23（新增 tus PATCH 前置断言），属增强。
- `jq` 兼容层是环境适配，不参与断言判定逻辑。
- 本报告只陈述已真实执行的命令与输出；未执行项在第 5 节逐条列明。

---

## 8. 视频资产扩展实测（ADR-012，2026-12-19 追加）

用户澄清关注点为「视频能不能上传备份」。盘点确认视频上传链路本就存在（枚举含视频、`PhotoExporter` 有 `.video` 分支、服务端类型无关），但缺少实测证据且下载还原/展示层是断点。本次按「服务端底层零改动」原则补齐：

| 改动面 | 文件 |
|--------|------|
| 实测证据 | `tests/e2e/verify.sh` 步骤 9（`VIDEO-01~09`） |
| 还原 | `PhotoRestorer.swift` 新增 `restoreVideo(_:)`；`DetailViewModel.downloadOriginal()` 按资源类型分派 |
| 展示 | `LivePhotoView.swift` 新增 `VideoPreviewView`；`DetailView.swift`、`PhotoTile.swift`、`AlbumsViewModel.swift`、`AppState.swift`、`AlbumsView.swift`、`TimelineView.swift` |
| 元数据 | `MetadataReader.swift` 增加只读 QuickTime 元数据提取；`computeIntegrity` 视频口径 |
| 文档/测试 | `docs/decisions/ADR-012.md`、`tests/COVERAGE.md` §7、`BackupStateTests.swift` +4 条、`MetadataReaderTests.swift` +2 条 |

**真实执行结果**（服务用独立数据目录 `server/data/verify-video/` 启动，避免历史残留导致 403）：

```
go build -o bin/server.exe ./cmd/server        → BUILD-OK
go test ./... -count=1                         → 全 ok
BASE_URL=http://127.0.0.1:8080/api/v1 ./tests/e2e/verify.sh → PASS=39 FAIL=0
```

新增 9 条断言逐一通过：`.video` 登记 201、`type=video`、`isRequired=true`、tus PATCH 204、complete 200、**单个 video 齐备即 `ready`（不误判 Live Photo 卡 partial）**、`isLive=false`、下载 200、下载字节 SHA-256 与原件一致（`0bcbbc9b…`）。

**边界**：以上为 HTTP 层实测；`PhotoRestorer.restoreVideo` 的真机 `PHAssetCreationRequest` 行为、AVKit 播放预览、Xcode 单测仍待目标环境执行，不得据此宣称客户端已实测通过。
