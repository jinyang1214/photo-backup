import SwiftUI

/// P0 首次连接：单页，NAS 地址 + 配对码 + 连接测试。
struct OnboardingView: View {
    @ObservedObject var vm: OnboardingViewModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 32) {
                    header
                    fields
                    connectButton
                    helpDisclosure
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 24)
                .padding(.top, 48)
            }
            .background(DSColor.background)
            .navigationTitle("连接你的 NAS")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private var header: some View {
        VStack(spacing: DSSpacing.md) {
            Image(systemName: "server.rack")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(DSColor.accent)
                .dsIconChip(tint: DSColor.accent, side: 84, radius: DSRadius.lg)
            Text("照片只存在你自己的设备里")
                .font(.callout.weight(.medium))
                .foregroundStyle(DSColor.fg2)
                .multilineTextAlignment(.center)
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("NAS 地址或 Tailscale 主机名").font(.callout).foregroundStyle(DSColor.fg2)
                TextField("192.168.1.10:8080 或 nas.tailnet.ts.net", text: $vm.address)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body)
                    .frame(minHeight: 48)
                    .padding(.horizontal, DSSpacing.md)
                    .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.sm, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: DSRadius.sm, style: .continuous)
                            .strokeBorder(DSColor.borderSoft, lineWidth: 0.5)
                    }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("配对码").font(.callout).foregroundStyle(DSColor.fg2)
                SecureField("6 位配对码", text: $vm.pairCode)
                    .keyboardType(.numberPad)
                    .font(.body)
                    .frame(minHeight: 48)
                    .padding(.horizontal, DSSpacing.md)
                    .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.sm, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: DSRadius.sm, style: .continuous)
                            .strokeBorder(DSColor.borderSoft, lineWidth: 0.5)
                    }
            }
            if let error = vm.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DSColor.danger)
                    Text(error).font(.caption).foregroundStyle(DSColor.danger)
                }
                // 错误文本本身会被读屏朗读；SwiftUI AccessibilityTraits 无 .isAlert 成员（iOS 16 兼容）。
            }
        }
    }

    private var connectButton: some View {
        Button {
            Task { await vm.connect() }
        } label: {
            HStack(spacing: 8) {
                if vm.isConnecting { ProgressView().tint(DSColor.accentOn) }
                Text(vm.isConnecting ? "正在连接…" : "连接")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!vm.canSubmit)
        .accessibilityLabel("连接 NAS")
    }

    private var helpDisclosure: some View {
        DisclosureGroup("在哪里获取配对码？", isExpanded: $vm.showHelp) {
            Text("在 NAS 服务端启动后，屏幕或管理界面会显示一个 6 位一次性配对码，5 分钟内有效且仅可使用一次。")
                .font(.caption)
                .foregroundStyle(DSColor.fg2)
        }
        .foregroundStyle(DSColor.fg)
    }
}
