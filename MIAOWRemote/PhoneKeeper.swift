// 转盘接在手机上放歌时，声音从转盘出，手机自己不出声。系统只让正在出声的 App 在后台、锁屏以后接着运行，
// 所以这段时间手机放一路无声的声音占着：切到别的 App、锁了屏，歌照样往下放，下一首照样接得上。
// 手机用自己的声音放的时候不用它（那一路本来就在出声）。
// 另一半是锁屏和控制中心上的“正在播放”（PhoneNowPlaying.swift）：有了它，这一路才算正经的音乐播放。
import AVFoundation

final class PhoneKeeper: @unchecked Sendable {
    static let shared = PhoneKeeper()

    private let queue = DispatchQueue(label: "miaow.phone.keeper")
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!

    // ---- 下面这些只在 queue 上动 ----
    private var wired = false
    private var wanted = false
    private var on = false                  // 上一次看，它是开着的（只为了日志里不重复写）
    private var failed = false
    private var observers: [NSObjectProtocol] = []

    #if DEBUG
    /// 自检的对照组（-selfTestNoKeeper 1）：不占着，看系统是不是真的会把 App 停下
    private let disabled = UserDefaults.standard.bool(forKey: "selfTestNoKeeper")
    /// 自检用：现在是不是真的在占着
    var debugRunning: Bool { queue.sync { wired && engine.isRunning && node.isPlaying } }
    #endif

    /// 要不要占着。可以反复叫（播放器每秒报一次状态时都叫）：被来电之类打断过，下一次叫就接着占
    func set(_ want: Bool) {
        queue.async {
            #if DEBUG
            if self.disabled { return }
            #endif
            self.wanted = want
            if want { if !(self.wired && self.engine.isRunning && self.node.isPlaying) { self.start() } } else if self.on || self.engine.isRunning { self.stop() }
        }
    }

    private func start() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            if !wired {
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: format)
                wired = true
                watch()
            }
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            if !node.isPlaying {
                // 一秒钟的无声（新开的缓冲区里全是 0），循环着放
                guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100) else { return }
                silence.frameLength = 44100
                node.scheduleBuffer(silence, at: nil, options: .loops)
                node.play()
            }
            if !on { DirectLog.add("background: the app keeps running while the transport plays") }
            on = true
            failed = false
        } catch {
            // 来电话的时候、在后台被别的 App 占了声音的时候开不起来：下一次再试，日志里只写头一回
            if !failed { DirectLog.add("! background: could not keep the app running: \(error.localizedDescription)") }
            failed = true
            on = false
        }
    }

    /// 不占了。声音这一路不在这里交还给别的 App：这时候手机自己的声音输出可能正要开始放（它停下时自己会交还）
    private func stop() {
        if wired {
            node.stop()
            engine.stop()
        }
        if on { DirectLog.add("background: no longer needed") }
        on = false
        failed = false
    }

    /// 被打断（来电话、别的 App 出声）以后系统说可以接着来了，或者声音这一路被重新配过：还要占的话马上接上，不等下一秒
    private func watch() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            self?.queue.async { if self?.wanted == true { self?.start() } }
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async { if self?.wanted == true { self?.start() } }
        })
    }
}
