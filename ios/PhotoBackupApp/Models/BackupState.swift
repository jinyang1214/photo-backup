import Foundation

/// 七态 UI 状态。逐字对齐 UIUX.md 67-77 行 / technical-research.md 9.5 / design-tokens.md 2.3。
/// 注意 .preparing = "准备备份"(clock)，与 assets.status=ready 无关，勿混淆。
enum BackupState: String, CaseIterable {
    case error
    case notBackedUp
    case done
    case partial
    case uploading
    case preparing
    case detecting

    /// SF Symbols 符号名（唯一图标库）。
    var symbolName: String {
        switch self {
        case .error:       return "exclamationmark.triangle.fill"
        case .notBackedUp: return "minus.circle"
        case .done:        return "cloud.checkmark.fill"
        case .partial:     return "photo.stack.badge.questionmark"
        case .uploading:   return "cloud.upload"
        case .preparing:   return "clock"
        case .detecting:   return "cloud.slash"
        }
    }

    /// 用户可见状态名。逐字等于 UIUX.md 67-77 "用户可见状态" 列（去括号注释）。
    /// QA VisibleState.label 断言直接比对此值，勿改。
    var label: String {
        switch self {
        case .error:       return "错误"
        case .notBackedUp: return "不会备份"
        case .done:        return "已完成"
        case .partial:     return "部分备份"
        case .uploading:   return "备份中"
        case .preparing:   return "准备备份"
        case .detecting:   return "侦测中/未备份"
        }
    }

    /// 语义色名（系统语义色，非 hex）。逐字等于权威表语义色列，供 QA VisibleState.semanticColor 断言。
    /// 注意：准备备份权威色为 .orange（SPEC §8 措辞 .yellow 为旧稿，以权威表为准，见 QA COVERAGE D3）。
    var semanticColor: String {
        switch self {
        case .error:       return "red"
        case .notBackedUp: return "gray"
        case .done:        return "green"
        case .partial:     return "yellow"
        case .uploading:   return "blue"
        case .preparing:   return "orange"
        case .detecting:   return "secondary"
        }
    }

    /// VoiceOver 不靠颜色/图标传达，必须带完整语义文案。
    var accessibilityLabel: String {
        switch self {
        case .error:       return "备份错误，必需资源未传成功，点击展开详情并重试"
        case .notBackedUp: return "不会备份，该照片被排除或已软删除"
        case .done:        return "已完成备份，必需资源全部就绪"
        case .partial:     return "部分备份，照片已传、视频未传，点击查看详情"
        case .uploading:   return "备份中，正在上传原始字节"
        case .preparing:   return "准备备份，上传会话已建立"
        case .detecting:   return "侦测中，尚未备份"
        }
    }

    /// 由资产汇总态 + 资源清单派生七态，按优先级命中即停。
    ///
    /// - Parameters:
    ///   - asset: 服务端资产（status 为 pending/partial/ready/deleted 四态）。
    ///   - resources: GET /assets/{id}/resources 返回的资源行；nil 表示尚未加载，走保守降级。
    ///   - hasUploadSession: 本地已知已创建 tus 会话（登记接口返回 uploadUrl 非空）。
    ///
    /// 关键边界：仅必需资源 failed 冒泡错误；可选资源 failed 不冒泡，避免告警噪音掩盖零丢失风险。
    static func derive(
        asset: Asset,
        resources: [Resource]?,
        hasUploadSession: Bool = false,
        serverReportsFailure: Bool = false
    ) -> BackupState {
        // 1) 错误：任一必需资源 failed（可选资源 failed 不冒泡）。
        // 网格未加载资源清单时，用 /stats.failedItems 提供的资产级失败标记（仅必需资源失败）。
        if serverReportsFailure || (resources?.contains { $0.isRequired && $0.status == .failed } ?? false) {
            return .error
        }

        // 资源清单未加载（或为空）时走保守降级：仅用服务端四态，不臆造中间态。
        let all = resources ?? []
        if resources == nil || all.isEmpty {
            switch asset.status {
            case .deleted: return .notBackedUp
            case .ready: return .done
            case .partial: return .partial
            case .pending: return hasUploadSession ? .preparing : .detecting
            }
        }

        // 2) 不会备份：软删或排除。
        if asset.status == .deleted {
            return .notBackedUp
        }

        let required = all.filter { $0.isRequired }
        let anyUploading = all.contains { $0.status == .uploading }
        let uploadingWithProgress = all.contains { $0.status == .uploading && $0.offset > 0 }
        let allRequiredReady = !required.isEmpty && required.allSatisfy { $0.status == .ready }

        // 3) 已完成：必需资源全部 ready。
        if allRequiredReady {
            return .done
        }

        // 4) 部分备份：asset.partial 且无资源 uploading —— 零丢失核心可视化点，禁止并入"备份中"。
        if asset.status == .partial && !anyUploading {
            return .partial
        }

        // 5) 备份中：任一资源 uploading 且 offset>0，且无必需资源 failed（步骤1已保证）。
        if uploadingWithProgress {
            return .uploading
        }

        // 6) 准备备份：已创建 tus 会话但 offset=0（尚未上传任何字节）。
        // 资源行存在即代表已登记（POST /assets/{id}/resources 折叠创建 asset 与 tus 会话，
        // 见 technical-research.md 7.2），因此"全部 pending 且 offset=0"即可判定已建会话。
        // 与优先级7的区别：资源清单为空=服务端无资产/未建会话=侦测中。
        let allPendingAtZero = all.allSatisfy { $0.status == .pending && $0.offset == 0 }
        if hasUploadSession
            || all.contains(where: { $0.status == .uploading && $0.offset == 0 })
            || (asset.status == .pending && allPendingAtZero) {
            return .preparing
        }

        // 7) 侦测中/未备份：服务端无此资产或刚登记未建会话。
        return .detecting
    }

    /// 单张照片是否"零丢失可验证"：必需资源全部 ready 且无必需 failed。
    static func isVerified(asset: Asset, resources: [Resource]) -> Bool {
        let required = resources.filter { $0.isRequired }
        guard !required.isEmpty else { return false }
        return required.allSatisfy { $0.status == .ready }
    }
}
