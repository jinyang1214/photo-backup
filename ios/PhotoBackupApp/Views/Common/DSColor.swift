import SwiftUI

/// Design Token 收口（design-tokens.md 8.1）。
/// 唯一允许硬编码 hex 的地方是 Asset Catalog 的 AccentColor；这里全部走系统语义色。
enum DSColor {
    static let background = Color(uiColor: .systemBackground)
    static let surface = Color(uiColor: .secondarySystemBackground)
    static let surfaceWarm = Color(uiColor: .tertiarySystemBackground)
    static let fg = Color.primary
    static let fg2 = Color.secondary
    static let meta = Color(uiColor: .tertiaryLabel)
    static let border = Color(uiColor: .separator)
    static let borderSoft = Color(uiColor: .opaqueSeparator).opacity(0.35)
    static let accent = Color.accentColor
    static let accentOn = Color.white
    static let success = Color.green
    static let warn = Color.orange
    static let danger = Color.red
    static let info = Color.blue
    static let placeholder = Color(uiColor: .secondarySystemFill)

    // 七态权威色（UIUX.md 67-77 / design-tokens.md 2.3）
    static let stateDone = Color.green
    static let statePartial = Color.yellow
    static let stateUploading = Color.accentColor
    static let stateReady = Color.orange
    static let stateError = Color.red
    static let stateDeleted = Color.gray
    static let stateDetecting = Color.secondary
}

/// 布局 Token（design-tokens.md §4：4pt 网格，圆角 sm/md/lg/pill）。
/// 只收口尺寸，不引入新颜色；颜色仍全部走 DSColor 语义色。
enum DSRadius {
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let pill: CGFloat = 999
}

enum DSSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
}

extension View {
    /// 统一卡片表面：系统语义 surface 背景 + hairline 描边（§7 Hairline First，无默认阴影）。
    func dsCard(radius: CGFloat = DSRadius.md, fill: Color = DSColor.surface) -> some View {
        self
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(DSColor.borderSoft, lineWidth: 0.5)
            }
    }

    /// 图标容器：强调色低透明度柔光底，图标放进去形成视觉锚点（替代裸图标）。
    func dsIconChip(tint: Color, side: CGFloat = 40, radius: CGFloat = DSRadius.sm) -> some View {
        self
            .frame(width: side, height: side)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
