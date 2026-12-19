# Design Tokens - 个人 iPhone 相册备份系统

> 版本：1.0.0 | 2026-12-19 | 设计师：颜好看 (UI/UX)
> 依据：SPEC.md v1.0（唯一契约）+ UIUX.md v1.0 + PRD v2.1 + architecture 9.5
> 平台：iOS 16+ / SwiftUI 原生 + UIKit 桥接；图标库唯一 SF Symbols
> 机器可读版本：`docs/design-tokens.json`（前端 import 引用）

---

## 0. 使用铁律（P0）

1. **颜色全部走 Token**：客户端一律用 SwiftUI 系统语义色（`Color.green`/`.orange`/`.red`/`Color.accentColor` 等），JSON 里的 hex 仅为 Asset Catalog 待填参考值与文档对照，**禁止在视图代码中硬编码十六进制**（`#fff`/`#000` 例外）。
2. **零 emoji 作功能图标**：所有图标来自 SF Symbols，尺寸仅 16/20/24pt。
3. **无紫粉渐变、无自建毛玻璃**：Liquid Glass 由系统组件自动适配。
4. **主题跟随系统**：深浅两套都精致，用系统语义色自动切换，不手写两套色值分支。
5. **Dynamic Type**：所有文本走系统文字样式，不写死 point size。

---

## 1. Token 分层（四层架构）

```
C-extension（七态角标/资源分级等品牌专属）
   → B-slot（fg-2/surface-warm/meta 等别名）
      → A2（语义色 success/warn/danger + spacing/radius/motion）
         → A1-identity（neutral 基底 + accent + 字体族）
```

- **A1-identity**：`color.primitive.neutral` + `color.primitive.accent` + `font.family`
- **A2**：`color.semantic` + `space` + `radius` + `motion` + `elevation`
- **B-slot**：`fg2` / `meta` / `surfaceWarm` / `borderSoft`（均指向系统语义）
- **C-extension**：`color.stateColors`（七态权威色）/ `font.dynamicTypeStyle.dataMono`

---

## 2. 颜色 Token

### 2.1 A1 基底（Asset Catalog / token 参考值，非视图硬编码源）

| Token | 参考值 | 用途 |
|---|---|---|
| `neutral.ink900` | #0B0C0E | 深色主背景 near-black，让照片发光 |
| `neutral.ink800` | #16181C | 深色卡片表面 |
| `neutral.ink700` | #1C1E22 | 深色三级表面 |
| `neutral.ink100` | #F5F6F7 | 深色主前景 |
| `neutral.ink050` | #8E9199 | 深色次级前景（极微冷调，非纯灰） |
| `neutral.paper100` | #F7F8FA | 浅色主背景 |
| `neutral.paper000` | #FFFFFF | 浅色卡片表面 / accent-on |
| `neutral.paper900` | #16181C | 浅色主前景 |
| `neutral.paper600` | #6B7280 | 浅色次级前景 |
| `accent.blue500` | #0A7CFF | 强调色 Dark，AccentColor Dark 待填 |
| `accent.blue600` | #0062CC | 强调色 Any（浅底加深），AccentColor Any 待填 |

### 2.2 A2/B 语义色（客户端唯一使用层）

| Token | SwiftUI 表达 | 深浅适配 | 用途 |
|---|---|---|---|
| `background` | `Color(uiColor: .systemBackground)` | 自动 | 页面背景 |
| `surface` | `Color(uiColor: .secondarySystemBackground)` | 自动 | 卡片/容器 |
| `surfaceWarm` | `Color(uiColor: .tertiarySystemBackground)` | 自动 | 三级表面 |
| `fg` | `Color.primary` | 自动 | 主文本 |
| `fg2` | `Color.secondary` | 自动 | 次级文本 |
| `meta` | `Color.tertiary` | 自动 | 元数据 |
| `border` | `Color(uiColor: .separator)` | 自动 | 分隔线 |
| `borderSoft` | `Color(uiColor: .opaqueSeparator).opacity(0.35)` | 自动 | 行内软分隔 |
| `accent` | `Color.accentColor` | Asset Catalog | 主 CTA/选中 Tab/进行中；每屏 ≤2 处 |
| `accentOn` | `Color.white` | - | 强调色背景前景 |
| `success` | `Color.green` | 自动 | 成功/已完成 |
| `warn` | `Color.orange` | 自动 | 可恢复告警（告警优先色） |
| `danger` | `Color.red` | 自动 | 严重错误/校验失败（仅必需资源 failed） |
| `info` | `Color.blue` | 自动 | 信息/进行中 |
| `gridPlaceholder` | `Color(uiColor: .secondarySystemFill)` | 自动 | 照片加载骨架 |

**告警色纪律**：告警优先用橙（可恢复），红色仅留给"校验失败/数据损坏/必需资源失败"。同一面板内红色语义唯一，红黄不并用于同级告警。

