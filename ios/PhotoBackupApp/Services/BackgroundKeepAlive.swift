import Foundation
import AVFoundation
import UIKit

/// 锁屏/后台继续备份的静音音频保活。
/// iOS 在 App 进入后台约 30 秒后会收回普通后台任务；备份进行中时用一条极低声压的循环音频
/// 保持进程处于音频后台模式（Info.plist: UIBackgroundModes = audio），备份结束/暂停/取消即停止。
/// 不触碰原图导出与上传链路；音频会话失败时自动退化为「后台时间到 → 暂停 → 回前台续传」。
@MainActor
final class BackgroundKeepAlive {
    static let shared = BackgroundKeepAlive()

    static let defaultsKey = "backup.background.keepalive"

    /// 默认开启；设置页可关闭。
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    private var player: AVAudioPlayer?
    private var silenceURL: URL?

    /// 静音音频是否正在播放（即保活是否生效）。
    var isActive: Bool {
        player?.isPlaying ?? false
    }

    func start() {
        if isActive { return }
        do {
            let session = AVAudioSession.sharedInstance()
            // .mixWithOthers：不打断用户正在播放的音乐/视频；静音流与它们混音。
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let url = try silenceFileURL()
            let p = try AVAudioPlayer(contentsOf: url)
            p.numberOfLoops = -1
            p.volume = 1.0
            p.prepareToPlay()
            guard p.play() else {
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                return
            }
            player = p
        } catch {
            // 音频会话不可用（被通话/其他 App 占用等）：不报错，交给后台时间到后的优雅暂停兜底。
            player = nil
        }
    }

    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// 生成并缓存 1 秒的 8kHz 单声道 WAV：幅度 ±1（约 -90dB，人耳不可闻），确保不是纯数字静音流。
    private func silenceFileURL() throws -> URL {
        if let silenceURL, FileManager.default.fileExists(atPath: silenceURL.path) {
            return silenceURL
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("babe-keepalive-silence.wav")
        try Self.makeSilentWAV().write(to: url, options: .atomic)
        silenceURL = url
        return url
    }

    private static func makeSilentWAV() -> Data {
        let sampleRate: UInt32 = 8000
        let sampleCount = Int(sampleRate) // 1 秒
        let dataSize = UInt32(sampleCount * 2) // 16-bit 单声道
        var data = Data(capacity: 44 + Int(dataSize))

        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: Array("RIFF".utf8))
        appendLE(UInt32(36) + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendLE(UInt32(16))          // fmt chunk size
        appendLE(UInt16(1))           // PCM
        appendLE(UInt16(1))           // mono
        appendLE(sampleRate)          // sample rate
        appendLE(sampleRate * 2)      // byte rate
        appendLE(UInt16(2))           // block align
        appendLE(UInt16(16))          // bits per sample
        data.append(contentsOf: Array("data".utf8))
        appendLE(dataSize)
        // 0.5Hz 极低幅度方波（每 4000 采样翻转），不可闻但持续有采样输出。
        for i in 0..<sampleCount {
            let v: Int16 = (i / 4000) % 2 == 0 ? 1 : -1
            appendLE(v)
        }
        return data
    }
}
