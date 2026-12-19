# 决策日志 - 个人 iPhone 相册备份系统

> 项目总监维护。记录每个 Phase 的关键决策、原因与影响。
> 格式：[时间] Phase N - 决策 - 原因 - 影响

---

## Phase 0 需求澄清

[14:45] Phase 0 - 判定为标准路径（全 8 人专家团） - 需求含原生 iOS App + NAS 服务端 + 大容量文件存储 + 设备鉴权，非纯静态/迷你项目 - 影响：走完整 6 Phase 流程

[14:45] Phase 0 - 客户端选专用 iPhone App、部署选家里 NAS、规模 50-500GB、方式选一键批量备份 - 用户拍板 - 影响：架构师据此锁定 SwiftUI 原生 + 成品 NAS Docker + tus 断点续传

[14:45] Phase 0 - 把"纯网页无法完整保留实况照片"作为核心技术矛盾前置告知 - 实况照片 = 静态图 + MOV + 配对编号，Safari 只给静态图 - 影响：用户选择专用 App 而非纯网页，核心链路可行

## Phase 1 调研与三文档

[14:50] Phase 1 - 采纳架构师"原始字节透传"路线 - 配对编号写在文件字节里（MakerNote 键17 / QuickTime content.identifier），字节无损则配对自动成立，重编码必损画质与 EXIF - 影响：写入 Spec 质量红线，禁止解码再编码

[14:50] Phase 1 - 客户端锁定 SwiftUI 原生 + UIKit 桥接 - 80% 风险在 Photos framework，跨端方案（Flutter/RN）全要写原生桥接零收益 - 影响：图标库锁定 SF Symbols，字体锁定 SF Pro + Dynamic Type

[14:50] Phase 1 - 服务端锁定 Go 单二进制 + SQLite + 成品 NAS Docker - 静态编译镜像极小、NAS 友好、io.Copy/Range 原生 - 影响：与用户已有 FastAPI/Vue 技术栈无关，按项目实际选型

[14:50] Phase 1 - 外网访问锁定 Tailscale - 零开放端口、点到点加密、零配置 - 影响：不直暴 NAS 端口，符合数据自主定位

[14:50] Phase 1 - 如实采纳 7 条技术不可行警告 W1-W7 - 宁可把丑话说在前，也不让用户几个月后发现被骗 - 影响：PRD v2 删除"锁屏后台全量备份"承诺，F5 自动备份移到 Phase 2，首备限局域网

[14:55] Phase 1 - 交叉验证通过，三文档提交用户确认 - PRD 功能↔架构 API↔设计 Token 全部对齐，设计师对标品牌与 PM 竞品分析吻合 - 影响：进入唯一交互点

[14:56] Phase 1 - 备份状态从六态升级为七态（新增 partial） - 实况照片只传静态图时独立显示"部分备份"，是零丢失硬指标的核心可视化点 - 影响：四方文档逐字对齐，写入 Spec 验收 AC-09

[14:56] Phase 1 - 错误态口径收窄为"仅必需资源 failed 冒泡" - 可选资源失败整条标红会产生告警噪音，让用户习惯性忽略红色、反而掩盖真正的配对缺失 - 影响：写入 AC-10 与 database.md 硬规则

[14:56] Phase 1 - Focused Backup 划入 Phase 2 - 其语义是充电+WiFi 自动触发后台备份，正是 W2 移出的功能，画进 MVP 会让用户预期交付不了的东西 - 影响：MVP 备份由用户手动触发

## Phase 1.5 Spec 与决策

[15:00] Phase 1.5 - 生成 Spec 契约 docs/SPEC.md（13 章） - 规格即契约，之后所有开发以 Spec 为唯一依据 - 影响：锁定范围/功能/API/页面/Token/验收标准

