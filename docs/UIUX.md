# UIUX 设计方向 - 个人 iPhone 相册备份系统

> 阶段：Phase 1 调研产出（DESIGN.md 正稿留到 Phase 2 基于 PRD+架构产出）
> 作者：颜好看（UI/UX 设计师）
> 状态：待用户确认

---

## 一、设计寄存器 / 三轴刻度

- **设计寄存器**：Product（工具型 App，标杆是赢得熟悉感，不是独特性）
- **平台轴**：iOS 原生（SwiftUI 已锁定，架构师裁决；最低 iOS 16 / Swift 5.9+；Live Photo 用 UIViewRepresentable 包 PHLivePhotoView）。Flutter/RN 备选已作废。
- **三轴刻度**：DESIGN_VARIANCE=3（可预测网格）/ MOTION_INTENSITY=3（功能性动效150ms，无装饰动画）/ VISUAL_DENSITY=5（照片网格高密度，UI chrome 精简）
- **核心定位**：个人自用私密工具，非社交产品。UI 退到幕后，照片是主角。信任感来自"状态透明 + 零丢失可验证"，不来自视觉炫技。

## 二、竞品调研（5 款）

1. **Synology Photos**（架构与本项目最一致，最强参考）：时间线顶部常驻备份状态条、每张照片 6 态图标（侦测中/准备/备份中/已完成/不会备份/错误）、Focused Backup（充电+WiFi 加速）、支持 Live Photos 与 EXIF 查看编辑。
2. **Google Photos**：顶部备份状态机 + 点击看详情；对 Live Photo 明确说明"设备显示大小与备份大小不同"（信任设计，值得借鉴到原图校验）。
3. **Immich**：自托管，云图标进备份页、缩略图右下角云角标、深色时间线、完整支持 Live/RAW/原图。
4. **Ente**：端对端加密、经典 gallery 布局、备份文件夹选择、隐私聚焦。
5. **Apple Photos**：原生标杆，时间线分组、Live 徽章、系统深浅色与 Dynamic Type。

**行业共性结论**：① 备份状态必须在时间线顶部常驻且可下钻任务队列；② 单张照片须有独立状态标识且覆盖 6 态；③ Live Photo 与原图的"可见性证明"是信任核心。

## 三、对标品牌与设计语言

- **主对标**：Apple Photos（原生时间线结构）+ Synology Photos（备份状态体系）
- **次对标**：Immich（现代深色时间线）+ Linear（克制精准的工具美学）
- **风格方向**：Swiss Minimalism + iOS 26 原生平台语言（Liquid Glass 由系统组件自动适配，不自建玻璃拟态）
- **关键词**：克制 · 可信 · 内容优先 · 工具精密感
- **官方背书**：Apple WWDC26 原则"审慎用色，让内容大放异彩"——颜色用于控件/状态/层级，不抢照片。
- **反模式规避**：不做紫粉渐变、装饰性毛玻璃、空洞 Hero、emoji 图标、社交化装饰。

## 四、配色基调（完整 token 草案，Phase 2 落 CSS/JSON）

策略：中性色 70-90% + 单一强调色 ≤10% + 语义色 0-5%。每屏强调色 ≤2 处。跟随系统深浅色，两套都精致。

- **深色**（照片 App 主场景，near-black 让照片发光）：--bg #0B0C0E / --surface #16181C / --surface-warm #1C1E22 / --fg #F5F6F7 / --muted #8E9199 / --border rgba(255,255,255,0.08)
- **浅色**：--bg #F7F8FA / --surface #FFFFFF / --fg #16181C / --muted #6B7280 / --border #E5E7EB
- **强调色**：深青蓝 #0A7CFF（深底）/ #0062CC（浅底），仅作 Asset Catalog AccentColor 的 Any/Dark 待填参考值；代码中一律用 Color.accentColor / .tint 语义引用，零十六进制硬编码。可信克制、平台原生感、避开 Tailwind 默认靛蓝陷阱；用于主 CTA、选中 Tab、上传进行中。
- **语义色**（Apple 系统语义色，客户端使用语义色而非硬编码十六进制）：success 绿 / warn 橙 / danger 红 / info 蓝。doc 中标注的 #30D158 / #FF9F0A / #FF453A / #0A7CFF 仅为 token 参考值，实际实现走系统语义色以自动适配深浅色与无障碍。
- **状态色语义约定**：告警/异常优先黄橙（可恢复警告）而非红色；红色仅留给"校验失败/数据损坏"等严重错误。红黄并用会稀释告警含义，全程只用一种告警色。
- accent-on #FFFFFF。中性色带极微冷调，不用纯灰。

