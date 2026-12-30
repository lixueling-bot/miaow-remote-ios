// 手机直连：转盘用 USB-C 线直接接在手机上，手机自己当播放器，放“手机里的歌”（PhoneLibrary.swift）。
// 和演示模式一个办法：API 碰到“手机”这个地址时不上网，直接问这里；回的 JSON 和电脑上的播放器字段一样，
// 所以专辑墙、专辑页、正在播放这些页面都照用。怎么写卡、怎么和转盘说话在直连模块里（源码不在这个仓库）。
import Foundation
import CryptoKit
import UIKit

/// 不上网、在手机里回话的“播放器”：演示模式和手机直连
protocol LocalBackend: AnyObject {
    /// 和 HTTP 一样：给请求，回（内容, 状态码）
    func handle(_ req: URLRequest) -> (Data, Int)
    /// 答之前要先上网问别处的（手机直连时问 Wi-Fi 上那台电脑）走这里；不用的就是 handle
    func answer(_ req: URLRequest) async -> (Data, Int)
}

extension LocalBackend {
    func answer(_ req: URLRequest) async -> (Data, Int) { handle(req) }
}

enum PhoneMode {
    /// 手机直连的“地址”。.invalid 是保留域名，不会真的有这台机器
    static let url = URL(string: "http://phone.invalid:47880/")!

    /// 这个包里有没有手机直连（直连模块编进来了才有）
    static var available: Bool {
        #if canImport(MiaowDirect)
        return true
        #else
        return false
        #endif
    }

    /// 手机这边回话的那一个。拿到它不等于手机就开始放了：手机自己放要另外说一声（enter）。
    /// 连着电脑、电脑在出声的时候，App 也是问它，它把播放这些事转给电脑（PhonePlayer 里的 relay）
    static func backend() -> LocalBackend? {
        #if canImport(MiaowDirect)
        return PhonePlayer.shared
        #else
        return nil
        #endif
    }

    /// 手机自己开始放：去找转盘，找不到就走手机自己的声音
    static func enter() {
        #if canImport(MiaowDirect)
        PhonePlayer.shared.start()
        #endif
    }

    /// 连着一台电脑、走“一面墙”的时候 Store 来说一声：从这时起，电脑出声时播放这些事转给它，管它曲库的事也转给它
    static func set(joined: Bool) {
        #if canImport(MiaowDirect)
        PhonePlayer.shared.set(joined: joined)
        #endif
    }

    /// 手机不再自己放（回到电脑出声，或者整个退出）：停下，放开转盘
    static func leave() {
        #if canImport(MiaowDirect)
        PhonePlayer.shared.shutdown()
        #endif
    }

    /// 连接测试要自己去连转盘，而转盘一次只接一个连接：先让播放这边放开，测完再接回去
    static func pauseForTest() {
        #if canImport(MiaowDirect)
        PhonePlayer.shared.suspend()
        #endif
    }

    static func resumeAfterTest() {
        #if canImport(MiaowDirect)
        PhonePlayer.shared.unsuspend()
        #endif
    }

    /// 把边放边取留下的歌清掉（正在放、排着队的那几张不动）
    static func clearBorrowed() {
        #if canImport(MiaowDirect)
        PhonePlayer.shared.clearBorrowed()
        #else
        PhoneLibrary.shared.clearBorrowed()
        #endif
    }

    /// 转盘现在是不是接在这台手机上
    static var plugged: Bool {
        #if canImport(MiaowDirect)
        return PhonePlayer.plugged
        #else
        return false
        #endif
    }

    /// 接上的这块转盘手机驱动不了（不认识的板子，或者它自己停在安全模式里）
    static var refused: Bool {
        #if canImport(MiaowDirect)
        return PhonePlayer.shared.refused
        #else
        return false
        #endif
    }

    /// 插着转盘，这一次也用手机自己的声音放（线拔掉、重新进手机直连就回到默认）
    static var localOnly: Bool {
        get {
            #if canImport(MiaowDirect)
            return PhonePlayer.shared.localOnly
            #else
            return false
            #endif
        }
        set {
            #if canImport(MiaowDirect)
            PhonePlayer.shared.localOnly = newValue
            #endif
        }
    }

    /// 等云上的歌时说的话。“正在播放”整页里说长的；底部播放栏只有一行（上一行是歌名），说短的
    static var cloudWait: String { L("正在从云上下载这首歌，长歌可能要一分钟左右。下好会自动放，不用再点。") }
    static var cloudWaitShort: String { L("下载中，下好自动放") }

    #if DEBUG
    /// 自检用：手机自己出声时，提前取后面的歌要等现在这首响多少秒、这首剩下多少秒就不等了（平时是 30 和 90）
    static func aheadTiming(after: Double = 30, near: Double = 90) {
        #if canImport(MiaowDirect)
        PhonePlayer.aheadAfter = after
        PhonePlayer.aheadNear = near
        #endif
    }
    /// 自检用：这首歌往手机自己的声音输出排进去过多少帧
    static func localFrames(_ t: PhoneTrack) -> Int {
        #if canImport(MiaowDirect)
        return PhonePlayer.shared.speakerFrames(PhoneLibrary.pcmKey(t))
        #else
        return 0
        #endif
    }
    /// 自检用：手机自己出声时，中途静下来（排好的响完了、后面的还没读出来）一共几回
    static func localDry() -> Int {
        #if canImport(MiaowDirect)
        return PhonePlayer.shared.speakerDry()
        #else
        return 0
        #endif
    }
    /// 自检用：手机自己出声时，这首歌后面响过多少帧无声（歌尾收干净的后面静一秒）
    static func localSilence(_ t: PhoneTrack) -> Int {
        #if canImport(MiaowDirect)
        return PhonePlayer.shared.speakerSilence(PhoneLibrary.pcmKey(t))
        #else
        return 0
        #endif
    }
    /// 自检用：这首歌最后一块声音响完，到换成下一首，隔了几秒（还没换是 nil）
    static func localGap(_ t: PhoneTrack) -> Double? {
        #if canImport(MiaowDirect)
        return PhonePlayer.shared.speakerGap(PhoneLibrary.pcmKey(t))
        #else
        return nil
        #endif
    }
    /// 自检用：一段 44.1 kHz / 16 位的声音有多响（分贝），算不算收干净了
    static func tailLevel(_ pcm: [UInt8]) -> (db: Double, quiet: Bool)? {
        #if canImport(MiaowDirect)
        guard let db = PhoneSpeaker.level(pcm[...]) else { return nil }
        return (db, db < PhoneSpeaker.quietDb)
        #else
        return nil
        #endif
    }
    #endif

    /// 驱动不了的原因是固件和板子对不上
    static var mismatched: Bool {
        #if canImport(MiaowDirect)
        return PhonePlayer.shared.mismatched
        #else
        return false
        #endif
    }
}

#if canImport(MiaowDirect)
import MiaowDirect

/// 一个别的线程也能读写的开关，变过几次也记着
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    private var n = 0
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return on }
        set { lock.lock(); if on != newValue { on = newValue; n += 1 }; lock.unlock() }
    }
    var changes: Int { lock.lock(); defer { lock.unlock() }; return n }
}

/// 一句别的线程也能读写的话
private final class Note: @unchecked Sendable {
    private let lock = NSLock()
    private var text: String?
    var value: String? {
        get { lock.lock(); defer { lock.unlock() }; return text }
        set { lock.lock(); text = newValue; lock.unlock() }
    }
}

final class PhonePlayer: LocalBackend, PCMProvider, @unchecked Sendable {
    static let shared = PhonePlayer()

    private struct Entry {
        let album: Int64
        let k: Int
        let track: DirectTrack
        var away = false        // 上次扫描时，这首的内容在云上（读过的也可能被系统收回去）
    }

    private let lib = PhoneLibrary.shared
    private let lock = NSRecursiveLock()
    private var engine: DirectEngine?
    // 声音走哪边：转盘接在线上就走转盘，没接就走手机自己的输出（PhoneSpeaker.swift）。和电脑上的播放器一个规矩
    private lazy var speaker: PhoneSpeaker = {
        let s = PhoneSpeaker(provider: self)
        s.muted = UserDefaults.standard.bool(forKey: "selfTestMute")
        s.onState = { [weak self] st in self?.gotLocal(st) }
        return s
    }()
    /// 手机自己在放（引擎开着，或者只是连接测试时暂时放开了转盘）。专辑墙那几样不占播放的锁，所以另外记一份
    private let active = Flag()
    /// 连着一台电脑、走“一面墙”（Store 说的）
    private let joinedFlag = Flag()
    private var local = true                // 现在走的是手机自己的输出
    private var localOnlyFlag = false       // 插着转盘也用手机自己的输出（只管这一次）
    private var waitingCart = false         // 线插着、转盘还没连上：点了播放，在等它（fetching 里记着要放哪首）
    private var lost: (at: Int, when: Date)?    // 转盘放着歌的时候断开了：放到哪首、什么时候断的。两分钟内接回来、其间没点过别的，就从那首的开头接着放
    private var cart = DirectState()        // 转盘那边最新的状态（接没接上、卡位），不管声音现在走哪边
    private var st = DirectState()          // 正在出声的那一边的状态
    private var stAt = Date()
    /// 现在出声的那一边
    private var out: PhoneOutput? {
        guard let e = engine else { return nil }
        if local { return speaker }
        return e
    }
    /// 转盘接着，手机也驱动得了
    private var cartUsable: Bool { cart.phase != .disconnected && cart.error != "board" }
    private static var atRest: DirectState { var s = DirectState(); s.phase = .idle; return s }
    private var items: [Entry] = []         // 要放的一串：一张专辑，后面可能接着“接着放这张”的那张
    private var pos = 0                     // 现在放到 items 里的第几首
    private var base = 0                    // 给引擎的那一串从 items 的第几首开始（单曲循环时只给它一首）
    private var single = false
    private var repeatMode = "off"
    private var queuedAlbum: Int64?
    private var idle = true                 // 没有让它放东西（停了，或者放完了）
    private var lastPlayed = ""
    private var history: [[Int64]] = []     // [时间, 专辑号, 第几首]
    private var suspended = false           // 连接测试期间放开了转盘
    // 还在云上、没读过的歌不知道长度，不能交给引擎：引擎手里只有 items 里连着的、读过的一段（从 base 起 given 首）
    private var given = 0
    // 换边以后接着放留下来的那一首：要从这一秒起放（/v1/play 带着 position_s 来的）。等转盘连上、等歌从云上取到的时候先记着；
    // 交给引擎的那一下紧跟着告诉它（它还在准备，只写一次卡、从那里写起：先放再跳的话，开头那几秒会先响出来）。
    // told：已经告诉过引擎了，留着只为它还在准备时界面上的位置摆在这里；它一响、点了别的，就不要了
    private var startAt: (album: Int64, k: Int, s: Double, told: Bool)?
    private var fetching: Int?              // 正在从云上取 items 里的第几首，取到了就放它
    private var fetchRound = 0              // 每次重新安排要放什么就加一：过时的“取到了”不算数
    private var fetchNote: String?          // 取不下来时给人看的话
    private var ahead: Set<String> = []     // 正在提前取的后面几首
    private var aheadBad: [String: Date] = [:]      // 提前取的时候电脑说读不出来的：一分钟内不再提前去问，先取它后面的
    // 手机自己出声时，后面的歌不急着取：等现在这首响够 aheadAfter 秒；这首剩下不到 aheadNear 秒就不等了（短歌后面才接得上）。
    // 人点开一张专辑听几秒又换一张的时候，上一张“提前取的下一首”就不会和新点的那首抢着下载。
    // 2026-12-28 真手机上量到：两个下载同时跑，新点的那首等了 80 秒，单独下只要 25 秒左右
    #if DEBUG
    static var aheadAfter = 30.0, aheadNear = 90.0
    #else
    private static let aheadAfter = 30.0, aheadNear = 90.0
    #endif
    private var aheadRound = 0              // 每看一次要不要提前取就加一：早先排的“过一会儿再来看”就不算数了
    private var aheadSaid = ""              // 记录里已经为哪首歌写过“过一会儿再取”
    private var skipNote: String?           // 跳过了一首电脑读不出来的歌：这句话留到跳到的那首放完，或者人点了别的
    private var skipFor = ""                // 跳到的那首
    /// 要放的歌得先取，这边先叫正在出声的那一边停下（fetchThenPlay）：记下是什么时候叫的。它那一下“停了”报回来之前，
    /// 报来的都是上一串的旧状态，不算数；那一下“停了”本身也不是“这一串放完了”。
    /// （歌要是几毫秒就取到、或者电脑马上说读不出来，下一串已经交出去了，那一下“停了”才到，以前会被当成放完）
    private var stopAt: Date?
    private var stopPending: Bool { stopAt.map { Date().timeIntervalSince($0) < 15 } ?? false }

    /// 截图自检用：-shotDirect 127.0.0.1:7373 连电脑上的假转盘
    private static var testAddress: (String, UInt16)? {
        if noTransport { return ("127.0.0.1", 9) }
        guard let s = UserDefaults.standard.string(forKey: "shotDirect") else { return nil }
        let p = s.split(separator: ":")
        guard p.count == 2, let port = UInt16(p[1]) else { return nil }
        return (String(p[0]), port)
    }

    /// 当作线上什么都没有，也不去找。自检用（-selfTestNoTransport 1）；模拟器里没有指给它假转盘（-shotDirect）时也一样：
    /// 模拟器看到的是那台电脑的网络，电脑上要是真插着一台转盘，模拟器里的 App 不能去碰它
    private static var noTransport: Bool {
        if UserDefaults.standard.bool(forKey: "selfTestNoTransport") { return true }
        #if targetEnvironment(simulator)
        return UserDefaults.standard.string(forKey: "shotDirect") == nil
        #else
        return false
        #endif
    }

    static var plugged: Bool { !noTransport && (testAddress != nil || DirectProbe.plugged()) }