### 2.3 C-extension 七态角标权威色

> 逐字对齐 UIUX.md 第 67-77 行与 technical-research.md 9.5，前端不得改动。客户端按优先级按序命中即停。

| 优先级 | 用户可见状态 | 派生条件 | assets.status | resources 聚合 | SF Symbols | 语义色 |
|---|---|---|---|---|---|---|
| 1 | 错误（点击展开详情+重试） | 任一**必需**资源 failed（可选资源 failed 不冒泡） | 任意 | 含必需资源 failed | exclamationmark.triangle.fill | .red |
| 2 | 不会备份（重复/被排除） | asset 被软删或排除 | deleted | 任意 | minus.circle | .gray |
| 3 | 已完成（数秒后消失） | 必需资源全部 ready | ready | 全部 ready | cloud.checkmark.fill | .green |
| 4 | 部分备份（零丢失核心可视化） | asset.partial 且无资源 uploading | partial | 部分 ready、其余 pending/failed | photo.stack.badge.questionmark | .yellow |
| 5 | 备份中 | 任一资源 uploading 且 offset>0，无必需资源 failed | pending 或 partial | 含 uploading | cloud.upload | .blue（与 tint 一致） |
| 6 | 准备备份 | 已创建 tus 会话但 offset=0 | pending | 全部 pending | clock | .orange |
| 7 | 侦测中/未备份 | 服务端无此资产或刚登记未建会话 | pending | 全部 pending | cloud.slash | .secondary |

**资源分级与错误态边界**：必需资源 = Live Photo 的 .photo + .pairedVideo / 普通照片 .photo / 视频 .video（MVP 还原依赖）；可选资源 = fullSizePhoto / fullSizePairedVideo / adjustmentData / alternatePhoto（MVP 还原不用）。仅必需资源 failed 冒泡为资产级错误态；可选资源 failed 不冒泡、不整条标红。

---

## 3. 字体 Token

| Token | SwiftUI 样式 | 用途 |
|---|---|---|
| `largeTitle` | `.font(.largeTitle)` | 页面主标题 |
| `title2` | `.font(.title2)` | 分节标题 |
| `headline` | `.font(.headline)` | 强调/小标题（.semibold） |
| `body` | `.font(.body)` | 正文 |
| `callout` | `.font(.callout)` | 次级正文 |
| `footnote` | `.font(.footnote)` | 辅助信息 |
| `caption` | `.font(.caption)` | 徽章/元数据 |
| `dataMono` | `.font(.system(.footnote, design: .monospaced)).monospacedDigit()` | EXIF/容量/速度/哈希 |

- 字体族：display = SF Pro Display（标题）/ body = SF Pro Text（正文）/ mono = SF Mono（数据）；中文回退 PingFang SC。
- 字重三级：400 正文 / 510 小标题 / 590 大标题。
- 字距：大标题 -0.02em，正文 0，ALL CAPS 徽章 +0.06em（SwiftUI 用 `.kerning()`）。
- **全部 Dynamic Type**，禁止硬编码 point size；照片网格列数随系统字号降级（见第 8 节）。

---

## 4. 间距 / 圆角 Token

- 间距基准 **4pt 网格**：4 / 8 / 12 / 16 / 20 / 24 / 32 / 40 / 48pt。
- 圆角：sm 4pt（Badge）/ md 8pt（按钮、输入框）/ lg 12pt（卡片、弹窗）/ pill 9999pt（状态条、胶囊）。
- 触摸目标：≥44×44pt，间距 ≥8pt。

---

## 5. 图标 Token

- 库：SF Symbols（唯一），尺寸 inline 16pt / button 20pt / standalone 24pt。
- 核心语义映射见 JSON `icon.semantic`；七态角标见第 2.3 节。
- 零 emoji；图标必须配 VoiceOver `accessibilityLabel`。

---

## 6. 动效 Token

| 场景 | 时长 | 说明 |
|---|---|---|
| 即时反馈（按下/开关） | 100ms | easeOut |
| 状态确认/选中 | 150ms | 收敛基准 |
| UI 进入/Toast/进度环 | 250ms | easeOut |
| 跨屏/模态 | 350ms | easeInOut |

- 缓动统一 easeOutQuart；禁止 bounce / elastic；退场比入场快约 25%。
- **Reduced Motion**：响应 `accessibilityReduceMotion`，开启时位移动画改淡入淡出，进度动效降为静态数值。
- 功能性动效优先，无装饰动画（MOTION_INTENSITY=3）。

---

## 7. 深度 / 主题

- **Hairline First**：1px 分隔线优先，卡片无默认阴影。
- **Liquid Glass** 由 iOS 系统标准组件（NavigationStack / TabBar / toolbar）自动适配，不自建毛玻璃。
- 主题跟随系统：`Color(uiColor:)` 与系统语义色自动适配 light/dark；无需手写两套分支。

