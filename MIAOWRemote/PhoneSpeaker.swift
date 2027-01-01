// 没接转盘时，手机用自己的声音输出放歌（扬声器、耳机、蓝牙）。和电脑上的播放器一个规矩：卡带库插着就走卡带库，没插就走自带的声卡。
// 放的是写进卡里的那同一份 44.1 kHz / 16 位的数据，所以也能拿它来听手机转出来的声音对不对。
// 控制方法和直连引擎一样（PhoneOutput），PhonePlayer 两边通用。
#if canImport(MiaowDirect)
import AVFoundation
import MiaowDirect

/// 能放一串歌的东西：直连引擎（转盘），或者手机自己的声音输出
protocol PhoneOutput: AnyObject {
    func play(_ tracks: [DirectTrack], at index: Int)
    func setQueue(_ tracks: [DirectTrack], index: Int, picked: Bool)
    func pause()
    func resume()
    func stop()
    func next()
    func previous()
    func seek(to seconds: Double)
}

extension DirectEngine: PhoneOutput {}

final class PhoneSpeaker: PhoneOutput, @unchecked Sendable {
    /// 状态变了就报（在它自己的队列上）。只用 phase、index、track、position、error 这几项
    var onState: ((DirectState) -> Void)?
    /// 自检用：不出声（模拟器的声音会从电脑的喇叭出来）
    var muted = false { didSet { let m = muted; queue.async { self.engine.mainMixerNode.outputVolume = m ? 0 : 1 } } }

