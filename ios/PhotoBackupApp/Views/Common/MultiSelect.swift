import SwiftUI
import UIKit

/// 网格多选状态：长按照片进入，点击切换选中，顶部「全选/完成」，底部按场景给出批量操作。
@MainActor
final class MultiSelectModel: ObservableObject {
    @Published var isSelecting = false
    @Published var selectedIDs: Set<String> = []
    @Published var isWorking = false
    /// 批量操作进行中的状态文案（如「正在下载 2/5…」）；nil 时底部栏显示已选数量。
    @Published var statusText: String?
    /// 操作结果/失败提示（alert 展示）。
    @Published var alertMessage: String?

    /// 长按进入多选并选中长按的那一张。
    func enter(with id: String) {
        guard !isSelecting else { return }
        isSelecting = true
        selectedIDs = [id]
        alertMessage = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func toggle(_ id: String) {
        guard isSelecting, !isWorking else { return }
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    /// 全选 / 取消全选（以当前视图全部 id 为准）。
    func selectAll(_ ids: [String]) {
        guard isSelecting, !isWorking else { return }
        if !ids.isEmpty && ids.allSatisfy({ selectedIDs.contains($0) }) {
            selectedIDs.removeAll()
        } else {
            selectedIDs = Set(ids)
        }
    }

    func exit() {
        guard !isWorking else { return }
        isSelecting = false
        selectedIDs = []
        statusText = nil
    }
}

/// 多选底部操作按钮描述。
struct SelectionBarAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    let destructive: Bool
    let action: () -> Void
}

/// 多选底部操作栏：数量/进度行 + 批量操作按钮（由各网格按云端/本机传入不同动作）。
struct SelectionBottomBar: View {
    let selectedCount: Int
    let isWorking: Bool
    let statusText: String?
    let actions: [SelectionBarAction]

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(statusText ?? "已选择 \(selectedCount) 项")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(isWorking ? DSColor.accent : DSColor.fg2)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                ForEach(actions) { action in
                    Button(action: action.action) {
                        Label(action.title, systemImage: action.systemImage)
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(action.destructive ? DSColor.danger : DSColor.accent)
                    .disabled(isWorking || selectedCount == 0)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Divider() }
    }
}
