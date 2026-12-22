import SwiftUI

/// 云空间照片网格（首页月份详情、相簿详情共用）：
/// 固定 3 列 1:1 网格；点按进全屏看图；长按进入多选，可批量「下载到相册」「删除云端」。
struct CloudAssetGrid: View {
    @ObservedObject var app: AppState
    let assets: [Asset]
    let emptySymbol: String
    let emptyTitle: String
    let emptyMessage: String

    @StateObject private var selection = MultiSelectModel()
    @State private var showDeleteConfirm = false

    private var allIDs: [String] { assets.map(\.id) }
    private var allSelected: Bool {
        !assets.isEmpty && assets.allSatisfy { selection.selectedIDs.contains($0.id) }
    }

    /// 家庭共享库：同一列表里出现多个上传者时，在缩略图左下角标出「我 / 对方 / 设备名」。
    private var hasMultipleOwners: Bool {
        Set(assets.map(\.deviceId)).count > 1
    }

    /// 自己设备在服务端登记的名字（用于判断对方名字是否与本机默认名 "iPhone" 撞名）。
    private var myOwnerName: String {
        guard let myID = app.auth.deviceId else { return "" }
        return (app.assets.first(where: { $0.deviceId == myID })?.ownerName ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func ownerLabel(for asset: Asset) -> String? {
        guard hasMultipleOwners else { return nil }
        if asset.deviceId == app.auth.deviceId { return "我" }
        let name = (asset.ownerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == myOwnerName { return "对方" }
        return name
    }

    var body: some View {
        GeometryReader { geo in
            let side = PhotoGridSpec.side(for: geo.size.width)
            ScrollView {
                if assets.isEmpty {
                    StatePlaceholder(
                        symbol: emptySymbol,
                        title: emptyTitle,
                        message: emptyMessage
                    )
                    .padding(.top, 48)
                } else {
                    LazyVGrid(columns: PhotoGridSpec.columns(side: side), spacing: PhotoGridSpec.spacing) {
                        ForEach(assets) { asset in
                            PhotoTile(
                                asset: asset,
                                state: app.state(for: asset),
                                isVideo: app.isVideo(asset),
                                side: side,
                                selectionMode: selection.isSelecting,
                                isSelected: selection.selectedIDs.contains(asset.id),
                                onLongPress: { selection.enter(with: asset.id) },
                                remoteThumbnail: {
                                    // 本机原片已删/取不到时，从当前云端下载原图生成缩略图（内存+磁盘缓存）。
                                    await CloudThumbnailLoader.shared.thumbnail(
                                        assetID: asset.id, baseURL: app.baseURL, token: app.activeToken
                                    )
                                },
                                ownerLabel: ownerLabel(for: asset)
                            ) {
                                if selection.isSelecting {
                                    selection.toggle(asset.id)
                                } else {
                                    open(asset)
                                }
                            }
                        }
                    }
                    .padding(PhotoGridSpec.padding)
                }
            }
        }
        .background(DSColor.background)
        .navigationBarBackButtonHidden(selection.isSelecting)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if selection.isSelecting {
                    Button(allSelected ? "取消全选" : "全选") {
                        selection.selectAll(allIDs)
                    }
                    .disabled(selection.isWorking)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if selection.isSelecting {
                    Button("完成") {
                        selection.exit()
                    }
                    .fontWeight(.semibold)
                    .disabled(selection.isWorking)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selection.isSelecting {
                SelectionBottomBar(
                    selectedCount: selection.selectedIDs.count,
                    isWorking: selection.isWorking,
                    statusText: selection.statusText,
                    actions: [
                        SelectionBarAction(
                            id: "download", title: "下载到相册",
                            systemImage: "arrow.down.to.line", destructive: false
                        ) {
                            Task { await downloadSelected() }
                        },
                        SelectionBarAction(
                            id: "delete", title: "删除云端",
                            systemImage: "trash", destructive: true
                        ) {
                            showDeleteConfirm = true
                        }
                    ]
                )
            }
        }
        .confirmationDialog("删除所选云端备份？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除云端备份（\(selection.selectedIDs.count) 项）", role: .destructive) {
                Task { await deleteSelected() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除云端备份，不会删除 iPhone 本机相册里的原片；删除后不可恢复。")
        }
        .alert("提示", isPresented: Binding(
            get: { selection.alertMessage != nil },
            set: { if !$0 { selection.alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(selection.alertMessage ?? "")
        }
    }

    @MainActor
    private func open(_ asset: Asset) {
        let items = assets.map { PhotoViewerItem(asset: $0, isVideo: app.isVideo($0)) }
        NotificationCenter.default.post(
            name: .openAssetDetail,
            object: AssetDetailTarget(items: items, assetID: asset.id)
        )
    }

    private func orderedSelectedIDs() -> [String] {
        assets.filter { selection.selectedIDs.contains($0.id) }.map(\.id)
    }

    /// 批量下载所选：从当前云端下载原始字节并还原写入 iPhone 相册（实况/视频同样原样还原）。
    private func downloadSelected() async {
        let ids = orderedSelectedIDs()
        guard !ids.isEmpty else { return }
        selection.isWorking = true
        selection.statusText = "正在下载 0/\(ids.count)…"
        let result = await app.restoreCloudAssets(ids) { done, total in
            selection.statusText = "正在下载 \(done)/\(total)…"
        }
        selection.isWorking = false
        selection.statusText = nil
        if result.succeeded > 0 {
            selection.exit()
            if result.failed > 0 {
                selection.alertMessage = "已下载 \(result.succeeded) 项，\(result.failed) 项失败" +
                    (result.firstError.map { "：\($0)" } ?? "")
            } else {
                selection.alertMessage = "已下载 \(result.succeeded) 项到相册（原始字节还原，保留实况与拍摄信息）"
            }
        } else {
            selection.alertMessage = "下载失败" + (result.firstError.map { "：\($0)" } ?? "")
        }
    }

    /// 批量删除所选云端备份（只删云端记录与资源，不动本机相册原片）。
    /// 家庭共享库：只能删自己上传的；对方上传的照片只可查看/下载。
    private func deleteSelected() async {
        let ids = orderedSelectedIDs()
        guard !ids.isEmpty else { return }
        let myID = app.auth.deviceId
        let ownedIDs = Set(assets.filter { $0.deviceId == myID }.map(\.id))
        let deletable = ids.filter { ownedIDs.contains($0) }
        guard !deletable.isEmpty else {
            selection.alertMessage = "对方上传的照片只能查看和下载，不能删除；只能删除自己上传的云端备份。"
            return
        }
        let skipped = ids.count - deletable.count
        selection.isWorking = true
        selection.statusText = "正在删除 0/\(deletable.count)…"
        let result = await app.deleteCloudAssets(deletable) { done, total in
            selection.statusText = "正在删除 \(done)/\(total)…"
        }
        selection.isWorking = false
        selection.statusText = nil
        if result.succeeded > 0 {
            selection.exit()
            let note = skipped > 0 ? "（已跳过 \(skipped) 项对方上传的照片）" : ""
            if result.failed > 0 {
                selection.alertMessage = "已删除 \(result.succeeded) 项，\(result.failed) 项失败\(note)" +
                    (result.firstError.map { "：\($0)" } ?? "")
            } else if skipped > 0 {
                selection.alertMessage = "已删除 \(result.succeeded) 项\(note)"
            }
        } else {
            selection.alertMessage = "删除失败" + (result.firstError.map { "：\($0)" } ?? "")
        }
    }
}