    private weak var provider: PCMProvider?
    private let queue = DispatchQueue(label: "miaow.phone.speaker")
    /// 读歌（第一次要把整首转出来，会花几秒）不占着上面那条。读到一半人点了别的歌，就换一条新的（见 fill）
    private var reader = DispatchQueue(label: "miaow.phone.speaker.read")
    /// 提前读下一首用的：第一次读要把整首转出来，高采样率的长歌可能十几秒。单独一条，不占读歌的那条：
    /// 1.1.0 (188) 以前占着，下一首转多久，正在放的这首就有多久排不进去，排好的八秒放完就断了
    private let warmer = DispatchQueue(label: "miaow.phone.speaker.warm", qos: .userInitiated)
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 2, interleaved: false)!
    private let rate = 44100
    private let chunk = 11025                // 一次排进去四分之一秒
    private let ahead = 44100 * 8            // 排好的保持八秒

    /// 两首歌之间静一秒，免得连在一起、听不出已经换了歌。只在歌尾收干净了的时候加：最后 0.05 秒的有效值不到 −60 分贝。
    /// 歌尾还响着的（现场录音、一个乐章不停地接下一个乐章）照旧紧接着放。和电脑上的播放器一个规矩。
    /// 这一秒是全零的数据，输出不停；不算进歌的长度，位置走到歌尾就停住；点下一首、点别的歌都不等它
    static let gapFrames = 44100
    static let tailFrames = 2205
    static let quietDb = -60.0

    // ---- 下面这些只在 queue 上动 ----
    private var wired = false
    private var tracks: [DirectTrack] = []
    private var index = -1                   // 正在响的那首
    private var phase = DirectState.Phase.idle
    private var error: String?
    private var gen = 0                      // 每次重新开始（点歌、拖进度、停）加一：以前排进去的那些就不算数了
    private var slide = 0                    // 换过队列后，同一首歌的号码一共挪了多少：排进去时记的号码照这个补上
    private var feedIndex = 0                // 接下来要排的是哪首的
    private var feedFrame = 0                // 哪一帧
    private var feedDone = false             // 这一串都排完了
    private var feedFailed = false           // 后面那首读不出来：放到那里就停下报错
    private var gapLeft = 0                  // 刚排完的那首歌尾收干净了：它后面还要排多少帧无声
    private var reading: Int?               // 正在读的那一块是哪一回（gen）要的；没在读是 nil
    private var readingKey = ""              // 那一块是哪首歌的
    private var warmed = ""                  // 已经提前读过的下一首
    private var queued = 0                   // 排进去还没响完的帧数
    private var at = 0                       // 正在响的那首响到第几帧（上一块响完时）
    private var mark = Date()                // 那是什么时候
    private var watching = false
    private var interrupted: Date?           // 放着的时候被打断（来电话）停下的：什么时候。打断完了系统说可以接着来，就自己接着放
    private var observers: [NSObjectProtocol] = []

    #if DEBUG
    /// 自检用：每首歌排进去过多少帧（按歌的 key）
    private(set) var debugFrames: [String: Int] = [:]
    func debugScheduled(_ key: String) -> Int { queue.sync { debugFrames[key] ?? 0 } }
    /// 自检用：放着放着排好的都响完了、后面的还没读出来（中途静下来）一共几回
    private var debugDry = 0
    func debugRanDry() -> Int { queue.sync { debugDry } }
    /// 自检用：每首歌后面响过多少帧无声；它最后一块声音响完是什么时候；从那时到换成下一首隔了几秒
    private var debugHush: [String: Int] = [:]
    private var debugEnded: [String: Date] = [:]
    private var debugTurn: [String: Double] = [:]
    func debugSilence(_ key: String) -> Int { queue.sync { debugHush[key] ?? 0 } }
    func debugGap(_ key: String) -> Double? { queue.sync { debugTurn[key] } }
    #endif

    init(provider: PCMProvider) { self.provider = provider }

    // ---------- 控制 ----------

    func play(_ tracks: [DirectTrack], at index: Int) {
        queue.async {
            self.tracks = tracks
            guard tracks.indices.contains(index) else { self.halt(); return }
            self.begin(index, frame: 0)
        }
    }

    /// 后面要放的变了：正在响的这首不打断。号码只是个参考（那边数的可能差一首），按歌本身来找
    func setQueue(_ tracks: [DirectTrack], index i: Int, picked: Bool) {
        queue.async {
            let old = self.tracks
            self.tracks = tracks
            guard self.phase != .idle, old.indices.contains(self.index) else { return }
            let key = old[self.index].key
            let j = [i, i + 1, i - 1].first { tracks.indices.contains($0) && tracks[$0].key == key } ?? tracks.firstIndex { $0.key == key }
            guard let j = j else { return }
            let shift = j - self.index
            // 这首后面已经排进去的那几首（排到一半的也算），在新的一串里还是不是原来那几首
            let last = self.feedFrame > 0 ? self.feedIndex : self.feedIndex - 1
            var same = true
            if last > self.index {
                for k in (self.index + 1)...last where !(old.indices.contains(k) && tracks.indices.contains(k + shift) && tracks[k + shift].key == old[k].key) {
                    same = false
                }
            }
            self.slide += shift
            self.index = j
            self.feedIndex += shift
            // 暂停着：什么都没排着，接着放的时候照新的来
            if self.phase == .paused { self.publish(); return }
            // 排进去的已经不对了：从现在响到的地方重新排
            if !same { self.begin(j, frame: self.positionFrame()); return }
            self.feedDone = false
            self.feedFailed = false
            self.publish()
            self.fill()
        }
    }

    func pause() { queue.async { self.interrupted = nil; self.pauseNow() } }

    /// 暂停时排着的那些已经放掉了：从停下的地方重新排
    func resume() {
        queue.async {
            guard self.phase == .paused, self.tracks.indices.contains(self.index) else { return }
            self.begin(self.index, frame: self.at)
        }
    }

    func stop() { queue.async { self.halt() } }

    func next() {
        queue.async {
            if self.tracks.indices.contains(self.index + 1) { self.begin(self.index + 1, frame: 0) } else { self.halt() }
        }
    }

    /// 和转盘那边一样：放了 3 秒以上（或者已经是第一首）从头再来，不然回上一首
    func previous() {
        queue.async {
            guard self.tracks.indices.contains(self.index) else { return }
            let back = self.positionFrame() > 3 * self.rate || self.index == 0
            self.begin(back ? self.index : self.index - 1, frame: 0)
        }
    }

    func seek(to seconds: Double) {
        queue.async {
            guard self.tracks.indices.contains(self.index), self.phase != .idle else { return }
            let t = self.tracks[self.index]
            self.begin(self.index, frame: max(0, min(t.frames - 1, Int(seconds * Double(self.rate)))))
        }
    }

    // ---------- 里面 ----------

    /// 从第 i 首的第 frame 帧放起
    private func begin(_ i: Int, frame: Int) {
        gen += 1
        if wired { node.stop() }
        #if DEBUG
        // 自检数的是“每首歌一共排进去多少帧”：从这里重新排，这首算排到了这里，后面的算还没排
        for k in tracks.indices where k >= i {
            debugFrames[tracks[k].key] = k == i ? frame : 0
            debugHush[tracks[k].key] = nil
            debugEnded[tracks[k].key] = nil
            debugTurn[tracks[k].key] = nil
        }
        #endif
        index = i
        feedIndex = i
        feedFrame = frame
        feedDone = false
        feedFailed = false
        gapLeft = 0
        // 上一串的“下一首”可能还在转：往后用不上的就别转了，手机只有两个快的核，让给现在点的这首
        if !warmed.isEmpty, warmed != tracks[i].key, !(tracks.indices.contains(i + 1) && tracks[i + 1].key == warmed) { PhonePCM.shared.drop(warmed) }
        interrupted = nil
        warmed = ""                         // 下一首再提前读一次：上回读出来的那份可能已经被腾掉了；还在的话一下就读完
        queued = 0
        at = frame
        mark = Date()
        error = nil
        phase = .preparing
        publish()
        guard run() else { fail(); return }
        node.play()
        fill()
    }

    private func pauseNow(interrupted: Bool = false) {
        guard phase == .playing || phase == .preparing else { return }
        // 记下响到哪里，排着的都放掉（来电话时系统会把这一路停掉，排着的本来也留不住）；接着放的时候从这里重新排
        at = positionFrame()
        mark = Date()
        gen += 1
        queued = 0
        phase = .paused
        publish()
        // 被打断停下的：声音这一路不自己关，不然电话挂了系统不一定来说一声
        rest(release: !interrupted)
    }

    /// 停下，什么都不放
    private func halt() {
        gen += 1
        if !warmed.isEmpty { PhonePCM.shared.drop(warmed); warmed = "" }
        interrupted = nil
        queued = 0
        feedDone = true
        phase = .idle
        publish()
        rest()
    }

    private func fail() {
        gen += 1
        queued = 0
        feedDone = true
        error = "read"
        phase = .idle
        publish()
        rest()
    }

    /// 不出声了：把声音这一路关掉，让给别的 App（它们被打断的声音可以接着响）
    private func rest(release: Bool = true) {
        guard wired else { return }
        node.stop()
        engine.stop()
        if release, !holding { letGo() }
    }

    private func letGo() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// 下一首还在从云上下载：声音这一路先不交还。锁着屏的时候一交还，系统就把 App 停下，下好了也放不出来。
    /// 这段时间由 PhoneKeeper 放着无声占着。不等了、又什么都没在放：过一下再交还（等 PhoneKeeper 先停下）
    var holding: Bool {
        get { holdLock.lock(); defer { holdLock.unlock() }; return held }
        set {
            holdLock.lock()
            let was = held
            held = newValue
            holdLock.unlock()
            guard was, !newValue else { return }
            queue.asyncAfter(deadline: .now() + 0.5) { if self.wired, !self.holding, self.phase == .idle { self.letGo() } }
        }
    }
    private let holdLock = NSLock()
    private var held = false

    /// 现在响到这首的第几帧：上一块响完时的位置，加上从那以后过去的时间
    private func positionFrame() -> Int {
        guard tracks.indices.contains(index) else { return 0 }
        let more = phase == .playing ? Int(Date().timeIntervalSince(mark) * Double(rate)) : 0
        return max(0, min(tracks[index].frames, at + more))
    }

    /// 把声音这一路接好、开起来
    private func run() -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            if !wired {
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: format)
                engine.mainMixerNode.outputVolume = muted ? 0 : 1
                wired = true
            }
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
        } catch {
            DirectLog.add("! the phone's own sound output did not start: \(error.localizedDescription)")
            return false
        }
        watch()
        return true
    }

    /// 来电话、别的 App 要出声：停一下，记着是被打断的
    private func broken() {
        guard phase == .playing || phase == .preparing else { return }
        pauseNow(interrupted: true)
        interrupted = Date()
        DirectLog.add("the phone's own sound was interrupted (a call or another app)")
    }

    /// 打断完了。系统说可以接着来（电话挂了），而且这当中人没有自己按过暂停、没点过别的：从停下的地方接着放。
    /// 系统没这么说的（别的 App 开始放它的东西了）就停着
    private func mended(_ may: Bool) {
        guard let at = interrupted, phase == .paused, tracks.indices.contains(index) else { return }
        interrupted = nil
        DirectLog.add(String(format: "the interruption is over after %.0f s: ", Date().timeIntervalSince(at)) + (may ? "playing on" : "the system does not ask to play on"))
        if may { begin(index, frame: self.at) }
    }

    /// 来电话、拔耳机：停一下。声音这一路被系统重新配过（比如换了输出）：从响到的地方接着来
    private func watch() {
        guard !watching else { return }
        watching = true
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let may = AVAudioSession.InterruptionOptions(rawValue: n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0).contains(.shouldResume)
            self?.queue.async {
                guard let self else { return }
                if type == .began { self.broken() } else { self.mended(may) }
            }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            // 电话打着的时候拔了耳机：电话挂了也不自己接着放，免得从喇叭响起来
            self?.queue.async { self?.interrupted = nil; self?.pauseNow() }
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async {
                guard let self, self.phase == .playing || self.phase == .preparing, self.tracks.indices.contains(self.index) else { return }
                self.begin(self.index, frame: self.positionFrame())
            }
        })
    }

    /// 排好的不到八秒就接着排：读下一块（在另一条队列上），读到了排进去
    private func fill() {
        guard reading != gen, !feedDone, phase == .playing || phase == .preparing else { return }
        if queued >= ahead { return }
        // 刚排完的那首歌尾收干净了：先把它后面那一秒无声排上
        if gapLeft > 0 { hush(); return }
        // 这首排完了：接下一首；没有下一首就是这一串排完了
        while tracks.indices.contains(feedIndex), feedFrame >= tracks[feedIndex].frames { feedIndex += 1; feedFrame = 0 }
        guard tracks.indices.contains(feedIndex), let provider = provider else { feedDone = true; finishIfEmpty(); return }
        let g = gen, i = feedIndex, s0 = slide, from = feedFrame, t = tracks[i]
        let n = min(chunk, t.frames - from)
        // 上一回（点别的歌、拖进度以前）要的那一块还没读回来：多半卡在把整首转出来上，高采样率的长歌要十几秒。
        // 不等它，另开一条读现在要的；那一块读回来就不要了。
        // 1.1.0 (192) 以前是等的：转换的时候改点别的歌，要等旧的那首转完才有声音
        if reading != nil {
            reader = DispatchQueue(label: "miaow.phone.speaker.read")
            // 旧的那首要是往后也用不上（不是现在要的这首，也不是紧跟着的下一首），让它别转了：手机只有两个快的核，
            // 连着点几首高采样率的长歌，几首一起转，最后点的那首就慢。还是这首（拖进度）、是下一首的，接着转完留着用
            if readingKey != t.key, !(tracks.indices.contains(i + 1) && tracks[i + 1].key == readingKey) { PhonePCM.shared.drop(readingKey) }
        }
        reading = g
        readingKey = t.key
        reader.async { [weak self] in
            let pcm = try? provider.read(track: t, from: from, count: n)
            let tail = PhoneSpeaker.tail(of: t, chunk: pcm, from: from, count: n, provider: provider)
            self?.queue.async {
                guard let self else { return }
                if self.reading == g { self.reading = nil }
                guard g == self.gen else { self.fill(); return }
                guard let pcm = pcm, pcm.count == n * 4, let b = self.buffer(pcm) else {
                    // 读不出来：正要放的就是它，报错停下；是后面的，先把前面的放完
                    if i + self.slide - s0 == self.index, self.queued == 0 { self.fail() } else { self.feedDone = true; self.feedFailed = true }
                    return
                }
                self.feedFrame = from + n
                self.queued += n
                #if DEBUG
                self.debugFrames[t.key, default: 0] += n
                #endif
                // 歌尾收干净了：后面排一秒无声，这一秒响完才算换到下一首（last 留给那一秒的最后一块）
                if from + n >= t.frames, let db = tail {
                    let quiet = db < PhoneSpeaker.quietDb
                    if quiet { self.gapLeft = PhoneSpeaker.gapFrames }
                    DirectLog.add("song end " + String(format: "%.1f", db) + " dB: " + (quiet ? "it ends quietly, one second of silence follows" : "it still sounds, what comes next follows at once"))
                }
                let last = from + n >= t.frames && self.gapLeft == 0
                self.node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    self?.queue.async { guard let self else { return }; self.sounded(g, i + self.slide - s0, from + n, n, last) }
                }
                if self.phase == .preparing {
                    self.phase = .playing
                    self.mark = Date()
                    self.publish()
                }
                self.warmNext()
                self.fill()
            }
        }
    }

    /// 歌尾收干净了的那首后面：排一块无声（全是零，输出不停），算在这首歌头上。位置停在歌尾不往前走；
    /// 这一秒都响完才换成下一首。这当中点下一首、点别的歌、拖进度都从 begin 重新来，不等它
    private func hush() {
        let n = min(chunk, gapLeft)
        guard tracks.indices.contains(feedIndex), n > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let ch = b.floatChannelData else {
            gapLeft = 0
            fill()
            return
        }
        b.frameLength = AVAudioFrameCount(n)
        for c in 0..<Int(format.channelCount) { memset(ch[c], 0, n * MemoryLayout<Float>.size) }
        gapLeft -= n
        queued += n
        let g = gen, i = feedIndex, s0 = slide, end = tracks[i].frames, last = gapLeft == 0
        node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.queue.async { guard let self else { return }; self.sounded(g, i + self.slide - s0, end, n, last, hush: true) }
        }
        fill()
    }

    /// 读到的要是这首的最后一块：歌尾（最后 0.05 秒）有多响。这一块不够 0.05 秒长的，把歌尾再读一次（已经转好了，很快）。
    /// 不是最后一块、或者读不出来：nil
    private static func tail(of t: DirectTrack, chunk pcm: [UInt8]?, from: Int, count n: Int, provider: PCMProvider) -> Double? {
        guard let pcm = pcm, pcm.count == n * 4, from + n >= t.frames else { return nil }
        let look = min(t.frames, tailFrames)
        if n >= look { return level(pcm[(pcm.count - look * 4)...]) }
        guard let end = try? provider.read(track: t, from: t.frames - look, count: look), end.count == look * 4 else { return nil }
        return level(end[...])
    }

    /// 一段 16 位的声音有多响：每个样本平方的平均（两路一起算），换成相对满幅的分贝。全是零记作 −200；空的没法量
    static func level(_ pcm: ArraySlice<UInt8>) -> Double? {
        let n = pcm.count / 2
        guard n > 0 else { return nil }
        var sum = 0.0
        var k = pcm.startIndex
        for _ in 0..<n {
            let v = Double(Int16(bitPattern: UInt16(pcm[k]) | UInt16(pcm[k + 1]) << 8)) / 32768
            sum += v * v
            k += 2
        }
        return sum == 0 ? -200 : 10 * log10(sum / Double(n))
    }

    /// 这首一排进去，就在另一条队列上把下一首先读一下：第一次读要把整首转成 16 位，趁这首还在放的时候转好，
    /// 接上的时候就不会断。正在放的这首照常一块一块排，不等它
    private func warmNext() {
        let k = feedIndex + 1
        guard tracks.indices.contains(k), tracks[k].key != warmed, let provider = provider else { return }
        let t = tracks[k]
        warmed = t.key
        warmer.async { [weak self] in
            // 轮到的时候后面要放的已经换了别的：不白转这一首
            guard let self, self.queue.sync(execute: { self.warmed == t.key }) else { return }
            _ = try? provider.read(track: t, from: 0, count: 1)
        }
    }

    /// 排进去的一块响完了
    private func sounded(_ g: Int, _ i: Int, _ end: Int, _ n: Int, _ last: Bool, hush: Bool = false) {
        guard g == gen else { return }
        queued -= n
        mark = Date()
        #if DEBUG
        if tracks.indices.contains(i) {
            if hush { debugHush[tracks[i].key, default: 0] += n } else if end >= tracks[i].frames { debugEnded[tracks[i].key] = mark }
        }
        #endif
        if last, tracks.indices.contains(i + 1), !(feedFailed && feedIndex == i + 1 && queued == 0) {
            // 这首响完了（歌尾收干净的，连后面那一秒无声也响完了），下一首接着响
            #if DEBUG
            if let e = debugEnded[tracks[i].key] { debugTurn[tracks[i].key] = mark.timeIntervalSince(e) }
            #endif
            index = i + 1
            at = 0
        } else {
            index = i
            at = end
        }
        // 排好的都响完了、后面的还没读出来（多半是下一首第一次读、还在转）：这会儿没有声音，
        // 照实说“正在准备”，位置不往前走；读到了排进去，又算在放
        if queued <= 0, !feedDone, phase == .playing {
            phase = .preparing
            DirectLog.add("the phone's own sound ran dry: the next piece of sound is not ready yet")
            #if DEBUG
            debugDry += 1
            #endif
        }
        publish()
        fill()
        finishIfEmpty()
    }

    /// 都排完、也都响完了：停下（后面那首读不出来的话，报错）
    private func finishIfEmpty() {
        guard feedDone, queued <= 0, phase == .playing || phase == .preparing else { return }
        if feedFailed { fail(); return }
        gen += 1
        phase = .idle
        publish()
        rest()
    }

    /// 16 位的一块换成系统要的浮点两路（数值不变：除以 32768）
    private func buffer(_ pcm: [UInt8]) -> AVAudioPCMBuffer? {
        let n = pcm.count / 4
        guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let ch = b.floatChannelData else { return nil }
        b.frameLength = AVAudioFrameCount(n)
        let left = ch[0], right = ch[1]
        pcm.withUnsafeBytes { raw in
            let s = raw.bindMemory(to: Int16.self)
            for k in 0..<n {
                left[k] = Float(Int16(littleEndian: s[2 * k])) / 32768
                right[k] = Float(Int16(littleEndian: s[2 * k + 1])) / 32768
            }
        }
        return b
    }

    private func publish() {
        var s = DirectState()
        s.phase = phase
        s.index = index
        s.track = tracks.indices.contains(index) ? tracks[index] : nil
        s.position = Double(positionFrame()) / Double(rate)
        s.asOf = ProcessInfo.processInfo.systemUptime
        s.error = error
        onState?(s)
    }
}
#endif
