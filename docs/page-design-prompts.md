# 页面设计提示词 - 个人 iPhone 相册备份系统

> 版本：1.0.0 | 2026-12-19 | 设计师：颜好看 (UI/UX)
> 依据：SPEC.md v1.0（唯一契约）+ UIUX.md v1.0 + design-tokens.json/md
> 用途：前端/SwiftUI 实现每个页面的布局、组件、状态、无障碍的直接输入
> 通用铁律：颜色走 DSColor Token；图标仅 SF Symbols（16/20/24pt，零 emoji）；文本走 Dynamic Type；触摸 ≥44×44pt

---

## 全局约定（所有页面共享）

- **主题**：跟随系统深浅色，用 `DSColor.*` 系统语义色，不手写两套分支。
- **导航**：TabView 4 项（照片 / 备份 / 相簿 / 设置），TabBar 图标 SF Symbols 24pt + caption 文字；选中态用 `Color.accentColor`。
- **状态条**：P1/P2 顶部常驻备份状态条，点击下钻 P2 任务队列；状态取自 POST /assets 汇总。
- **七态角标**：统一用 `StatusBadge`（见 design-tokens.md 8.3），七态权威映射逐字对齐 UIUX.md 第 67-77 行，不得改动。角标位于缩略图右下角，Live 徽章 `livephoto` 位于左上角，原图/编辑态标记位于左下角。
- **五态覆盖**：每个列表/状态组件都要有 Loading（骨架）/ Empty（引导+CTA）/ Error（原因+重试）/ Populated / Edge（超长文本截断、超大数量）。
- **动效**：仅功能性，150ms 收敛； Reduced Motion 开启时位移改淡入淡出。

---

## P0 首次连接 / Onboarding（首次启动）

- **路由**：首次启动，无配对 token 时呈现；对应 API `POST /auth/pair`。
- **布局**：NavigationStack 单页，垂直居中偏上；大标题 `largeTitle`"连接你的 NAS"；副标题 `body`"照片只存在你自己的设备里"。两个输入区块 + 一个主 CTA，无多页向导。
  - NAS 地址输入：`TextField`（URL 键盘，自动大写关闭），label "NAS 地址或 Tailscale 主机名"，helper "例如 192.168.1.10:8080 或 nas.tailnet.ts.net"。
  - 配对码输入：`SecureField` 或数字键盘 `TextField`，label "配对码"，helper "在 NAS 服务端获取 6 位配对码"。
  - 主 CTA：`Button("连接", action: pair)`，`.buttonStyle(.borderedProminent)`，accent 背景 + accentOn 文字，44pt 高。
- **组件清单**：Large Title、两个 Form Field（label+input+helper）、主按钮、连接状态指示、错误横幅。
- **状态**：
  - Loading：按钮内 ProgressView + 禁用重复提交（防双提交）；文案"正在连接…"。
  - Error：字段下方就近显示具体原因（"连接超时，请检查地址与网络" / "配对码错误"），不只在顶部；配 retry。
  - Success：短暂绿色勾 `checkmark.circle.fill`（DSColor.success）+ 自动进入 P1。
  - Empty：首次进入 helper 引导填地址；"在哪里获取配对码？"可展开说明（渐进披露）。
- **SF Symbols**：`server.rack`（NAS 标识，24pt）/ `checkmark.circle.fill`（成功）/ `exclamationmark.triangle.fill`（错误）/ `questionmark.circle`（帮助）。
- **无障碍**：每个输入框有明确 label（不用 placeholder 当 label）；错误用 `.accessibilityAddTraits(.isAlert)` 播报；键盘 Return 提交；Dynamic Type 大字号下输入框高度自适应。
- **边界**：地址含非法字符、配对码非 6 位时即时校验；无网络时明确提示而非转圈。

---

## P1 照片时间线（默认主页 / Tab 照片）