## 五、字体方案

- **主方案（iOS 原生）**：SF Pro Display（大标题）+ SF Pro Text（正文）+ SF Mono（EXIF 数值、容量、速度、哈希）；中文回退 PingFang SC。
- 全部用 Dynamic Type 系统文字样式，不硬编码 point size。
- 字距：大标题 -0.02em，正文 0，ALL CAPS 徽章 +0.06em。字重三级：400/510/590。
- **跨平台备选**：Inter + Noto Sans SC + JetBrains Mono（若架构师最终选 Flutter/RN——已由架构师确认为 SwiftUI，此备选不启用）。

## 六、图标库锁定（P0-1 合规）

- **锁定：SF Symbols**（Apple 官方矢量符号库，架构师已同步锁定，依赖已解决）。理由：SwiftUI 原生零依赖、6000+ 图标、与系统视觉完全一致、天然适配深色模式/Dynamic Type/Liquid Glass、App Store 审核友好。
- **尺寸**：16pt（行内辅助）/ 20pt（按钮内）/ 24pt（独立图标与 TabBar），全项目统一。
- **核心语义映射**：cloud.upload 备份中 / cloud.checkmark.fill 已完成 / cloud.slash 未备份 / exclamationmark.triangle.fill 错误 / clock 等待 / rectangle.stack 相簿 / calendar 时间线 / gearshape 设置 / livephoto 实况徽章 / arrow.down.to.line 下载原图 / info.circle EXIF / server.rack NAS / magnifyingglass 搜索 / checkmark.circle 批量选择。
- **绝对禁令**：全项目零 emoji 作功能图标；所有图标来自单一锁定库，不混用。

## 七、核心页面清单与设计要点

导航：底部 TabBar 4 项（照片/备份/相簿/设置）。一键批量备份在照片页顶部与备份页都有入口。

- **P1 照片时间线（默认主页）**：按日期分组规则照片网格（3-4 列跟随 Dynamic Type）、Large Title + 常驻备份状态条（可下钻任务队列）；缩略图右下角同步状态角标、Live 左上角 livephoto 徽章、原图标记；长按多选、下拉刷新、点按进详情；状态条有 loading/empty/error/success 完整态（另含"部分备份"第七态：实况照片必需资源只到齐一部分时不得显示全绿，须显性提示待补资源）；空状态引导连接 NAS + 一键备份。
- **备份状态机**：七态模型（Synology 6 态 + 第七态"部分备份"），与架构技术文档 9.5 节为前后端唯一契约，逐字对齐。客户端按优先级按序命中即停；全程用 SwiftUI 系统语义色 + SF Symbols，图标颜色给语义色名（.green/.orange/.red/.blue/.yellow/.gray/.secondary），不用硬编码十六进制，不用 emoji。

**七态权威映射表（按序命中即停；已修正设计原提案中"准备备份/备份中"两处 asset 状态错误）**：

| 优先级 | 用户可见状态 | 派生条件 | assets.status | resources 聚合 | SF Symbols 图标 | 语义色 |
|---|---|---|---|---|---|---|
| 1 | 错误（点击展开详情+重试） | 任一**必需**资源 failed（可选资源 failed 不冒泡） | 任意 | 含必需资源 failed | exclamationmark.triangle.fill | .red |
| 2 | 不会备份（重复/被排除） | asset 被软删或排除 | deleted | 任意 | minus.circle | .gray |
| 3 | 已完成（数秒后消失） | 必需资源全部 ready | ready | 全部 ready | cloud.checkmark.fill | .green |
| 4 | 部分备份（零丢失核心可视化） | asset.partial 且无资源 uploading | partial | 部分 ready、其余 pending/failed | photo.stack.badge.questionmark | .yellow |
| 5 | 备份中 | 任一资源 uploading 且 offset>0，无必需资源 failed | pending 或 partial | 含 uploading | cloud.upload | .blue（与 tint 一致） |
| 6 | 准备备份 | 已创建 tus 会话但 offset=0 | pending | 全部 pending | clock | .orange |
| 7 | 侦测中/未备份 | 服务端无此资产或刚登记未建会话 | pending | 全部 pending | cloud.slash | .secondary |

