import SwiftUI

/// P5 批量下载 / 恢复：队列 + 暂停/继续/重试 + 完成提示。
struct DownloadQueueView: View {
    @StateObject var vm: DownloadQueueViewModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if vm.items.isEmpty {
                    StatePlaceholder(
                        symbol: "arrow.down.to.line",
                        title: "下载队列为空",
                        message: "从照片页选择照片，或进入单张详情点击下载原图。"
                    )
                } else {
                    List {
                        ForEach(vm.items) { item in
                            row(item)
                        }
                    }
                    .listStyle(.insetGrouped)
                }
                controls
            }
            .background(DSColor.background)
            .navigationTitle("下载队列")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private func row(_ item: DownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "photo")
                    .font(.system(size: 20))
                    .foregroundStyle(DSColor.fg2)
                Text(item.title).font(.callout).lineLimit(1)
                Spacer()
                StatusBadge(state: item.status)
            }
            ProgressView(value: item.size > 0 ? Double(item.downloaded) / Double(item.size) : 0)
                .progressViewStyle(.linear)
            HStack {
                Text("\(ByteCountFormatter.string(fromByteCount: item.downloaded, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))")
                    .font(.system(.caption2, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(DSColor.meta)
                Spacer()
                if item.status == .error {
                    Button("重试") {
                        Task { await vm.start() }
                    }.frame(minHeight: 44)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityLabel("\(item.title)，已下载 \(Int(item.size > 0 ? Double(item.downloaded) / Double(item.size) * 100 : 0))%")
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    if vm.isRunning { vm.pause() } else { Task { await vm.start() } }
                } label: {
                    Label(vm.isRunning ? "暂停全部" : "开始下载",
                          systemImage: vm.isRunning ? "pause.circle.fill" : "play.circle.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                if vm.isPaused {
                    Button {
                        vm.resume()
                        Task { await vm.start() }
                    } label: {
                        Label("继续", systemImage: "arrow.triangle.2.circlepath")
                            .frame(minHeight: 44)
                    }
                }
            }
            if let message = vm.message {
                HStack {
                    Image(systemName: message.contains("完整还原") ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    Text(message).font(.caption)
                }
                .foregroundStyle(message.contains("完整还原") ? DSColor.success : DSColor.danger)
            }
        }
        .padding(16)
    }
}