- **路由**：TabView 第一项默认页；对应 API `GET /assets`（增量）。
- **布局**：NavigationStack + Large Title"照片"（滚动时塌缩为内联）；顶部常驻备份状态条（sticky，点击进 P2）；下方按日期分组的 `LazyVGrid` 照片网格，列数用 `@ScaledMetric` 自适应（默认 3-4 列，字号越大列越少）；每组 section header 显示日期（`title2`）+ 该日照片数（`caption` + DSColor.meta）。
- **组件清单**：
  - 备份状态条：胶囊（radius pill），左侧状态图标+文案（如"12 张待备份"），右侧 `chevron.right`；accent 仅用于可点击提示，每屏 ≤2 处。
  - 照片格子：缩略图（`aspectRatio(1,.fill)` + `clipped()`），右下角七态 `StatusBadge`，左上角 `livephoto` 徽章，左下角编辑态标记（若有）。
  - 多选：长按进入，`navigationBarItems` 变"取消 / 全选 / 备份或下载"。
- **七态角标位置**：每格右下角 16pt `StatusBadge`；状态取自 assets.status + resources 聚合，按优先级按序命中即停（见全局约定）。**部分备份态必须显示 .yellow + photo.stack.badge.questionmark，禁止全绿**。
- **状态**：
  - Loading：网格骨架 `DSColor.placeholder` 圆角方块 + 状态条 shimmer（Reduced Motion 时静态）。
  - Empty：插画式 SF Symbol（`photo.stack` 大图标，非装饰性空态）+ 文案"还没有照片，连接 NAS 后开始备份" + CTA"一键备份"。
  - Error：状态条显示 `exclamationmark.triangle.fill` + "同步失败，点击重试"。
  - Populated：正常网格。
  - Edge：超长日期/文件名截断；照片数 >10 万时分页加载（`nextCursor`）；有限照片权限时顶部横幅"仅备份了部分照片" + 跳转设置入口（AC-12）。
- **交互**：点按进 P4 详情；长按多选 → 批量备份/下载；下拉刷新；状态条点击进 P2。
- **SF Symbols**：`calendar`（时间线）/ `photo.stack`（空态）/ `chevron.right`（下钻）/ `livephoto`（Live 徽章）/ 七态角标集合。
- **无障碍**：格子 `accessibilityLabel` 含日期 + 状态（如"2025年春，部分备份"）；网格支持 VoiceOver 焦点顺序；44pt 命中区（缩略图本身够大）；Dynamic Type 下列数降级。

---

## P2 备份状态 / 任务队列（Tab 备份 / 核心页）

- **路由**：TabView 第二项；状态条下钻也到此页；对应 API `GET /stats` + `GET /assets`。
- **布局**：NavigationStack + Large Title"备份"。上部进度区（大号进度环 `Gauge` 或进度条：已备份 X / 共 Y、已用/总量、当前速度、预计剩余，数字用 dataMono）；中部控制区（一键备份主按钮 + 仅 WiFi 开关）；下部队列列表（缩略图 + 文件名 + 七态角标 + 进度/重试）。
- **组件清单**：进度环、统计数字组（4 项，dataMono）、主 CTA"一键备份"/"暂停"/"继续"、仅 WiFi Toggle、队列 List、失败重试按钮、校验报告入口。
- **七态角标位置**：队列每行右侧 16pt StatusBadge；失败项 .red 角标 + 行尾"重试"按钮。
- **状态**：
  - Loading：进度环起始动画 + 队列骨架行。
  - Empty："暂无备份任务" + 引导"回到照片页一键备份"。
  - Error：失败项 .red + 具体错误（"校验失败：SHA-256 不匹配"）+ 一键重传；NAS 不可达时顶部错误横幅 + 诊断信息。
  - Populated：正常队列与进度。
  - Edge：超大队列（500GB/10 万项）虚拟化列表、分批进度；七态齐全。
