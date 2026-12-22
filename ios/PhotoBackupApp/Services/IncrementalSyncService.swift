import Foundation
import Photos

/// 增量同步（ADR-007）：
/// - 运行时：PHPhotoLibraryChangeObserver 实时刷新 UI
/// - 跨启动：PHPersistentChangeToken 持久化变更；token 过期 → 全量重同步
/// 两者都用 Photos 官方 API，iOS 16+ 才支持 fetchPersistentChanges。
@MainActor
final class IncrementalSyncService: ObservableObject {
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var requiresFullResync: Bool = false

    private let tokenKey = "photos.persistentChangeToken"
    private var observerToken: ObserverBox?

    /// 变更集合：插入/更新用于备份，删除用于软删标记。
    struct Changes {
        var insertedIDs: Set<String> = []
        var updatedIDs: Set<String> = []
        var deletedIDs: Set<String> = []
        var isEmpty: Bool { insertedIDs.isEmpty && updatedIDs.isEmpty && deletedIDs.isEmpty }
    }

    init() {
        startObserving()
    }

    // 说明：本服务在 AppState 中创建一次，生命周期等同 App。
    // 观察盒对 self 为弱引用，App 退出时随进程释放，无需在 deinit 中访问 actor 隔离属性。

    // MARK: - 运行时观察

    private func startObserving() {
        let box = ObserverBox { [weak self] in
            Task { @MainActor in self?.handleLibraryChange() }
        }
        PHPhotoLibrary.shared().register(box)
        observerToken = box
    }

    private func handleLibraryChange() {
        // 运行时的实时刷新由 ViewModel 订阅 objectWillChange 触发重新枚举。
        objectWillChange.send()
    }

    // MARK: - 跨启动增量

    /// 取出自上次成功同步以来的变更 localIdentifier。
    /// 无 token / token 过期 / 解析失败 → 返回 nil，调用方必须做一次全量重同步。
    func changesSinceLastSync() -> Changes? {
        guard let token = loadToken() else {
            requiresFullResync = true
            return nil
        }
        do {
            let result = try PHPhotoLibrary.shared().fetchPersistentChanges(since: token)
            var changes = Changes()
            for change in result {
                guard let details = try? change.changeDetails(for: .asset) else { continue }
                changes.insertedIDs.formUnion(details.insertedLocalIdentifiers)
                changes.updatedIDs.formUnion(details.updatedLocalIdentifiers)
                changes.deletedIDs.formUnion(details.deletedLocalIdentifiers)
            }
            return changes
        } catch {
            // 任何错误（含 PHPhotosError.persistentChangeTokenExpired）都按 token 失效处理：
            // 丢弃 token + 全量重同步，绝不静默用陈旧游标继续增量。
            clearToken()
            requiresFullResync = true
            return nil
        }
    }

    /// 全量同步成功后调用，把当前库状态固化为新基准 token。
    func commitCurrentState() {
        let token = PHPhotoLibrary.shared().currentChangeToken
        saveToken(token)
        requiresFullResync = false
        lastSyncDate = Date()
    }

    // MARK: - token 持久化（NSSecureCoding）

    private func loadToken() -> PHPersistentChangeToken? {
        guard let data = UserDefaults.standard.data(forKey: tokenKey) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(
            ofClass: PHPersistentChangeToken.self, from: data
        )
    }

    private func saveToken(_ token: PHPersistentChangeToken) {
        guard let data = try? NSKeyedArchiver.archivedData(
            withRootObject: token, requiringSecureCoding: true
        ) else { return }
        UserDefaults.standard.set(data, forKey: tokenKey)
    }

    private func clearToken() {
        UserDefaults.standard.removeObject(forKey: tokenKey)
    }
}

// MARK: - 静态快捷入口（备份流水线用，不依赖实例）

extension IncrementalSyncService {
    /// 与实例 tokenKey 同键：跨启动固化的 Photos 持久化变更令牌。
    static let sharedTokenKey = "photos.persistentChangeToken"

    /// 自上次成功备份以来是否有新增/修改；无令牌/令牌失效/解析失败返回 nil（未知，调用方按全量处理）。
    static func pendingLocalChanges() -> Changes? {
        guard let data = UserDefaults.standard.data(forKey: sharedTokenKey),
              let token = try? NSKeyedUnarchiver.unarchivedObject(
                  ofClass: PHPersistentChangeToken.self, from: data
              ) else { return nil }
        do {
            let result = try PHPhotoLibrary.shared().fetchPersistentChanges(since: token)
            var changes = Changes()
            for change in result {
                guard let details = try? change.changeDetails(for: .asset) else { continue }
                changes.insertedIDs.formUnion(details.insertedLocalIdentifiers)
                changes.updatedIDs.formUnion(details.updatedLocalIdentifiers)
                changes.deletedIDs.formUnion(details.deletedLocalIdentifiers)
            }
            return changes
        } catch {
            return nil
        }
    }

    /// 把当前照片库状态固化为新令牌（整轮备份成功后调用）。
    static func commitCurrentTokenToDisk() {
        let token = PHPhotoLibrary.shared().currentChangeToken
        guard let data = try? NSKeyedArchiver.archivedData(
            withRootObject: token, requiringSecureCoding: true
        ) else { return }
        UserDefaults.standard.set(data, forKey: sharedTokenKey)
    }
}

/// PHPhotoLibraryChangeObserver 需要 NSObject 子类，用闭包盒桥接。
private final class ObserverBox: NSObject, PHPhotoLibraryChangeObserver {
    private let onChange: () -> Void
    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        super.init()
    }
    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { self.onChange() }
    }
}