---

## 8. SwiftUI 实现片段（可直接落地）

### 8.1 语义色扩展（把 Token 收口到一处）

```swift
import SwiftUI

enum DSColor {
    static let background = Color(uiColor: .systemBackground)
    static let surface    = Color(uiColor: .secondarySystemBackground)
    static let surfaceWarm= Color(uiColor: .tertiarySystemBackground)
    static let fg         = Color.primary
    static let fg2        = Color.secondary
    static let meta       = Color.tertiary
    static let border     = Color(uiColor: .separator)
    static let accent     = Color.accentColor        // Asset Catalog AccentColor
    static let success    = Color.green
    static let warn       = Color.orange
    static let danger     = Color.red
    static let info       = Color.blue
    static let placeholder= Color(uiColor: .secondarySystemFill)
    // 七态专用
    static let stateDone      = Color.green
    static let statePartial   = Color.yellow
    static let stateUploading = Color.accentColor
    static let stateReady     = Color.orange
    static let stateError     = Color.red
    static let stateDeleted   = Color.gray
    static let stateDetecting = Color.secondary
}
```

### 8.2 Asset Catalog 待填项（唯一允许出现 hex 的地方）

```
AccentColor.colorset
  Any  → #0062CC   (浅底强调)
  Dark → #0A7CFF   (深底强调)
```

### 8.3 七态角标组件（形状+颜色+文案三通道，禁仅靠颜色）

```swift
struct StatusBadge: View {
    enum State7 {
        case error, notBackedUp, done, partial, uploading, ready, detecting
    }
    let state: State7
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var symbol: String {
        switch state {
        case .error:       return "exclamationmark.triangle.fill"
        case .notBackedUp: return "minus.circle"
        case .done:        return "cloud.checkmark.fill"
        case .partial:     return "photo.stack.badge.questionmark"
        case .uploading:   return "cloud.upload"
        case .ready:       return "clock"
        case .detecting:   return "cloud.slash"
        }
    }
    private var tint: Color {
        switch state {
        case .error:       return DSColor.stateError
        case .notBackedUp: return DSColor.stateDeleted
        case .done:        return DSColor.stateDone
        case .partial:     return DSColor.statePartial
        case .uploading:   return DSColor.stateUploading
        case .ready:       return DSColor.stateReady
        case .detecting:   return DSColor.stateDetecting
        }
    }
    private var label: String {
        switch state {
        case .error:       return "备份错误，点击重试"
        case .notBackedUp: return "不会备份"
        case .done:        return "已备份"
        case .partial:     return "部分备份，照片已传、视频未传"
        case .uploading:   return "备份中"
        case .ready:       return "准备备份"
        case .detecting:   return "侦测中，未备份"
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16))          // inline 16pt
            .foregroundStyle(tint)
            .accessibilityLabel(label)         // VoiceOver 不靠颜色
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: state)
    }
}
```

### 8.4 动态网格（Dynamic Type 自适应列数）

```swift
struct PhotoGrid: View {
    @ScaledMetric(relativeTo: .body) private var minTile: CGFloat = 96

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(assets) { asset in
                PhotoTile(asset: asset)
                    .aspectRatio(1, contentMode: .fill)
            }
        }
    }
}
// minTile 用 @ScaledMetric 随系统字号放大 → 字号越大列数自动减少，避免缩略图过小
```

---

## 9. 无障碍规范（audit 阶段验证，设计时内置）

- **对比度**：正文 ≥4.5:1，UI 组件 ≥3:1；系统语义色自动适配深浅与增强对比。
- **Dynamic Type**：所有文本走系统文字样式；网格用 `@ScaledMetric` 自适应列数；大字号下不截断关键信息。
- **触摸目标**：≥44×44pt，间距 ≥8pt；小图标用 padding 扩大命中区。
- **Reduced Motion**：见第 6 节。
- **不靠颜色单一传达**：七态角标 = SF Symbols 形状 + 语义色 + VoiceOver 文案三通道。
- **VoiceOver**：资源级清单每行须有独立 `accessibilityLabel`（如"必需资源，视频未传，点按重试"）。

---

## 10. Token 清单统计

| 分类 | 数量（含 value 的叶子 Token） |
|---|---|
| color.primitive（基底/强调/语义参考） | 13 |
| color.semantic（含七态专用） | 20 |
| color.stateColors（七态权威） | 14 |
| font（family/style/weight/tracking） | 19 |
| space | 9 |
| radius | 4 |
| icon（size + semantic） | 17 |
| motion | 5 |
| elevation / touchTarget | 3 |
| **合计（叶子 Token，脚本统计）** | **78** |

> 详细机器可读定义见 `docs/design-tokens.json`。七态权威映射与 UIUX.md / 架构 9.5 逐字一致，任何改动须三方同步。
