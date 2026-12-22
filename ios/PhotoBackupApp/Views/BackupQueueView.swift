import SwiftUI

/// P2 备份状态 / 任务队列（核心页）：进度 + 控制 + 队列 + 校验报告入口。
struct BackupQueueView: View {
    @ObservedObject var app: AppState
    @ObservedObject var auth: AuthService
    /// 直接观察备份编排器：isRunning/isPaused/进度/速度变化才能即时刷新按钮与文案。
    @ObservedObject var backup: BackupCoordinator
    /// 备份 / 下载到相册的历史记录（持久化，含进行中进度）。
    @ObservedObject var history: TransferHistoryStore
    @State private var showReport = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DSSpacing.xl) {
                    BackupStatusBar(stats: app.stats, errorMessage: app.errorMessage) {
                        showReport = true
                    }
                    progressSection
                    controls
                    historySection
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
        VStack(spacing: DSSpacing.md) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    Text("已备份").font(.caption).foregroundStyle(DSColor.fg2)
                    Text("\(app.stats?.readyCount ?? 0) / \(app.stats?.assetCount ?? 0)")
                        .font(.system(.title2, design: .monospaced, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(DSColor.fg)
                }
                Spacer()
                if backup.isRunning {
                    ProgressView(value: backup.total > 0 ? Double(backup.completed) / Double(backup.total) : 0)
                        .progressViewStyle(.circular)
                        .frame(width: 44, height: 44)
                }
            }
            // 可视化进度条：以云端已备份 / 总数为基准，一眼看出完成度。
            if let stats = app.stats, stats.assetCount > 0 {
                ProgressView(value: Double(stats.readyCount), total: Double(stats.assetCount))
                    .progressViewStyle(.linear)
                    .tint(DSColor.accent)
            }
            if let stats = app.stats {
                HStack(spacing: DSSpacing.sm) {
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
                            Text(backup.autoPausedForBackground ? "后台时间到，已暂停 · 回 App 自动继续" : "已暂停")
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
            if let notice = backup.planNotice {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(DSColor.accent)
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(DSColor.fg2)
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
        .padding(DSSpacing.lg)
        .dsCard(radius: DSRadius.md)
    }

    private var runningTitle: String? {
        guard backup.isRunning else { return nil }
        // 对账阶段（服务端 /backup/plan 往返中）直接显示当前阶段文案。
        if backup.currentName.hasSuffix("对账中…") { return backup.currentName }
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
        VStack(spacing: DSSpacing.xs - 1) {
            Text(title).font(.caption2).foregroundStyle(DSColor.fg2)
            Text(value)
                .font(.system(.footnote, design: .monospaced, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(DSColor.fg)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DSSpacing.sm)
        .background(DSColor.surfaceWarm, in: RoundedRectangle(cornerRadius: DSRadius.sm, style: .continuous))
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
            Text(backupFootnote)
                .font(.caption)
                .foregroundStyle(DSColor.fg2)
        }
    }

    /// 备份控制区说明：按当前运行/暂停状态与「锁屏后继续备份」设置给出准确预期。
    private var backupFootnote: String {
        if backup.isRunning, backup.isPaused {
            return backup.autoPausedForBackground
                ? "后台时间已到，本轮已自动暂停并保留进度；回到 App 会自动接着传剩余照片，系统后台任务也会补传。"
                : "已手动暂停，点「继续备份」接着传。"
        }
        if BackgroundKeepAlive.enabled {
            return "备份进行中可锁屏或切到其他 App 继续传（设置里「锁屏后继续备份」已开启），全部完成后自动停止；若被系统中断，回到 App 会从断点自动继续。"
        }
        return "已关闭「锁屏后继续备份」：切到后台约 30 秒后会暂停，回到 App 自动续传；可在 设置 → 备份范围 里开启。"
    }

    // MARK: - 备份 / 下载记录（替代原任务队列长列表）

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("备份 / 下载记录").font(.headline).foregroundStyle(DSColor.fg)
            if history.records.isEmpty {
                Text("还没有记录：点「一键备份」或从云空间「下载到相册」后会出现在这里。")
                    .font(.caption)
                    .foregroundStyle(DSColor.fg2)
                    .padding(.vertical, 10)
            } else {
                ForEach(history.records) { record in
                    historyRow(record)
                    if record.id != history.records.last?.id {
                        Divider().foregroundStyle(DSColor.borderSoft)
                    }
                }
            }
        }
        .padding(DSSpacing.lg)
        .dsCard(radius: DSRadius.md)
    }

    private func historyRow(_ record: TransferRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: historyIcon(record))
                    .font(.system(size: 18))
                    .foregroundStyle(historyColor(record))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(record.kind == .backup ? "备份" : "下载到相册")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(DSColor.fg)
                        Text(historyStatusLabel(record.status))
                            .font(.caption)
                            .foregroundStyle(historyColor(record))
                    }
                    Text(historySummary(record))
                        .font(.caption)
                        .foregroundStyle(DSColor.fg2)
                        .lineLimit(2)
                    if let detail = record.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle((record.status == .completed || record.status == .running) ? DSColor.fg2 : DSColor.danger)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Text(record.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(DSColor.meta)
            }
            if record.status == .running, record.total > 0 {
                ProgressView(
                    value: Double(min(record.completed, record.total)),
                    total: Double(record.total)
                )
                .progressViewStyle(.linear)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private func historyIcon(_ record: TransferRecord) -> String {
        if record.status == .running {
            return record.kind == .backup ? "arrow.up.circle" : "arrow.down.circle"
        }
        switch record.status {
        case .completed: return "checkmark.circle.fill"
        case .partial: return "exclamationmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .cancelled: return "stop.circle"
        case .running: return "arrow.up.circle"
        }
    }

    private func historyColor(_ record: TransferRecord) -> Color {
        if record.status == .running { return DSColor.accent }
        switch record.status {
        case .completed: return DSColor.success
        case .partial: return DSColor.warn
        case .failed: return DSColor.danger
        case .cancelled: return DSColor.fg2
        case .running: return DSColor.accent
        }
    }

    private func historyStatusLabel(_ status: TransferRecord.Status) -> String {
        switch status {
        case .running: return "进行中"
        case .completed: return "已完成"
        case .partial: return "部分完成"
        case .failed: return "失败"
        case .cancelled: return "已停止"
        }
    }

    private func historySummary(_ record: TransferRecord) -> String {
        let unit = record.kind == .backup ? "张" : "项"
        var parts: [String] = []
        if record.kind == .backup {
            parts.append("进度 \(min(record.completed, record.total))/\(record.total) \(unit)")
            parts.append("成功 \(record.succeeded) · 失败 \(record.failed)")
        } else {
            parts.append("\(min(record.completed, record.total))/\(record.total) \(unit)")
            parts.append("成功 \(record.succeeded) · 失败 \(record.failed)")
        }
        if record.bytes > 0 {
            parts.append("已传 \(formattedSize(record.bytes))")
        }
        return parts.joined(separator: " · ")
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
