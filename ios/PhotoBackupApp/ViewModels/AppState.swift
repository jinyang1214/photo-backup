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
        await loadAssets(reset: true)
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

    func loadAssets(reset: Bool) async {
        guard auth.isPaired, !auth.activeBaseURL.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        let cursor = reset ? nil : (nextCursor.isEmpty ? nil : nextCursor)
        var query: [URLQueryItem]? = nil
        if let cursor { query = [URLQueryItem(name: "since", value: cursor)] }

        do {
            let list: AssetListData = try await network.request(
                baseURL: auth.activeBaseURL, path: "/assets", query: query, token: auth.activeToken
            )
            if reset {
                assets = list.assets
            } else {
                // 按 id 去重合并，避免分页游标重叠导致重复格子。
                var seen = Set(assets.map(\.id))
                assets += list.assets.filter { seen.insert($0.id).inserted }
            }
            nextCursor = list.nextCursor
            hasMore = !list.nextCursor.isEmpty
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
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
            errorMessage = error.localizedDescription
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
