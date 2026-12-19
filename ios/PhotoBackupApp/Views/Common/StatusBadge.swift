import SwiftUI

/// 七态角标：形状 + 语义色 + VoiceOver 文案三通道，禁止仅靠颜色传达。
/// 图标全部 SF Symbols，16pt（行内）/ 20pt（独立）。
struct StatusBadge: View {
    let state: BackupState
    var size: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color {
        switch state {
        case .error:       return DSColor.stateError
        case .notBackedUp: return DSColor.stateDeleted
        case .done:        return DSColor.stateDone
        case .partial:     return DSColor.statePartial
        case .uploading:   return DSColor.stateUploading
        case .preparing:   return DSColor.stateReady
        case .detecting:   return DSColor.stateDetecting
        }
    }

    var body: some View {
        Image(systemName: state.symbolName)
            .font(.system(size: size))
            .foregroundStyle(tint)
            .accessibilityLabel(state.accessibilityLabel)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: state)
    }
}

/// 资源级清单行（P4 核心）：必需失败用红，可选失败用次级，红色语义唯一。
struct ResourceRow: View {
    let resource: Resource
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: DS.spacing3) {
            Image(systemName: symbolName)
                .font(.system(size: 20))
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(resource.type.displayName)
                    .font(.body)
                    .foregroundStyle(DSColor.fg)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(tint)
            }
            Spacer()
            if resource.status == .failed || resource.status == .pending {
                Button(action: onRetry) {
                    Text(resource.isRequired ? "重试" : "跳过")
                        .font(.callout)
                        .foregroundStyle(DSColor.accent)
                }
                .frame(minHeight: 44)
            }
        }
        .padding(.vertical, DS.spacing2)
        .accessibilityLabel(accessibilityText)
    }

    private var symbolName: String {
        if !resource.isRequired { return "circle.dashed" }
        switch resource.status {
        case .ready: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .uploading: return "cloud.upload"
        case .pending: return "clock"
        }
    }

    private var tint: Color {
        if !resource.isRequired { return DSColor.fg2 }
        switch resource.status {
        case .ready: return DSColor.success
        case .failed: return DSColor.danger
        default: return DSColor.fg2
        }
    }

    private var statusText: String {
        if resource.isRequired {
            switch resource.status {
            case .ready: return "必需 · 已备份"
            case .failed: return "必需 · 重试"
            case .uploading: return "必需 · 上传中"
            case .pending: return "必需 · 待上传"
            }
        } else {
            switch resource.status {
            case .ready: return "可选 · 已备份"
            case .failed: return "可选 · 失败，可跳过"
            default: return "可选 · 可跳过"
            }
        }
    }

    private var accessibilityText: String {
        "\(resource.isRequired ? "必需资源" : "可选资源"),\(resource.type.displayName),\(statusText)"
    }
}

/// 间距常量（4pt 网格）。
private enum DS {
    static let spacing2: CGFloat = 8
    static let spacing3: CGFloat = 12
}
