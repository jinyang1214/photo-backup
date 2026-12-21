import Foundation
import Photos
import Combine

/// 本机相册照片的轻量视图模型：仅由 PHAsset 元数据构造，供首页「本机」空间分组展示。
/// 不含任何图像字节，不上传；缩略图仍由 ThumbnailLoader 按 localIdentifier 取。
struct LocalPhoto: Identifiable, Hashable {
    let id: String
    let creationDate: Date?
    let isLive: Bool
    let isVideo: Bool
}

/// 跨 Tab 共享的应用状态：配对、权限、资产清单、统计、备份编排。
@MainActor
final class AppState: ObservableObject {
    @Published private(set) var assets: [Asset] = []
    /// 本机相册全量照片/视频（首页「本机」空间用），按 creationDate 倒序。
    @Published private(set) var localPhotos: [LocalPhoto] = []
    @Published private(set) var stats: StatsData?
    @Published private(set) var failedAssetIDs: Set<String> = []
    @Published private(set) var hasMore = false
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var nextCursor = ""
    /// 本地相册中 mediaType == .video 的 localIdentifier 集合。
    /// 视频分类与格子徽章用本机 PHAsset 元数据判定，服务端契约与底层逻辑零改动（ADR-012）。
    @Published private(set) var videoLocalIdentifiers: Set<String> = []

    let auth: AuthService
    let photos: PhotosService
    let sync: IncrementalSyncService
    let backup: BackupCoordinator

    private let network: NetworkService
    private var cancellables = Set<AnyCancellable>()
    /// 云空间清单加载：(1) 同一时刻只有一个加载任务，新的加载会取消旧任务并接管；
    /// (2) 每次加载带自增序号，旧任务即使晚到也不会覆盖新结果（避免多个 reset 把列表打回第一页）。
    private var cloudLoadTask: Task<Void, Never>?
    private var cloudLoadSeq = 0