- **开关范围（重要）**：
  - 仅 WiFi 上传开关：**MVP 功能**（不走蜂窝，但需手动点一键备份）。
  - Focused Backup 自动备份开关：**Phase 2，MVP 不实现**（设备充电且连 WiFi 时自动触发后台备份，属系统级/闲时自动备份）。界面可保留视觉位置但标注不可用/不展示；MVP 无无条件后台自动上传（iOS 限制），备份由用户手动触发，避免用户预期交付不了的功能。
- **SF Symbols**：`cloud.upload`（进行中）/ `arrow.triangle.2.circlepath`（重试）/ `wifi`（仅 WiFi）/ `chart.bar`（校验报告）/ `bolt`（Focused Backup，Phase 2 标注）。
- **无障碍**：进度环 `accessibilityLabel` 播报"已备份 X 张，共 Y 张，速度 Z"；Toggle 有明确label与当前值播报；重试按钮命名具体（"重试 3 张失败照片"而非"重试"）；Reduced Motion 时进度环不旋转。

---

## P3 相簿 / 智能相册（Tab 相簿）

- **路由**：TabView 第三项；对应 API `GET /assets`（按 is_live/creation_date 等分类）。
- **布局**：NavigationStack + Large Title"相簿"；顶部智能分类横排 chips（实况 / 视频 / 最近添加），可横向滚动；下方相簿列表：每行封面九宫格（3×3 小缩略图拼贴）+ 相簿名（headline）+ 数量（caption, meta）+ `chevron.right`。
- **组件清单**：分类 chips（选中使用 accent tint）、封面九宫格拼贴、相簿行、分组留白。
- **七态角标位置**：相簿封面格沿用 P1 规则（右下角状态角标），但封面格角标缩小或不显以避免九宫格过密（设计裁量：封面只看内容，状态进详情）。
- **状态**：
  - Loading：封面格 placeholder 拼贴骨架。
  - Empty："还没有相簿，导入照片后自动生成"。
  - Error：分类加载失败提示 + 重试。
  - Populated：正常列表。
  - Edge：相簿名超长截断（`.lineLimit(1)` + ellipsis）；数量 >9999 缩写（"1.2万"）。
- **SF Symbols**：`rectangle.stack`（相簿）/ `livephoto`（实况分类）/ `video`（视频分类）/ `clock`（最近添加）/ `chevron.right`。
- **无障碍**：每个相簿行 `accessibilityLabel`"实况照片，128 张"；分类 chips 用 `.accessibilityAddTraits(.isSelected)` 标示选中；Dynamic Type 大字号下 chips 换行而非截断。

---

## P4 照片详情（信任核心页 / 时间线点按进入）

- **路由**：P1 点按格子 push 进入；对应 API `GET /assets/{id}` + `GET /assets/{id}/resources`。
- **布局**：NavigationStack 详情页，纵向滚动：
  1. 顶部大图查看区（占屏高约 45%）：Live Photo 用 `UIViewRepresentable` 包 `PHLivePhotoView`，右上角播放/暂停徽章按钮；双击缩放、捏合缩放。
  2. 校验结果三要素卡（核心，见下）。
  3. EXIF 面板（可展开 DisclosureGroup）：拍摄时间 / 地点 / 设备 / 尺寸 / 格式 / 文件大小，数值用 `dataMono` 等宽对齐。
  4. 资源级清单（核心，见下）。
  5. 底部操作栏：主 CTA"下载原图"（accent 填充）+ 次操作"分享"/"删除"（删除二次确认 Alert）。
- **校验结果三要素（零丢失可验证，必须可见证据）**：一张卡片内三行，每行 = SF Symbol + 文案 + 结果徽章：
  - 实况：`livephoto` + "实况配对（HEIC+MOV 编号一致）" + .green `checkmark.circle.fill` "通过" / .red `xmark.circle.fill` "异常"。
  - EXIF：`info.circle` + "EXIF/MakerNote 逐字段一致" + 通过/异常徽章。
  - 原图：`arrow.down.to.line` + "原始字节 SHA-256 一致（未重编码）" + 通过/异常徽章。
  - 三要素全通过时卡片顶显示 `checkmark.circle.fill` + "零丢失校验通过"（DSColor.success）；任一异常时用 .danger 且不显示全绿。
