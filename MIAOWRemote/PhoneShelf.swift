// Wi-Fi 上那台电脑里的歌。
// 专辑墙始终是同一面：手机里的专辑和电脑里的放在一起，不管现在哪边出声（PhonePlayer.swift 里的 wall）。
// 转盘接在手机上时，点了电脑里的专辑就由手机边从电脑取边放（电脑把歌转成要写进卡的那一份，手机一首一首取：
// PhoneLibrary.borrow / pull）；电脑出声时，播放这些事原样转给电脑。电脑关着，过一分钟墙上就只有手机里的。
// 这里只管“电脑那边有什么”：每几秒看一眼电脑的曲库变了没有，把专辑清单留一份；专辑页、封面、搜歌现去问。
import Foundation

final class PhoneShelf: @unchecked Sendable {
    static let shared = PhoneShelf()

    private let lock = NSLock()
    private var api: API?                       // 那台电脑
    private var libId: String?                  // 它的曲库号（专辑号只在同一个曲库里有意义）
    private var list: [[String: Any]] = []      // 它的专辑清单，/v1/albums 里的原样
    private var listRev: Int?                   // 清单是它的曲库第几版时取的
    private var listAt = Date.distantPast       // 清单上次是什么时候取的
    private var online = false
    private var fails = 0
    private var changes = 0
    private var round = 0                       // 换了电脑、停了，就加一：还在路上的旧答复不算数
    private var trackAlbum: [Int64: Int64] = [:]    // 电脑上的曲目号 → 专辑号（专辑页、搜歌结果里见过的）
    private var tagsOK = false                  // 它给不给每张专辑归类用的字段（/v1/albums/tags，电脑版 1.8.1 起）
    private var tagList: [Int64: [String: Any]] = [:]   // 那些字段，按电脑上的专辑号
    private var tagsIn = false                  // 那些字段这一轮取到过
    private var others: [API] = []              // 这台电脑的其他地址（它换了 IP 时用）
    private var first: URL?                     // Store 给的那个地址
    private var loop: Task<Void, Never>?
    private var infoDict: [String: Any]?        // 它的 /v1/info。这一轮见过它一面就有，它后来不在了也还留着
    private var greeted = false                 // 这次连上以后问过 /v1/info 了（它中途不在过，回来要重问：可能升级过、换过曲库）
    private var looked = false                  // 这一轮至少看过它一眼了（在不在都算）
    private var offAt: Date?                    // 从什么时候起连不上的
    private var lingered = false                // 连不上已经过了一分钟：它的专辑从墙上收起来了
    private var hurry = false                   // 下一眼不管隔了多久，曲库变了就重取清单（刚在手机上改了它的资料、封面）
    private var busy = false                    // 正在看它（不叠着看）
    private var quick = true                    // 手机没在自己放歌（当遥控器）：它的曲库一变就重取清单；手机自己放歌时最多 30 秒一次
    // 上次见到它时留在手机上的那份清单和归类字段：刚打开 App、电脑关着的时候，凭它说“电脑里的 N 张暂时不在墙上”
    private var last: (lib: String, list: [[String: Any]], tags: [Int64: [String: Any]])?
    private var gentle = false                  // 走一面墙：收墙要挑时候（下面两样）。老办法里电脑一不在就收
    private var held = false                    // 界面上开着专辑页：这时不收墙
    private var stirred = Date.distantPast      // 专辑墙上次被滑动是什么时候：正滑着也不收

    /// 连不上以后，它的专辑还在墙上留多久（Wi-Fi 晃一下不算）。自检里会改短
    static var linger: TimeInterval = 60

    /// 手机直连开始时 Store 来说 Wi-Fi 上那台电脑的地址（others：它的其他地址，换了 IP 时试）；结束时、没有电脑时给 nil
    func set(computer: String?, others list: [String] = []) {
        let url = computer.flatMap { API.normalize($0) }
        lock.lock()
        defer { lock.unlock() }
        if url == first { return }
        loop?.cancel()
        loop = nil
        round += 1
        first = url
        api = url.map { API(base: $0) }
        others = url == nil ? [] : Set(list.compactMap { API.normalize($0) }).filter { $0 != url }.map { API(base: $0) }
        libId = nil
        self.list = []
        listRev = nil
        listAt = .distantPast
        fails = 0
        trackAlbum = [:]
        tagsOK = false
        tagList = [:]
        tagsIn = false
        infoDict = nil
        greeted = false
        looked = false
        offAt = nil
        lingered = false
        hurry = false
        last = url.flatMap { PhoneShelf.saved(for: $0) }
        if online { online = false }
        changes += 1
        guard api != nil else { return }
        let mine = round
        loop = Task.detached(priority: .utility) { [weak self] in
            var moved = false
            while !Task.isCancelled {
                guard let s = self, let (a, r) = s.current(), r == mine else { return }
                let ok = await s.refresh(a, mine)
                // 原来的地址没答上：它可能换了 IP，试试它的其他地址。找到了马上再看一眼（只接着看一次，免得在两个地址之间空转）
                if !ok, !moved, await s.elsewhere(mine) { moved = true; continue }
                moved = false
                // 连得上时 5 秒看一次；连不上（电脑关了、不在一个网里）慢一点
                try? await Task.sleep(nanoseconds: ok ? 5_000_000_000 : 10_000_000_000)
            }
        }
    }