    init() {
        if let d = UserDefaults.standard.data(forKey: "phoneHistory"), let h = try? JSONDecoder().decode([[Int64]].self, from: d) { history = h }
    }

    // ---------- 引擎 ----------

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard engine == nil else { return }
        let t = PhonePlayer.testAddress
        let e = DirectEngine(config: .usb(host: t?.0, port: t?.1), provider: self)
        e.onState = { [weak self] s in self?.got(s) }
        e.onLog = { DirectLog.add($0) }
        engine = e
        cart = DirectState()
        local = true
        localOnlyFlag = false
        lost = nil
        st = PhonePlayer.atRest
        stopAt = nil
        active.value = true
        PhoneShelf.shared.set(quick: false)
        DirectLog.add("phone mode on: " + appAndDeviceLine())
        e.start()
    }

    func set(joined: Bool) { joinedFlag.value = joined }

    func shutdown() {
        lock.lock()
        defer { lock.unlock() }
        if engine != nil { speaker.stop() }
        engine?.stop()
        engine?.shutdown()
        if engine != nil { DirectLog.add(suspended ? "phone mode paused for the connection test" : "phone mode off") }
        if !suspended { active.value = false; PhoneShelf.shared.set(quick: true) }
        engine = nil
        cart = DirectState()
        local = true
        lost = nil
        st = DirectState()
        items = []
        idle = true
        dropFetch()
        given = 0
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
        PhoneKeeper.shared.set(false)
    }

    func suspend() {
        lock.lock()
        defer { lock.unlock() }
        guard engine != nil else { return }
        suspended = true
        shutdown()
    }

    func unsuspend() {
        lock.lock()
        defer { lock.unlock() }
        guard suspended else { return }
        suspended = false
        start()
    }

    var refused: Bool { lock.lock(); defer { lock.unlock() }; return cart.error == "board" }
    /// 驱动不了是因为固件和板子对不上（固件自己停在安全模式里）
    var mismatched: Bool { lock.lock(); defer { lock.unlock() }; return cart.error == "board" && cart.info["safe"] != nil }

    /// 直连引擎报转盘的状态（它自己的线程上）
    private func got(_ s: DirectState) {
        lock.lock()
        defer { lock.unlock() }
        let was = cartUsable
        if s.info != cart.info, !s.info.isEmpty {
            DirectLog.add("transport: " + s.info.keys.sorted().filter { $0 != "uid" }.map { "\($0)=\(s.info[$0]!)" }.joined(separator: " "))
        }
        if local, s.phase != cart.phase || s.error != cart.error {
            DirectLog.add("transport \(s.phase.rawValue) error=\(s.error ?? "-")")
        }
        cart = s
        if s.phase == .disconnected, localOnlyFlag, !PhonePlayer.plugged { localOnlyFlag = false }
        if local {
            // 声音走着手机自己的输出。转盘刚接上：没在放就马上换过去；正放着就不打断，这首放完，下一首起走转盘
            if was, !cartUsable, !idle {
                // 等着“这首放完交给转盘”的时候转盘又没了：后面的歌还是手机自己接着放，把整串还给它
                DirectLog.add("the transport is gone again: the phone's own output goes on")
                regive()
            }
            guard cartUsable, !was else { return }
            // 点了播放、正等着它连上的：现在放
            if waitingCart, let at = fetching, items.indices.contains(at), let o = out {
                lastPlayed = ""
                give(o, play: at)
                return
            }
            guard !localOnlyFlag else { return }
            // 转盘放着歌的时候断开的，两分钟内又接上了，其间没点过别的：从那首的开头接着放
            if let l = lost, idle, fetching == nil, Date().timeIntervalSince(l.when) < 120, items.indices.contains(l.at), let o = out {
                lost = nil
                DirectLog.add("the transport is back: playing that track again from its start")
                lastPlayed = ""
                give(o, play: l.at)
                return
            }
            lost = nil
            if idle, fetching == nil {
                DirectLog.add("output: the transport")
                local = false
                apply(s)
            } else {
                DirectLog.add("the transport is there: it takes over after this track")
                regive()
            }
            return
        }
        if !cartUsable {
            // 声音走着转盘，转盘没了（线拔了）：停下。不自动改从手机出声，免得喇叭突然响起来
            DirectLog.add("output: the phone's own (the transport is gone)")
            let playing = !idle
            let at = pos
            local = true
            localOnlyFlag = false
            dropFetch()
            idle = true
            st = PhonePlayer.atRest
            stopAt = nil
            stAt = Date()
            engine?.stop()                  // 引擎自己记着“想放的那首”，接回来会自己接着放：让它忘掉，接回来放不放由这边定
            if playing {
                fetchNote = L("转盘断开了，已经停下。再点播放，就用手机自己的声音放")
                if items.indices.contains(at) { lost = (at, Date()) }
            }
            DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
            PhoneKeeper.shared.set(false)
            return
        }
        apply(s)
    }

    /// 手机自己的声音输出报状态（它自己的队列上）
    private func gotLocal(_ s: DirectState) {
        lock.lock()
        defer { lock.unlock() }
        guard local, engine != nil else { return }
        apply(s)
    }

    /// 正在出声的那一边的新状态
    private func apply(_ s: DirectState) {
        let before = st.phase
        if s.phase != st.phase || s.error != st.error || s.index != st.index {
            DirectLog.add("state \(s.phase.rawValue) index=\(s.index) error=\(s.error ?? "-")" + (local ? " (phone's own output)" : ""))
        }
        let moved = s.index != st.index
        // 这边刚叫停、那一下“停了”还没报回来：这之前报来的（连同那一下“停了”）都是上一串的
        let old = stopPending
        if s.phase == .idle || s.phase == .disconnected { stopAt = nil }
        st = s
        stAt = Date()
        // （正在等云上的歌时，引擎那边还在路上的旧状态不算数）
        if fetching == nil, !old, s.phase == .playing || s.phase == .paused || s.phase == .preparing, s.index >= 0 { pos = min(base + s.index, max(0, items.count - 1)) }
        if fetching == nil, !old, s.phase == .playing || s.phase == .paused, startAt?.told == true { startAt = nil }
        if fetching == nil, !old, s.phase == .playing, let t = s.track, t.key != lastPlayed {
            lastPlayed = t.key
            if let e = items.first(where: { $0.track.key == t.key }) { remember(e) }
            if skipNote != nil {
                if skipFor.isEmpty { skipFor = t.key } else if skipFor != t.key { skipNote = nil }
            }
            // 放到“接着放这张”的那张了
            if let q = queuedAlbum, items.indices.contains(pos), items[pos].album == q { queuedAlbum = nil }
        }
        // 这一串放完了：按循环的设定再来，或者就停在这（正在等云上的歌时引擎也是停着的，那不算放完）。
        // 手机自己出声时，从“正在准备”直接停下也算放完（读歌出错停下的不算）：歌尾后面静的那一秒里暂停再接着放
        // （来电话、拔耳机、系统换了输出、这时候打开单曲循环也一样），是从歌尾重新排的；后面没有东西可排，
        // 它不经过“在放”就停了。不认这一种的话，单曲循环、专辑循环、后面还在云上没取的歌，就都停在这里不动了
        if before == .playing || (local && before == .preparing && s.error == nil), s.phase == .idle, !idle, fetching == nil, !old { ended() }
        // （手机自己出声时，换歌的那一下要是正好在等下一首转出来，报来的是“正在准备”，等它响了再往前取）
        // （手机自己出声时，暂停着不排“过一会儿再取”：接着放了再看）
        if moved || before == .preparing || (local && before == .paused), s.phase == .playing, fetching == nil, !old { prefetch() }
        // 放歌、写卡的时候屏幕别灭：手机一锁，App 就被系统停下，卡就写不下去了
        let busy = s.phase == .playing || s.phase == .preparing
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = busy }
        keepAwake()
    }

    private func ended() {
        guard !items.isEmpty, let e = out else { idle = true; settle(); return }
        if repeatMode == "track" {
            lastPlayed = ""
            give(e, play: pos)
        } else if !single, items.indices.contains(pos + 1), pos + 1 >= base + given {
            // 引擎手里那一段放完了，后面还有（还在云上、没来得及取的）：接着放下一首，要等就等
            lastPlayed = ""
            give(e, play: pos + 1)
        } else if repeatMode == "album", !single {
            // 从现在这张专辑的第一首再来
            var first = pos
            while first > 0, items[first - 1].album == items[pos].album { first -= 1 }
            lastPlayed = ""
            give(e, play: first)
        } else {
            idle = true
            settle()
        }
    }

    /// 没在放的时候，声音该走哪边就先换到哪边（状态、卡位跟着对）：转盘接着走转盘，没接走手机自己的输出
    private func settle() {
        guard idle, fetching == nil, engine != nil else { return }
        let wantLocal = !cartUsable || localOnlyFlag
        guard wantLocal != local else { return }
        local = wantLocal
        st = local ? PhonePlayer.atRest : cart
        stopAt = nil
        stAt = Date()
        DirectLog.add(local ? "output: the phone's own" : "output: the transport")
    }

    /// 把要放的一串交给引擎，从 items[at] 放起。单曲循环时只给它这一首，放完它会停，再让它重放
    private func give(_ old: PhoneOutput, play at: Int, noWait: Bool = false) {
        // 线刚插上、转盘还在连的那几秒里点了播放：等它连上再放。等了 10 秒还没连上，就先用手机自己的声音放，并说一句
        if !noWait, !localOnly, !cartUsable, cart.error != "board", PhonePlayer.plugged {
            old.stop()
            pos = at
            idle = false
            fetchRound += 1
            fetching = at
            waitingCart = true
            fetchNote = nil
            let round = fetchRound
            DirectLog.add("the transport is on the cable but not connected yet: waiting for it")
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) { [weak self] in self?.cartWaited(round, at) }
            return
        }
        // 声音走哪边，每次点播放、换到下一首时定：转盘在线上就走转盘，不在就走手机自己的输出
        let wantLocal = !cartUsable || localOnly
        waitingCart = false
        if wantLocal != local {
            old.stop()
            local = wantLocal
            st = local ? PhonePlayer.atRest : cart
            stopAt = nil
            stAt = Date()
            DirectLog.add(local ? "output: the phone's own" : "output: the transport")
        }
        guard let e = out else { return }
        pos = at
        idle = false
        fetchRound += 1
        fetching = nil
        fetchNote = nil
        guard ready(items[at]) else { fetchThenPlay(at); return }
        if repeatMode == "track" {
            base = at
            given = 1
            e.play([items[at].track], at: 0)
        } else {
            let (lo, list) = stretch(around: at)
            base = lo
            given = list.count
            e.play(list, at: at - lo)
        }
        if let w = startAt {
            if !w.told, w.album == items[at].album, w.k == items[at].k {
                e.seek(to: w.s)
                startAt?.told = true
            } else {
                startAt = nil           // 放的是别的歌，或者这一首又从头来了一遍（单曲循环、转盘断了又接上）
            }
        }
        prefetch()
    }

    #if DEBUG
    func speakerFrames(_ key: String) -> Int {
        lock.lock()
        let s = speaker
        lock.unlock()
        return s.debugScheduled(key)
    }
    func speakerDry() -> Int {
        lock.lock()
        let s = speaker
        lock.unlock()
        return s.debugRanDry()
    }
    func speakerSilence(_ key: String) -> Int {
        lock.lock()
        let s = speaker
        lock.unlock()
        return s.debugSilence(key)
    }
    func speakerGap(_ key: String) -> Double? {
        lock.lock()
        let s = speaker
        lock.unlock()
        return s.debugGap(key)
    }
    #endif

    /// 等转盘连上等了 10 秒
    private func cartWaited(_ round: Int, _ at: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard round == fetchRound, waitingCart, fetching == at, items.indices.contains(at), let o = out else { return }
        DirectLog.add("the transport did not connect in 10 s: playing through the phone's own output")
        lastPlayed = ""
        give(o, play: at, noWait: true)
        fetchNote = L("转盘还没连上，先用手机自己的声音放")
    }

    /// 插着转盘，这一次也用手机自己的声音放（测试时用）。线拔掉、重新进手机直连，就又回到默认：有转盘走转盘
    var localOnly: Bool {
        get { lock.lock(); defer { lock.unlock() }; return localOnlyFlag }
        set {
            lock.lock()
            defer { lock.unlock() }
            guard newValue != localOnlyFlag else { return }
            localOnlyFlag = newValue
            DirectLog.add(newValue ? "asked: the phone's own output although the transport is there" : "asked: back to the default output")
            // 没在放：马上换到该走的那一边。正放着的不打断，下一次点播放、下一首起生效
            if idle { settle() } else { regive() }
        }
    }

    /// 正放着的时候后面要放的变了（循环方式、接着放哪张、后面的歌从云上取到了）：告诉引擎，不打断现在这首
    private func regive() {
        guard let e = out, !idle, fetching == nil, items.indices.contains(pos), ready(items[pos]) else { return }
        if repeatMode == "track" {
            base = pos
            given = 1
            e.setQueue([items[pos].track], index: 0, picked: false)
        } else {
            // 这一段只往后长：前面的不动，引擎那边数的第几首就不会变（它还在路上的旧状态也就不会数错）
            var (lo, list) = stretch(around: pos)
            if base <= pos, lo < base { list.removeFirst(base - lo); lo = base }
            // 手机自己的输出正放着，转盘接上了：只留现在这首，放完由这边接下一首，那时候就走转盘
            if local != (!cartUsable || localOnly) { lo = pos; list = [items[pos].track] }
            base = lo
            given = list.count
            e.setQueue(list, index: pos - lo, picked: false)
        }
        prefetch()
    }

    private func entries(_ a: PhoneAlbum) -> [Entry] {
        a.tracks.indices.map { k in
            Entry(album: a.id, k: k, track: DirectTrack(key: PhoneLibrary.pcmKey(a.tracks[k]), title: a.tracks[k].title, frames: a.tracks[k].frames),
                  away: a.kind == .folder && a.tracks[k].cloud == true)
        }
    }

    // ---------- 还在云上的歌 ----------

    /// 可以交给引擎：长度知道了，内容也在手机上（文件在，或者以前解好的那份还在）。
    /// 引擎要声音的时候才去云上取也行，但一取就是几十秒，会把同时在放的那首后面的卡耽误了，所以先在这边取好
    private func ready(_ e: Entry) -> Bool {
        e.track.frames > 0 && (!e.away || PhonePCM.shared.has(e.track.key, frames: e.track.frames))
    }

    /// 能交给引擎的一段：at 前后连着的、读过的歌
    private func stretch(around at: Int) -> (Int, [DirectTrack]) {
        var lo = at, hi = at
        while lo > 0, ready(items[lo - 1]) { lo -= 1 }
        while hi + 1 < items.count, ready(items[hi + 1]) { hi += 1 }
        return (lo, items[lo...hi].map { $0.track })
    }

    /// 一首歌读出来了：要放的那一串里它的那一项换成带长度的
    @discardableResult
    private func update(_ t: PhoneTrack) -> Bool {
        var changed = false
        for i in items.indices where items[i].album == t.id / 1000 && items[i].k == Int(t.id % 1000) && (items[i].away || items[i].track.frames == 0) {
            items[i] = Entry(album: items[i].album, k: items[i].k, track: DirectTrack(key: PhoneLibrary.pcmKey(t), title: t.title, frames: t.frames),
                             away: t.cloud == true)
            changed = true
        }
        return changed
    }

    /// 要放的这首还在云上、没读过：先取下来，知道了长度再交给引擎。等的时候界面上是“正在准备”
    private func fetchThenPlay(_ at: Int) {
        let round = fetchRound
        let it = items[at]
        fetching = at
        // 别让上一首接着响。它正出着声（或正在准备）的话，会报回来一下“停了”：见 stopAt
        if st.phase == .playing || st.phase == .preparing || st.phase == .paused { stopAt = Date() }
        out?.stop()
        DirectLog.add("fetching from the cloud: \(it.track.title)")
        let album = it.album, k = it.k
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                let t = try await self.lib.resolve(album: album, track: k)
                self.fetched(round, at, t, nil)
            } catch {
                self.fetched(round, at, nil, error)
            }
        }
    }

    private func fetched(_ round: Int, _ at: Int, _ t: PhoneTrack?, _ error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        if let t = t { update(t) }
        guard round == fetchRound, fetching == at, let e = out else { return }          // 等的时候人已经点了别的
        fetching = nil
        if let t = t, items.indices.contains(at), ready(items[at]) {
            DirectLog.add("fetched: \(t.title), \(t.frames) frames")
            lastPlayed = ""
            give(e, play: at)
        } else {
            DirectLog.add("! could not fetch: \(error.map { AudioTags.text($0) } ?? "?")")
            // 电脑里的歌取不过来，说的是电脑那头的事；别的是云上的歌
            let why = (error as? PhonePCMError).flatMap { $0.far ? $0.localizedDescription : nil } ?? L("这首歌还在云上，现在取不下来。请看看手机的网络")
            // 电脑说这首歌它读不出来（文件坏了、这种格式它转不了）：等也没用，跳过去放下一首，话留在界面上。
            // 只点了这一首、单曲循环、后面没有歌了：停在这里
            if case .source(_, skip: true)? = error as? PhonePCMError, !single, repeatMode != "track", items.indices.contains(at), items.indices.contains(at + 1) {
                let title = items[at].track.title
                DirectLog.add("the computer cannot read it: on to the next song")
                lastPlayed = ""
                give(e, play: at + 1)
                skipNote = L("跳过了“\(title)”。\(why)")
                skipFor = ""
                return
            }
            fetchNote = why
            idle = true
            settle()
        }
    }

    /// 接下来的两首要是还没读过，趁现在这首在放先取下来；取到了就接到引擎那一段的后面，不打断。一次只取一首
    private func prefetch() {
        aheadRound += 1
        guard !single, repeatMode != "track", !idle, fetching == nil, pos + 1 < items.count else { return }
        for at in (pos + 1)..<min(items.count, pos + 3) where !ready(items[at]) {
            let it = items[at]
            let name = "\(it.album)/\(it.k)"
            if let said = aheadBad[name], Date().timeIntervalSince(said) < 60 { continue }
            guard ahead.isEmpty else { return }
            if let wait = aheadTooEarly() {
                // 还早：过一会儿再来看（暂停着就不排，接着放的时候 apply 会再叫到这里）
                guard wait > 0 else { return }
                let round = aheadRound, key = items[pos].track.key
                if aheadSaid != key {
                    aheadSaid = key
                    DirectLog.add(String(format: "fetching ahead waits %.0f s: this song has only just begun", wait))
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + wait + 0.05) { [weak self] in
                    guard let self else { return }
                    self.lock.lock()
                    defer { self.lock.unlock() }
                    if round == self.aheadRound { self.prefetch() }
                }
                return
            }
            ahead.insert(name)
            DirectLog.add("fetching ahead: \(it.track.title)")
            let album = it.album, k = it.k, title = it.track.title
            Task.detached(priority: .utility) { [weak self] in
                guard let self else { return }
                do {
                    let t = try await self.lib.resolve(album: album, track: k)
                    self.aheadDone(name, title, t, bad: false)
                } catch {
                    var bad = false
                    if case .source(_, skip: true)? = error as? PhonePCMError { bad = true }
                    self.aheadDone(name, title, nil, bad: bad)
                }
            }
            return
        }
    }

    /// 手机自己出声时，现在去提前取后面的歌是不是还早。nil：不早了，去取；0：还早，但现在这首暂停着；别的：过这么多秒再来看。
    /// 接着转盘时不等：转盘要早点拿到下一首去写卡
    private func aheadTooEarly() -> Double? {
        guard local, items.indices.contains(pos) else { return nil }
        let t = items[pos].track
        var played = 0.0, moving = true
        // 报来的状态说的要是别的歌（刚点了这首，它的状态还没报回来），就当这首还没响
        if st.track?.key == t.key, st.phase == .playing || st.phase == .paused || st.phase == .preparing {
            played = st.position + (st.phase == .playing ? Date().timeIntervalSince(stAt) : 0)
            moving = st.phase != .paused
        }
        let wait = min(PhonePlayer.aheadAfter - played, t.seconds - played - PhonePlayer.aheadNear)
        if wait <= 0 { return nil }
        return moving ? wait : 0
    }

    private func aheadDone(_ name: String, _ title: String, _ t: PhoneTrack?, bad: Bool) {
        lock.lock()
        defer { lock.unlock() }
        ahead.remove(name)
        guard let t = t else {
            DirectLog.add("! could not fetch ahead: \(title)" + (bad ? " (the computer cannot read it)" : ""))
            // 电脑读不出来的那首先放一边，接着取它后面的：轮到它时跳过去，后面那首就已经在手机上了
            if bad { aheadBad[name] = Date(); prefetch() }
            return
        }
        DirectLog.add("fetched ahead: \(t.title), \(t.frames) frames")
        if update(t) { regive() }
    }

    /// 人点了停、暂停、别的歌：不等云上那首了
    private func dropFetch() {
        fetchRound += 1
        fetching = nil
        fetchNote = nil
        skipNote = nil
        waitingCart = false
    }

    private func remember(_ e: Entry) {
        history.insert([Int64(Date().timeIntervalSince1970), e.album, Int64(e.k)], at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        PhonePlays.shared.add(e.album)
        if let d = try? JSONEncoder().encode(history) { UserDefaults.standard.set(d, forKey: "phoneHistory") }
    }

    // ---------- 引擎来要声音 ----------

    func read(track: DirectTrack, from frame: Int, count: Int) throws -> [UInt8] {
        do {
            let d = try lib.pcm(key: track.key, from: frame, count: count)
            if readNote.value != nil { readNote.value = nil }
            return d
        } catch PhonePCMError.dropped {
            // 这首转到一半，人改点了别的歌，就让它停下了：不是读不出来，不记，也不报
            throw PhonePCMError.dropped
        } catch {
            // 读不出来的原因里，有的要原话告诉人：转出来的声音不对、没有放；读过的歌被系统收回云上，这会儿又取不下来
            readNote.value = (error as? PhonePCMError)?.told == true ? error.localizedDescription : nil
            DirectLog.add("! \(track.title): \(AudioTags.text(error))")
            throw error
        }
    }
    private let readNote = Note()

    // ---------- 入口 ----------

    /// 墙上除了手机里的歌，还有 Wi-Fi 上那台电脑里的（PhoneShelf）。电脑里的专辑号、曲目号在这边都写成负数：
    /// 看它的专辑页、封面要现去问电脑；点了播放，先在手机里给这张专辑记一笔（PhoneLibrary.borrow），再照手机里的专辑放，
    /// 放到哪首从电脑取哪首。这些要等网络的事都在这里做完，不占着播放那把锁
    func answer(_ req: URLRequest) async -> (Data, Int) {
        guard let url = req.url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return handle(req) }
        var q: [String: String] = [:]
        for i in c.queryItems ?? [] { q[i.name] = i.value ?? "" }
        let shelf = PhoneShelf.shared
        func local(_ path: String, _ query: [String: String]) -> (Data, Int) {
            var n = c
            n.path = path
            n.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            return handle(URLRequest(url: n.url ?? url))
        }
        // 连着电脑、走一面墙：该转给电脑的先转（电脑出声时的播放、状态、排队；哪边出声都算的：管它曲库的事）
        if let r = await relay(req, c.path, q) { return r }
        if req.httpMethod != "POST" {
            switch c.path {
            case "/v1/cover":
                // 识别候选的封面（按唱片号要的）只有电脑有
                if q["release"] != nil, joinedFlag.value, let at = shelf.target {
                    return await forward(req, to: at, c.path, q, raw: true)
                }
                guard let n = Int64(q["album"] ?? "") else { break }
                if n > 0 {
                    guard let a = lib.album(n) else { break }
                    let r = q["rev"] ?? "", pc = r.hasPrefix("pc")
                    // 墙上给的版本前面带 pc：封面照电脑现在的那张（从这台电脑下载的、边放边取的；走一面墙时和电脑里是同一张的）。
                    // 不带 pc、手机这份又没有封面：电脑里有同一张就用它的。别的都是手机这份自己的
                    var there: Int64?
                    if a.kind == .downloaded { if pc, a.lib != nil, a.lib == shelf.lib { there = a.remoteId } }
                    else if pc || !a.hasCover { there = twins()?.far[n] }
                    guard let f = there else { break }
                    if let d = await shelf.cover(album: f, size: Int(q["size"] ?? "") ?? 0, rev: pc ? String(r.dropFirst(2)) : nil) { return (d, 200) }
                    // 电脑没给上：手机这份自己有封面（下载时存的、文件夹里带的）就用它
                    if a.hasCover { break }
                    return fail(404, L("没有封面"))
                }
                guard let d = await shelf.cover(album: -n, size: Int(q["size"] ?? "") ?? 0, rev: q["rev"]) else { return fail(404, L("没有封面")) }
                return (d, 200)
            case "/v1/album":
                guard var n = Int64(q["id"] ?? "") else { break }
                // 手机里有损的那一份（电脑刚回来时还开着的那一页、别处记着的号），电脑里同一张是无损的、电脑又在：
                // 这一页是电脑那张（墙上列的也是它，点了从电脑取）
                if n > 0, active.value, shelf.computer != nil, let tw = twins(), tw.worse.contains(n), let f = tw.far[n] { n = -f }
                let r: (Data, Int)
                if n > 0 {
                    r = handle(req)
                } else if let l = shelf.lib, let a = lib.downloaded(lib: l, remote: -n) {
                    // 已经在手机里记过一笔的（点过播放）：就是手机里的那张
                    // （电脑这会儿不在也一样：从墙上点进来的那一页还在用电脑上的号）
                    r = local("/v1/album", ["id": String(a.id)])
                } else if let a = twins()?.near[-n] {
                    // 手机文件夹里另有同一张的：也是手机里的那张
                    r = local("/v1/album", ["id": String(a)])
                } else if let m = await shelf.manifest(-n) {
                    r = json(remoteDetail(n, m))
                } else if let a = twins()?.spare[-n] {
                    // 手机里有一份有损的（墙上列的是电脑这张无损的）：电脑这会儿取不到，先给手机这份
                    r = local("/v1/album", ["id": String(a)])
                } else {
                    return fail(404, L("电脑上的这张专辑现在取不到"))
                }
                return await withFar(r)
            case "/v1/across":
                // 手机里的这首歌，电脑里是哪一首（转盘从手机上拔走、回到电脑出声时，接着放刚才那首用）。
                // 电脑里没有这张专辑、对不准是哪一首、电脑没答上：404，那就不接
                guard joinedFlag.value, let at = shelf.target, let n = Int64(q["track"] ?? ""), n > 0, let a = lib.album(n / 1000),
                      a.tracks.indices.contains(Int(n % 1000)), let l = shelf.albums(),
                      let f = farTwin(a, lib: l.lib, twins(), farIds(l)) else { return fail(404, L("没有这首歌")) }
                let k = Int(n % 1000)
                var ask = URLRequest(url: PhoneMode.url)
                ask.timeoutInterval = 4
                let (d, code) = await forward(ask, to: at, "/v1/album", ["id": String(f)])
                guard code == 200, let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                      let rows = o["tracks"] as? [[String: Any]] else { return fail(404, L("没有这首歌")) }
                var hit: [String: Any]?
                if a.kind == .downloaded {
                    // 从电脑取来的：文件名就是电脑上的曲目号
                    if let want = Int64((a.tracks[k].file as NSString).deletingPathExtension) {
                        hit = rows.first { ($0["id"] as? NSNumber)?.int64Value == -want }
                    }
                } else if twins()?.part.contains(a.id) != true, rows.count == a.tracks.count {
                    // 手机文件夹里的同一张：首数一样，第几首就是第几首；长度差出两秒就不认
                    let far = (rows[k]["duration_s"] as? NSNumber)?.doubleValue
                    if let mine = a.tracks[k].length, let theirs = far, abs(mine - theirs) < 2 { hit = rows[k] }
                }
                guard let t = hit else { return fail(404, L("没有这首歌")) }
                return json(["track": t])
            case "/v1/albums/tags":
                // 听过几次要现问电脑（放歌不改它曲库的版本号）；问完照常在 handle 里拼
                await shelf.loadTags()
            case "/v1/search":
                // 专辑、艺人在 handle 里就搜了（电脑的专辑清单手上有）；歌要问电脑
                let (d, code) = handle(req)
                let more = await shelf.tracks(matching: (q["q"] ?? "").trimmingCharacters(in: .whitespaces))
                guard code == 200, !more.isEmpty, var o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return (d, code) }
                let from = shelf.lib
                // 手机里已经有的（下载的、和手机文件夹里是同一张的）：歌在 handle 里按手机这份搜过了，电脑那份不再列
                let mine = Set(lib.albums.filter { $0.kind == .downloaded && $0.lib == from }.compactMap { $0.remoteId }).union(twins()?.hidden ?? [])
                var tracks = o["tracks"] as? [[String: Any]] ?? []
                for t in more {
                    guard let id = (t["id"] as? NSNumber)?.int64Value, let a = (t["album_id"] as? NSNumber)?.int64Value, !mine.contains(a) else { continue }
                    var x = t
                    x["id"] = -id
                    x["album_id"] = -a
                    x["load"] = ["state": "none", "pct": 0, "wait_s": 0.0, "need_erase": false] as [String: Any]
                    tracks.append(x)
                }
                o["tracks"] = Array(tracks.prefix(50))
                return json(o)
            default:
                break
            }
            return handle(req)
        }
        guard c.path == "/v1/play" || c.path == "/v1/queue_album",
              var b = req.httpBody.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] else { return handle(req) }
        var album = (b["album"] as? NSNumber)?.int64Value ?? 0
        let track = (b["track"] as? NSNumber)?.int64Value ?? 0
        // 点的是手机里有损的那一份（整张；号是别处记着的旧号），电脑里同一张是无损的、电脑又在：换成电脑那张，下面照常从电脑取
        if album > 0, b["track"] == nil, ((b["index"] as? NSNumber)?.intValue ?? 0) == 0, active.value, PhoneShelf.shared.computer != nil,
           let tw = twins(), tw.worse.contains(album), let f = tw.far[album] {
            album = -f
        }
        // 点的是那一份里的某一首（“最近播放”里的、还没换过来的那一页上的）：换成电脑那张里的同一首，从电脑取。
        // 首数一样、这一首的长度差不到两秒才换（套装的一碟不换）；对不准、电脑这会儿取不到，就照点的放手机这份
        if track > 0, active.value, let at = shelf.computer, let tw = twins(), tw.worse.contains(track / 1000),
           !tw.part.contains(track / 1000), let f = tw.far[track / 1000], let own = lib.album(track / 1000) {
            let k = Int(track % 1000)
            var copy = lib.downloaded(lib: at.lib, remote: f)
            if copy == nil, let got = try? await lib.borrow(remote: f, lib: at.lib, api: at.api) {
                copy = got
                lib.trimBorrowed(keep: holding.union([got.id]))
            }
            guard let c = copy, c.tracks.count == own.tracks.count, k < c.tracks.count else { return handle(req) }
            if let m = own.tracks[k].length, let t = c.tracks[k].length, abs(m - t) >= 2 { return handle(req) }
            b["track"] = c.id * 1000 + Int64(k)
            if b["album"] != nil { b["album"] = c.id }
            var n = req
            n.httpBody = try? JSONSerialization.data(withJSONObject: b)
            return handle(n)
        }
        guard album < 0 || track < 0 else { return handle(req) }
        // 点的是电脑里的专辑（或者其中一首）
        let remote = album < 0 ? -album : shelf.album(ofTrack: -track) ?? 0
        guard remote > 0 else { return fail(404, L("没有这首歌")) }
        let a: PhoneAlbum
        var row: Int?               // 点的是电脑上的某一首、手机文件夹里另有同一张：它在手机这一份里排第几
        let tw = twins()
        if let l = shelf.lib, let have = lib.downloaded(lib: l, remote: remote) {
            a = have                // 手机里已经记过这张了（页面上还是电脑上的号）
        } else if track >= 0, let near = tw?.near[remote], let have = lib.album(near) {
            a = have                // 手机文件夹里另有同一张：放手机里这一份，不从电脑取
        } else if track < 0, let near = tw?.near[remote], tw?.part.contains(near) != true, let have = lib.album(near),
                  let k = await farRow(-track, of: remote, in: have) {
            a = have                // 同上，点的是其中一首（换边接着放电脑刚才那首）：对得准是第几首才用手机这一份
            row = k
        } else if let at = shelf.computer, let got = try? await lib.borrow(remote: remote, lib: at.lib, api: at.api) {
            a = got
            lib.trimBorrowed(keep: holding.union([a.id]))
        } else if track >= 0, let near = tw?.spare[remote], let have = lib.album(near) {
            a = have                // 手机里有一份有损的（墙上列的是电脑那张无损的）：电脑这会儿取不到，才放手机这份
        } else {
            return fail(503, L("电脑上的这张专辑现在取不到"))
        }
        if album < 0 { b["album"] = a.id }
        if track < 0 {
            guard let k = row ?? a.tracks.firstIndex(where: { $0.file == "\(-track).flac" }) else { return fail(404, L("没有这首歌")) }
            b["track"] = a.id * 1000 + Int64(k)
        }
        var n = req
        n.httpBody = try? JSONSerialization.data(withJSONObject: b)
        return handle(n)
    }

    /// 问电脑要这张专辑的曲目，照专辑页的次序（号是墙上的写法，负的）。没答上是 nil
    private func farTracks(_ album: Int64) async -> [[String: Any]]? {
        guard let at = PhoneShelf.shared.target else { return nil }
        var ask = URLRequest(url: PhoneMode.url)
        ask.timeoutInterval = 4
        let (d, code) = await forward(ask, to: at, "/v1/album", ["id": String(album)])
        guard code == 200, let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        return o["tracks"] as? [[String: Any]]
    }

    /// 电脑上的这一首，在手机文件夹里的同一张专辑里是第几首：首数一样、长度差不到两秒才认（/v1/across 反过来的那一边，一个规矩）
    private func farRow(_ track: Int64, of album: Int64, in a: PhoneAlbum) async -> Int? {
        guard let rows = await farTracks(album), rows.count == a.tracks.count,
              let k = rows.firstIndex(where: { ($0["id"] as? NSNumber)?.int64Value == -track }),
              let mine = a.tracks[k].length, let theirs = (rows[k]["duration_s"] as? NSNumber)?.doubleValue, abs(mine - theirs) < 2 else { return nil }
        return k
    }

    // ---------- 连着电脑、走一面墙：把话转给电脑 ----------

    /// 管电脑曲库的事（改资料、换封面、识别）：只看这张专辑是不是电脑的，不看现在哪边出声
    private static let manage: Set<String> = ["/v1/album/edit", "/v1/album/cover", "/v1/album/cover_reset", "/v1/album/candidates",
                                              "/v1/identify", "/v1/identify/run", "/v1/identify/search", "/v1/identify/apply",
                                              "/v1/identify/reject", "/v1/identify/revert", "/v1/library/scan"]
    private static let controls: Set<String> = ["/v1/toggle", "/v1/pause", "/v1/resume", "/v1/next", "/v1/prev", "/v1/stop", "/v1/seek", "/v1/repeat"]
    /// 电脑回的东西里，这几个名字底下的数是专辑号、曲目号
    private static let farKeys: Set<String> = ["id", "album_id", "playing_track", "cover_album"]
    private static var unreachable: String { L("连不上播放器：确认电脑开着、遥控已打开、手机和电脑在同一个 Wi-Fi") }

    /// 电脑回的东西里，专辑号、曲目号换成墙上的写法（负的）
    private static func flip(_ o: Any) -> Any {
        if let d = o as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in d {
                if farKeys.contains(k), let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { out[k] = -n.int64Value } else { out[k] = flip(v) }
            }
            return out
        }
        if let l = o as? [Any] { return l.map { flip($0) } }
        return o
    }

    /// 把这一问转给电脑，回来的专辑号、曲目号换成墙上的写法（raw：原样交回，封面用）。连不上回 502 和一句话
    private func forward(_ req: URLRequest, to at: API, _ path: String, _ query: [String: String], body: [String: Any]? = nil, raw: Bool = false) async -> (Data, Int) {
        var r = URLRequest(url: at.url(path, query.mapValues { v -> String? in v }))
        r.httpMethod = req.httpMethod ?? "GET"
        r.timeoutInterval = req.timeoutInterval
        r.cachePolicy = .reloadIgnoringLocalCacheData
        for h in ["X-MIAOW-Remote", "Content-Type"] { if let v = req.value(forHTTPHeaderField: h) { r.setValue(v, forHTTPHeaderField: h) } }
        r.httpBody = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? req.httpBody
        do {
            let (d, resp) = try await at.session.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard !raw, let o = try? JSONSerialization.jsonObject(with: d), o is [String: Any] || o is [Any],
                  let back = try? JSONSerialization.data(withJSONObject: PhonePlayer.flip(o)) else { return (d, code) }
            return (back, code)
        } catch {
            return fail(502, (error as? URLError)?.code == .timedOut ? L("播放器没有回应（超时）") : PhonePlayer.unreachable)
        }
    }

    /// 照手机这边的办法答这一问（换个路径、换几个参数）
    private func own(_ path: String, _ query: [String: String], like req: URLRequest) -> (Data, Int) {
        guard let u = req.url, var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return fail(400, "bad request") }
        c.path = path
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return handle(URLRequest(url: c.url ?? u))
    }

    /// 走一面墙、手机自己在放：专辑页是手机这边拼的（点了放的是手机这份，或者边取边放），可是改资料、换封面、识别说的是电脑上的那张。
    /// 把电脑那张的号（far，墙上的写法；这一页本来就是电脑的号就不用）和它的识别状态、封面来历、改过的资料补进来。
    /// 电脑没答上就不补：这一页照常能放，只是菜单里没有那几项
    private func withFar(_ r: (Data, Int)) async -> (Data, Int) {
        let shelf = PhoneShelf.shared
        guard r.1 == 200, joinedFlag.value, active.value, shelf.computer != nil, let at = shelf.target,
              var d = (try? JSONSerialization.jsonObject(with: r.0)) as? [String: Any], let id = (d["id"] as? NSNumber)?.int64Value else { return r }
        var there: Int64? = id < 0 ? -id : nil
        if id > 0, let a = lib.album(id), let s = shelf.albums() { there = farTwin(a, lib: s.lib, twins(), farIds(s)) }
        guard let f = there else { return r }
        var ask = URLRequest(url: PhoneMode.url)
        ask.timeoutInterval = 4
        let (fd, code) = await forward(ask, to: at, "/v1/album", ["id": String(f)])
        guard code == 200, let far = (try? JSONSerialization.jsonObject(with: fd)) as? [String: Any] else { return r }
        for k in ["id_state", "candidates", "cover_source", "edit", "id_method", "id_evidence", "notes", "label", "genre"] where far[k] != nil { d[k] = far[k] }
        if id > 0 { d["far"] = -f }
        return json(d)
    }

    /// 电脑回的状态里，曲库的版本换成这面墙的版本：界面凭它知道墙变了没有，电脑自己的版本号和墙的不是一回事
    private func stamp(_ r: (Data, Int)) -> (Data, Int) {
        guard r.1 == 200, var o = (try? JSONSerialization.jsonObject(with: r.0)) as? [String: Any], var s = o["state"] as? [String: Any] else { return r }
        s["rev"] = rev
        o["state"] = s
        return json(o)
    }

    /// 这一问该不该转给电脑。转了，就把回答交回来；不该转是 nil，照手机这边的办
    private func relay(_ req: URLRequest, _ path: String, _ q: [String: String]) async -> (Data, Int)? {
        let shelf = PhoneShelf.shared
        guard joinedFlag.value, let at = shelf.target else { return nil }
        let post = req.httpMethod == "POST"
        var query = q
        var body: [String: Any]?
        if post, (req.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("application/json") {
            body = req.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        }
        func num(_ v: Any?) -> Int64 { (v as? NSNumber)?.int64Value ?? 0 }

        // 一、连着一台电脑时，“播放器”就是它，哪边出声都是。它这会儿没答上，照这次见过的那一面说；一面都没见过，只说有这么一台
        if path == "/v1/info", !post {
            let (d, code) = await forward(req, to: at, path, [:])
            let fresh = code == 200 ? (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] : nil
            var i: [String: Any] = fresh ?? shelf.info ?? ["name": "MIAOW", "api": 1, "urls": [String](), "pairing": false]
            i["tags"] = 1       // 归类用的字段这边自己拼（手机里的加上电脑给的），所以总是有
            return json(i)
        }

        // 二、管电脑曲库的事：哪边出声都转给它
        if PhonePlayer.manage.contains(path) {
            // 说的是哪张：墙上电脑的专辑（负号）就是它；手机里的那份（下载的、边放边取的、和电脑里是同一张的）说的是电脑上的那一张。
            // 只在手机里的专辑没有这些事
            func there(_ n: Int64) -> Int64? {
                if n < 0 { return -n }
                guard let a = lib.album(n), let s = shelf.albums() else { return nil }
                return farTwin(a, lib: s.lib, twins(), farIds(s))
            }
            if let n = Int64(query["id"] ?? "") {
                guard let f = there(n) else { return fail(404, L("手机里的专辑没有这一项")) }
                query["id"] = String(f)
            }
            if body?["id"] != nil {
                guard let f = there(num(body?["id"])) else { return fail(404, L("手机里的专辑没有这一项")) }
                body?["id"] = f
            }
            let r = await forward(req, to: at, path, query, body: body)
            // 改过了：电脑的专辑清单马上重取一份，墙跟着变
            if post, r.1 == 200 { Task.detached(priority: .utility) { await shelf.refreshNow() } }
            return r
        }

        // 三、放过什么：两边放过的合在一起，哪边出声“最近播放”都是同一排
        if path == "/v1/history", !post { return await bothHistory(req, at, query) }

        // 四、播放、状态、排队：电脑出声的时候才转给它。它这会儿不在（这一轮看过它了），就不去等它超时
        guard !active.value else { return nil }
        let gone = shelf.gone
        switch path {
        case "/v1/state":
            guard !post else { return nil }
            // 它不在的时候不每秒去等它超时（线插没插也是这一圈里看的，不能被它拖住）
            if gone { return fail(502, PhonePlayer.unreachable) }
            let (d, code) = await forward(req, to: at, path, query)
            guard code == 200, var s = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return (d, code) }
            if let r = s["rev"] as? NSNumber { shelf.noticed(rev: r.intValue) }
            s["rev"] = rev
            return json(s)
        case "/v1/queue", "/v1/cards":
            guard !post else { return nil }
            return gone ? fail(502, PhonePlayer.unreachable) : await forward(req, to: at, path, query)
        case "/v1/albums":
            // 刚打开、刚连上：等电脑的清单到了再给，头一面墙就是全的
            if !post { await shelf.firstLook(within: 3) }
            return nil
        case "/v1/album":
            guard !post, let n = Int64(query["id"] ?? "") else { return nil }
            var there: Int64? = n < 0 ? -n : nil
            // 手机里这张电脑里也有：电脑出声时，这一页是电脑的那张（墙上列的也是它）
            if n > 0, shelf.computer != nil, let a = lib.album(n), let s = shelf.albums() { there = farTwin(a, lib: s.lib, twins(), farIds(s)) }
            guard let f = there else { return nil }
            query["id"] = String(f)
            let r = gone ? fail(502, PhonePlayer.unreachable) : await forward(req, to: at, path, query)
            if r.1 == 200 { return r }
            if n > 0 { return nil }
            // 电脑这会儿没答上：手机里有这张的（下载过的、文件夹里是同一张的），先给手机这份
            if let l = shelf.lib, let a = lib.downloaded(lib: l, remote: -n) { return own(path, ["id": String(a.id)], like: req) }
            if let a = twins().flatMap({ $0.near[-n] ?? $0.spare[-n] }) { return own(path, ["id": String(a)], like: req) }
            return r
        case "/v1/search":
            return post || gone ? nil : await farSearch(req, at, query)
        case "/v1/play":
            guard post else { return nil }
            let a = num(body?["album"]), t = num(body?["track"])
            // 只在手机里的专辑电脑放不了。Store 在点的那一下就拦下来了，这里是最后一道
            guard a < 0 || t < 0 else { return fail(409, L("这张专辑只在手机里，电脑那边放不了")) }
            // 它刚才不在：点了放就现在再看它一眼（可能刚开），还不在马上说，不等超时
            if gone {
                await shelf.refreshNow()
                if shelf.gone { return fail(502, PhonePlayer.unreachable) }
            }
            // 从哪一秒起放只有手机自己放时才认；电脑那边由 Store 等它响了再跳过去
            body?["position_s"] = nil
            let step = Int(num(body?["step"]))
            body?["step"] = nil
            if t < 0 {
                // 换边接着放时专辑号、曲目号都带着（手机那边要凭专辑号找到这张）：给电脑只说哪一首
                body?["album"] = nil
                var want = t
                if step != 0 {
                    // 播放栏上摆着换边留下来的那首时按了下一首 / 上一首：问电脑这张专辑的曲目，放它后面 / 前面的那一首。
                    // 它是最后一首：没有可放的，回 none，界面上照旧摆着它
                    guard a < 0, let ids = await farTracks(-a)?.compactMap({ ($0["id"] as? NSNumber)?.int64Value }),
                          let k = ids.firstIndex(of: t) else { return fail(404, L("没有这首歌")) }
                    guard step < 0 || ids.indices.contains(k + step) else { return json(["ok": true, "result": "none"] as [String: Any]) }
                    want = ids[max(0, k + step)]
                }
                body?["track"] = -want
            } else {
                body?["album"] = -a
            }
            return stamp(await forward(req, to: at, path, query, body: body))
        case "/v1/queue_album":
            guard post else { return nil }
            let a = num(body?["album"])
            guard a < 0 else { return fail(409, L("这张专辑只在手机里，电脑那边放不了")) }
            body?["album"] = -a
            return stamp(await forward(req, to: at, path, query, body: body))
        case "/v1/open_album":
            guard post else { return nil }
            let a = num(body?["album"])
            guard a < 0, !gone else { return json(["ok": true]) }
            body?["album"] = -a
            return await forward(req, to: at, path, query, body: body)
        default:
            guard post, PhonePlayer.controls.contains(path) else { return nil }
            return stamp(await forward(req, to: at, path, query, body: body))
        }
    }

    /// 放过的歌：手机自己放的和电脑放的合在一起，新的在前。两边都有的专辑，专辑号照墙上现在列的那一份
    /// （手机在放列手机那份，电脑在放列电脑那份，见 wall），这样“最近播放”那一排不管哪边出声都是同样的专辑。
    /// 电脑不在、没答上，就只有手机自己放的
    private func bothHistory(_ req: URLRequest, _ at: API, _ query: [String: String]) async -> (Data, Int) {
        let shelf = PhoneShelf.shared
        var mine = (try? JSONSerialization.jsonObject(with: handle(req).0)) as? [[String: Any]] ?? []
        var theirs: [[String: Any]] = []
        if !shelf.gone {
            let (d, code) = await forward(req, to: at, "/v1/history", query)
            if code == 200, let l = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] { theirs = l }
        }
        func num(_ v: Any?) -> Int64 { (v as? NSNumber)?.int64Value ?? 0 }
        if let there = shelf.albums() {
            let tw = twins(there.list, lib: there.lib, phone: lib.albums)
            if active.value {
                // 手机在放：电脑放过的专辑里，手机里另有一份的（下载过的、边放边取到过的、文件夹里是同一张的）记到手机那份头上
                var near: [Int64: Int64] = tw.near
                for a in lib.albums where a.kind == .downloaded && a.lib == there.lib {
                    if let r = a.remoteId { near[r] = a.id }
                }
                for k in theirs.indices {
                    guard var t = theirs[k]["track"] as? [String: Any], let p = near[-num(t["album_id"])] else { continue }
                    t["album_id"] = p
                    theirs[k]["track"] = t
                }
                // 手机这份是有损的、电脑那张是无损的：墙上列的是电脑那张（取过的话是取来的那一份），手机放过这份的也记到它头上
                for k in mine.indices {
                    guard var t = mine[k]["track"] as? [String: Any], tw.worse.contains(num(t["album_id"])), let f = tw.far[num(t["album_id"])] else { continue }
                    t["album_id"] = near[f] ?? -f
                    mine[k]["track"] = t
                }
            } else {
                // 电脑在放：手机放过的专辑里，电脑里也有的记到电脑那张头上；从电脑取来的歌，曲目号也换成电脑上的
                let ids = farIds(there)
                for k in mine.indices {
                    guard var t = mine[k]["track"] as? [String: Any], let a = lib.album(num(t["album_id"])),
                          let f = farTwin(a, lib: there.lib, tw, ids) else { continue }
                    t["album_id"] = -f
                    let i = Int(num(t["id"]) - a.id * 1000)
                    if a.kind == .downloaded, a.tracks.indices.contains(i), let n = Int64((a.tracks[i].file as NSString).deletingPathExtension) { t["id"] = -n }
                    mine[k]["track"] = t
                }
            }
        }
        var all = mine + theirs
        all.sort { num($0["played_at"]) > num($1["played_at"]) }
        if let n = Int(query["n"] ?? ""), n > 0, all.count > n { all = Array(all.prefix(n)) }
        guard let d = try? JSONSerialization.data(withJSONObject: all) else { return fail(500, "history") }
        return (d, 200)
    }

    /// 电脑出声时的搜索：电脑里的照它自己的搜法（比按名字筛细），只在手机里的专辑和歌加在后面。电脑没答上是 nil（照墙上有的搜）
    private func farSearch(_ req: URLRequest, _ at: API, _ query: [String: String]) async -> (Data, Int)? {
        let (d, code) = await forward(req, to: at, "/v1/search", query)
        guard code == 200, var o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        let s = (query["q"] ?? "").trimmingCharacters(in: .whitespaces)
        let there = PhoneShelf.shared.albums()
        let all = lib.albums
        let tw = there.map { twins($0.list, lib: $0.lib, phone: all) }
        let ids = farIds(there)
        let only = all.filter { a in
            if a.kind == .downloaded, a.auto == true, a.lib != there?.lib, !a.tracks.contains(where: { $0.known }) { return false }
            if let t = there, farTwin(a, lib: t.lib, tw, ids) != nil { return false }
            return true
        }
        guard !only.isEmpty, !s.isEmpty else { return json(o) }
        let briefs = only.map { a -> [String: Any] in
            var b = brief(a)
            dress(&b, a, tw)
            return b
        }
        var albums = o["albums"] as? [[String: Any]] ?? []
        albums += sorted(briefs.filter { has($0, "title", s) || has($0, "artist", s) }, by: "title")
        var people = o["artists"] as? [[String: Any]] ?? []
        var names = Set(people.compactMap { $0["name"] as? String })
        for a in artists(briefs) where has(a, "name", s) {
            if let n = a["name"] as? String, names.insert(n).inserted { people.append(a) }
        }
        var tracks = o["tracks"] as? [[String: Any]] ?? []
        for a in only {
            for k in a.tracks.indices where a.tracks[k].title.localizedCaseInsensitiveContains(s) { tracks.append(track(a, k)) }
        }
        o["albums"] = albums
        o["artists"] = people
        o["tracks"] = Array(tracks.prefix(50))
        return json(o)
    }

    /// 正在放、排着队的是哪几张专辑
    private var holding: Set<Int64> { lock.lock(); defer { lock.unlock() }; return Set(items.map { $0.album }) }

    func clearBorrowed() { lib.clearBorrowed(keep: holding) }

    /// 歌库加上电脑那边，一共变过几次（界面看它变了就重拉专辑墙）
    private var rev: Int { lib.revision + PhoneShelf.shared.revision + active.changes }

    /// 墙上的专辑：手机里的，加上 Wi-Fi 上那台电脑里的。两边都有的同一张只列一份，列出声那一边的：
    /// 手机自己在放，列手机这份（放的也是它）；电脑在放，列电脑那份。
    /// 一种例外：手机这份是有损的（MP3、AAC）、电脑那张是无损的，手机在放也列电脑那张（点了从电脑取）；电脑不在才列手机这份
    private func wall() -> [[String: Any]] {
        let there = PhoneShelf.shared.albums()
        let all = lib.albums
        let tw = there.map { twins($0.list, lib: $0.lib, phone: all) }
        let mineFirst = active.value
        let ids = farIds(there)
        // 电脑不在：边放边取来的那一份（可能只取到几首），手机文件夹里另有同一张的，只列文件夹里那份（整张都在）
        var doubled = Set<String>()
        if there == nil { for a in all where a.kind == .folder { if let t = a.twin { doubled.insert("\(t.lib)/\(t.id)") } } }
        var out: [[String: Any]] = []
        for a in all {
            // 边放边取、一首都还没取到的：电脑在就照常列，电脑不在就放不了，不列
            if a.kind == .downloaded, a.auto == true, a.lib != there?.lib, !a.tracks.contains(where: { $0.known }) { continue }
            if a.kind == .downloaded, a.auto == true, let l = a.lib, let r = a.remoteId, doubled.contains("\(l)/\(r)") { continue }
            if !mineFirst, let s = there, farTwin(a, lib: s.lib, tw, ids) != nil { continue }
            if mineFirst, tw?.worse.contains(a.id) == true { continue }
            var d = brief(a)
            dress(&d, a, tw)
            out.append(d)
        }
        guard let s = there else { return out }
        let mine = Set(all.filter { $0.kind == .downloaded && $0.lib == s.lib }.compactMap { $0.remoteId })
        for var b in s.list {
            guard let id = (b["id"] as? NSNumber)?.int64Value else { continue }
            if mineFirst {
                // 手机里另有一份的（下载过的、手机文件夹里是同一张的）不重复列
                guard !mine.contains(id), tw?.hidden.contains(id) != true else { continue }
                // 老办法里手机自己放的时候没有“识别”这回事，墙上不标“还没识别”；走一面墙时识别照样能做，照实标
                if !joinedFlag.value { b["id_state"] = "matched" }
            }
            b["id"] = -id
            out.append(b)
        }
        return out
    }

    /// 走一面墙、电脑不在的时候：它那边有、手机里没有的专辑（墙上现在没有的那些），号写成墙上的写法（负的），只有名字这几样；
    /// tags 是它们归类用的字段，按电脑上的专辑号。电脑在、没连着电脑、从没见过它的清单，都是空的
    private func away() -> (albums: [[String: Any]], tags: [Int64: [String: Any]]) {
        guard joinedFlag.value, let m = PhoneShelf.shared.missed() else { return ([], [:]) }
        var have = Set<Int64>()
        for a in lib.albums {
            if a.kind == .downloaded {
                // 边放边取、一首都还没取到的不算有：墙上也没有它（见 wall）
                if a.lib == m.lib, let r = a.remoteId, !(a.auto == true && !a.tracks.contains(where: { $0.known })) { have.insert(r) }
            } else if let t = a.twin, t.lib == m.lib {
                have.insert(t.id)       // 手机文件夹里是同一张的（上次电脑在的时候认出来的）
            }
        }
        let rows = m.list.compactMap { b -> [String: Any]? in
            guard let id = (b["id"] as? NSNumber)?.int64Value, !have.contains(id) else { return nil }
            var x: [String: Any] = ["id": -id]
            for k in ["title", "artist", "year", "tracks", "duration_s"] where b[k] != nil && !(b[k] is NSNull) { x[k] = b[k] }
            return x
        }
        return (rows, m.tags)
    }

    private func farIds(_ there: (lib: String, list: [[String: Any]])?) -> Set<Int64> {
        Set((there?.list ?? []).compactMap { ($0["id"] as? NSNumber)?.int64Value })
    }

    /// 手机里这张专辑，电脑里也有的话（从这台电脑下载的、边放边取的、认出来是同一张的），是电脑上的哪一张。
    /// 电脑出声的时候墙上列电脑那份，手机这份就不列了。ids：电脑清单里现在有的专辑号
    private func farTwin(_ a: PhoneAlbum, lib s: String, _ tw: Twins?, _ ids: Set<Int64>) -> Int64? {
        if a.kind == .downloaded, a.lib == s { return a.remoteId.flatMap { ids.contains($0) ? $0 : nil } }
        return tw?.far[a.id]
    }

    /// 手机和电脑里的同一张专辑配成的对。墙上只留手机这一份，转盘接在手机上，放的也是手机这一份
    private struct Twins {
        var hidden = Set<Int64>()               // 电脑上的专辑号：墙上不列
        var like: [Int64: [String: Any]] = [:]  // 手机里的专辑号 → 电脑清单里它那一条（名字、艺人、年份、没有封面时的封面照它的）
        var far: [Int64: Int64] = [:]           // 手机里的专辑号 → 电脑上的专辑号
        var near: [Int64: Int64] = [:]          // 电脑上的专辑号 → 手机里的专辑号
        var part = Set<Int64>()                 // 手机里的专辑号：电脑把套装的几碟并成了一张，这是其中一碟
        // 手机这份整张是有损的（MP3、AAC）、电脑那张是无损的：转盘接在手机上、电脑又在的时候，不放手机这份，从电脑取。
        // 这样的对子，电脑那张不收起来（不在 hidden、near 里），墙上列的是它；手机这份不列
        var worse = Set<Int64>()                // 手机里的专辑号：这样的那一份
        var spare: [Int64: Int64] = [:]         // 电脑上的专辑号 → 手机里有损的那份（电脑一时取不到，才放它）
    }

    private let twinLock = NSLock()
    private var twinMemo: (rev: Int, lib: String, value: Twins)?
    private var folderKeys: [String: String] = [:]

    /// 目录指纹，算法和电脑一样：目录最后两级用 / 连起来，NFC，UTF-8，SHA-256 的小写十六进制前 32 位
    static func folderKey(_ path: String) -> String {
        SHA256.hash(data: Data(Groups.folderPath(path).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// 电脑的专辑清单里，手机上另有一份的是哪些（手机文件夹里的、从别的电脑下载的）。两种认法：
    /// 一、按目录：电脑给每张专辑所在目录的指纹和里面入库的文件数（1.8.1 起），手机这个目录的指纹一样、音频文件数也一样。
    ///     手机上还在云里没读过的歌只知道这些。套装的几碟电脑可能并成一张：那张的每个目录手机上都有才算；
    ///     一个目录里电脑分出了两张：文件数加起来比，名字就不照搬了。
    /// 二、按名字和时长：首数一样、总时长差不到两秒，专辑名或艺人有一样对得上（要手机这份每首都读过）。
    /// 文件数对不上（电脑没收进坏文件之类）就不算：宁可显示两张，也不认错
    private func twins(_ far: [[String: Any]], lib s: String, phone all: [PhoneAlbum]) -> Twins {
        let now = rev
        twinLock.lock()
        defer { twinLock.unlock() }
        if let m = twinMemo, m.rev == now, m.lib == s { return m.value }
        var out = Twins()
        defer { twinMemo = (now, s, out) }
        func num(_ b: [String: Any]) -> Int64? { (b["id"] as? NSNumber)?.int64Value }
        let names = Dictionary(lib.folders.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        var byKey: [String: [PhoneAlbum]] = [:], files: [Int64: Int] = [:], byCount: [Int: [PhoneAlbum]] = [:]
        for a in all where !(a.kind == .downloaded && a.lib == s) && !a.tracks.isEmpty {
            if a.kind == .folder, let f = a.folder, let n = names[f], let p = a.path, !p.isEmpty {
                let path = n + "/" + p
                let k: String
                if let had = folderKeys[path] { k = had } else { k = PhonePlayer.folderKey(path); folderKeys[path] = k }
                byKey[k, default: []].append(a)
                files[a.id] = Set(a.tracks.map { $0.file }).count
            }
            if a.tracks.allSatisfy({ $0.known }) { byCount[a.tracks.count, default: []].append(a) }
        }
        guard !byKey.isEmpty || !byCount.isEmpty else { return out }
        let tags = PhoneShelf.shared.tags()
        var briefs: [Int64: [String: Any]] = [:]
        var total: [String: Int] = [:], owners: [String: [Int64]] = [:], dirs: [Int64: [String]] = [:]
        for b in far {
            guard let id = num(b) else { continue }
            briefs[id] = b
            for f in tags[id]?["folders"] as? [[String: Any]] ?? [] {
                guard let k = f["key"] as? String, let n = (f["files"] as? NSNumber)?.intValue, n > 0 else { continue }
                total[k, default: 0] += n
                if owners[k]?.contains(id) != true { owners[k, default: []].append(id) }
                if dirs[id]?.contains(k) != true { dirs[id, default: []].append(k) }
            }
        }
        var matched: [String: PhoneAlbum] = [:]
        for (k, l) in byKey { if let t = total[k], let a = l.first(where: { files[$0.id] == t }) { matched[k] = a } }
        for (id, ks) in dirs where ks.allSatisfy({ matched[$0] != nil }) {
            out.hidden.insert(id)
            if let a = matched[ks[0]] { out.near[id] = a.id }
        }
        for (k, a) in matched {
            guard let o = owners[k], o.count == 1, out.hidden.contains(o[0]), let b = briefs[o[0]] else { continue }
            out.like[a.id] = b
            out.far[a.id] = o[0]
            if (dirs[o[0]]?.count ?? 0) > 1 { out.part.insert(a.id) }
        }
        for b in far {
            guard let id = num(b), !out.hidden.contains(id), let n = (b["tracks"] as? NSNumber)?.intValue, n > 0, let l = byCount[n],
                  let sec = (b["duration_s"] as? NSNumber)?.doubleValue else { continue }
            let t = b["title"] as? String ?? "", ar = b["artist"] as? String ?? ""
            guard let a = l.first(where: { out.like[$0.id] == nil && Groups.sameAlbum(title: $0.title, artist: $0.artist, tracks: n, seconds: $0.seconds,
                                                                                       title2: t, artist2: ar, tracks2: n, seconds2: sec) }) else { continue }
            out.hidden.insert(id)
            out.like[a.id] = b
            out.far[a.id] = id
            out.near[id] = a.id
        }
        // 手机这份是有损的、电脑那张是无损的（套装并成一张的：手机上那几碟都是有损的才算）
        let mine = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var lossy: [Int64: Bool] = [:]
        for (a, f) in out.far { lossy[f] = (lossy[f] ?? true) && (mine[a]?.allLossy ?? false) }
        for (a, f) in out.far where lossy[f] == true && Track.isLossless(quality: briefs[f]?["quality"] as? String) {
            out.worse.insert(a)
            if out.spare[f] == nil { out.spare[f] = out.near[f] ?? a }
        }
        for f in out.spare.keys {
            out.hidden.remove(f)
            out.near[f] = nil
        }
        keep(out, lib: s, tags: tags, phone: all)
        return out
    }

    /// 认出来的这些记到手机上（电脑关着的时候墙上、分类里照这样摆）；手机这份没有封面的，把电脑那张存一份下来。
    /// 不在这条线上做：这里正拿着锁，记下来又会让墙重排
    private func keep(_ tw: Twins, lib s: String, tags: [Int64: [String: Any]], phone all: [PhoneAlbum]) {
        let lib = self.lib
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // 电脑该给的还没到齐时（刚连上、归类字段没取到），对不上的先不忘
        let forget = PhoneShelf.shared.settled() && PhoneShelf.shared.albums()?.lib == s
        var twins: [Int64: PhoneTwin] = [:], fields: [Int64: AlbumTags] = [:], covers: [(mine: Int64, far: Int64, rev: String)] = []
        for (mine, b) in tw.like {
            guard let far = tw.far[mine] else { continue }
            twins[mine] = PhoneTwin(lib: s, id: far, title: b["title"] as? String ?? "", artist: b["artist"] as? String ?? "", year: b["year"] as? String ?? "",
                                    part: tw.part.contains(mine) ? true : nil)
            if let t = tags[far], let d = try? JSONSerialization.data(withJSONObject: t), var g = try? JSONDecoder.snake.decode(AlbumTags.self, from: d) {
                g.folders = nil         // 目录指纹只在认的时候用，不用存
                fields[mine] = g
            }
            // 手机这份没有封面：电脑那张存一份下来。存过的，电脑那边换了封面就跟着换
            if let c = b["cover"] as? String, let a = byId[mine], !a.hasCover || (a.coverSource == "pc" && a.pcCover != c) { covers.append((mine, far, c)) }
        }
        let pairs = twins, said = fields, wanted = covers
        DispatchQueue.global(qos: .utility).async {
            lib.remember(twins: pairs, tags: said, lib: s, forget: forget)
            guard !wanted.isEmpty, self.startCovers() else { return }
            Task.detached(priority: .utility) {
                defer { self.endCovers() }
                // 一张一张取，不抢正在放的歌的网
                for c in wanted {
                    guard let a = lib.album(c.mine), !a.hasCover || (a.coverSource == "pc" && a.pcCover != c.rev), PhoneShelf.shared.albums()?.lib == s else { continue }
                    if let d = await PhoneShelf.shared.cover(album: c.far, size: 1200, rev: c.rev) { lib.keepTwinCover(c.mine, d, rev: c.rev) }
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            }
        }
    }

    private var fetchingCovers = false
    private func startCovers() -> Bool { twinLock.lock(); defer { twinLock.unlock() }; if fetchingCovers { return false }; fetchingCovers = true; return true }
    private func endCovers() { twinLock.lock(); fetchingCovers = false; twinLock.unlock() }

    private func twins() -> Twins? { PhoneShelf.shared.albums().map { twins($0.list, lib: $0.lib, phone: lib.albums) } }

    /// 手机里这张和电脑里的是同一张：名字、艺人、年份照电脑的（电脑认过，写得全；手机上没读过的歌只有目录名），
    /// 手机这份没有封面就用电脑那张的（封面的版本前面加 pc，要封面时凭它知道去问电脑）
    private func dress(_ d: inout [String: Any], _ a: PhoneAlbum, _ tw: Twins?) {
        // 从这台电脑下载的（边放边取的也是）：电脑在的时候，名字、艺人、年份、封面照它现在的（下载以后在电脑上可能改过）。
        // 这样不管哪边出声，墙上这一张都是同一个样子
        let joined = joinedFlag.value
        if a.kind == .downloaded, let r = a.remoteId, a.lib != nil, a.lib == PhoneShelf.shared.albums()?.lib, let b = PhoneShelf.shared.brief(r) {
            for k in ["title", "artist", "year"] { if let v = b[k] as? String, !v.isEmpty { d[k] = v } }
            if let c = b["cover"] as? String { d["cover"] = "pc" + c }
            if joined, let s = b["id_state"] as? String { d["id_state"] = s }       // 走一面墙：识别是电脑上那张的事，照它的标
            return
        }
        guard let b = tw?.like[a.id] else {
            // 电脑不在：照上次记下的（封面那时已经存到手机上了）
            guard let t = a.twin else { return }
            if !t.title.isEmpty { d["title"] = t.part == true ? t.title + " · " + ((a.path ?? "") as NSString).lastPathComponent : t.title }
            if !t.artist.isEmpty { d["artist"] = t.artist }
            if !t.year.isEmpty { d["year"] = t.year }
            return
        }
        if let t = b["title"] as? String, !t.isEmpty {
            // 电脑把套装的几碟并成了一张：手机上还是一碟一张，名字后面带上这一碟的目录名
            d["title"] = tw?.part.contains(a.id) == true ? t + " · " + ((a.path ?? "") as NSString).lastPathComponent : t
        }
        for k in ["artist", "year"] { if let v = b[k] as? String, !v.isEmpty { d[k] = v } }
        // 走一面墙：封面也照电脑的（哪边出声，墙上这一张都是同一个样子）；老办法里手机这份没有封面才用电脑的
        if joined || !a.hasCover, let c = b["cover"] as? String { d["cover"] = "pc" + c }
        if joined, let s = b["id_state"] as? String { d["id_state"] = s }
    }

    /// 墙上每张专辑归类用的字段（“分类”那一栏）。手机里的：从这台电脑下载的、和电脑里是同一张的，照电脑现在说的
    /// （电脑不在：下载的照下载时带的那份）；别的文件夹里的只有艺人和流派（标签里写的流派归到那九类里）。电脑里的照电脑说的，号写成负的。
    /// 听过几次 = 手机自己放的次数 + 电脑上放的次数
    private func tagRows() -> [[String: Any]] {
        let there = PhoneShelf.shared.albums(), far = PhoneShelf.shared.tags(), plays = PhonePlays.shared.all(), tw = twins()
        let fields = ["artist", "composers", "conductors", "performers", "labels", "genre", "instrument"]
        func count(_ d: inout [String: Any], _ mine: (n: Int, last: Int64)?, _ theirs: [String: Any]?) {
            let n = (mine?.n ?? 0) + ((theirs?["plays"] as? NSNumber)?.intValue ?? 0)
            guard n > 0 else { return }
            d["plays"] = n
            d["last_played"] = max(mine?.last ?? 0, (theirs?["last_played"] as? NSNumber)?.int64Value ?? 0)
        }
        let mineFirst = active.value
        let ids = farIds(there)
        var behind: [Int64: (n: Int, last: Int64)] = [:]       // 墙上不列的手机那几份：听过的次数算到电脑那张头上
        var out: [[String: Any]] = []
        for a in lib.albums {
            // 手机出声时不列的还有一种：手机这份是有损的、电脑那张是无损的（墙上列的是电脑那张，见 wall）
            var unlisted: Int64?
            if !mineFirst, let s = there { unlisted = farTwin(a, lib: s.lib, tw, ids) }
            if mineFirst, tw?.worse.contains(a.id) == true { unlisted = tw?.far[a.id] }
            if let r = unlisted {
                if let p = plays[a.id] { behind[r] = ((behind[r]?.n ?? 0) + p.n, max(behind[r]?.last ?? 0, p.last)) }
                continue
            }
            var d: [String: Any] = ["id": a.id, "artist": a.artist]
            var theirs: [String: Any]?
            if a.kind == .downloaded, let r = a.remoteId, a.lib == there?.lib { theirs = far[r] }
            if theirs == nil, let r = tw?.far[a.id] { theirs = far[r] }         // 和电脑里是同一张的：归类照电脑的
            if theirs == nil, let t = a.tags, let x = try? JSONEncoder.snake.encode(t) { theirs = (try? JSONSerialization.jsonObject(with: x)) as? [String: Any] }
            if let t = theirs {
                for k in fields where t[k] != nil && !(t[k] is NSNull) { d[k] = t[k] }
                // 电脑记下的名字归在那边的艺人名下（电脑不在时这张专辑显示的也是那个名字）
                if d["artist"] == nil || (d["artist"] as? String)?.isEmpty == true, let n = a.twin?.artist, !n.isEmpty { d["artist"] = n }
            } else {
                // 电脑里没有这张：照手机自己从歌里读出来的；歌里没写的那几样，照 MIAOW 识别认出的那张唱片的
                func pick(_ mine: [String]?, _ theirs: [String]?) -> [String]? { mine?.isEmpty == false ? mine : (theirs?.isEmpty == false ? theirs : nil) }
                if let l = pick(a.own?.composers, a.looked?.composers) { d["composers"] = l }
                if let l = pick(a.own?.conductors, a.looked?.conductors) { d["conductors"] = l }
                if let l = pick(a.own?.performers, a.looked?.performers) { d["performers"] = l }
                if let l = pick(a.own?.labels ?? a.label.flatMap { $0.isEmpty ? nil : [$0] }, a.looked?.labels) { d["labels"] = l }
                if let g = Groups.genreKey(ofTag: a.genre) { d["genre"] = g }
            }
            count(&d, plays[a.id], theirs)
            out.append(d)
        }
        guard let s = there else { return out }
        let here = Set(lib.albums.filter { $0.kind == .downloaded && $0.lib == s.lib }.compactMap { $0.remoteId })
        for b in s.list {
            guard let id = (b["id"] as? NSNumber)?.int64Value else { continue }
            // 手机自己在放：手机里另有一份的不在墙上（见 wall），这里也不列
            if mineFirst, here.contains(id) || tw?.hidden.contains(id) == true { continue }
            var d: [String: Any] = ["id": -id, "artist": b["artist"] as? String ?? ""]
            let t = far[id]
            for k in fields where t?[k] != nil && !(t?[k] is NSNull) { d[k] = t?[k] }
            count(&d, behind[id], t)
            out.append(d)
        }
        return out
    }

    private func has(_ d: [String: Any], _ key: String, _ s: String) -> Bool { (d[key] as? String ?? "").localizedCaseInsensitiveContains(s) }

    /// 排序。不管按什么排，没封面的都在最后
    private func sorted(_ list: [[String: Any]], by key: String) -> [[String: Any]] {
        func text(_ d: [String: Any], _ k: String) -> String { d[k] as? String ?? "" }
        var l = list
        switch key {
        case "artist": l.sort { text($0, "artist").localizedStandardCompare(text($1, "artist")) == .orderedAscending }
        case "year": l.sort { text($0, "year") > text($1, "year") }
        case "added": l.sort { (($0["added"] as? NSNumber)?.int64Value ?? 0) > (($1["added"] as? NSNumber)?.int64Value ?? 0) }
        default: l.sort { text($0, "title").localizedStandardCompare(text($1, "title")) == .orderedAscending }
        }
        return l.filter { $0["cover"] is String } + l.filter { !($0["cover"] is String) }
    }

    /// 电脑里一张专辑的专辑页（还没在手机里记过）：清单里的那一条，加上每首歌。号都写成负的
    private func remoteDetail(_ id: Int64, _ m: [String: Any]) -> [String: Any] {
        var d = PhoneShelf.shared.brief(-id) ?? [:]
        for k in ["title", "artist", "year", "cover", "genre", "label"] where m[k] != nil && !(m[k] is NSNull) { d[k] = m[k] }
        let list = m["tracks"] as? [[String: Any]] ?? []
        d["id"] = id
        d["id_state"] = "matched"
        d["rev"] = rev
        d["cover_source"] = "folder"
        d["candidates"] = 0
        d["queued"] = false
        d["playing_track"] = NSNull()
        d["duration_s"] = list.reduce(0.0) { $0 + (($1["duration_s"] as? NSNumber)?.doubleValue ?? 0) }
        d["tracks"] = list.map { t -> [String: Any] in
            var x: [String: Any] = [:]
            for k in ["title", "artist", "album", "cover", "track_no", "disc_no", "duration_s", "format", "sample_rate", "bits", "lossless"] { x[k] = t[k] ?? NSNull() }
            x["id"] = -((t["id"] as? NSNumber)?.int64Value ?? 0)
            x["album_id"] = id
            x["load"] = ["state": "none", "pct": 0, "wait_s": 0.0, "need_erase": false] as [String: Any]
            return x
        }
        return d
    }

    func handle(_ req: URLRequest) -> (Data, Int) {
        guard let url = req.url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return fail(400, "bad request") }
        var q: [String: String] = [:]
        for i in c.queryItems ?? [] { q[i.name] = i.value ?? "" }
        // 封面只和歌库有关，缩图又要花点时间：不占着播放这边的锁
        if c.path == "/v1/cover" {
            guard let a = lib.album(id(q["album"])), let d = lib.coverData(a, size: Int(q["size"] ?? "") ?? 0) else { return fail(404, L("没有封面")) }
            return (d, 200)
        }
        // 专辑墙、艺人、搜索也只和歌库有关（电脑里的专辑并进来以后可能有几千张，排一遍要一点时间）：同样不占锁
        if req.httpMethod != "POST", let r = browse(c.path, q) { return r }
        lock.lock()
        defer { lock.unlock() }
        if req.httpMethod == "POST" {
            let b = req.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
            return post(c.path, b)
        }
        return get(c.path, q)
    }

    private func id(_ s: String?) -> Int64 { Int64(s ?? "") ?? 0 }
    private func json(_ o: Any) -> (Data, Int) { ((try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8), 200) }
    private func fail(_ code: Int, _ msg: String) -> (Data, Int) {
        ((try? JSONSerialization.data(withJSONObject: ["ok": false, "error": msg] as [String: Any])) ?? Data(), code)
    }
    private func opt(_ v: Any?) -> Any { v ?? NSNull() }

    // ---------- JSON ----------

    private func coverRev(_ a: PhoneAlbum) -> Any { a.hasCover ? "p\(a.id)-\(a.coverRev)" : NSNull() }

    private func quality(_ a: PhoneAlbum) -> String {
        if a.kind == .downloaded { return "FLAC 16/44.1" }
        guard let t = a.tracks.first(where: { ($0.sampleRate ?? 0) > 0 }), let r = t.sampleRate else { return "" }
        if let d = Track.dsd(bits: t.bits, rate: r) { return "\(t.shownFormat) \(d)".trimmingCharacters(in: .whitespaces) }
        let khz = r % 1000 == 0 ? String(r / 1000) : String(format: "%.1f", Double(r) / 1000)
        return "\(t.shownFormat) \(t.bits.map { $0 > 0 ? "\($0)/" : "" } ?? "")\(khz)".trimmingCharacters(in: .whitespaces)
    }

    private func track(_ a: PhoneAlbum, _ k: Int, load: Bool = false) -> [String: Any] {
        let t = a.tracks[k]
        var d: [String: Any] = [
            "id": t.id, "title": t.title, "artist": (t.artist?.isEmpty == false ? t.artist! : a.artist), "album_id": a.id, "album": a.title,
            "cover": coverRev(a), "track_no": t.trackNo, "disc_no": t.discNo, "duration_s": opt(t.length),
            // 边放边取、还没取到的歌：电脑在就和别的歌一样，电脑不在才标出来“不在手机上”
            "cloud": t.cloud == true || (a.kind == .downloaded && !t.known && PhoneShelf.shared.api(lib: a.lib ?? "") == nil),
            "format": a.kind == .downloaded ? "flac" : t.shownFormat.lowercased(),
            "sample_rate": a.kind == .downloaded ? 44100 : opt(t.known ? (t.sampleRate ?? 44100) : nil),
            "bits": a.kind == .downloaded ? 16 : opt(t.known ? (t.bits ?? 16) : nil), "lossless": a.kind == .downloaded || !t.isLossy,
        ]
        if load {
            let now = current.map { $0.album == a.id && $0.k == k } ?? false
            d["load"] = ["state": now && st.phase == .playing ? "ready" : "none", "pct": 0, "wait_s": 0.0, "need_erase": false] as [String: Any]
        }
        return d
    }

    private func track(_ e: Entry) -> [String: Any]? {
        guard let a = lib.album(e.album), a.tracks.indices.contains(e.k) else { return nil }
        return track(a, e.k)
    }

    private func brief(_ a: PhoneAlbum) -> [String: Any] {
        ["id": a.id, "title": a.title, "artist": a.artist, "year": a.year, "tracks": a.tracks.count,
         "duration_s": opt(a.tracks.allSatisfy { $0.length != nil } ? a.tracks.reduce(0) { $0 + ($1.length ?? 0) } : nil),
         "cover": coverRev(a), "id_state": "matched", "quality": quality(a), "added": a.added]
    }

    private func detail(_ a: PhoneAlbum) -> [String: Any] {
        lib.wantCover(a.id)                 // 还没有封面的（歌都在云上）：趁打开这张专辑，把目录里那张封面图取下来
        var d = brief(a)
        dress(&d, a, twins())
        d["rev"] = rev
        d["genre"] = opt(a.genre)
        d["label"] = opt(a.label)
        d["cover_source"] = "folder"
        d["candidates"] = 0
        d["queued"] = queuedAlbum == a.id
        d["playing_track"] = opt(current.flatMap { $0.album == a.id && !idle ? a.tracks[$0.k].id : nil })
        d["tracks"] = a.tracks.indices.map { track(a, $0, load: true) }
        return d
    }

    /// 现在这首（正在放、暂停着、正在准备的）
    private var current: Entry? { !idle && items.indices.contains(pos) ? items[pos] : nil }

    private var notice: String {
        if let at = fetching {
            if waitingCart { return L("正在连接转盘") }
            return items.indices.contains(at) && lib.album(items[at].album)?.kind == .downloaded ? L("正在从电脑取这首歌") : PhoneMode.cloudWait
        }
        if let n = fetchNote { return n }
        if let n = skipNote { return n }
        // 接着一块手机驱动不了的转盘：声音走手机自己的输出，但要说清楚为什么没走转盘
        let board = cart.info["safe"] != nil ? L("转盘里的固件和它的板子对不上，放不了歌。请给转盘换上对应的固件") : L("这种转盘手机还不能直接驱动")
        switch st.error ?? (cart.error == "board" ? "board" : nil) {
        case nil: return st.phase == .preparing && PhoneLibrary.fetching > 0 ? PhoneMode.cloudWait : ""
        case "board": return board
        case "read": return readNote.value ?? L("这首歌手机读不出来")
        case "noarm": return L("转盘的播放部分没有反应。请看看转盘的电源")
        case let e?: return L("转盘出错：\(e)")
        }
    }

    /// 转盘接在手机上、手上有一串歌（在放、暂停着、在等下一首取过来）：手机放一路无声的声音占着，
    /// 这样切到后台、锁了屏，系统也不会把 App 停下（PhoneKeeper）。手机自己出声的时候不用
    private func keepAwake() { PhoneKeeper.shared.set(engine != nil && !local && !idle && !suspended) }

    private func state() -> [String: Any] {
        keepAwake()
        let cur = current
        let preparing = st.phase == .preparing || fetching != nil
        let shown = cur.flatMap { track($0) }
        var position = 0.0
        if let t = st.track, st.phase == .playing || st.phase == .paused {
            position = min(st.position + (st.phase == .playing ? Date().timeIntervalSince(stAt) : 0), t.seconds)
        } else if let w = startAt, let c = cur, c.album == w.album, c.k == w.k {
            position = w.s          // 换边接着放、还没响起来（在准备，或者引擎还没来得及报）：位置先摆在要接的地方，不先跳回 0:00
        }
        let next = repeatMode != "track" && !single && items.indices.contains(pos + 1) && cur != nil ? track(items[pos + 1]) : nil
        return [
            "rev": rev, "output": local ? "local" : "cart",
            "state": st.phase == .playing ? "playing" : st.phase == .paused ? "paused" : "stopped",
            "preparing": preparing, "position_s": position, "duration_s": cur?.track.seconds ?? 0, "can_seek": st.phase == .playing || st.phase == .paused,
            "track": opt(preparing ? nil : shown), "pending": opt(preparing ? shown : nil),
            "next_pick": opt(next), "next_text": opt((next?["title"] as? String).map { L("下一首") + "｜" + $0 }),
            "queued_album": opt(queuedAlbum.flatMap { lib.album($0) }.map { brief($0) }),
            "single": single, "repeat": repeatMode, "queue_index": pos, "queue_count": items.count,
            "busy": false, "firmware_busy": false, "status": notice,
        ]
    }

    private func artists(_ on: [[String: Any]]) -> [[String: Any]] {
        Dictionary(grouping: on) { $0["artist"] as? String ?? "" }.map { name, l in
            // 艺人的头像用他有封面的那张专辑
            ["name": name, "albums": l.count, "tracks": l.reduce(0) { $0 + (($1["tracks"] as? NSNumber)?.intValue ?? 0) },
             "cover_album": (l.first { $0["cover"] is String } ?? l[0])["id"] ?? 0] as [String: Any]
        }.sorted { ($0["name"] as? String ?? "").localizedStandardCompare($1["name"] as? String ?? "") == .orderedAscending }
    }

    private func cards() -> [String: Any] {
        var writing: String?
        let slots = cart.slots.map { s -> [String: Any] in
            let pct = s.progress.map { Int($0 * 100) }
            if let p = pct, writing == nil { writing = L("卡位 \(s.n)：写入 \(p)%") }
            return ["n": s.n, "group": cart.group(ofSlot: s.n) ?? "", "state": s.state,
                    "routed_to": opt(s.port == "A" || s.port == "B" ? s.port : nil), "title": opt(s.title), "track": NSNull(), "part": -1,
                    "current": false, "protected": s.port == "A" || s.port == "B", "writing_pct": opt(pct), "erasing_s": NSNull()]
        }
        return ["connected": cart.phase != .disconnected, "firmware": opt(cart.firmware), "writing": opt(writing), "slots": slots, "ready": [Any]()]
    }

    // ---------- 读 ----------

    /// 专辑墙、艺人、搜索：只看歌库和电脑那边的清单，不看正在放什么。不是这几样就回 nil
    private func browse(_ path: String, _ q: [String: String]) -> (Data, Int)? {
        switch path {
        case "/v1/albums":
            let l = sorted(wall(), by: q["sort"] ?? "title")
            var o: [String: Any] = ["rev": rev, "total": l.count, "offset": 0, "albums": l]
            // 电脑不在：它那边有、墙上现在没有的那些，另外给一份（墙顶那一行“电脑里的 N 张暂时不在墙上”和“看看”用）
            let gone = away().albums
            if !gone.isEmpty { o["away"] = sorted(gone, by: "title") }
            return json(o)
        case "/v1/search":
            let s = (q["q"] ?? "").trimmingCharacters(in: .whitespaces)
            let on = wall()
            let al = sorted(on.filter { has($0, "title", s) || has($0, "artist", s) }, by: "title")
            let ar = artists(on).filter { has($0, "name", s) }
            // 歌：手机里每一份都搜（电脑出声时墙上不列的那几份也搜：电脑那边同一张的歌，answer 不再补进来），只有两种不搜，搜了就重复：
            // 一、有损的那一份，电脑又在：电脑那张无损的歌由 answer 从电脑那边补进来（哪边出声都一样）；
            // 二、电脑不在时墙上不列的取来的那一份（文件夹里另有同一张，或者一首都没取到）
            var skip = Set<Int64>()
            if PhoneShelf.shared.computer != nil, let tw = twins() { skip = tw.worse }
            if PhoneShelf.shared.albums() == nil {
                let listed = Set(on.compactMap { ($0["id"] as? NSNumber)?.int64Value })
                for a in lib.albums where a.kind == .downloaded && a.auto == true && !listed.contains(a.id) { skip.insert(a.id) }
            }
            let tr = lib.albums.filter { !skip.contains($0.id) }
                .flatMap { a in a.tracks.indices.filter { a.tracks[$0].title.localizedCaseInsensitiveContains(s) }.map { track(a, $0) } }
            var o: [String: Any] = ["q": s, "artists": ar, "albums": al, "tracks": Array(tr.prefix(50))]
            // 电脑不在：它那边对得上这几个字的专辑有几张（搜到的最后说一句）
            let n = s.isEmpty ? 0 : away().albums.filter { has($0, "title", s) || has($0, "artist", s) }.count
            if n > 0 { o["away"] = n }
            return json(o)
        case "/v1/artists":
            return json(["rev": rev, "artists": artists(wall())] as [String: Any])
        case "/v1/albums/tags":
            // 电脑不在：墙上没有的那些也给归类字段（“分类”里说“电脑里还有 N 张”要凭它归到哪一位、哪一家名下）
            let gone = away()
            let more = gone.albums.map { b -> [String: Any] in
                var d: [String: Any] = ["id": b["id"] ?? 0, "artist": b["artist"] as? String ?? ""]
                if let id = (b["id"] as? NSNumber)?.int64Value, let t = gone.tags[-id] {
                    for k in ["artist", "composers", "conductors", "performers", "labels", "genre", "instrument"] where t[k] != nil && !(t[k] is NSNull) { d[k] = t[k] }
                }
                return d
            }
            return json(["rev": rev, "albums": tagRows() + more] as [String: Any])
        case "/v1/artist":
            return json(["name": q["name"] ?? "", "albums": sorted(wall().filter { $0["artist"] as? String == q["name"] }, by: "title")] as [String: Any])
        default:
            return nil
        }
    }

    private func get(_ path: String, _ q: [String: String]) -> (Data, Int) {
        switch path {
        case "/v1/info":
            return json(["name": "MIAOW", "api": 1, "build": L("手机直连"), "host": L("这台手机"), "urls": [String](), "pairing": false, "tags": 1] as [String: Any])
        case "/v1/state":
            return json(state())
        case "/v1/album":
            guard let a = lib.album(id(q["id"])) else { return fail(404, L("没有这张专辑")) }
            return json(detail(a))
        case "/v1/cards":
            return json(cards())
        case "/v1/queue":
            let next = repeatMode != "track" && !single && items.indices.contains(pos + 1) ? track(items[pos + 1]) : nil
            return json(["index": pos, "single": single, "count": items.count, "tracks": items.compactMap { track($0) },
                         "next_pick": opt(next), "queued_album": opt(queuedAlbum.flatMap { lib.album($0) }.map { brief($0) })] as [String: Any])
        case "/v1/history":
            return json(history.compactMap { h -> [String: Any]? in
                guard h.count == 3, let a = lib.album(h[1]), a.tracks.indices.contains(Int(h[2])) else { return nil }
                return ["played_at": h[0], "track": track(a, Int(h[2]))]
            })
        case "/v1/identify":
            return json(["rev": rev, "matched": lib.albums.count, "candidates": 0, "unknown": 0, "none": 0,
                         "can_identify": false, "catalog": "", "online": "", "busy": false, "status": ""] as [String: Any])
        default:
            return fail(404, L("手机直连时没有这一项"))
        }
    }

    // ---------- 改 ----------

    private func post(_ path: String, _ b: [String: Any]) -> (Data, Int) {
        func num(_ k: String) -> Int64 { (b[k] as? NSNumber)?.int64Value ?? 0 }
        guard engine != nil, let e = out else { return fail(503, L("手机直连没有打开")) }
        if path != "/v1/open_album", path != "/v1/repeat" { lost = nil; skipNote = nil }      // 人点了别的：转盘接回来也不自己接着放了
        if path == "/v1/next" || path == "/v1/prev" || path == "/v1/stop" { startAt = nil }
        defer { settle() }
        switch path {
        case "/v1/play":
            var a = num("album"), k = Int(num("index"))
            let one = b["single"] as? Bool ?? false
            if b["track"] != nil { a = num("track") / 1000; k = Int(num("track") % 1000) }
            guard let al = lib.album(a), al.tracks.indices.contains(k) else { return fail(404, L("没有这首歌")) }
            // 换边以后，播放栏上摆着留下来的那首时按了下一首 / 上一首（step 1 / -1）：放它后面 / 前面的那一首。
            // 它是最后一首、又不是整张循环：没有可放的，回 none，界面上照旧摆着它；它是第一首，上一首就是它自己从头来
            let step = Int(num("step"))
            if step > 0, !al.tracks.indices.contains(k + step) {
                guard repeatMode == "album" else { return json(["ok": true, "result": "none", "state": state()] as [String: Any]) }
                k = 0
            } else if step != 0 {
                k = max(0, k + step)
            }
            let all = entries(al)
            single = one
            items = one ? [all[k]] : all
            queuedAlbum = nil
            lastPlayed = ""
            startAt = nil
            if step == 0, let from = (b["position_s"] as? NSNumber)?.doubleValue { startAt = (al.id, k, max(0, from), false) }
            give(e, play: one ? 0 : k)
        case "/v1/toggle":
            if fetching != nil { dropFetch(); idle = true; break }
            switch st.phase {
            case .playing, .preparing: e.pause()
            case .paused: e.resume()
            default: if !items.isEmpty { lastPlayed = ""; give(e, play: min(pos, items.count - 1)) }
            }
        case "/v1/pause":
            if fetching != nil { dropFetch(); idle = true } else { e.pause() }
        case "/v1/resume":
            if fetching == nil { e.resume() }
        case "/v1/next":
            guard !items.isEmpty, !idle else { break }
            if items.indices.contains(pos + 1) {
                // 下一首不在引擎手里（还在云上没读过，或者正等着云上的这首）：由这边安排
                if repeatMode == "track" || fetching != nil || pos + 1 >= base + given { lastPlayed = ""; give(e, play: pos + 1) } else { e.next() }
            } else if repeatMode == "album", !single {
                lastPlayed = ""
                give(e, play: 0)
            } else {
                dropFetch()
                e.stop()
                idle = true
            }
        case "/v1/prev":
            guard !items.isEmpty, !idle else { break }
            if repeatMode == "track" {
                lastPlayed = ""
                give(e, play: st.position > 3 || pos == 0 ? pos : pos - 1)
            } else if fetching != nil {
                lastPlayed = ""
                give(e, play: max(0, pos - 1))
            } else if pos > 0, pos == base, st.position <= 3 {
                // 上一首不在引擎手里（还在云上没读过）
                lastPlayed = ""
                give(e, play: pos - 1)
            } else {
                e.previous()
            }
        case "/v1/stop":
            dropFetch()
            e.stop()
            idle = true
        case "/v1/seek":
            if let s = (b["position_s"] as? NSNumber)?.doubleValue {
                // 还在等转盘连上、等歌取到：只有换边接着放的那一首认（改的是从哪里接）
                if fetching == nil { e.seek(to: max(0, s)) } else if startAt?.told == false { startAt?.s = max(0, s) }
            }
        case "/v1/repeat":
            repeatMode = b["mode"] as? String ?? "off"
            regive()
        case "/v1/queue_album":
            let on = b["on"] as? Bool ?? true
            // 去掉原来排着的那张，再接上新的
            if let q = queuedAlbum, let cut = items.firstIndex(where: { $0.album == q }), cut > pos { items.removeSubrange(cut...) }
            queuedAlbum = nil
            if on, let al = lib.album(num("album")), !items.isEmpty, !idle, !single {
                items.append(contentsOf: entries(al))
                queuedAlbum = al.id
            } else if on, let al = lib.album(num("album")) {
                // 现在没在放：就直接放这张
                single = false
                items = entries(al)
                lastPlayed = ""
                give(e, play: 0)
                return json(["ok": true, "result": "playing", "state": state()] as [String: Any])
            }
            regive()
        case "/v1/open_album":
            break
        default:
            return fail(404, L("手机直连时没有这一项"))
        }
        return json(["ok": true, "result": path == "/v1/play" ? "playing" : "ok", "state": state()] as [String: Any])
    }
}
#endif

/// 手机自己放过哪张专辑几次、最后一次是什么时候（“最爱听”用）。播放记录只留最近 200 条，次数另外记在这里
final class PhonePlays: @unchecked Sendable {
    static let shared = PhonePlays()
    private let lock = NSLock()
    private var counts: [String: [Int64]] = [:]     // "专辑号" → [次数, 最后一次的时间]

    init() {
        if let d = UserDefaults.standard.data(forKey: "phonePlays"), let c = try? JSONDecoder().decode([String: [Int64]].self, from: d) {
            counts = c
        } else if let d = UserDefaults.standard.data(forKey: "phoneHistory"), let h = try? JSONDecoder().decode([[Int64]].self, from: d) {
            // 头一回：从以前留下的播放记录里数出来
            for e in h where e.count == 3 {
                let k = String(e[1]), old = counts[k] ?? [0, 0]
                counts[k] = [old[0] + 1, max(old[1], e[0])]
            }
        }
    }

    func add(_ album: Int64) {
        lock.lock()
        defer { lock.unlock() }
        let k = String(album)
        counts[k] = [(counts[k]?.first ?? 0) + 1, Int64(Date().timeIntervalSince1970)]
        if let d = try? JSONEncoder().encode(counts) { UserDefaults.standard.set(d, forKey: "phonePlays") }
    }

    func all() -> [Int64: (n: Int, last: Int64)] {
        lock.lock()
        defer { lock.unlock() }
        var out: [Int64: (n: Int, last: Int64)] = [:]
        for (k, v) in counts where v.count == 2 { if let id = Int64(k) { out[id] = (Int(v[0]), v[1]) } }
        return out
    }
}

extension JSONDecoder {
    /// 字段名是 last_played 这种的（播放器回的）
    static let snake: JSONDecoder = { let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; return d }()
}

extension JSONEncoder {
    /// 字段名写成 last_played 这种（和播放器回的一样）
    static let snake: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()
}