- **第七态 partial 的信任价值**：实况照片必需资源 = .photo + .pairedVideo 双资源，缺一即为 partial，禁止静默降级为静态图。点击详情展示资源级清单（"照片已传 / 视频未传"，数据来自 GET /api/v1/assets/{assetId}/resources），把"下载回来还是实况"变成用户可验证的界面证据。
- **资源分级与错误态边界（避免告警噪音）**：必需资源 = Live Photo 的 .photo + .pairedVideo / 普通照片 .photo / 视频 .video，MVP 还原依赖它们；可选资源 = fullSizePhoto / fullSizePairedVideo / adjustmentData / alternatePhoto，MVP 还原不用。仅**必需**资源 failed 才冒泡为资产级错误态（优先级1，.red）；可选资源 failed 不冒泡、不整条标红，避免无意义告警掩盖真正的零丢失风险。
- **详情面板资源清单的视觉分层**：资源级清单保留全部失败条目（含可选资源，供重试），但用次级样式区分：必需资源失败用 .red + exclamationmark.triangle.fill 主图标 + "必需·重试"文案；可选资源未传用 .secondary 文字 + 小角标 + "可选·可跳过"文案。同一面板内红色只出现在必需资源行，保持告警语义唯一。
- **P2 备份状态/任务队列（核心页）**：大号进度环/进度条（已备份 X/共 Y、已用/总量、速度、预计剩余）；进行中队列列表（缩略图+文件名+状态+进度）、失败项 .red 标记+重试；仅 WiFi 上传开关（MVP，不走蜂窝，需手动点一键备份）；Focused Backup 自动备份开关（设备充电且连 WiFi 时自动触发后台备份，属系统级/闲时自动备份，Phase 2 实现，MVP 不实现，界面可保留视觉位置但标注不可用/不展示）；七态齐全。MVP 无无条件后台自动上传（iOS 限制），备份由用户手动触发，避免用户预期交付不了的功能。
- **P3 相簿/智能相册**：相簿列表+智能分类（实况/视频/收藏/最近添加）、封面九宫格；用分组留白区分。
- **P4 照片详情（信任核心）**：大图查看、Live 可播放/暂停；EXIF 面板（时间/地点/设备/尺寸/格式/大小）；明确展示"本地原图/已备份原图"状态与一致性校验结果；主操作下载原图（保留 Live+EXIF）、次操作分享/删除（二次确认）。**视频资产口径（ADR-012）**：视频改用 AVKit 播放器预览（仅显示层，上传源不变），格式行显示 MOV/MP4、配对编号显示"不适用（独立视频）"、元数据校验行改为"拍摄时间与 QuickTime 元数据一致"，主操作文案改为"下载原视频（保留拍摄信息）"，底部提示"视频按原始字节还原，不重编码"。七态权威表与语义色不变。
- **P5 批量下载/恢复**：多选→下载队列；完成提示"实况/EXIF/原图完整还原"；可暂停/恢复/重试；空间不足给具体容量。
- **P6 设置**：NAS 服务器（地址/端口/连接测试/状态）、备份范围（相册/仅 WiFi/原图画质/Live 完整备份）、存储与缓存、通知、关于；连接测试明确成功/失败反馈。
- **P0 首次连接/Onboarding（轻量）**：输入 NAS 地址+认证+连接测试→进照片页；克制，可跳过。

## 八、P0 合规自检（全部通过）

- 零 emoji 作功能图标：通过（SF Symbols 16/20/24pt）
- 无紫粉渐变/装饰毛玻璃：通过
- 无空洞文案/千篇一律 Hero：通过（首页即用户照片墙）
- 所有颜色走 Design Token：通过
- 字体三层系统 + Dynamic Type：通过
- 可访问性（Dynamic Type/系统语义色/Reduced Motion/44pt 触控）：通过
- 核心组件覆盖 9 态：通过
