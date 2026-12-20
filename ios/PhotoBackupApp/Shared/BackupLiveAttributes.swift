import Foundation
import ActivityKit

/// 实时活动数据结构：App 与灵动岛/锁屏 Widget 扩展共用同一份声明（两个 Target 都编译本文件）。
/// 只放纯数据结构，不依赖 SwiftUI / UIKit，避免扩展链接主 App 的界面代码。
@available(iOS 16.1, *)
struct BackupLiveAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 备份中 / 已暂停 / 已完成 / 部分完成 / 失败 / 已取消
        var phase: String
        var completed: Int
        var total: Int
        /// 当前正在处理的文件与资源进度（截取短文案，避免超过 4KB 负载上限）。
        var detail: String
        var speed: String
        var failed: Int
    }

    /// 写入目标：家中备机 / 公司主机 / 双写。
    var target: String
}
