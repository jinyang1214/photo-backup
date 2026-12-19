import Foundation

/// 线程安全的暂停标志：供非隔离的传输层回调读取，避免跨 actor 访问 ViewModel 的隔离属性。
final class PauseFlag {
    private let lock = NSLock()
    private var paused = false

    var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }

    func set(_ value: Bool) {
        lock.lock()
        paused = value
        lock.unlock()
    }
}