    /// 墙上的东西因为电脑那边变过几次（电脑来了、走了、它的曲库变了）
    var revision: Int { lock.lock(); defer { lock.unlock() }; return changes }

    /// 电脑在的时候：它的曲库号和专辑清单（专辑号还是电脑上的）。不在就是 nil。
    /// 刚连不上的头一分钟还照原样给：Wi-Fi 晃一下，墙不跟着忽多忽少
    func albums() -> (lib: String, list: [[String: Any]])? {
        lock.lock()
        defer { lock.unlock() }
        guard let l = libId, online || (offAt != nil && !lingered) else { return nil }
        return (l, list)
    }

    /// Store 给过一台电脑（它现在在不在另说）
    var configured: Bool { lock.lock(); defer { lock.unlock() }; return api != nil }

    /// 那台电脑：在不在都给（要把话转给它的时候用，转不到再说）
    var target: API? { lock.lock(); defer { lock.unlock() }; return api }

    /// 它的 /v1/info（这一轮见过它一面就有）
    var info: [String: Any]? { lock.lock(); defer { lock.unlock() }; return infoDict }

    /// 它现在用的地址（它换过 IP 的话，是换了以后的）
    var address: String? { lock.lock(); defer { lock.unlock() }; return api?.base.absoluteString }

    /// 手机自己在不在放歌（PhonePlayer 说的）：不在放（当遥控器）时，电脑的曲库一变就重取清单
    func set(quick q: Bool) { lock.lock(); quick = q; lock.unlock() }

