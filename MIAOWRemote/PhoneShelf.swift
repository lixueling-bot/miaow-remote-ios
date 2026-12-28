// 手机直连时，Wi-Fi 上那台电脑里的歌。
// 转盘接在手机上、电脑也开着的时候，电脑里的专辑和手机里的放在同一面专辑墙上；点了就由手机边从电脑取边放
// （电脑把歌转成要写进卡的那一份，手机一首一首取：PhoneLibrary.borrow / pull）。电脑关着，墙上就只有手机里的。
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
        if online { online = false; changes += 1 }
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

    /// 电脑在的时候：它的曲库号和专辑清单（专辑号还是电脑上的）。不在就是 nil
    func albums() -> (lib: String, list: [[String: Any]])? {
        lock.lock()
        defer { lock.unlock() }
        guard online, let l = libId else { return nil }
        return (l, list)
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

    private func known() -> (lib: String?, rev: Int?, at: Date) { lock.lock(); defer { lock.unlock() }; return (libId, listRev, listAt) }

    private func canTags() -> Bool { lock.lock(); defer { lock.unlock() }; return tagsOK }

    /// 电脑给每张专辑归类用的字段（专辑号是电脑上的）。电脑不在、它不给（1.8.0 和更早）就是空的
    func tags() -> [Int64: [String: Any]] { lock.lock(); defer { lock.unlock() }; return online ? tagList : [:] }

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
    private func seen(_ mine: Int, ok: Bool, lib: String?, rev: Int?, fresh: [[String: Any]]?, canTag: Bool?, tags: [Int64: [String: Any]]?) {
        lock.lock()
        defer { lock.unlock() }
        guard mine == round else { return }
        if ok {
            fails = 0
            libId = lib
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
            // 一次没答上不算（它的界面正忙着）：连着两次才当它不在了
            if fails >= 2, online { online = false; changes += 1 }
        }
    }

    /// 看一眼电脑：在不在、曲库变了没有。变了就把专辑清单重取一份。回 true = 电脑在
    private func refresh(_ a: API, _ mine: Int) async -> Bool {
        let before = known()
        var lib = before.lib
        let had = before.rev
        var fresh: [[String: Any]]?
        var rev: Int?
        var ok = false
        var canTag: Bool?
        var tags: [Int64: [String: Any]]?
        check: do {
            if lib == nil {
                guard let i = await ask(a, "/v1/info", timeout: 4) else { break check }
                // 老版本的播放器不会给手机备歌：它的专辑上不了墙
                guard (i["offline"] as? NSNumber)?.intValue == 1, let l = i["lib"] as? String, !l.isEmpty else { break check }
                lib = l
                canTag = (i["tags"] as? NSNumber)?.intValue == 1
            }
            guard let s = await ask(a, "/v1/state", timeout: 4) else { break check }
            rev = (s["rev"] as? NSNumber)?.intValue ?? 0
            // 电脑在扫描、识别的时候，曲库几秒就变一次；专辑多的话清单不小，所以最多 30 秒重取一次
            if rev != had, had == nil || Date().timeIntervalSince(before.at) >= 30 {
                guard let p = await ask(a, "/v1/albums", ["sort": "title"], timeout: 20), let l = p["albums"] as? [[String: Any]] else { break check }
                fresh = l
                // 归类用的字段跟着清单一起取：里面有每张专辑在电脑上的目录，墙上去重要用。没取到不碍事，清单照用
                if canTag ?? canTags(), let t = await ask(a, "/v1/albums/tags", timeout: 20), let tl = t["albums"] as? [[String: Any]] { tags = PhoneShelf.byId(tl) }
            }
            ok = true
        }
        seen(mine, ok: ok, lib: lib, rev: rev, fresh: fresh, canTag: canTag, tags: tags)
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
