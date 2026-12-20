import SwiftUI

/// 常驻备份状态条（P1/P2 顶部），点击下钻任务队列。
struct BackupStatusBar: View {
    let stats: StatsData?
    let errorMessage: String?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Image(systemName: symbolName)
                    .font(.system(size: 20))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(DSColor.fg)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(DSColor.fg2)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 16))
                    .foregroundStyle(DSColor.fg2)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(DSColor.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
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
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 40))
                .foregroundStyle(DSColor.fg2)
            Text(title)
                .font(.title2)
                .foregroundStyle(DSColor.fg)
            Text(message)
                .font(.body)
                .foregroundStyle(DSColor.fg2)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

/// 有限照片权限横幅（AC-12）。
struct LimitedAccessBanner: View {
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 20))
                .foregroundStyle(DSColor.warn)
            VStack(alignment: .leading, spacing: 2) {
                Text("仅备份了部分照片")
                    .font(.callout.weight(.semibold))
                Text("当前为有限照片权限，请授予所有照片以保证完整备份")
                    .font(.caption)
                    .foregroundStyle(DSColor.fg2)
            }
            Spacer()
            Button("去设置", action: onOpenSettings)
                .frame(minHeight: 44)
        }
        .padding(12)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 12))
    }
}