    /// 等它这一轮的头一眼看完（最多等这么久）。刚打开 App、刚连上时，专辑墙等这一下再取，头一面墙就是全的
    func firstLook(within seconds: TimeInterval) async {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            let done = lock.withLock { api == nil || looked }
            if done || Task.isCancelled { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// 现在就看它一眼，曲库变了马上重取清单（刚在手机上改了它的资料、封面、识别结果；它的状态里曲库版本变了）
    func refreshNow() async {
        guard let (a, mine) = current() else { return }
        lock.withLock { hurry = true }
        _ = await refresh(a, mine)
    }

    /// 电脑出声时，状态是每秒从它那里转回来的：里面的曲库版本和手上清单的不一样，就不等下一个 5 秒了
    func noticed(rev: Int) {
        lock.lock()
        let stale = online && listRev != nil && listRev != rev && !busy && (quick || Date().timeIntervalSince(listAt) >= 30)
        lock.unlock()
        guard stale, let (a, mine) = current() else { return }
        Task.detached(priority: .utility) { [weak self] in _ = await self?.refresh(a, mine) }
    }

    /// 电脑在的时候：怎么找它、它的曲库号
    var computer: (api: API, lib: String)? {
        lock.lock()
        defer { lock.unlock() }
        guard online, let a = api, let l = libId else { return nil }
        return (a, l)
    }

    /// 这个曲库的那台电脑现在在不在；在，就是怎么找它
    func api(lib: String) -> API? {
        guard let c = computer, c.lib == lib else { return nil }
        return c.api
    }

    /// 那台电脑的曲库号。这次手机直连里见过它一面就有，它后来不在了也还记着
    var lib: String? { lock.lock(); defer { lock.unlock() }; return libId }

    /// 要去电脑取歌了。它在，就是怎么找它；刚才还不在的，现在再看一眼（它可能刚开、刚回到这个 Wi-Fi），几秒内给准话
    func reach(lib: String) async -> API? {
        if let a = api(lib: lib) { return a }
        guard let (a, mine) = current(), await refresh(a, mine) else { return nil }
        return api(lib: lib)
    }

    private func current() -> (API, Int)? { lock.lock(); defer { lock.unlock() }; return api.map { ($0, round) } }

    private func spare() -> (list: [API], lib: String?) { lock.lock(); defer { lock.unlock() }; return (others, libId) }

    /// 改用它的另一个地址；原来那个放回“其他地址”里
    private func move(to a: API, _ mine: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard mine == round, let k = others.firstIndex(where: { $0 === a }), let old = api else { return false }
        others[k] = old
        api = a
        return true
    }

    /// 那台电脑在它的其他地址上吗（同一个曲库才算）。在，就改用那个地址
    private func elsewhere(_ mine: Int) async -> Bool {
        let s = spare()
        for a in s.list {
            guard let i = await ask(a, "/v1/info", timeout: 3), (i["offline"] as? NSNumber)?.intValue == 1,
                  let l = i["lib"] as? String, !l.isEmpty, s.lib == nil || s.lib == l else { continue }
            return move(to: a, mine)
        }
        return false
    }

    /// 清单里电脑上的这张专辑
    func brief(_ album: Int64) -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        return list.first { ($0["id"] as? NSNumber)?.int64Value == album }
    }

    /// 电脑上的这首歌是哪张专辑的（专辑页、搜歌结果里见过的才知道）
    func album(ofTrack id: Int64) -> Int64? { lock.lock(); defer { lock.unlock() }; return trackAlbum[id] }

    private func note(_ tracks: [[String: Any]]) {
        lock.lock()
        defer { lock.unlock() }
        for t in tracks {
            if let id = (t["id"] as? NSNumber)?.int64Value, let a = (t["album_id"] as? NSNumber)?.int64Value { trackAlbum[id] = a }
        }
    }

    // ---------- 去问电脑 ----------

    private func ask(_ a: API, _ path: String, _ query: [String: String?] = [:], timeout: TimeInterval = 6) async -> [String: Any]? {
        var req = URLRequest(url: a.url(path, query))
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (d, resp) = try? await a.session.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    private func known() -> (lib: String?, rev: Int?, at: Date, greeted: Bool, gap: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        let gap: TimeInterval = hurry ? 0 : quick ? 3 : 30
        hurry = false
        return (libId, listRev, listAt, greeted, gap)
    }

    /// 开始看它一眼。已经有人在看就不叠着看（回 false）
    private func begin() -> Bool { lock.lock(); defer { lock.unlock() }; if busy { return false }; busy = true; return true }
    private func end() { lock.lock(); busy = false; lock.unlock() }
    private func isOnline() -> Bool { lock.lock(); defer { lock.unlock() }; return online }

    private func canTags() -> Bool { lock.lock(); defer { lock.unlock() }; return tagsOK }

    /// 电脑给每张专辑归类用的字段（专辑号是电脑上的）。电脑不在、它不给（1.8.0 和更早）就是空的
    /// （刚连不上的头一分钟照原样给，和专辑清单一样）
    func tags() -> [Int64: [String: Any]] { lock.lock(); defer { lock.unlock() }; return online || (offAt != nil && !lingered) ? tagList : [:] }

    private func tagSource() -> (API, Int)? { lock.lock(); defer { lock.unlock() }; return online && tagsOK ? api.map { ($0, round) } : nil }

    private func keep(tags t: [Int64: [String: Any]], _ mine: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard mine == round else { return }
        // 目录变了（哪两张算同一张跟着变）墙要重排；只是听过的次数变了不用
        func dirs(_ l: [Int64: [String: Any]]) -> [Int64: String] {
            l.compactMapValues { ($0["folders"] as? [[String: Any]])?.map { "\($0["key"] ?? "")#\($0["files"] ?? "")" }.joined(separator: " ") }
        }
        if dirs(t) != dirs(tagList) { changes += 1 }
        tagList = t
        tagsIn = true
    }

    /// 电脑在，它该给的都到齐了（专辑清单；给归类字段的版本，那些字段也取到了）：这时候对不上的专辑才是真的对不上
    func settled() -> Bool { lock.lock(); defer { lock.unlock() }; return online && (!tagsOK || tagsIn) }

    private static func byId(_ l: [[String: Any]]) -> [Int64: [String: Any]] {
        var t: [Int64: [String: Any]] = [:]
        for x in l { if let id = (x["id"] as? NSNumber)?.int64Value { t[id] = x } }
        return t
    }

    /// 重取一次那些字段。放歌不会让电脑曲库的版本号变，所以“分类”那一栏每次露出来都来取；没取到就留着上次的
    func loadTags() async {
        guard let (a, mine) = tagSource(), let p = await ask(a, "/v1/albums/tags", timeout: 10), let l = p["albums"] as? [[String: Any]] else { return }
        keep(tags: PhoneShelf.byId(l), mine)
    }

    /// 这一眼看完了：记下来。mine 不是现在这一轮（换了电脑、停了）就不记
    private func seen(_ mine: Int, ok: Bool, lib: String?, rev: Int?, fresh: [[String: Any]]?, canTag: Bool?, tags: [Int64: [String: Any]]?, info: [String: Any]?) {
        lock.lock()
        defer { lock.unlock() }
        guard mine == round else { return }
        looked = true
        if ok {
            fails = 0
            // 换了曲库（同一个地址上换了一台、重装过）：上一个曲库的清单不能留
            if let was = libId, was != lib { list = []; listRev = nil; tagList = [:]; tagsIn = false; trackAlbum = [:]; changes += 1 }
            libId = lib
            if let i = info { infoDict = i; greeted = true }
            // 它回来了：连不上的那一段到此为止（那一分钟里墙没动过，就当没断过）
            if offAt != nil { offAt = nil; if lingered { lingered = false; changes += 1 } }
            if let c = canTag { tagsOK = c }
            if let t = tags { tagList = t; tagsIn = true }
            if let f = fresh {
                list = f
                listRev = rev
                listAt = Date()
                changes += 1
            }
            if !online { online = true; changes += 1 }
        } else {
            fails += 1
            // 一次没答上不算（它的界面正忙着）：连着两次才当它不在了。
            // 不在了，取歌、取封面马上就不找它；它的专辑在墙上再留一分钟（albums），过了才收
            if fails >= 2, online { online = false; greeted = false; offAt = Date() }
            // 一上来就连不上（刚打开 App，电脑关着）：没有清单可留，直接算收过了
            if fails >= 2, !online, offAt == nil { offAt = Date(); lingered = true; changes += 1 }
            // 过了一分钟也挑个时候收：用户正滑着墙、开着专辑页的时候不动它（这里 10 秒看一眼，下一眼再说）
            let calm = !gentle || (!held && Date().timeIntervalSince(stirred) >= 3)
            if let t = offAt, !lingered, calm, Date().timeIntervalSince(t) >= PhoneShelf.linger { lingered = true; changes += 1 }
        }
    }

    /// 这一轮看过它了，它现在不在。每秒问一次的状态这时不去等它超时，它回来了（这里每 10 秒看一眼）再问
    var gone: Bool { lock.lock(); defer { lock.unlock() }; return api != nil && looked && !online }

    /// 连不上那台电脑已经过了一分钟（或者这一轮一上来就连不上）：墙上现在没有它的专辑
    var away: Bool { lock.lock(); defer { lock.unlock() }; return api != nil && !online && lingered }

    /// 它不在的时候，上次见到的专辑清单和归类字段（专辑号还是电脑上的）。“电脑里的 N 张暂时不在墙上”用。
    /// 这次打开 App 见过它，就是那时的；一直没见到，是上次留在手机上的那份。它在、从没见过它，就是 nil
    func missed() -> (lib: String, list: [[String: Any]], tags: [Int64: [String: Any]])? {
        lock.lock()
        defer { lock.unlock() }
        guard api != nil, !online, lingered else { return nil }
        if let l = libId, !list.isEmpty { return (l, list, tagList) }
        return last
    }

    /// 走不走一面墙（Store 说的）：走，收墙就挑用户没在滑、没开着专辑页的时候
    func set(gentle g: Bool) { lock.lock(); gentle = g; lock.unlock() }

    /// 界面上开着专辑页（开着的时候不收墙）
    func hold(_ on: Bool) { lock.lock(); held = on; lock.unlock() }

    /// 专辑墙刚被滑了一下
    func stir() { lock.lock(); stirred = Date(); lock.unlock() }

    // ---------- 留一份在手机上 ----------

    private static let briefKeys = ["id", "title", "artist", "year", "tracks", "duration_s"]
    private static let tagKeys = ["artist", "composers", "conductors", "performers", "labels", "genre", "instrument"]
    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("phone", isDirectory: true).appendingPathComponent("shelf.json")
    }

    /// 清单取到了新的一份：存起来（只留名字这几样和归类字段）。地址是 Store 给的那个，下次打开 App 凭它对上
    private func save() {
        lock.lock()
        let at = first, l = libId, albums = list, tags = tagList
        lock.unlock()
        guard let u = at, let lib = l else { return }
        let rows = albums.map { b -> [String: Any] in
            var x: [String: Any] = [:]
            for k in PhoneShelf.briefKeys where b[k] != nil && !(b[k] is NSNull) { x[k] = b[k] }
            if let id = (b["id"] as? NSNumber)?.int64Value, let t = tags[id] {
                var y: [String: Any] = [:]
                for k in PhoneShelf.tagKeys where t[k] != nil && !(t[k] is NSNull) { y[k] = t[k] }
                if !y.isEmpty { x["tags"] = y }
            }
            return x
        }
        let o: [String: Any] = ["address": u.absoluteString, "lib": lib, "albums": rows]
        guard let d = try? JSONSerialization.data(withJSONObject: o) else { return }
        let f = PhoneShelf.file
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: f, options: .atomic)
    }