- **资源级清单（分层视觉，逐字对齐 UIUX.md 第 81 行）**：数据来自 `GET /api/v1/assets/{assetId}/resources`，每行 = 资源类型 + 状态 + 重试入口：
  - 必需资源失败：DSColor.danger (.red) + `exclamationmark.triangle.fill` 主图标 + "必需·重试"文案 + 行尾重试按钮。
  - 必需资源成功：DSColor.success (.green) + `checkmark.circle.fill` + "必需·已备份"。
  - 可选资源未传/失败：DSColor.fg2 (.secondary) 文字 + 小角标 + "可选·可跳过"文案（供重试，但不冒泡资产级红色）。
  - **同一面板内红色只出现在必需资源行**，保持告警语义唯一。Live Photo 缺 .pairedVideo 时明确提示"不保证还原为实况"（AC-11）。
- **七态角标位置**：详情页顶部大图右上角显示该资产的 StatusBadge（较大，20pt），并展开文字状态说明。
- **状态**：
  - Loading：大图 placeholder + EXIF/清单骨架行。
  - Error：资源详情拉取失败提示 + 重试；校验失败三要素亮 .danger。
  - Populated：正常展示。
  - Edge：编辑态实况——明确提示"只还原原片、不还原编辑态"（AC-07）；无 EXIF 时显示"无 EXIF 信息"而非空白。
- **SF Symbols**：`livephoto`/`playpause.circle.fill`/`info.circle`/`arrow.down.to.line`/`square.and.arrow.up`（分享）/`trash`（删除）/`checkmark.circle.fill`/`xmark.circle.fill`/`exclamationmark.triangle.fill`。
- **无障碍**：大图为 Live Photo 提供"播放实况"按钮的文字标签；校验三要素每行 `accessibilityLabel`（如"实况配对校验通过"）；资源清单每行独立 label（如"必需资源，视频未传，点按重试"）；删除 Alert 明确破坏性后果；Dynamic Type 大字号下清单行纵向堆叠。

---

## P5 批量下载 / 恢复（多选触发）

- **路由**：P1/P3 多选后触发，或从 P4 单张下载；对应 API `GET /resources/{id}/content`（Range 下载）。
- **布局**：NavigationStack 模态 sheet 或 push 的下载队列页；顶部大标题"下载队列"+ 总数/总大小（dataMono）；列表每行 = 缩略图 + 文件名 + 下载进度条 + 状态角标；底部操作栏"暂停全部"/"继续"/"重试失败"。
- **组件清单**：队列 List、每行进度条（`ProgressView(value:)`）、状态角标、暂停/继续/重试按钮、完成提示 Toast、空间不足提示。
- **七态角标位置**：每行右侧 16pt StatusBadge（下载态复用上传七态语义：下载中=cloud.upload 蓝、完成=cloud.checkmark.fill 绿、失败=exclamationmark.triangle.fill 红；文案改"下载中/已下载/下载失败"）。
- **状态**：
  - Loading：进度条从 0 起步（Reduced Motion 静态数值）。
  - Empty：无下载任务引导"从照片页选择照片下载"。
  - Error：失败项 .red + "下载失败，点击重试"；断点续传恢复提示"已从第 N 片续传"（AC-03）。
  - Success：完成 Toast"实况 / EXIF / 原图完整还原"（AC-02），绿色勾。
  - Edge：本地空间不足——给出**具体可用容量**（"还需 2.4GB，当前可用 800MB"）+ 跳转系统存储设置；单文件 >4GB 进度条使用 64 位数值。
