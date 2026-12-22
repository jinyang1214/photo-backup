import SwiftUI
import UIKit

/// P6 设置：NAS 配置 / 备用云端（双活）/ 备份范围 / 存储缓存 / 关于。范围铁律：未实现功能不呈现为可用。
struct SettingsView: View {
    @StateObject var vm: SettingsViewModel
    @ObservedObject var app: AppState
    @ObservedObject var auth: AuthService
    @State private var backupAddress = ""
    @State private var backupCode = ""
    @State private var backupBusy = false
    @State private var backupMessage: String?
    @State private var backupMessageOK = false
    /// 本机真实缓存占用（临时导出文件 + 看图云端预览缓存 + URL 缓存），与云端备份容量分开显示。
    @State private var localCacheBytes: Int64 = 0
    @State private var autoBackupEnabled = AutoBackupSettings.enabled
    @State private var backgroundKeepAliveEnabled = BackgroundKeepAlive.enabled
    @State private var liveActivityEnabled = LiveActivitySettings.enabled
    /// 最近一次实时活动创建/结束结果，用于在设备上直接确认灵动岛是否被系统接收。
    @State private var liveActivityStatus = LiveActivityDiagnostics.lastResult

    var body: some View {
        NavigationStack {
            List {
                serverSection
                backupCloudSection
                backupScopeSection
                storageSection
                aboutSection
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .task {
                _ = await auth.probeBackupCloud()
                refreshLocalCacheSize()
            }
            .onReceive(NotificationCenter.default.publisher(for: .appDidBecomeActive)) { _ in
                refreshLocalCacheSize()
                liveActivityStatus = LiveActivityDiagnostics.lastResult
            }
            .onReceive(NotificationCenter.default.publisher(for: LiveActivityDiagnostics.changed)) { _ in
                liveActivityStatus = LiveActivityDiagnostics.lastResult
            }
            .onChange(of: autoBackupEnabled) { enabled in
                AutoBackupSettings.enabled = enabled
                if enabled { BackgroundBackupScheduler.scheduleIfNeeded() }
            }
            .onChange(of: backgroundKeepAliveEnabled) { enabled in
                BackgroundKeepAlive.enabled = enabled
                if !enabled { BackgroundKeepAlive.shared.stop() }
            }
            .onChange(of: liveActivityEnabled) { enabled in
                LiveActivitySettings.enabled = enabled
            }
        }
    }

    private var serverSection: some View {
        Section("主机（公司电脑）") {
            VStack(alignment: .leading, spacing: 6) {
                Text("主机地址").font(.caption).foregroundStyle(DSColor.fg2)
                TextField("192.168.1.10:8080", text: $vm.address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .frame(minHeight: 44)
            }
            HStack {
                Image(systemName: vm.connectionOK ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(vm.connectionOK ? DSColor.success : DSColor.danger)
                Text(vm.connectionOK ? "已连接" : "未连接")
                Spacer()
                Button {
                    Task { await vm.testConnection() }
                } label: {
                    if vm.isTesting { ProgressView() } else { Text("测试连接") }
                }
                .frame(minHeight: 44)
            }
            if app.auth.isPaired {
                LabeledContent("当前线路", value: auth.isUsingLAN
                    ? "局域网直连（已加速）"
                    : "Tailscale 中继")
            }
            if let msg = vm.connectionMessage {
                Text(msg).font(.caption).foregroundStyle(vm.connectionOK ? DSColor.success : DSColor.danger)
            }
            Button("重新配对", action: vm.disconnect)
                .foregroundStyle(DSColor.danger)
                .frame(minHeight: 44)
        }
    }

    /// 备机 = 家中电脑（局域网存储）。照片写入位置可选：仅备机（家中存储）/ 主机+备机（双写）/ 仅主机（公司电脑）。
    private var backupCloudSection: some View {
        Section("备机（家中电脑存储）") {
            if auth.hasBackupCloud {
                LabeledContent("备机地址", value: auth.backupBaseURL)
                HStack(spacing: 8) {
                    Image(systemName: auth.backupCloudOnline ? "checkmark.circle.fill" : "wifi.slash")
                        .foregroundStyle(auth.backupCloudOnline ? DSColor.success : DSColor.fg2)
                    Text(auth.backupCloudOnline ? "在线（仅家庭 Wi-Fi 可用）" : "离线（仅家庭 Wi-Fi 可用）")
                        .font(.caption)
                        .foregroundStyle(DSColor.fg2)
                    Spacer(minLength: 0)
                    Button("检测") { Task { _ = await auth.probeBackupCloud() } }
                        .frame(minHeight: 44)
                }
                Picker("照片写入位置", selection: Binding(
                    get: { auth.uploadTarget },
                    set: { target in
                        auth.setUploadTarget(target)
                        Task { await app.reloadCloud() }
                    }
                )) {
                    ForEach(UploadTarget.allCases) { target in
                        Text(target.title).tag(target)
                    }
                }
                Text(uploadTargetHint)
                    .font(.caption)
                    .foregroundStyle(DSColor.fg2)
                Button("移除备机", role: .destructive) {
                    auth.removeBackupCloud()
                    backupMessage = nil
                    Task { await app.reloadCloud() }
                }
                .frame(minHeight: 44)
            } else {
                TextField("192.168.0.120:8080", text: $backupAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .frame(minHeight: 44)
                SecureField("备机 6 位配对码", text: $backupCode)
                    .keyboardType(.numberPad)
                    .frame(minHeight: 44)
                Button {
                    Task { await connectBackupCloud() }
                } label: {
                    HStack(spacing: 8) {
                        if backupBusy { ProgressView() }
                        Text(backupBusy ? "正在配对备机…" : "添加备机")
                    }
                    .frame(minHeight: 44)
                }
                .disabled(backupBusy || backupAddress.trimmingCharacters(in: .whitespaces).isEmpty || backupCode.count != 6)
                if let backupMessage {
                    Text(backupMessage)
                        .font(.caption)
                        .foregroundStyle(backupMessageOK ? DSColor.success : DSColor.danger)
                }
                Text("在第二台电脑运行「BaBe 备机云端」后，把窗口里显示的 6 位配对码填到这里；地址填第二台电脑的局域网地址（如 192.168.0.120:8080）。添加后备机默认作为照片存储：只写备机（家中电脑）。")
                    .font(.caption)
                    .foregroundStyle(DSColor.fg2)
            }
        }
    }

    /// 写入位置说明：让「只存家中电脑 / 双写 / 只存公司电脑」的后果一眼可见。
    private var uploadTargetHint: String {
        switch auth.uploadTarget {
        case .backupOnly:
            return "只写家中电脑（备机）：照片仅存家中电脑，主机（公司电脑）不保存照片；云空间也读取备机。备机离线（如不在家）时无法备份与查看云空间，需连接家中 Wi-Fi；可随时在此切换。"
        case .both:
            return "双写：每张照片同时写入主机（公司电脑）和备机（家中电脑）。备机离线时只写主机，回家后再点一次「一键备份」会自动补齐备机缺的照片。"
        case .hostOnly:
            return "只写主机（公司电脑）：备机不写入，云空间读取主机。"
        }
    }

    private func connectBackupCloud() async {
        backupBusy = true
        backupMessage = nil
        do {
            try await auth.pairBackupCloud(
                address: backupAddress,
                pairCode: backupCode.trimmingCharacters(in: .whitespaces),
                deviceName: UIDevice.current.name
            )
            backupMessageOK = true
            backupMessage = "备机已配对：默认只写备机（家中电脑），可在「照片写入位置」切换"
            backupCode = ""
            await app.reloadCloud()
        } catch {
            backupMessageOK = false
            backupMessage = error.localizedDescription
        }
        backupBusy = false
    }

    private var backupScopeSection: some View {
        Section("备份范围") {
            Toggle("仅 WiFi 上传", isOn: $vm.wifiOnly)
            Picker("同时上传张数", selection: $vm.concurrency) {
                ForEach(BackupConcurrency.min...BackupConcurrency.max, id: \.self) { n in
                    Text(concurrencyLabel(n)).tag(n)
                }
            }
            Text("同时上传多张可更快，但临时原图占用也更大。1 张 = 逐张串行，最省内存。")
                .font(.caption)
                .foregroundStyle(DSColor.fg2)
            Toggle("后台自动备份", isOn: $autoBackupEnabled)
            Toggle("锁屏后继续备份", isOn: $backgroundKeepAliveEnabled)
            Toggle("灵动岛显示进度", isOn: $liveActivityEnabled)
            Text("后台自动备份用系统后台任务定期补传未备份照片，遵循「仅 WiFi 上传」。锁屏后继续备份：备份进行中锁屏或切到其他 App 时，用几乎无声的音频保持 App 运行，备份完成/暂停后立即停止（会增加少量耗电，且不要从多任务里上滑划掉 App）；关闭后锁屏约 30 秒会暂停，回到 App 自动续传。灵动岛需 iOS 16.1 及以上，进度为本机实时更新，不依赖服务器推送。若灵动岛没出现进度，请确认 系统设置 → 相册备份 → 实时活动 已允许；开启屏幕录制时灵动岛会被录屏指示器占用，属系统行为，锁屏与通知中心仍可查看。")
                .font(.caption)
                .foregroundStyle(DSColor.fg2)
            Text("实时活动最近状态：\(liveActivityStatus)")
                .font(.caption)
                .foregroundStyle(DSColor.fg2)
            LabeledContent("原图画质", value: "原图（不可降质）")
            LabeledContent("Live 完整备份", value: "开启")
            HStack {
                Label("按相册/日期选择备份", systemImage: "slash.circle")
                    .foregroundStyle(DSColor.fg2)
                Spacer()
                Text("暂未开放").font(.caption).foregroundStyle(DSColor.fg2)
            }
        }
    }

    private func concurrencyLabel(_ n: Int) -> String {
        switch n {
        case 1: return "1 张（串行 · 最省内存）"
        case 2: return "2 张（省内存）"
        case 3: return "3 张"
        default: return "4 张（默认 · 最快 · 占用最高）"
        }
    }

    private var storageSection: some View {
        Section("存储与缓存") {
            LabeledContent("云端备份容量", value: Self.formatBytes(app.stats?.sizeBytes ?? 0))
            LabeledContent("本机缓存", value: Self.formatBytes(localCacheBytes))
            Button("清理本机缓存") {
                clearLocalCache()
                refreshLocalCacheSize()
            }
            .frame(minHeight: 44)
            Text("云端备份容量是服务器上已备份照片的总大小，不占手机空间；本机缓存是导出临时文件与看图预览缓存，清理不影响任何备份。")
                .font(.caption)
                .foregroundStyle(DSColor.fg2)
        }
    }

    private func refreshLocalCacheSize() {
        localCacheBytes = Self.cacheBytes()
    }

    /// 统计 App 沙盒内临时目录（导出临时文件/云端预览）与缓存目录的实际占用。
    private static func cacheBytes() -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        var dirs: [URL] = [fm.temporaryDirectory]
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            dirs.append(caches)
        }
        for dir in dirs {
            guard let enumerator = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator {
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                if values?.isRegularFile == true, let size = values?.fileSize {
                    total += Int64(size)
                }
            }
        }
        return total
    }

    /// 只清缓存：临时导出文件、看图下载的云端预览副本、URL 缓存；照片备份/配对/原图仓库完全不动。
    private func clearLocalCache() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        try? fm.removeItem(at: tmp.appendingPathComponent("photo-export", isDirectory: true))
        if let contents = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
            for url in contents {
                let name = url.lastPathComponent
                if name.hasPrefix("cloud-preview-") || name.hasPrefix("cloud-thumb-") {
                    try? fm.removeItem(at: url)
                }
            }
        }
        URLCache.shared.removeAllCachedResponses()
        // 同时清掉云端缩略图的内存缓存（磁盘缓存在下面 Caches 清理中一并删除）。
        Task { await CloudThumbnailLoader.shared.removeAllMemory() }
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
           let contents = try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil) {
            for url in contents {
                try? fm.removeItem(at: url)
            }
        }
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var aboutSection: some View {
        Section("关于") {
            LabeledContent("版本", value: Self.buildVersion)
            NavigationLink {
                SideloadGuideView()
            } label: {
                Label("7 天重签指引", systemImage: "key")
                    .frame(minHeight: 44)
            }
        }
    }

    /// 读取 Info.plist 的短版本 + 构建号，用于确认手机装的是否为最新构建。
    private static var buildVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short)（\(build)）"
    }
}

/// 免费 Apple ID 侧载重签指引（ADR-011 / SPEC §10）。
private struct SideloadGuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("免费 Apple ID 侧载的应用签名 7 天过期，需要每周重签一次。")
                    .font(.body)
                Text("1. 保持 iPhone 连接电脑，打开侧载工具（如 AltStore / SideStore）。")
                Text("2. 选择本应用，执行 Refresh / Resign。")
                Text("3. 确认签名有效期已延长，再离线使用。")
                Text("同一 Apple ID 最多侧载 3 个应用。若重签过于频繁，可升级为付费开发者账号（365 天有效期），代码无需改动。")
                    .foregroundStyle(DSColor.fg2)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("7 天重签指引")
    }
}