[15:00] Phase 1.5 - W5 签名方案裁定为免费 Apple ID 侧载 - 用户拍板，0 成本，接受 7 天重签 - 影响：落档 ADR-011 + OPEN-DECISIONS.md，交付包需附重签操作指引

[15:00] Phase 1.5 - /health 端点不一致裁定为"补注 §5，不新增业务功能" - §12 E2E 引用但 §5 未列，属运维端点 - 影响：仅更新 Spec 变更记录，9 个业务端点不变

## Phase 2 设计细化

[15:02] Phase 2 - 设计系统 78 个叶子 Token、10 顶层分类全部 Token 化 - 颜色走 SwiftUI 语义色收口，Asset Catalog AccentColor 是全项目唯一允许 hex 处 - 影响：视图代码零硬编码色值，P0-3 通过

[15:02] Phase 2 - 资产创建折叠进资源登记端点 - Spec §5 无 POST /assets 但 E2E 要用，幂等键 device_id+local_identifier - 影响：9 端点不变，避免新增端点走变更流程

## Phase 3 并行开发

[15:10] Phase 3 - 如实标注 Windows 环境限制（无 Go / 无 Xcode / 无真机 / 无 NAS） - 不谎报编译与测试通过 - 影响：全体成员改为静态自检 + 目标环境验证清单，QA 交付"测试资产"而非"通过报告"

[15:20] Phase 3 - 后端新增资源登记可选元数据字段（localIdentifier/isLive/creationDate/location/exifJson/contentIdentifier） - 锁定的 3 字段无写入 EXIF/MakerNote 配对字段的入口，而 AC-01/02 必须用到 - 影响：客户端需传全，否则校验报告缺项

[15:25] Phase 3 - isLive 保守默认改为客户端显式传值 - 后端 *bool 指针语义下，静态照片未传 isLive 会被当 Live Photo 处理导致永久 partial - 影响：客户端 TransferService 每次登记显式传 isLive

[15:28] Phase 3 - 客户端双侧读取 MakerNote17 与 QuickTime identifier 并纯函数比对 - 单侧读取会把"静态图 UUID A + 无关视频 UUID B"错配当作同一 UUID 上报，服务端 409 兜底失效，属静默失效 - 影响：在任何登记前拦截错配，比 409 打断更早

[15:28] Phase 3 - 服务端补 contentIdentifier 一致性硬校验（409） - 同一 assetId 两次登记传入不同配对编号，防止"图+无关视频"被误当作一张 Live Photo - 影响：与客户端双侧比对形成双保险

[15:30] Phase 3 - 编辑态配对 UUID 变化导致的 409 裁定为按预期拒绝、不提供纠偏 - 非破坏性编辑不改原片字节，配对变了就是真错配；纠偏等于允许同 assetId 悄悄换配对对象，违反零丢失红线 - 影响：客户端按资产记 lastError 继续批量

[15:30] Phase 3 - 三轮契约对齐全部只改夹具/helper/文档层，测试断言一行未删未弱化未 skip - 反作弊纪律 - 影响：AC 14/14 覆盖不变，零真实 skip/xfail

## Phase 4 质量门禁

[15:32] Phase 4 - 诊断式打回 QA：AC-13 扫描器漏检假绿 - 禁用字面量 "PHImageManager.requestImage" 匹配不到真实调用 `PHImageManager.default().requestImage(`，声称的零命中是漏检 - 影响：要求按"上传源"语义区分链路与显示层，显示层 PHImageManager 显式 allowlist

[15:32] Phase 4 - 诊断式打回 QA：tests/backend/transaction_test.go 319 行超单文件上限 - 后端镜像版已拆分，源头版未拆 - 影响：要求按同样拆法拆出 helpers，断言 112 不变

[15:32] Phase 4 - 判定运维只产出部署资产、不执行实际部署 - 目标 NAS 在用户家里且本环境无 Docker；产出配置/文档不构成"进入部署"的门禁违反 - 影响：部署与实测全部列为交付后的用户操作清单