    private static func saved(for url: URL) -> (lib: String, list: [[String: Any]], tags: [Int64: [String: Any]])? {
        guard let d = try? Data(contentsOf: file), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              o["address"] as? String == url.absoluteString, let lib = o["lib"] as? String, let rows = o["albums"] as? [[String: Any]] else { return nil }
        var tags: [Int64: [String: Any]] = [:]
        let list = rows.map { r -> [String: Any] in
            var x = r
            if let t = x.removeValue(forKey: "tags") as? [String: Any], let id = (r["id"] as? NSNumber)?.int64Value { tags[id] = t }
            return x
        }
        return (lib, list, tags)
    }

    /// 不连这台电脑了：留的那份也不要了
    static func dropSaved() { try? FileManager.default.removeItem(at: file) }

    /// 看一眼电脑：在不在、曲库变了没有。变了就把专辑清单重取一份。回 true = 电脑在
    private func refresh(_ a: API, _ mine: Int) async -> Bool {
        guard begin() else { return isOnline() }
        defer { end() }
        let before = known()
        var lib = before.lib
        var had = before.rev
        var fresh: [[String: Any]]?
        var rev: Int?
        var ok = false
        var canTag: Bool?
        var tags: [Int64: [String: Any]]?
        var info: [String: Any]?
        check: do {
            if !before.greeted {
                guard let i = await ask(a, "/v1/info", timeout: 4) else { break check }
                // 老版本的播放器不会给手机备歌：它的专辑上不了墙
                guard (i["offline"] as? NSNumber)?.intValue == 1, let l = i["lib"] as? String, !l.isEmpty else { break check }
                if l != lib { had = nil }       // 换了曲库：清单从头取
                lib = l
                info = i
                canTag = (i["tags"] as? NSNumber)?.intValue == 1
            }
            guard let s = await ask(a, "/v1/state", timeout: 4) else { break check }
            rev = (s["rev"] as? NSNumber)?.intValue ?? 0
            // 电脑在扫描、识别的时候，曲库几秒就变一次；专辑多的话清单不小。手机自己在放歌（要从电脑取歌）时最多 30 秒重取一次；
            // 当遥控器时和原来直接连着电脑一样，变了就取（隔几秒）
            if rev != had, had == nil || Date().timeIntervalSince(before.at) >= before.gap {
                guard let p = await ask(a, "/v1/albums", ["sort": "title"], timeout: 20), let l = p["albums"] as? [[String: Any]] else { break check }
                fresh = l
                // 归类用的字段跟着清单一起取：里面有每张专辑在电脑上的目录，墙上去重要用。没取到不碍事，清单照用
                if canTag ?? canTags(), let t = await ask(a, "/v1/albums/tags", timeout: 20), let tl = t["albums"] as? [[String: Any]] { tags = PhoneShelf.byId(tl) }
            }
            ok = true
        }
        seen(mine, ok: ok, lib: lib, rev: rev, fresh: fresh, canTag: canTag, tags: tags, info: info)
        if ok, fresh != nil { save() }
        return ok
    }

    /// 电脑上一张专辑的清单（/v1/offline/album）：专辑页用它，边放边取也用它
    func manifest(_ album: Int64) async -> [String: Any]? {
        guard let c = computer, let m = await ask(c.api, "/v1/offline/album", ["id": String(album)], timeout: 8) else { return nil }
        if let t = m["tracks"] as? [[String: Any]] { note(t.map { var x = $0; x["album_id"] = album; return x }) }
        return m
    }

    /// 电脑上一张专辑的封面（缩好的）。电脑回的封面带着“可以留 30 天”，系统自己会留一份
    func cover(album: Int64, size: Int, rev: String?) async -> Data? {
        guard let c = computer else { return nil }
        return try? await c.api.data(c.api.coverURL(album: album, size: size, rev: rev))
    }

    /// 在电脑的曲库里搜歌：只要歌（专辑、艺人从专辑清单里就能搜）。电脑不在、没答上就是空的
    func tracks(matching q: String) async -> [[String: Any]] {
        guard !q.isEmpty, let c = computer, let r = await ask(c.api, "/v1/search", ["q": q], timeout: 5), let t = r["tracks"] as? [[String: Any]] else { return [] }
        note(t)
        return t
    }
}
