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
