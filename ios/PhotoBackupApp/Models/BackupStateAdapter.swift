import Foundation

/// QA 契约适配层：把七态派生结果暴露为 QA TestFixtures 约定的字符串三元组。
/// QA 断言逐字来自 UIUX.md 67-77 权威表（label / sfSymbol / semanticColor），断言不变。
/// 生产代码仍以 BackupState 枚举为准，本适配层只是无副作用的映射，便于测试直接比对。
enum BackupStateAdapter {
    /// 与 QA VisibleState 同形的轻量值（字段名一致，便于直接赋值）。
    struct Visible: Equatable {
        var label: String
        var sfSymbol: String
        var semanticColor: String
    }

    /// 从服务端四态 + 资源快照派生 QA 可见态。
    /// - Parameters:
    ///   - status: assets.status 字符串（pending/partial/ready/deleted）
    ///   - isExcluded: 是否被软删/排除（true 等价于 deleted）
    ///   - resources: (status, isRequired, offset) 三元组数组
    static func derive(
        status: String,
        isExcluded: Bool = false,
        resources: [(status: String, isRequired: Bool, offset: Int64)] = []
    ) -> Visible {
        let assetStatus = AssetStatus(rawValue: status) ?? .pending
        let effectiveStatus: AssetStatus = isExcluded ? .deleted : assetStatus

        let mapped = resources.map { tuple in
            Resource(
                status: ResourceStatus(rawValue: tuple.status) ?? .pending,
                isRequired: tuple.isRequired,
                offset: tuple.offset
            )
        }

        let asset = Asset(status: effectiveStatus)
        let state: BackupState
        if mapped.isEmpty {
            // 资源清单为空：走服务端四态降级（QA IOS-STATE-08 侦测中/未备份）。
            state = BackupState.derive(asset: asset, resources: [])
        } else {
            state = BackupState.derive(asset: asset, resources: mapped)
        }

        return Visible(
            label: state.label,
            sfSymbol: state.symbolName,
            semanticColor: state.semanticColor
        )
    }
}
