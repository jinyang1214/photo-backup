import WidgetKit
import SwiftUI

/// 实时活动界面入口：灵动岛与锁屏的进度界面必须由 WidgetKit 扩展里的
/// ActivityConfiguration 提供，主 App 只负责用 ActivityKit 创建/更新活动。
@main
struct BaBeLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        BackupLiveActivityWidget()
    }
}

struct BackupLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BackupLiveAttributes.self) { context in
            // 锁屏 / 通知中心横幅
            BackupLockScreenView(state: context.state, target: context.attributes.target)
                .activityBackgroundTint(DSColor.surface)
                .activitySystemActionForegroundColor(DSColor.accent)
        } dynamicIsland: { context in
            let state = context.state
            let fraction = BackupLiveStyle.fraction(completed: state.completed, total: state.total)
            let tint = BackupLiveStyle.tint(for: state.phase)
            // 多语句闭包需要显式 return（dynamicIsland 闭包本身不是 result builder）。
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: BackupLiveStyle.icon(for: state.phase))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(tint)
                        Text(state.phase)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(DSColor.fg)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(state.completed)/\(state.total)")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(DSColor.fg)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 7) {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .tint(tint)
                        HStack(spacing: 10) {
                            if !state.speed.isEmpty {
                                Label(state.speed, systemImage: "arrow.up.circle")
                                    .labelStyle(.titleAndIcon)
                                    .foregroundStyle(DSColor.fg)
                            }
                            if state.failed > 0 {
                                Label("失败 \(state.failed)", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(DSColor.warn)
                            }
                            Spacer(minLength: 0)
                            Text(state.detail)
                                .foregroundStyle(DSColor.fg2)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: BackupLiveStyle.icon(for: state.phase))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
            } compactTrailing: {
                Text("\(BackupLiveStyle.percent(completed: state.completed, total: state.total))%")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(DSColor.fg)
                    .frame(width: 38)
            } minimal: {
                Image(systemName: BackupLiveStyle.icon(for: state.phase))
                    .foregroundStyle(tint)
            }
            .keylineTint(tint)
        }
    }
}

/// 锁屏 / 通知中心横幅：进度环 + 目标 + 张数 + 进度条 + 速度/阶段。
private struct BackupLockScreenView: View {
    let state: BackupLiveAttributes.ContentState
    let target: String

    var body: some View {
        let fraction = BackupLiveStyle.fraction(completed: state.completed, total: state.total)
        let tint = BackupLiveStyle.tint(for: state.phase)
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle()
                    .stroke(DSColor.border.opacity(0.45), lineWidth: 3.5)
                Circle()
                    .trim(from: 0, to: max(0.02, fraction))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: BackupLiveStyle.icon(for: state.phase))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("相册备份")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DSColor.fg)
                    Text(target)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DSColor.fg2)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(state.completed)/\(state.total)")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(DSColor.fg)
                }
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(tint)
                HStack(spacing: 8) {
                    Text(state.phase)
                        .foregroundStyle(DSColor.fg2)
                    Text(state.detail)
                        .foregroundStyle(DSColor.fg2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if !state.speed.isEmpty {
                        Text(state.speed)
                            .monospacedDigit()
                            .foregroundStyle(DSColor.fg2)
                    }
                    if state.failed > 0 {
                        Text("失败 \(state.failed)")
                            .foregroundStyle(DSColor.warn)
                    }
                }
                .font(.system(size: 12, weight: .medium))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// 状态 → 图标 / 颜色 / 进度的纯映射，锁屏与灵动岛共用。
enum BackupLiveStyle {
    static func fraction(completed: Int, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(completed) / Double(total)))
    }

    static func percent(completed: Int, total: Int) -> Int {
        Int((fraction(completed: completed, total: total) * 100).rounded())
    }

    static func icon(for phase: String) -> String {
        switch phase {
        case "已完成": return "checkmark.circle.fill"
        case "部分完成": return "exclamationmark.circle.fill"
        case "备份失败": return "xmark.circle.fill"
        case "已暂停": return "pause.circle.fill"
        case "已取消", "已结束": return "stop.circle.fill"
        default: return "arrow.up.circle.fill"
        }
    }

    static func tint(for phase: String) -> Color {
        switch phase {
        case "已完成": return DSColor.success
        case "部分完成": return DSColor.warn
        case "备份失败": return DSColor.danger
        case "已暂停": return DSColor.warn
        case "已取消", "已结束": return DSColor.fg2
        default: return DSColor.accent
        }
    }
}
