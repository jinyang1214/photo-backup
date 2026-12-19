import Foundation
import UIKit

@MainActor
final class OnboardingViewModel: ObservableObject {
    @Published var address: String = ""
    @Published var pairCode: String = ""
    @Published var isConnecting: Bool = false
    @Published var errorMessage: String?
    @Published var showHelp: Bool = false

    private let auth: AuthService

    init(auth: AuthService) {
        self.auth = auth
        self.address = auth.baseURL
    }

    var canSubmit: Bool {
        AuthService.isValidAddress(address) && pairCode.count == 6 && !isConnecting
    }

    func connect() async {
        guard canSubmit else {
            errorMessage = "请填写有效的 NAS 地址与 6 位配对码"
            return
        }
        isConnecting = true
        errorMessage = nil
        auth.configureBaseURL(address)
        do {
            let name = UIDevice.current.name
            try await auth.pair(pairCode: pairCode, deviceName: name)
        } catch {
            errorMessage = error.localizedDescription
        }
        isConnecting = false
    }
}
