import SwiftUI

/// P2 备份状态 / 任务队列（核心页）：进度 + 控制 + 队列 + 校验报告入口。
struct BackupQueueView: View {
    @ObservedObject var app: AppState
    @ObservedObject var auth: AuthService
    /// 直接观察备份编排器：isRunning/isPaused/进度/速度变化才能即时刷新按钮与文案。
    @ObservedObject var backup: BackupCoordinator
    @State private var showReport = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    BackupStatusBar(stats: app.stats, errorMessage: app.errorMessage) {
                        showReport = true
                    }
                    progressSection
                    controls
                    queueSection
                }
                .padding(16)
            }
            .background(DSColor.background)
            .navigationTitle("备份")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showReport) { reportSheet }
            .task {
                await app.loadStats()
                _ = await auth.probeBackupCloud()
            }
        }
    }

    private var progressSection: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已备份").font(.caption).foregroundStyle(DSColor.fg2)
                    Text("\(app.stats?.readyCount ?? 0) / \(app.stats?.assetCount ?? 0)")
                        .font(.system(.title2, design: .monospaced)).monospacedDigit()
                }
                Spacer()
                if backup.isRunning {
                    ProgressView(value: backup.total > 0 ? Double(backup.completed) / Double(backup.total) : 0)
                        .progressViewStyle(.circular)
                        .frame(width: 44, height: 44)
                }
            }
            if let stats = app.stats {
                HStack(spacing: 16) {
                    statCell("实况", "\(stats.livePhotoCount)")
                    statCell("部分备份", "\(stats.partialCount)")
                    statCell("失败", "\(stats.failedCount)")
                    statCell("容量", formattedSize(stats.sizeBytes))
                }
            }
            if auth.hasBackupCloud {
                let target = auth.effectiveUploadTarget
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: cloudStatusIcon(target))
                        .font(.system(size: 14))
                        .foregroundStyle(cloudStatusColor(target))
                    Text(cloudStatusText(target))
                        .font(.caption)
                        .foregroundStyle(target == .backupOnly && !auth.backupCloudOnline ? DSColor.danger : DSColor.fg2)
                    Spacer(minLength: 0)
                }
            }
            if let running = runningTitle {
                Text(running)
                    .font(.caption)
                    .foregroundStyle(DSColor.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if backup.isRunning {
                // 显式写 SwiftUI.TimelineView：项目里的首页视图也叫 TimelineView，避免同名解析到 AppState 参数。
                SwiftUI.TimelineView(.periodic(from: Date(), by: 1.0)) { context in
                    let speed = backup.currentSpeed(at: context.date)
                    HStack(spacing: 6) {
                        Image(systemName: "speedometer")
                            .font(.system(size: 13))
                            .foregroundStyle(DSColor.accent)
                        if backup.isPaused {
                            Text("已暂停")
                                .foregroundStyle(DSColor.fg2)
                        } else if speed > 0 {
                            Text("当前速度 \(formattedSpeed(speed))")
                                .foregroundStyle(DSColor.fg)
                        } else {
                            Text("正在准备原图 / 等待传输…")
                                .foregroundStyle(DSColor.fg2)
                        }
                        Spacer(minLength: 0)
                        Text("本次已传 \(formattedSize(backup.sessionBytes))")
                            .foregroundStyle(DSColor.fg2)
                    }
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let err = backup.lastError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(DSColor.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if let err = app.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(DSColor.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private var runningTitle: String? {
        guard backup.isRunning else { return nil }
        let prefix = backup.currentName.hasPrefix("备机") ? "正在写备机" : "正在写主机"
        return "\(prefix) · \(backup.completed)/\(max(backup.total, 1))"
    }

    /// 写入位置对应的状态文案：仅备机（家中存储）/ 双写 / 仅主机（公司电脑）。
    private func cloudStatusText(_ target: UploadTarget) -> String {
        switch target {
        case .backupOnly:
            return auth.backupCloudOnline
                ? "仅传备机（家中电脑）在线：照片只写入备机，主机不保存"
                : "仅传备机（家中电脑）离线：无法备份与查看云空间，请连接家中 Wi-Fi"
        case .both:
            return auth.backupCloudOnline
                ? "主机 + 备机在线：每张照片同时写入主机和备机"
                : "备机离线（仅家庭 Wi-Fi 可用）：本次只写主机"
        case .hostOnly:
            return "仅写主机（公司电脑）：备机不写入"
        }
    }

    private func cloudStatusIcon(_ target: UploadTarget) -> String {
        switch target {
        case .backupOnly:
            return auth.backupCloudOnline ? "checkmark.circle.fill" : "wifi.slash"
        case .both:
            return auth.backupCloudOnline ? "checkmark.circle.fill" : "wifi.slash"
        case .hostOnly:
            return "internaldrive"
        }
    }

    private func cloudStatusColor(_ target: UploadTarget) -> Color {
        switch target {
        case .backupOnly:
            return auth.backupCloudOnline ? DSColor.success : DSColor.danger
        case .both:
            return auth.backupCloudOnline ? DSColor.success : DSColor.fg2
        case .hostOnly:
            return DSColor.fg2
        }
    }

    private func statCell(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(DSColor.fg2)
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(DSColor.fg)
        }
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    if backup.isRunning {
                        if backup.isPaused { backup.resume() } else { backup.pause() }
                    } else {
                        app.startBackup()
                    }
                } label: {
                    Label(
                        backup.isRunning ? (backup.isPaused ? "继续备份" : "暂停备份") : "一键备份",
                        systemImage: backup.isRunning ? (backup.isPaused ? "play.circle.fill" : "pause.circle.fill") : "cloud.upload"
                    )
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
            }
            Toggle("仅 WiFi 上传", isOn: .constant(true))
                .disabled(true)
                .accessibilityHint("MVP 固定仅 WiFi，避免消耗蜂窝流量")
            Text("Focused Backup 自动备份在 Phase 2 开放，当前版本需手动触发；锁屏后不会继续全量上传。")
                .font(.caption)
                .foregroundStyle(DSColor.fg2)
        }
    }

    @ViewBuilder
    private var queueSection: some View {
        if app.assets.isEmpty {
            StatePlaceholder(
                symbol: "tray",
                title: "暂无备份任务",
                message: "回到照片页点击一键备份，原件与实况配对会一起传输。"
            )
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text("任务队列").font(.headline).foregroundStyle(DSColor.fg)
                ForEach(app.assets.prefix(100)) { asset in
                    HStack(spacing: 12) {
                        Image(systemName: "photo")
                            .font(.system(size: 20))
                            .foregroundStyle(DSColor.fg2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(asset.localIdentifier ?? "照片")
                                .font(.caption)
                                .lineLimit(1)
                                .foregroundStyle(DSColor.fg)
                            Text(asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "未知时间")
                                .font(.caption2)
                                .foregroundStyle(DSColor.meta)
                        }
                        Spacer()
                        StatusBadge(state: app.state(for: asset))
                    }
                    .padding(.vertical, 8)
                    Divider().foregroundStyle(DSColor.borderSoft)
                }
            }
        }
    }

    private var reportSheet: some View {
        NavigationStack {
            List {
                Section("汇总") {
                    LabeledContent("总数", value: "\(app.stats?.assetCount ?? 0)")
                    LabeledContent("实况数", value: "\(app.stats?.livePhotoCount ?? 0)")
                    LabeledContent("通过数", value: "\(app.stats?.readyCount ?? 0)")
                    LabeledContent("失败项", value: "\(app.stats?.failedCount ?? 0)")
                }
                Section("失败清单") {
                    if let items = app.stats?.failedItems, !items.isEmpty {
                        ForEach(items, id: \.assetId) { item in
                            VStack(alignment: .leading) {
                                Text(item.assetId).font(.caption)
                                Text(item.reason).font(.caption2).foregroundStyle(DSColor.danger)
                            }
                        }
                    } else {
                        Text("无失败项").foregroundStyle(DSColor.fg2)
                    }
                }
            }
            .navigationTitle("校验报告")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showReport = false }
                }
            }
        }
    }

    private func formattedSize(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    /// 速度显示：小于 1KB/s 用 B/s，其余沿用文件大小格式并加 /s（如 1.2 MB/s）。
    private func formattedSpeed(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        if value < 1024 {
            return String(format: "%.0f B/s", value)
        }
        return formattedSize(Int64(value)) + "/s"
    }
}
