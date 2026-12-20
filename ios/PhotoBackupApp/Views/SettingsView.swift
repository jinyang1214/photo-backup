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
            .task { _ = await auth.probeBackupCloud() }
        }
    }

    private var serverSection: some View {
        Section("服务器") {
            VStack(alignment: .leading, spacing: 6) {
                Text("NAS 地址").font(.caption).foregroundStyle(DSColor.fg2)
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

    /// 备用云端：同局域网第二台电脑，作为双活的第二份云端（备份时每张照片两台同时各写一份）。
    private var backupCloudSection: some View {
        Section("备用云端（局域网双活）") {
            if auth.hasBackupCloud {
                LabeledContent("备机地址", value: auth.backupBaseURL)
                HStack(spacing: 8) {
                    Image(systemName: auth.backupCloudOnline ? "checkmark.circle.fill" : "wifi.slash")
                        .foregroundStyle(auth.backupCloudOnline ? DSColor.success : DSColor.fg2)
                    Text(auth.backupCloudOnline ? "在线：备份时每张照片同时写入备机" : "离线：仅同步主机（备机仅家庭 Wi-Fi 可用）")
                        .font(.caption)
                        .foregroundStyle(DSColor.fg2)
                    Spacer(minLength: 0)
                    Button("检测") { Task { _ = await auth.probeBackupCloud() } }
                        .frame(minHeight: 44)
                }
                Text("备机离线时照常备份主机；回到家庭 Wi-Fi 后再点一次「一键备份」会自动补齐备机缺的照片。")
                    .font(.caption)
                    .foregroundStyle(DSColor.fg2)
                Button("移除备机", role: .destructive) {
                    auth.removeBackupCloud()
                    backupMessage = nil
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
                Text("在第二台电脑运行「BaBe 备机云端」后，把窗口里显示的 6 位配对码填到这里；地址填第二台电脑的局域网地址（如 192.168.0.120:8080）。")
                    .font(.caption)
                    .foregroundStyle(DSColor.fg2)
            }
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
            backupMessage = "备机已配对：备份时每张照片会同时写入两台电脑"
            backupCode = ""
        } catch {
            backupMessageOK = false
            backupMessage = error.localizedDescription
        }
        backupBusy = false
    }

    private var backupScopeSection: some View {
        Section("备份范围") {
            Toggle("仅 WiFi 上传", isOn: $vm.wifiOnly)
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

    private var storageSection: some View {
        Section("存储与缓存") {
            LabeledContent("本机占用", value: ByteCountFormatter.string(fromByteCount: app.stats?.sizeBytes ?? 0, countStyle: .file))
            Button("清理临时导出文件") {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("photo-export", isDirectory: true)
                try? FileManager.default.removeItem(at: dir)
            }
            .frame(minHeight: 44)
        }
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