    /// 依赖的 Service 均为 @MainActor，其构造必须在 MainActor 隔离上下文进行。
    /// 默认参数会在调用点（非隔离）求值，故改为可选并在 init 体内构造（Swift 6 并发检查）。
    init(
        auth: AuthService? = nil,
        photos: PhotosService? = nil,
        sync: IncrementalSyncService? = nil,
        network: NetworkService = .shared
    ) {
        let resolvedAuth = auth ?? AuthService()
        let resolvedPhotos = photos ?? PhotosService()
        let resolvedSync = sync ?? IncrementalSyncService()
        self.auth = resolvedAuth
        self.photos = resolvedPhotos
        self.sync = resolvedSync
        self.network = network
        self.backup = BackupCoordinator(auth: resolvedAuth, photos: resolvedPhotos)
        // 登记主备份器：场景切换 / 系统后台任务通过它续跑同一轮，避免重复起会话。
        BackupSession.main = self.backup

        NotificationCenter.default.publisher(for: NetworkService.unauthorizedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.auth.handleUnauthorized() }
            .store(in: &cancellables)

        // 回到前台：重探线路（在家切局域网直连，出门回退 Tailscale）。
        NotificationCenter.default.publisher(for: .appDidBecomeActive)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in await self?.auth.resolveEndpoint(force: true) }
            }
            .store(in: &cancellables)

        // 传输层失败（超时/断线）：按冷却时间重探线路，避免困在失效线路上。
        NotificationCenter.default.publisher(for: NetworkService.transportFailedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in await self?.auth.resolveEndpoint() }
            }
            .store(in: &cancellables)

        // 全屏看图里删除云端资产成功：从清单移除并刷新统计（本机照片列表不动）。
        NotificationCenter.default.publisher(for: .cloudAssetDeleted)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let id = note.object as? String else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.assets.removeAll { $0.id == id }
                    await self.loadStats()
                }
            }
            .store(in: &cancellables)

        // 全屏看图里删除本机相册原片成功：重新枚举本机照片快照。
        NotificationCenter.default.publisher(for: .localPhotoDeleted)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshMediaTypes()
                }
            }
            .store(in: &cancellables)
    }

    /// 当前活动云端地址（仅备机模式为家中电脑，其余为公司主机）与显式凭证。
    var baseURL: String { auth.activeBaseURL }
    var activeToken: String? { auth.activeToken }

    func bootstrap() async {
        photos.refreshAuthorization()
        refreshMediaTypes()
        await auth.resolveEndpoint()
        // 已拿到云空间清单或正在加载时，不因切回标签页/视图重建再次重置（否则会把翻到一半的列表打回第一页）；
        // 需要最新清单由下拉刷新、切换写入位置、备份完成后触发。
        if assets.isEmpty && !isLoading {
            await loadAssets(reset: true)
        }
        await loadStats()
    }

    /// 一次枚举本机 PHAsset 元数据，缓存视频身份与本机快照，供分类/徽章/首页「本机」展示（不做解码、不上传）。
    func refreshMediaTypes() {
        let all = photos.fetchAllAssets()
        videoLocalIdentifiers = Set(all.filter { $0.mediaType == .video }.map(\.localIdentifier))
        localPhotos = all.map {
            LocalPhoto(
                id: $0.localIdentifier,
                creationDate: $0.creationDate,
                isLive: $0.mediaSubtypes.contains(.photoLive),
                isVideo: $0.mediaType == .video
            )
        }
    }

    func isVideo(_ asset: Asset) -> Bool {
        guard let id = asset.localIdentifier else { return false }
        return videoLocalIdentifiers.contains(id)
    }

    /// 拉取云空间清单（服务端按页返回，按 nextCursor 自动翻完所有页）。
    /// 整个翻页循环放在独立 Task 中执行，并采用「单飞 + 序号」：
    /// - 同一时刻只有一个加载在跑；新的加载会取消旧的，不会出现多个循环反复 reset、互相覆盖把列表打回第一页；
    /// - 只有当前序号的加载才能写回 assets，旧任务晚到也不会覆盖新结果；
    /// - 视图 .task / .refreshable 被取消不影响翻页继续（加载完成后自行收尾 isLoading）。
    func loadAssets(reset: Bool) async {
        guard auth.isPaired, !auth.activeBaseURL.isEmpty else { return }
        cloudLoadSeq += 1
        let seq = cloudLoadSeq
        cloudLoadTask?.cancel()
        isLoading = true
        errorMessage = nil
        let base = auth.activeBaseURL
        let token = auth.activeToken
        let seedAssets: [Asset] = reset ? [] : assets
        let seedCursor: String = reset ? "" : nextCursor

        let task = Task.detached(priority: .userInitiated) { [weak self] () -> Void in
            var collected = seedAssets
            var seen = Set(collected.map(\.id))
            var cursor = seedCursor
            var done = false
            do {
                while !done {
                    if Task.isCancelled { return }
                    var query: [URLQueryItem]? = nil
                    if !cursor.isEmpty {
                        query = [URLQueryItem(name: "since", value: cursor)]
                    }
                    let list: AssetListData = try await NetworkService.shared.requestPersistent(
                        baseURL: base, path: "/assets", query: query, token: token
                    )
                    if Task.isCancelled { return }
                    let fresh = list.assets.filter { seen.insert($0.id).inserted }
                    collected.append(contentsOf: fresh)
                    let next = list.nextCursor
                    done = next.isEmpty || list.assets.isEmpty || next == cursor
                    cursor = done ? "" : next
                    let snapshot = collected
                    let cursorSnapshot = cursor
                    let hasMoreSnapshot = !done
                    await MainActor.run {
                        guard let self, self.cloudLoadSeq == seq else { return }
                        self.assets = snapshot
                        self.nextCursor = cursorSnapshot
                        self.hasMore = hasMoreSnapshot
                    }
                }
                await MainActor.run {
                    guard let self, self.cloudLoadSeq == seq else { return }
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    guard let self, self.cloudLoadSeq == seq else { return }
                    self.isLoading = false
                    // 被更新的加载取消 / 视图切换取消：不弹「同步失败」，保留已取到的清单。
                    let ns = error as NSError
                    let cancelled = Task.isCancelled
                        || (ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled)
                    if !cancelled {
                        self.errorMessage = error.localizedDescription
                    }
                }
            }
        }
        cloudLoadTask = task
        await task.value
    }

    func loadStats() async {
        guard auth.isPaired else { return }
        do {
            let value: StatsData = try await network.request(
                baseURL: auth.activeBaseURL, path: "/stats", token: auth.activeToken
            )
            stats = value
            failedAssetIDs = Set(value.failedItems.map(\.assetId))
            // 成功刷新即清掉上一次的残留错误提示（例如请求被取消的 cancelled）。
            errorMessage = nil
        } catch {
            // 视图切换导致 .task 被取消时也会抛 cancelled：不弹「同步失败」误导用户。
            let ns = error as NSError
            let cancelled = Task.isCancelled || (ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled)
            if !cancelled {
                errorMessage = error.localizedDescription
            }
        }
    }

    func state(for asset: Asset) -> BackupState {
        BackupState.derive(
            asset: asset,
            resources: nil, // 网格不逐格拉资源，避免 N+1；资源级详情见 DetailViewModel
            hasUploadSession: backup.partialAssets.contains(asset.id),
            serverReportsFailure: failedAssetIDs.contains(asset.id)
        )
    }

    func startBackup() {
        let all = photos.fetchAllAssets()
        // 顺带刷新视频身份与本机快照，避免两次全库枚举。
        videoLocalIdentifiers = Set(all.filter { $0.mediaType == .video }.map(\.localIdentifier))
        localPhotos = all.map {
            LocalPhoto(
                id: $0.localIdentifier,
                creationDate: $0.creationDate,
                isLive: $0.mediaSubtypes.contains(.photoLive),
                isVideo: $0.mediaType == .video
            )
        }
        backup.start(assets: all)
    }

    /// 多选「备份所选」：只把选中的本机照片交给备份编排；已有备份在进行时返回 false。
    @discardableResult
    func startBackup(localIDs: Set<String>) -> Bool {
        guard !backup.isRunning, !localIDs.isEmpty else { return false }
        let all = photos.fetchAllAssets()
        let subset = all.filter { localIDs.contains($0.localIdentifier) }
        guard !subset.isEmpty else { return false }
        return backup.start(assets: subset)
    }

    // MARK: - 多选批量操作（云端下载/删除、本机删除）

    struct BatchResult {
        let succeeded: Int
        let failed: Int
        let firstError: String?
    }

    /// 批量下载所选云端资产并还原到 iPhone 相册（逐项下载校验后写回；单项失败不中断其余）。
    func restoreCloudAssets(_ ids: [String], onProgress: (@MainActor (Int, Int) -> Void)? = nil) async -> BatchResult {
        guard !ids.isEmpty else { return BatchResult(succeeded: 0, failed: 0, firstError: nil) }
        let recordID = TransferHistoryStore.shared.begin(kind: .download, total: ids.count)
        var ok = 0
        var failed = 0
        var firstError: String?
        for (index, id) in ids.enumerated() {
            onProgress?(index, ids.count)
            do {
                _ = try await CloudRestoreService.restoreAsset(
                    assetID: id, baseURL: auth.activeBaseURL, token: auth.activeToken
                )
                ok += 1
            } catch {
                failed += 1
                if firstError == nil { firstError = error.localizedDescription }
            }
            TransferHistoryStore.shared.update(
                recordID, completed: index + 1, succeeded: ok, failed: failed, detail: firstError
            )
        }
        onProgress?(ids.count, ids.count)
        if ok > 0 {
            // 还原成功会往系统相册新增照片：刷新本机快照与视频身份。
            refreshMediaTypes()
        }
        let status: TransferRecord.Status = failed == 0 ? .completed : (ok > 0 ? .partial : .failed)
        TransferHistoryStore.shared.finish(
            recordID, status: status, completed: ids.count, succeeded: ok, failed: failed, detail: firstError
        )
        return BatchResult(succeeded: ok, failed: failed, firstError: firstError)
    }

    /// 批量删除云端备份（只删服务端资产记录与资源，不动本机相册原片）。
    func deleteCloudAssets(_ ids: [String], onProgress: (@MainActor (Int, Int) -> Void)? = nil) async -> BatchResult {
        var ok = 0
        var failed = 0
        var firstError: String?
        struct DeletedResult: Decodable { let deleted: Bool }
        for (index, id) in ids.enumerated() {
            onProgress?(index, ids.count)
            do {
                let _: DeletedResult = try await network.request(
                    baseURL: auth.activeBaseURL, path: "/assets/\(id)", method: "DELETE", token: auth.activeToken
                )
                assets.removeAll { $0.id == id }
                ok += 1
            } catch {
                failed += 1
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        onProgress?(ids.count, ids.count)
        if ok > 0 { await loadStats() }
        return BatchResult(succeeded: ok, failed: failed, firstError: firstError)
    }

    /// 批量从 iPhone 相册删除原片（系统弹一次确认；云端备份保留）。用户取消系统确认框不算失败。
    func deleteLocalPhotos(_ ids: Set<String>) async -> BatchResult {
        let phAssets = ids.compactMap { photos.asset(withLocalIdentifier: $0) }
        guard !phAssets.isEmpty else {
            return BatchResult(succeeded: 0, failed: ids.count, firstError: "本机相册里找不到所选照片（可能已被删除）")
        }
        do {
            try await PhotosService.deleteFromLibrary(assets: phAssets)
            let removed = Set(phAssets.map(\.localIdentifier))
            refreshMediaTypes()
            // 防止系统索引瞬时未刷新：直接剔除本次删除项，界面立即更新。
            localPhotos.removeAll { removed.contains($0.id) }
            videoLocalIdentifiers.subtract(removed)
            return BatchResult(succeeded: removed.count, failed: max(0, ids.count - removed.count), firstError: nil)
        } catch {
            let ns = error as NSError
            if ns.domain == "PHPhotosErrorDomain" && ns.code == 3072 {
                // 用户在系统确认框点取消：不是错误，保持当前选择。
                return BatchResult(succeeded: 0, failed: 0, firstError: nil)
            }
            return BatchResult(succeeded: 0, failed: ids.count, firstError: error.localizedDescription)
        }
    }

    func refreshAfterBackup() async {
        await loadAssets(reset: true)
        await loadStats()
    }

    /// 切换写入位置 / 添加或移除备机后：清空旧云空间快照并从当前活动云端重新加载
    /// （仅备机模式读家中电脑，其余读主机），避免短暂展示另一台电脑的旧数据。
    func reloadCloud() async {
        assets = []
        stats = nil
        failedAssetIDs = []
        nextCursor = ""
        hasMore = false
        errorMessage = nil
        await loadAssets(reset: true)
        await loadStats()
    }
}