- **SF Symbols**：`arrow.down.to.line`（下载）/ `pause.circle.fill` / `play.circle.fill` / `arrow.triangle.2.circlepath`（重试）/ `internaldrive`（空间）。
- **无障碍**：每行 `accessibilityLabel`"照片名，下载中 45%"；进度变化不频繁播报（避免刷屏），完成/失败才播报；暂停/继续按钮状态可访问；44pt 命中区。

---

## P6 设置（Tab 设置）

- **路由**：TabView 第四项；无 API（本地配置 + Keychain 凭据）。
- **布局**：NavigationStack + Large Title"设置"，Grouped List 分组：
  - 服务器：NAS 地址 / 连接状态（.green"已连接"/.red"未连接"）/ 重新配对（跳 P0）/ 外网通道状态（Tailscale）。
  - 备份范围：选择相册（MVP 范围见 SPEC，"按相册/日期选择性备份"属 P1 锁定不做——标注不可用/不展示）、仅 WiFi 上传开关、原图画质（固定原图，不可降质——在线转码是技术红线）、Live 完整备份（固定开）。
  - 存储与缓存：缓存大小、清理缓存、本机占用。
  - 通知与关于：备份完成通知、版本、7 天重签指引（免费 Apple ID 侧载 ADR-011）、校验报告入口。
- **组件清单**：分组 List、Row（图标+标题+值+chevron）、Toggle、连接状态标签、重签指引卡。
- **七态角标位置**：设置页无照片角标；连接状态用圆点色（.green/.red）+ 文字双通道。
- **状态**：
  - Loading：连接测试时行内 ProgressView。
  - Error：连接失败行 .red + 具体原因（"无法连接 NAS，请检查地址与网络"）。
  - Populated：正常设置项。
  - Edge：Token 过期/7 天重签到期——顶部提示卡"证书即将过期，点此重签" + 操作指引（SPEC 第 10 节）。
- **范围铁律（避免画不做的功能）**：按相册/日期选择性备份、释放本机空间、端到端加密、后台自动备份均为 MVP 不做/Phase 2，设置页不得呈现为可用功能；可保留视觉位置但标注"暂未开放"或直接不展示。
- **SF Symbols**：`server.rack`/`wifi`/`externaldrive`/`bell`/`info.circle`/`key`/`calendar`/`slash.circle`（不可用标注）。
- **无障碍**：每组 Row 有 `accessibilityLabel`；Toggle 播报当前值；连接状态不靠颜色单一传达（圆点+文字）；不可用项用 `.accessibilityAddTraits` 标注；Dynamic Type 大字号下值换行不截断。

---

## 附：七态权威映射（逐字对齐，实现时不得改动）

| 优先级 | 用户可见状态 | 派生条件 | assets.status | resources 聚合 | SF Symbols | 语义色 |
|---|---|---|---|---|---|---|
| 1 | 错误（点击展开详情+重试） | 任一**必需**资源 failed（可选资源 failed 不冒泡） | 任意 | 含必需资源 failed | exclamationmark.triangle.fill | .red |
| 2 | 不会备份（重复/被排除） | asset 被软删或排除 | deleted | 任意 | minus.circle | .gray |
| 3 | 已完成（数秒后消失） | 必需资源全部 ready | ready | 全部 ready | cloud.checkmark.fill | .green |
| 4 | 部分备份（零丢失核心可视化） | asset.partial 且无资源 uploading | partial | 部分 ready、其余 pending/failed | photo.stack.badge.questionmark | .yellow |
| 5 | 备份中 | 任一资源 uploading 且 offset>0，无必需资源 failed | pending 或 partial | 含 uploading | cloud.upload | .blue（与 tint 一致） |
| 6 | 准备备份 | 已创建 tus 会话但 offset=0 | pending | 全部 pending | clock | .orange |
| 7 | 侦测中/未备份 | 服务端无此资产或刚登记未建会话 | pending | 全部 pending | cloud.slash | .secondary |

> 与 UIUX.md 第 67-77 行、technical-research.md 9.5 节逐字一致。任何改动须三方同步。
