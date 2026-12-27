// 手机直连：转盘用 USB-C 线直接接在手机上，手机自己当播放器，放“手机里的歌”（PhoneLibrary.swift）。
// 和演示模式一个办法：API 碰到“手机”这个地址时不上网，直接问这里；回的 JSON 和电脑上的播放器字段一样，
// 所以专辑墙、专辑页、正在播放这些页面都照用。怎么写卡、怎么和转盘说话在直连模块里（源码不在这个仓库）。
import Foundation
import UIKit

/// 不上网、在手机里回话的“播放器”：演示模式和手机直连
protocol LocalBackend: AnyObject {
    /// 和 HTTP 一样：给请求，回（内容, 状态码）
    func handle(_ req: URLRequest) -> (Data, Int)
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

    static func backend() -> LocalBackend? {
        #if canImport(MiaowDirect)
        PhonePlayer.shared.start()
        return PhonePlayer.shared
        #else
        return nil
        #endif
    }

    /// 离开手机直连：停下，放开转盘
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
    private var st = DirectState()
    private var stAt = Date()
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
    private var fetching: Int?              // 正在从云上取 items 里的第几首，取到了就放它
    private var fetchRound = 0              // 每次重新安排要放什么就加一：过时的“取到了”不算数
    private var fetchNote: String?          // 取不下来时给人看的话
    private var ahead: Set<String> = []     // 正在提前取的后面几首

    /// 截图自检用：-shotDirect 127.0.0.1:7373 连电脑上的假转盘
    private static var testAddress: (String, UInt16)? {
        guard let s = UserDefaults.standard.string(forKey: "shotDirect") else { return nil }
        let p = s.split(separator: ":")
        guard p.count == 2, let port = UInt16(p[1]) else { return nil }
        return (String(p[0]), port)
    }

