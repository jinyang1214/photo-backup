import SwiftUI
import Photos

/// 相似图清理：扫描本机已备份照片，按感知哈希聚类成相似组；每组由用户勾选要删的，
/// 只删本机原片、云端保留。算法仅作建议，绝不自动删除。
struct SimilarPhotosView: View {
    @ObservedObject var app: AppState

    @State private var groups: [CleanupService.SimilarGroup] = []
    /// 待删除的 localIdentifier（用户逐张勾选）。
    @State private var toDelete: Set<String> = []
    @State private var isScanning = false
    @State private var scanned = 0
    @State private var total = 0
    @State private var isWorking = false
    @State private var showConfirm = false
    @State private var resultMessage: String?
    @State private var didScan = false

    private var selectedCandidates: [CleanupService.Candidate] {
        let all = groups.flatMap(\.candidates)
        return all.filter { toDelete.contains($0.id) }
    }

    private var selectedBytes: Int64 { CleanupService.totalBytes(selectedCandidates) }

    var body: some View {
        Group {
            if isScanning {
                scanningView
            } else if !didScan {
                introView
            } else if groups.isEmpty {
                emptyResultView
            } else {
                resultView
            }
        }
        .background(DSColor.background)
        .navigationTitle("清理相似图")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if didScan && !isScanning && !groups.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重新扫描") { Task { await scan() } }
                        .disabled(isWorking)
                }
            }
        }
        .alert("确认删除", isPresented: $showConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除 \(selectedCandidates.count) 张", role: .destructive) {
                Task { await deleteSelected() }
            }
        } message: {
            Text("将从 iPhone 本机删除选中的 \(selectedCandidates.count) 张相似照片（约 \(CleanupHomeView.formatBytes(selectedBytes))）。云端备份完整保留，可随时在云空间查看或下载。")
        }
    }

    // MARK: - 引导页

    private var introView: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "square.on.square.dashed")
                .font(.system(size: 60))
                .foregroundStyle(DSColor.accent)
            VStack(spacing: 8) {
                Text("找出构图相近的照片")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(DSColor.fg)
                Text("扫描你已备份的照片，用图像指纹把画面相似的归为一组。每组删哪些完全由你决定，算法不会自动删除任何照片。")
                    .font(.body)
                    .foregroundStyle(DSColor.fg2)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)

            VStack(alignment: .leading, spacing: 8) {
                tip("只扫描已完整备份的照片")
                tip("连拍、同场景不同角度可能被判为相似，请以肉眼确认为准")
                tip("删除只影响本机，云端备份始终保留")
            }
            .padding(16)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 24)

            Button {
                Task { await scan() }
            } label: {
                Text("开始扫描")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .tint(DSColor.accent)
            .padding(.horizontal, 24)
            Spacer()
        }
    }

    private func tip(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(DSColor.success)
            Text(text)
                .font(.caption)
                .foregroundStyle(DSColor.fg2)
        }
    }

    // MARK: - 扫描中

    private var scanningView: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView(value: total > 0 ? Double(scanned) / Double(total) : 0)
                .progressViewStyle(.circular)
                .scaleEffect(1.6)
            Text("正在分析照片指纹…")
                .font(.headline)
                .foregroundStyle(DSColor.fg)
            Text("\(scanned) / \(total) 张")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(DSColor.fg2)
            Text("首次扫描需要一点时间，之后可点「重新扫描」")
                .font(.caption)
                .foregroundStyle(DSColor.meta)
            Spacer()
        }
        .padding(24)
    }

    // MARK: - 空结果

    private var emptyResultView: some View {
        VStack(spacing: 16) {
            Spacer()
            StatePlaceholder(
                symbol: "checkmark.rectangle.stack",
                title: "没有找到相似照片",
                message: "扫描范围内没有构图相近的照片，或相似照片少于 2 张。",
                actionTitle: "重新扫描"
            ) { Task { await scan() } }
            Spacer()
        }
    }

    // MARK: - 结果列表

    private var resultView: some View {
        VStack(spacing: 0) {
            if let resultMessage {
                Text(resultMessage)
                    .font(.caption)
                    .foregroundStyle(DSColor.accent)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("发现 \(groups.count) 组相似照片，勾选要删除的（至少每组保留一张）")
                        .font(.caption)
                        .foregroundStyle(DSColor.fg2)
                    ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                        groupSection(group, index: index)
                    }
                    noteCard
                }
                .padding(16)
            }
            safeAreaInsetBar
        }
    }

    private func groupSection(_ group: CleanupService.SimilarGroup, index: Int) -> some View {
        let ids = group.candidates.map(\.id)
        let deletedInGroup = ids.filter { toDelete.contains($0) }.count
        let canDeleteAll = deletedInGroup >= ids.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("第 \(index + 1) 组 · \(ids.count) 张")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DSColor.fg)
                Spacer()
                if deletedInGroup > 0 {
                    Text("已选删 \(deletedInGroup) 张")
                        .font(.caption)
                        .foregroundStyle(DSColor.danger)
                }
                Button(canDeleteAll ? "全部保留" : "只留第一张") {
                    if canDeleteAll {
                        for id in ids { toDelete.remove(id) }
                    } else {
                        for id in ids.dropFirst() { toDelete.insert(id) }
                        if let first = ids.first { toDelete.remove(first) }
                    }
                }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(DSColor.accent)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(zip(group.candidates, group.hashes)), id: \.0.id) { candidate, hash in
                        let isMarked = toDelete.contains(candidate.id)
                        similarThumb(
                            localIdentifier: candidate.id,
                            similarity: groupHighestSimilarity(hash, in: group.hashes),
                            marked: isMarked
                        ) {
                            if isMarked { toDelete.remove(candidate.id) }
                            else { toDelete.insert(candidate.id) }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    /// 该张与组内其它张的最高相似度，用于展示（不参与删除判定）。
    private func groupHighestSimilarity(_ hash: UInt64, in hashes: [UInt64]) -> Int {
        var best = 0
        for other in hashes where other != hash {
            best = max(best, CleanupService.similarity(hash, other))
        }
        return best
    }

    private func similarThumb(
        localIdentifier: String,
        similarity: Int,
        marked: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        ZStack(alignment: .topTrailing) {
            CleanupThumb(localIdentifier: localIdentifier, side: 92)
            if marked {
                Color.black.opacity(0.45)
                    .frame(width: 92, height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.white)
                    .padding(4)
            }
            VStack {
                Spacer()
                HStack {
                    Text("相似 \(similarity)%")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.55), in: Capsule())
                    Spacer(minLength: 0)
                }
            }
            .frame(width: 92, height: 92)
            .padding(4)
        }
        .frame(width: 92, height: 92)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marked ? "已标记删除，点击取消" : "点击标记删除")
    }

    private var safeAreaInsetBar: some View {
        VStack(spacing: 8) {
            HStack {
                Text("\(selectedCandidates.count) 张待删 · 约 \(CleanupHomeView.formatBytes(selectedBytes))")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(DSColor.fg2)
                Spacer()
                Button("全选各组其余") { selectAllButFirst() }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(DSColor.accent)
            }
            Button {
                showConfirm = true
            } label: {
                HStack {
                    if isWorking { ProgressView().tint(.white) }
                    Text(isWorking ? "正在删除…" : "删除所选 \(selectedCandidates.count) 张")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent)
            .tint(DSColor.danger)
            .disabled(isWorking || selectedCandidates.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    private var noteCard: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(DSColor.info)
            Text("相似图由图像指纹推测，连拍或同一场景不同角度都可能被归为一组，请以肉眼确认为准。删掉的只是本机原片，云端备份始终保留。")
                .font(.caption)
                .foregroundStyle(DSColor.fg2)
        }
        .padding(12)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 动作

    private func selectAllButFirst() {
        toDelete.removeAll()
        for group in groups {
            for id in group.candidates.map(\.id).dropFirst() {
                toDelete.insert(id)
            }
        }
    }

    @MainActor
    private func scan() async {
        isScanning = true
        didScan = false
        scanned = 0
        resultMessage = nil
        toDelete.removeAll()
        let ready = CleanupService.readyLocalIdentifiers(assets: app.assets)
        let all = app.photos.fetchAllAssets()
        let candidates = CleanupService.candidates(allAssets: all, readyIDs: ready)
        total = candidates.count
        let found = await CleanupService.scanSimilarGroups(candidates: candidates) { done, all in
            self.scanned = done
            self.total = all
        }
        groups = found
        isScanning = false
        didScan = true
    }

    @MainActor
    private func deleteSelected() async {
        let ids = selectedCandidates.map(\.id)
        guard !ids.isEmpty else { return }
        isWorking = true
        resultMessage = nil
        let result = await app.deleteLocalPhotos(Set(ids))
        isWorking = false
        if result.succeeded > 0 {
            let successText = "已删除 \(result.succeeded) 张相似照片" +
                (result.failed > 0 ? "，\(result.failed) 张失败" : "") + "，云端备份不受影响。"
            toDelete.removeAll()
            await scan()
            resultMessage = successText
        } else if let error = result.firstError {
            resultMessage = "删除失败：\(error)"
        }
    }
}
