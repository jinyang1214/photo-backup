import SwiftUI

/// 常驻备份状态条（P1/P2 顶部），点击下钻任务队列。
struct BackupStatusBar: View {
    let stats: StatsData?
    let errorMessage: String?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: DSSpacing.md) {
                Image(systemName: symbolName)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tint)
                    .dsIconChip(tint: tint, side: 40, radius: DSRadius.pill)
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(DSColor.fg)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(DSColor.fg2)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: DSSpacing.sm)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DSColor.fg2)
                    .frame(width: 26, height: 26)
                    .background(DSColor.background.opacity(0.6), in: Circle())
            }
            .padding(.horizontal, DSSpacing.md)
            .padding(.vertical, DSSpacing.sm + 2)
            .background(DSColor.surface, in: Capsule())
            .overlay {
                Capsule().strokeBorder(DSColor.borderSoft, lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .frame(minHeight: 56)
        .accessibilityLabel("备份状态，\(title)，点击查看详情")
    }

    private var symbolName: String {
        if errorMessage != nil { return "exclamationmark.triangle.fill" }
        guard let stats else { return "cloud.slash" }
        if stats.failedCount > 0 { return "exclamationmark.triangle.fill" }
        if stats.partialCount > 0 { return "photo.stack.badge.questionmark" }
        if stats.readyCount == stats.assetCount && stats.assetCount > 0 { return "cloud.checkmark.fill" }
        return "cloud.upload"
    }

    private var tint: Color {
        if errorMessage != nil || (stats?.failedCount ?? 0) > 0 { return DSColor.danger }
        if (stats?.partialCount ?? 0) > 0 { return DSColor.statePartial }
        return DSColor.accent
    }

    private var title: String {
        if let errorMessage { return "同步失败，点击重试" }
        guard let stats else { return "正在读取备份状态…" }
        if stats.failedCount > 0 { return "\(stats.failedCount) 项备份失败" }
        if stats.partialCount > 0 { return "\(stats.partialCount) 项部分备份" }
        let remaining = max(0, stats.assetCount - stats.readyCount)
        return remaining > 0 ? "\(remaining) 张待备份" : "全部已备份"
    }

    private var subtitle: String? {
        if let errorMessage { return errorMessage }
        guard let stats else { return nil }
        return "已备份 \(stats.readyCount) / 共 \(stats.assetCount) 张"
    }
}

/// 五态通用：空态 / 错误态。
struct StatePlaceholder: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: DSSpacing.md) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(DSColor.accent)
                .dsIconChip(tint: DSColor.accent, side: 84, radius: DSRadius.lg)
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(DSColor.fg)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(DSColor.fg2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.callout.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, DSSpacing.sm)
            }
        }
        .padding(DSSpacing.xl)
        .frame(maxWidth: .infinity)
    }
}

/// 有限照片权限横幅（AC-12）。
struct LimitedAccessBanner: View {
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(spacing: DSSpacing.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(DSColor.warn)
                .dsIconChip(tint: DSColor.warn, side: 36)
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text("仅备份了部分照片")
                    .font(.callout.weight(.semibold))
                Text("当前为有限照片权限，请授予所有照片以保证完整备份")
                    .font(.caption)
                    .foregroundStyle(DSColor.fg2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DSSpacing.sm)
            Button("去设置", action: onOpenSettings)
                .font(.caption.weight(.semibold))
                .frame(minHeight: 44)
        }
        .padding(DSSpacing.sm + 2)
        .dsCard(radius: DSRadius.md)
    }
}