    static var plugged: Bool { testAddress != nil || DirectProbe.plugged() }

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
        DirectLog.add("phone mode on: " + appAndDeviceLine())
        e.start()
    }

    func shutdown() {
        lock.lock()
        defer { lock.unlock() }
        engine?.stop()
        engine?.shutdown()
        if engine != nil { DirectLog.add(suspended ? "phone mode paused for the connection test" : "phone mode off") }
        engine = nil
        st = DirectState()
        items = []
        idle = true
        dropFetch()
        given = 0
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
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

    var refused: Bool { lock.lock(); defer { lock.unlock() }; return st.error == "board" }
    /// 驱动不了是因为固件和板子对不上（固件自己停在安全模式里）
    var mismatched: Bool { lock.lock(); defer { lock.unlock() }; return st.error == "board" && st.info["safe"] != nil }

    /// 引擎报状态（它自己的线程上）
    private func got(_ s: DirectState) {
        lock.lock()
        defer { lock.unlock() }
        let before = st.phase
        if s.phase != st.phase || s.error != st.error || s.index != st.index {
            DirectLog.add("state \(s.phase.rawValue) index=\(s.index) error=\(s.error ?? "-")")
        }
        let moved = s.index != st.index
        if s.info != st.info, !s.info.isEmpty {
            DirectLog.add("transport: " + s.info.keys.sorted().filter { $0 != "uid" }.map { "\($0)=\(s.info[$0]!)" }.joined(separator: " "))
        }
        st = s
        stAt = Date()
        // （正在等云上的歌时，引擎那边还在路上的旧状态不算数）
        if fetching == nil, s.phase == .playing || s.phase == .paused || s.phase == .preparing, s.index >= 0 { pos = min(base + s.index, max(0, items.count - 1)) }
        if fetching == nil, s.phase == .playing, let t = s.track, t.key != lastPlayed {
            lastPlayed = t.key
            if let e = items.first(where: { $0.track.key == t.key }) { remember(e) }
            // 放到“接着放这张”的那张了
            if let q = queuedAlbum, items.indices.contains(pos), items[pos].album == q { queuedAlbum = nil }
        }
        // 这一串放完了：按循环的设定再来，或者就停在这（正在等云上的歌时引擎也是停着的，那不算放完）
        if before == .playing, s.phase == .idle, !idle, fetching == nil { ended() }
        if moved, s.phase == .playing, fetching == nil { prefetch() }
        // 放歌、写卡的时候屏幕别灭：手机一锁，App 就被系统停下，卡就写不下去了
        let busy = s.phase == .playing || s.phase == .preparing
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = busy }
    }

    private func ended() {
        guard !items.isEmpty, let e = engine else { idle = true; return }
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
        }
    }

    /// 把要放的一串交给引擎，从 items[at] 放起。单曲循环时只给它这一首，放完它会停，再让它重放
    private func give(_ e: DirectEngine, play at: Int) {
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
        prefetch()
    }

    /// 正放着的时候后面要放的变了（循环方式、接着放哪张、后面的歌从云上取到了）：告诉引擎，不打断现在这首
    private func regive() {
        guard let e = engine, !idle, fetching == nil, items.indices.contains(pos), ready(items[pos]) else { return }
        if repeatMode == "track" {
            base = pos
            given = 1
            e.setQueue([items[pos].track], index: 0, picked: false)
        } else {
            // 这一段只往后长：前面的不动，引擎那边数的第几首就不会变（它还在路上的旧状态也就不会数错）
            var (lo, list) = stretch(around: pos)
            if base <= pos, lo < base { list.removeFirst(base - lo); lo = base }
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
        engine?.stop()                      // 别让上一首接着响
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
        guard round == fetchRound, fetching == at, let e = engine else { return }       // 等的时候人已经点了别的
        fetching = nil
        if let t = t, items.indices.contains(at), ready(items[at]) {
            DirectLog.add("fetched: \(t.title), \(t.frames) frames")
            lastPlayed = ""
            give(e, play: at)
        } else {
            DirectLog.add("! could not fetch from the cloud: \(error.map { AudioTags.text($0) } ?? "?")")
            fetchNote = L("这首歌还在云上，现在取不下来。请看看手机的网络")
            idle = true
        }
    }

    /// 接下来的两首要是还没读过，趁现在这首在放先取下来；取到了就接到引擎那一段的后面，不打断。一次只取一首
    private func prefetch() {
        guard !single, repeatMode != "track", !idle, fetching == nil, pos + 1 < items.count else { return }
        for at in (pos + 1)..<min(items.count, pos + 3) where !ready(items[at]) {
            let it = items[at]
            let name = "\(it.album)/\(it.k)"
            guard ahead.isEmpty else { return }
            ahead.insert(name)
            DirectLog.add("fetching ahead: \(it.track.title)")
            let album = it.album, k = it.k, title = it.track.title
            Task.detached(priority: .utility) { [weak self] in
                guard let self else { return }
                let t = try? await self.lib.resolve(album: album, track: k)
                self.aheadDone(name, title, t)
            }
            return
        }
    }

    private func aheadDone(_ name: String, _ title: String, _ t: PhoneTrack?) {
        lock.lock()
        defer { lock.unlock() }
        ahead.remove(name)
        guard let t = t else { DirectLog.add("! could not fetch ahead: \(title)"); return }
        DirectLog.add("fetched ahead: \(t.title), \(t.frames) frames")
        if update(t) { regive() }
    }

    /// 人点了停、暂停、别的歌：不等云上那首了
    private func dropFetch() {
        fetchRound += 1
        fetching = nil
        fetchNote = nil
    }

    private func remember(_ e: Entry) {
        history.insert([Int64(Date().timeIntervalSince1970), e.album, Int64(e.k)], at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        if let d = try? JSONEncoder().encode(history) { UserDefaults.standard.set(d, forKey: "phoneHistory") }
    }

    // ---------- 引擎来要声音 ----------

    func read(track: DirectTrack, from frame: Int, count: Int) throws -> [UInt8] {
        do {
            let d = try lib.pcm(key: track.key, from: frame, count: count)
            if readNote.value != nil { readNote.value = nil }
            return d
        } catch {
            // 读不出来的原因里，有的要原话告诉人：转出来的声音不对、没有放；读过的歌被系统收回云上，这会儿又取不下来
            let told: [PhonePCMError] = [.garbled, .cloud]
            readNote.value = (error as? PhonePCMError).map { told.contains($0) } == true ? error.localizedDescription : nil
            DirectLog.add("! \(track.title): \(AudioTags.text(error))")
            throw error
        }
    }
    private let readNote = Note()

    // ---------- 入口 ----------

    func handle(_ req: URLRequest) -> (Data, Int) {
        guard let url = req.url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return fail(400, "bad request") }
        var q: [String: String] = [:]
        for i in c.queryItems ?? [] { q[i.name] = i.value ?? "" }
        // 封面只和歌库有关，缩图又要花点时间：不占着播放这边的锁
        if c.path == "/v1/cover" {
            guard let a = lib.album(id(q["album"])), let d = lib.coverData(a, size: Int(q["size"] ?? "") ?? 0) else { return fail(404, L("没有封面")) }
            return (d, 200)
        }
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
        let khz = r % 1000 == 0 ? String(r / 1000) : String(format: "%.1f", Double(r) / 1000)
        return "\(t.format ?? "") \(t.bits.map { $0 > 0 ? "\($0)/" : "" } ?? "")\(khz)".trimmingCharacters(in: .whitespaces)
    }

    private func track(_ a: PhoneAlbum, _ k: Int, load: Bool = false) -> [String: Any] {
        let t = a.tracks[k]
        var d: [String: Any] = [
            "id": t.id, "title": t.title, "artist": (t.artist?.isEmpty == false ? t.artist! : a.artist), "album_id": a.id, "album": a.title,
            "cover": coverRev(a), "track_no": t.trackNo, "disc_no": t.discNo, "duration_s": opt(t.known ? t.seconds : nil), "cloud": t.cloud == true,
            "format": a.kind == .downloaded ? "flac" : (t.format ?? "").lowercased(),
            "sample_rate": a.kind == .downloaded ? 44100 : opt(t.known ? (t.sampleRate ?? 44100) : nil),
            "bits": a.kind == .downloaded ? 16 : opt(t.known ? (t.bits ?? 16) : nil), "lossless": true,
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
        ["id": a.id, "title": a.title, "artist": a.artist, "year": a.year, "tracks": a.tracks.count, "duration_s": opt(a.tracks.allSatisfy { $0.known } ? a.seconds : nil),
         "cover": coverRev(a), "id_state": "matched", "quality": quality(a), "added": a.added]
    }

    private func detail(_ a: PhoneAlbum) -> [String: Any] {
        lib.wantCover(a.id)                 // 还没有封面的（歌都在云上）：趁打开这张专辑，把目录里那张封面图取下来
        var d = brief(a)
        d["rev"] = lib.revision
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
        if st.phase == .disconnected { return L("转盘没有接上。用 USB-C 线把转盘接到这台手机上。") }
        if fetching != nil { return L("正在从云上取这首歌") }
        if let n = fetchNote { return n }
        switch st.error {
        case nil: return st.phase == .preparing && PhoneLibrary.fetching > 0 ? L("正在从云上取这首歌") : ""
        case "board": return st.info["safe"] != nil ? L("转盘里的固件和它的板子对不上，放不了歌。请给转盘换上对应的固件") : L("这种转盘手机还不能直接驱动")
        case "read": return readNote.value ?? L("这首歌手机读不出来")
        case "noarm": return L("转盘的播放部分没有反应。请看看转盘的电源")
        case let e?: return L("转盘出错：\(e)")
        }
    }

    private func state() -> [String: Any] {
        let cur = current
        let preparing = st.phase == .preparing || fetching != nil
        let shown = cur.flatMap { track($0) }
        var position = 0.0
        if let t = st.track, st.phase == .playing || st.phase == .paused {
            position = min(st.position + (st.phase == .playing ? Date().timeIntervalSince(stAt) : 0), t.seconds)
        }
        let next = repeatMode != "track" && !single && items.indices.contains(pos + 1) && cur != nil ? track(items[pos + 1]) : nil
        return [
            "rev": lib.revision, "output": "cart",
            "state": st.phase == .playing ? "playing" : st.phase == .paused ? "paused" : "stopped",
            "preparing": preparing, "position_s": position, "duration_s": cur?.track.seconds ?? 0, "can_seek": st.phase == .playing || st.phase == .paused,
            "track": opt(preparing ? nil : shown), "pending": opt(preparing ? shown : nil),
            "next_pick": opt(next), "next_text": opt((next?["title"] as? String).map { L("下一首") + "｜" + $0 }),
            "queued_album": opt(queuedAlbum.flatMap { lib.album($0) }.map { brief($0) }),
            "single": single, "repeat": repeatMode, "queue_index": pos, "queue_count": items.count,
            "busy": false, "firmware_busy": false, "status": notice,
        ]
    }

    private func artists() -> [[String: Any]] {
        Dictionary(grouping: lib.albums) { $0.artist }.map { name, l in
            // 艺人的头像用他有封面的那张专辑
            ["name": name, "albums": l.count, "tracks": l.reduce(0) { $0 + $1.tracks.count }, "cover_album": (l.first { $0.hasCover } ?? l[0]).id] as [String: Any]
        }.sorted { ($0["name"] as? String ?? "").localizedStandardCompare($1["name"] as? String ?? "") == .orderedAscending }
    }

    private func cards() -> [String: Any] {
        var writing: String?
        let slots = st.slots.map { s -> [String: Any] in
            let pct = s.progress.map { Int($0 * 100) }
            if let p = pct, writing == nil { writing = L("卡位 \(s.n)：写入 \(p)%") }
            return ["n": s.n, "group": st.group(ofSlot: s.n) ?? "", "state": s.state,
                    "routed_to": opt(s.port == "A" || s.port == "B" ? s.port : nil), "title": opt(s.title), "track": NSNull(), "part": -1,
                    "current": false, "protected": s.port == "A" || s.port == "B", "writing_pct": opt(pct), "erasing_s": NSNull()]
        }
        return ["connected": st.phase != .disconnected, "firmware": opt(st.firmware), "writing": opt(writing), "slots": slots, "ready": [Any]()]
    }

    // ---------- 读 ----------

    private func get(_ path: String, _ q: [String: String]) -> (Data, Int) {
        switch path {
        case "/v1/info":
            return json(["name": "MIAOW", "api": 1, "build": L("手机直连"), "host": L("这台手机"), "urls": [String](), "pairing": false] as [String: Any])
        case "/v1/state":
            return json(state())
        case "/v1/albums":
            var l = lib.albums
            switch q["sort"] ?? "title" {
            case "artist": l.sort { $0.artist.localizedStandardCompare($1.artist) == .orderedAscending }
            case "year": l.sort { $0.year > $1.year }
            case "added": l.sort { $0.added > $1.added }
            default: l.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            }
            l = PhoneLibrary.coverLast(l)       // 不管按什么排，没封面的都在最后
            return json(["rev": lib.revision, "total": l.count, "offset": 0, "albums": l.map { brief($0) }] as [String: Any])
        case "/v1/album":
            guard let a = lib.album(id(q["id"])) else { return fail(404, L("没有这张专辑")) }
            return json(detail(a))
        case "/v1/search":
            let s = (q["q"] ?? "").trimmingCharacters(in: .whitespaces)
            let all = lib.albums
            let al = PhoneLibrary.coverLast(all.filter { $0.title.localizedCaseInsensitiveContains(s) || $0.artist.localizedCaseInsensitiveContains(s) })
            let ar = artists().filter { ($0["name"] as? String ?? "").localizedCaseInsensitiveContains(s) }
            let tr = all.flatMap { a in a.tracks.indices.filter { a.tracks[$0].title.localizedCaseInsensitiveContains(s) }.map { track(a, $0) } }
            return json(["q": s, "artists": ar, "albums": al.map { brief($0) }, "tracks": Array(tr.prefix(50))] as [String: Any])
        case "/v1/artists":
            return json(["rev": lib.revision, "artists": artists()] as [String: Any])
        case "/v1/artist":
            return json(["name": q["name"] ?? "", "albums": PhoneLibrary.coverLast(lib.albums.filter { $0.artist == q["name"] }).map { brief($0) }] as [String: Any])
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
            return json(["rev": lib.revision, "matched": lib.albums.count, "candidates": 0, "unknown": 0, "none": 0,
                         "can_identify": false, "catalog": "", "online": "", "busy": false, "status": ""] as [String: Any])
        default:
            return fail(404, L("手机直连时没有这一项"))
        }
    }

    // ---------- 改 ----------

    private func post(_ path: String, _ b: [String: Any]) -> (Data, Int) {
        func num(_ k: String) -> Int64 { (b[k] as? NSNumber)?.int64Value ?? 0 }
        guard let e = engine else { return fail(503, L("手机直连没有打开")) }
        switch path {
        case "/v1/play":
            var a = num("album"), k = Int(num("index"))
            let one = b["single"] as? Bool ?? false
            if b["track"] != nil { a = num("track") / 1000; k = Int(num("track") % 1000) }
            guard let al = lib.album(a), al.tracks.indices.contains(k) else { return fail(404, L("没有这首歌")) }
            let all = entries(al)
            single = one
            items = one ? [all[k]] : all
            queuedAlbum = nil
            lastPlayed = ""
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
            if fetching == nil, let s = (b["position_s"] as? NSNumber)?.doubleValue { e.seek(to: max(0, s)) }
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
