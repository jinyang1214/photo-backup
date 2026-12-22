import Foundation
import Combine

/// 一次备份或「下载到相册」会话记录（持久化在 UserDefaults，最多保留 30 条）。
struct TransferRecord: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case backup, download
    }

    enum Status: String, Codable {
        case running, completed, partial, failed, cancelled
    }

    let id: UUID
    let kind: Kind
    let startedAt: Date
    var finishedAt: Date?
    var total: Int
    var completed: Int
    var succeeded: Int
    var failed: Int
    var bytes: Int64
    var detail: String?
    var status: Status
}

/// 备份 / 下载记录与进度存储：BackupCoordinator（备份会话）、AppState/DetailViewModel（下载到相册）写入，
/// 「备份」页读取展示。进行中的记录实时更新，结束后落盘；上次异常退出的 running 记录在下次启动标记为已停止。
@MainActor
final class TransferHistoryStore: ObservableObject {
    static let shared = TransferHistoryStore()

    @Published private(set) var records: [TransferRecord] = []

    private let storageKey = "transfer.history.v1"
    private let maxRecords = 30

    init() {
        load()
    }

    @discardableResult
    func begin(kind: TransferRecord.Kind, total: Int, detail: String? = nil) -> UUID {
        let record = TransferRecord(
            id: UUID(),
            kind: kind,
            startedAt: Date(),
            finishedAt: nil,
            total: max(0, total),
            completed: 0,
            succeeded: 0,
            failed: 0,
            bytes: 0,
            detail: detail,
            status: .running
        )
        var list = records
        list.insert(record, at: 0)
        if list.count > maxRecords { list = Array(list.prefix(maxRecords)) }
        records = list
        save()
        return record.id
    }

    /// 更新进行中记录的进度（每处理完一张/一项调用一次，不频繁写盘）。
    /// total 用于对账后把「全部照片数」改成「实际待上传数」。
    func update(
        _ id: UUID,
        completed: Int? = nil,
        succeeded: Int? = nil,
        failed: Int? = nil,
        bytes: Int64? = nil,
        total: Int? = nil,
        detail: String? = nil
    ) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        var list = records
        var record = list[index]
        if let total { record.total = total }
        if let completed { record.completed = completed }
        if let succeeded { record.succeeded = succeeded }
        if let failed { record.failed = failed }
        if let bytes { record.bytes = bytes }
        if let detail { record.detail = detail }
        list[index] = record
        records = list
    }

    func finish(
        _ id: UUID,
        status: TransferRecord.Status,
        completed: Int? = nil,
        succeeded: Int? = nil,
        failed: Int? = nil,
        bytes: Int64? = nil,
        detail: String? = nil
    ) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        var list = records
        var record = list[index]
        record.status = status
        record.finishedAt = Date()
        if let completed { record.completed = completed }
        if let succeeded { record.succeeded = succeeded }
        if let failed { record.failed = failed }
        if let bytes { record.bytes = bytes }
        if let detail { record.detail = detail }
        list[index] = record
        records = list
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([TransferRecord].self, from: data) else { return }
        let now = Date()
        records = decoded.prefix(maxRecords).map { raw in
            var record = raw
            if record.status == .running {
                record.status = .cancelled
                record.finishedAt = record.finishedAt ?? now
                record.detail = record.detail ?? "上次未完成（App 已退出）"
            }
            return record
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
