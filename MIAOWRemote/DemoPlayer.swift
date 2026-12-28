// 演示模式：手机里自带的假播放器。没有 MIAOW 播放器的人（包括 App Store 审核员）点“看看演示”就能用全部页面。
// API 的 send / data 碰到演示地址时不上网，直接问这里；回的 JSON 和真播放器（Remote.cs）字段一样，
// 所以界面代码不用区分真假。专辑、艺人都是编的，封面是现画的，不会出声。
import Foundation
import UIKit

final class DemoPlayer: LocalBackend {
    private struct Album {
        let id: Int64
        var title: String
        var artist: String
        var year: String
        var label: String
        var genre: String
        var idState = "matched"
        let hiRes: Bool
        let art: Int            // 封面画法
        let colors: [UInt32]    // 底色两个 + 图案一个
        let tracks: [String]
        var user: [String: String] = [:]    // 改过的资料
        var userCover: Data?
        var coverRev = 0

        var showTitle: String { user["title"] ?? title }
        var showArtist: String { user["artist"] ?? artist }
        var showYear: String { user["year"] ?? year }
        var showLabel: String { user["label"] ?? label }
        var showGenre: String { user["genre"] ?? genre }
        func length(_ k: Int) -> Double { Double(172 + (k * 53 + Int(id) * 29) % 251) }
        var total: Double { tracks.indices.reduce(0) { $0 + length($1) } }
    }

    private let lock = NSLock()
    private var albums: [Album]
    private var rev = 1

    // 正在放什么
    private var album: Int64 = 3
    private var index = 1
    private var single = false
    private var playing = true
    private var stopped = false
    private var base = 83.0             // 上次开始 / 暂停时的位置
    private var since = Date()
    private var repeatMode = "off"
    private var queued: Int64?
    private var pending: (album: Int64, index: Int, ready: Date, single: Bool)?   // 正在写卡，写好就放
    private var history: [(Date, Int64, Int)] = []
    private var asked = ""

    init() {
        albums = DemoPlayer.library()
        let now = Date()
        for (n, p) in [(3, 0), (1, 3), (8, 0), (12, 4), (6, 1), (2, 2), (10, 0), (7, 5), (4, 0), (11, 2), (1, 0), (14, 1)].enumerated() {
            history.append((now.addingTimeInterval(-Double(n * 2700 + 260)), Int64(p.0), p.1))
        }
    }

    // ---------- 入口 ----------
    /// 和 HTTP 一样：给请求，回（内容, 状态码）
    func handle(_ req: URLRequest) -> (Data, Int) {
        lock.lock()
        defer { lock.unlock() }
        guard let url = req.url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return fail(400, "bad request") }
        var q: [String: String] = [:]
        for i in c.queryItems ?? [] { q[i.name] = i.value ?? "" }
        advance()
        noteForShots(c.path)
        if req.httpMethod == "POST" {
            if c.path == "/v1/album/cover" { return setCover(id(q["id"]), req.httpBody) }
            let b = req.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
            return post(c.path, b)
        }
        return get(c.path, q)
    }

    /// 云端截商店图时（-shotNoBanner YES）把问过的东西记进 tmp/demo.log，截图脚本看到这一页要的都问过了才截
    private func noteForShots(_ path: String) {
        guard UserDefaults.standard.bool(forKey: "shotNoBanner") else { return }
        asked += path + "\n"
        try? asked.write(toFile: NSTemporaryDirectory() + "demo.log", atomically: true, encoding: .utf8)
    }

    private func id(_ s: String?) -> Int64 { Int64(s ?? "") ?? 0 }
    private func json(_ o: Any) -> (Data, Int) { ((try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8), 200) }
    private func fail(_ code: Int, _ msg: String) -> (Data, Int) {
        ((try? JSONSerialization.data(withJSONObject: ["ok": false, "error": msg] as [String: Any])) ?? Data(), code)
    }
    private func opt(_ v: Any?) -> Any { v ?? NSNull() }
    private func find(_ id: Int64) -> Album? { albums.first { $0.id == id } }
    private func edit(_ id: Int64, _ f: (inout Album) -> Void) -> (Data, Int) {
        guard let i = albums.firstIndex(where: { $0.id == id }) else { return fail(404, L("没有这张专辑")) }
        f(&albums[i])
        rev += 1
        return json(["ok": true, "album": detail(albums[i])] as [String: Any])
    }

    // ---------- 时间往前走 ----------
    private var position: Double { playing ? base + Date().timeIntervalSince(since) : base }

    private func start(_ a: Int64, _ k: Int, single s: Bool) {
        album = a; index = k; single = s
        base = 0; since = Date(); playing = true; stopped = false
        history.insert((Date(), a, k), at: 0)
        if history.count > 100 { history.removeLast() }
    }

    private func advance() {
        if let p = pending, Date() >= p.ready { pending = nil; start(p.album, p.index, single: p.single) }
        guard let a = find(album), playing, position >= a.length(index) else { return }
        if repeatMode == "track" { base = 0; since = Date() } else { skip() }
    }

    private func skip() {
        guard let a = find(album) else { return }
        if !single, index + 1 < a.tracks.count { start(album, index + 1, single: false) }
        else if let q = queued { queued = nil; start(q, 0, single: false) }
        else if !single, repeatMode == "album" { start(album, 0, single: false) }
        else { playing = false; stopped = true; base = 0 }
    }

    /// 在卡里的：现在这首和下一首。别的歌要先“写卡”，演示里写 3 秒
    private func ready(_ a: Int64, _ k: Int) -> Bool { a == album && (k == index || k == index + 1) }

    // ---------- JSON ----------
    private func track(_ a: Album, _ k: Int, load: Bool = false) -> [String: Any] {
        var d: [String: Any] = [
            "id": a.id * 100 + Int64(k), "title": a.tracks[k], "artist": a.showArtist, "album_id": a.id, "album": a.showTitle,
            "cover": coverRev(a), "track_no": k + 1, "disc_no": 1, "duration_s": a.length(k),
            "format": "flac", "sample_rate": a.hiRes ? 96000 : 44100, "bits": a.hiRes ? 24 : 16, "lossless": true,
        ]
        if load {
            if ready(a.id, k) {
                d["load"] = ["state": "ready", "pct": 0, "wait_s": 0.0, "need_erase": false] as [String: Any]
            } else if a.id == album && k == index + 2 {
                d["load"] = ["state": "writing", "pct": writingPct, "wait_s": 9.0, "need_erase": false] as [String: Any]
            } else {
                d["load"] = ["state": "none", "pct": 0, "wait_s": 3.0, "need_erase": false] as [String: Any]
            }
        }
        return d
    }

    private var writingPct: Int { min(99, 20 + Int(position) % 80) }
    private func coverRev(_ a: Album) -> String { "demo\(a.id)-\(a.coverRev)" }

    private func brief(_ a: Album) -> [String: Any] {
        ["id": a.id, "title": a.showTitle, "artist": a.showArtist, "year": a.showYear, "tracks": a.tracks.count, "duration_s": a.total,
         "cover": coverRev(a), "id_state": a.idState, "quality": a.hiRes ? "FLAC 24/96" : "FLAC 16/44.1", "added": 1_790_000_000 + a.id * 86_400]
    }

    private func detail(_ a: Album) -> [String: Any] {
        var d = brief(a)
        var e: [String: Any] = [:]
        for (k, v) in ["title": a.title, "artist": a.artist, "year": a.year, "label": a.label, "genre": a.genre] {
            e[k] = ["user": opt(a.user[k]), "auto": v] as [String: Any]
        }
        d["rev"] = rev
        d["genre"] = a.showGenre
        d["label"] = a.showLabel
        d["cover_source"] = a.userCover == nil ? "folder" : "user"
        d["candidates"] = a.idState == "candidates" ? 3 : 0
        d["queued"] = queued == a.id
        d["playing_track"] = opt(a.id == album && !stopped ? a.id * 100 + Int64(index) : nil)
        d["edit"] = e
        d["tracks"] = a.tracks.indices.map { track(a, $0, load: true) }
        return d
    }

    private func state() -> [String: Any] {
        let a = find(album)
        let cur = stopped ? nil : a.map { track($0, index) }
        let next = a.flatMap { !single && index + 1 < $0.tracks.count ? track($0, index + 1) : nil }
        return [
            "rev": rev, "output": "cart", "state": stopped ? "stopped" : playing ? "playing" : "paused", "preparing": pending != nil,
            "position_s": stopped ? 0 : position, "duration_s": stopped ? 0 : (a?.length(index) ?? 0), "can_seek": false,
            "track": opt(cur), "pending": opt(pending.flatMap { p in find(p.album).map { track($0, p.index) } }),
            "next_pick": opt(next), "next_text": opt((next?["title"] as? String).map { L("下一首") + "｜" + $0 }),
            "queued_album": opt(queued.flatMap { find($0) }.map { brief($0) }),
            "single": single, "repeat": repeatMode, "queue_index": index, "queue_count": a?.tracks.count ?? 0,
            "busy": false, "firmware_busy": false, "status": "",
        ]
    }

    // ---------- 读 ----------
    private func get(_ path: String, _ q: [String: String]) -> (Data, Int) {
        switch path {
        case "/v1/info":
            return json(["name": "MIAOW", "api": 1, "build": L("演示"), "host": L("演示播放器"), "urls": [String](), "pairing": false, "tags": 1] as [String: Any])
        case "/v1/state":
            return json(state())
        case "/v1/albums":
            var l = albums
            switch q["sort"] ?? "title" {
            case "artist": l.sort { $0.showArtist.localizedStandardCompare($1.showArtist) == .orderedAscending }
            case "year": l.sort { $0.showYear > $1.showYear }
            case "added": l.sort { $0.id > $1.id }
            default: l.sort { $0.showTitle.localizedStandardCompare($1.showTitle) == .orderedAscending }
            }
            return json(["rev": rev, "total": l.count, "offset": 0, "albums": l.map { brief($0) }] as [String: Any])
        case "/v1/album":
            guard let a = find(id(q["id"])) else { return fail(404, L("没有这张专辑")) }
            return json(detail(a))
        case "/v1/album/candidates":
            guard let a = find(id(q["id"])) else { return fail(404, L("没有这张专辑")) }
            return json(candidatesPage(a, a.idState == "candidates" ? candidates(a) : []))
        case "/v1/identify/search":
            guard let a = find(id(q["job"])) else { return fail(404, L("没有这张专辑")) }
            var d = candidatesPage(a, candidates(a))
            d["done"] = true
            d["elapsed_s"] = 2.5
            return json(d)
        case "/v1/cover":
            guard let a = find(id(q["album"])) else { return fail(404, L("没有封面")) }
            return (a.userCover ?? DemoPlayer.draw(title: a.showTitle, artist: a.showArtist, art: a.art, colors: a.colors, side: min(1000, max(64, Int(q["size"] ?? "") ?? 600))), 200)
        case "/v1/search":
            let s = (q["q"] ?? "").trimmingCharacters(in: .whitespaces)
            let al = albums.filter { $0.showTitle.localizedCaseInsensitiveContains(s) || $0.showArtist.localizedCaseInsensitiveContains(s) }
            let ar = artists().filter { ($0["name"] as? String ?? "").localizedCaseInsensitiveContains(s) }
            let tr = albums.flatMap { a in a.tracks.indices.filter { a.tracks[$0].localizedCaseInsensitiveContains(s) }.map { track(a, $0) } }
            return json(["q": s, "artists": ar, "albums": al.map { brief($0) }, "tracks": Array(tr.prefix(50))] as [String: Any])
        case "/v1/artists":
            return json(["rev": rev, "artists": artists()] as [String: Any])
        case "/v1/albums/tags":
            return json(["rev": rev, "albums": albums.map { tags($0) }] as [String: Any])
        case "/v1/artist":
            return json(["name": q["name"] ?? "", "albums": albums.filter { $0.showArtist == q["name"] }.map { brief($0) }] as [String: Any])
        case "/v1/cards":
            return json(cards())
        case "/v1/queue":
            guard let a = find(album) else { return fail(404, L("没有这张专辑")) }
            let next = !single && index + 1 < a.tracks.count ? track(a, index + 1) : nil
            return json(["index": index, "single": single, "count": single ? 1 : a.tracks.count,
                         "tracks": single ? [track(a, index)] : a.tracks.indices.map { track(a, $0) },
                         "next_pick": opt(next), "queued_album": opt(queued.flatMap { find($0) }.map { brief($0) })] as [String: Any])
        case "/v1/history":
            return json(history.compactMap { h in find(h.1).map { ["played_at": Int(h.0.timeIntervalSince1970), "track": track($0, h.2)] as [String: Any] } })
        case "/v1/identify":
            func n(_ s: String) -> Int { albums.filter { $0.idState == s }.count }
            return json(["rev": rev, "matched": n("matched"), "candidates": n("candidates"), "unknown": n("unknown"), "none": n("none"),
                         "can_identify": true, "catalog": L("演示数据"), "online": L("演示模式不联网"), "busy": false, "status": ""] as [String: Any])
        default:
            return fail(404, L("演示模式里没有这一项"))
        }
    }

    /// 归类用的字段（“分类”那一栏）：作曲、指挥、演奏、主要乐器、以前放过几次，也都是编的。
    /// 放过几次 = 编的底数 + 演示里真点过的次数
    private static let credits: [Int64: (composers: [String], conductors: [String], performers: [String], instrument: String, plays: Int)] = [
        1: (["Elena Varga"], [], ["Elena Varga"], "piano", 21),
        2: ([], [], ["林青"], "ethnic", 9),     // 不翻译
        3: ([], [], ["The Midnight Trio"], "piano", 34),
        4: (["J. S. Bach"], [], ["Anna Keller"], "piano", 17),
        6: ([], [], ["Sea & Stone"], "guitar", 6),
        7: ([], [], ["周默"], "voice", 12),     // 不翻译
        8: (["J. S. Bach"], [], ["Paul Arden"], "strings", 26),
        9: ([], [], ["Quartet Nine"], "winds", 3),
        10: (["Hanna Lind"], ["Marta Solberg"], ["Northlight Chamber Orchestra"], "orchestra", 8),
        11: (["Kenji Aoki"], [], ["Kenji Aoki"], "other", 2),
        12: (["Kenji Aoki"], [], ["Kenji Aoki"], "other", 14),
        13: (["Tomas Weber"], [], ["Arden Quartet"], "strings", 5),
        14: ([], [], ["Marlow & Reed"], "guitar", 4),
    ]

    private func tags(_ a: Album) -> [String: Any] {
        var d: [String: Any] = ["id": a.id, "artist": a.showArtist]
        let c = DemoPlayer.credits[a.id]
        if let c = c {
            if !c.composers.isEmpty { d["composers"] = c.composers }
            if !c.conductors.isEmpty { d["conductors"] = c.conductors }
            if !c.performers.isEmpty { d["performers"] = c.performers }
            d["instrument"] = c.instrument
        }
        if !a.showLabel.isEmpty { d["labels"] = [a.showLabel] }
        if let g = Groups.genreKey(ofTag: a.showGenre) { d["genre"] = g }
        let mine = history.filter { $0.1 == a.id }
        let plays = (c?.plays ?? 0) + mine.count
        if plays > 0 {
            d["plays"] = plays
            // 编的那些次数算是早些天放的：专辑号越大越早
            d["last_played"] = Int((mine.map { $0.0 }.max() ?? Date().addingTimeInterval(-Double(a.id) * 86_400)).timeIntervalSince1970)
        }
        return d
    }

    private func artists() -> [[String: Any]] {
        Dictionary(grouping: albums) { $0.showArtist }.map { name, l in
            ["name": name, "albums": l.count, "tracks": l.reduce(0) { $0 + $1.tracks.count }, "cover_album": l[0].id] as [String: Any]
        }.sorted { ($0["name"] as? String ?? "").localizedStandardCompare($1["name"] as? String ?? "") == .orderedAscending }
    }

    private func cards() -> [String: Any] {
        guard let a = find(album) else { return ["connected": false, "slots": [Any](), "ready": [Any]()] }
        func slot(_ n: Int, _ st: String, _ t: [String: Any]? = nil, port: String? = nil, current: Bool = false, pct: Int? = nil, erase: Double? = nil, title: String? = nil) -> [String: Any] {
            ["n": n, "group": n <= 3 ? "A" : "B", "state": st, "routed_to": opt(port), "title": opt(title ?? (t?["title"] as? String)), "track": opt(t), "part": t == nil ? -1 : 0,
             "current": current, "protected": port != nil, "writing_pct": opt(pct), "erasing_s": opt(erase)]
        }
        let cur = track(a, index)
        let next = index + 1 < a.tracks.count ? track(a, index + 1) : nil
        let third = index + 2 < a.tracks.count ? a.tracks[index + 2] : nil
        let extra = albums.filter { $0.id != album }.prefix(2).map { track($0, 0) }
        let slots = [
            slot(1, "READY", cur, port: "A", current: true),
            next == nil ? slot(2, "BLANK") : slot(2, "READY", next, port: "B"),
            third == nil ? slot(3, "BLANK") : slot(3, "WRITING", pct: writingPct, title: third),
            slot(4, "READY", extra[0]),
            slot(5, "READY", extra[1]),
            slot(6, "ERASING", erase: Double(60 - Int(position) % 60)),
        ]
        return ["connected": true, "firmware": "1.0.6", "writing": opt(third == nil ? nil : L("卡位 3：写入 \(writingPct)%")),
                "slots": slots, "ready": [cur] + (next.map { [$0] } ?? []) + extra]
    }

    private func candidatesPage(_ a: Album, _ c: [[String: Any]]) -> [String: Any] {
        ["album": brief(a), "id_evidence": L("按曲数和每首的时长在资料库里找"),
         "ours": a.tracks.indices.map { ["id": a.id * 100 + Int64($0), "title": a.tracks[$0], "length_ms": Int(a.length($0) * 1000)] as [String: Any] },
         "candidates": c]
    }

    private func candidates(_ a: Album) -> [[String: Any]] {
        let names = ["Morning on the Canal", "First Light", "Paper Boats", "Rooftops", "The Long Way Home", "Rain at Noon", "Low Tide", "Postcards", "Evening Bells", "Lanterns"]
        return [("Morning Songs", "Clara Whitfield", "2003", 92), ("Morning Songs (Remaster)", "Clara Whitfield", "2011", 64), ("Songs at Dawn", "Marco Bellini", "2001", 31)].enumerated().map { j, c in
            ["token": "\(j)\t\(c.0)\t\(c.1)\t\(c.2)", "title": c.0, "artist": c.1, "year": c.2, "score": c.3, "method": "catalog_name",
             "reason": j == 0 ? L("曲数一样，每首时长差不到 2 秒") : L("曲数一样，有几首时长差得多"), "release": NSNull(), "has_cover": false,
             "tracks": a.tracks.indices.map { k in
                 ["title": names[k % names.count], "length_ms": Int(a.length(k) * 1000) + (j > 0 && k % 3 == 1 ? j * 4200 : 800)] as [String: Any]
             }] as [String: Any]
        }
    }

    // ---------- 改 ----------
    private func post(_ path: String, _ b: [String: Any]) -> (Data, Int) {
        func num(_ k: String) -> Int64 { (b[k] as? NSNumber)?.int64Value ?? 0 }
        var result: String?
        switch path {
        case "/v1/play":
            var a = num("album"), k = Int(num("index"))
            let one = b["single"] as? Bool ?? false
            if b["track"] != nil { a = num("track") / 100; k = Int(num("track") % 100) }
            guard let al = find(a), al.tracks.indices.contains(k) else { return fail(404, L("没有这首歌")) }
            if ready(a, k) { pending = nil; start(a, k, single: one) }
            else { pending = (a, k, Date().addingTimeInterval(3), one) }
            result = "playing"
        case "/v1/toggle":
            if stopped { start(album, index, single: single) }
            else { base = position; since = Date(); playing.toggle() }
        case "/v1/next": skip()
        case "/v1/prev": start(album, position > 5 ? index : max(0, index - 1), single: single)
        case "/v1/stop": playing = false; stopped = true; base = 0
        case "/v1/repeat": repeatMode = b["mode"] as? String ?? "off"
        case "/v1/queue_album": queued = (b["on"] as? Bool ?? true) ? num("album") : nil
        case "/v1/open_album", "/v1/seek": break
        case "/v1/album/edit":
            return edit(num("id")) { a in
                for k in ["title", "artist", "year", "label", "genre"] {
                    let v = (b[k] as? String ?? "").trimmingCharacters(in: .whitespaces)
                    a.user[k] = v.isEmpty ? nil : v
                }
                if a.userCover == nil { a.coverRev += 1 }      // 封面上印着专辑名，跟着重画
            }
        case "/v1/album/cover_reset":
            return edit(num("id")) { $0.userCover = nil; $0.coverRev += 1 }
        case "/v1/identify/apply":
            let p = (b["token"] as? String ?? "").components(separatedBy: "\t")
            guard p.count == 4 else { return fail(400, L("没有这个候选")) }
            return edit(num("id")) { $0.title = p[1]; $0.artist = p[2]; $0.year = p[3]; $0.idState = "matched"; $0.coverRev += 1 }
        case "/v1/identify/reject":
            return edit(num("id")) { $0.idState = "unknown" }
        case "/v1/identify/revert":
            return edit(num("id")) { a in
                if let o = DemoPlayer.library().first(where: { $0.id == a.id }) { a.title = o.title; a.artist = o.artist; a.year = o.year; a.idState = o.idState; a.coverRev += 1 }
            }
        case "/v1/identify/search": return json(["ok": true, "job": num("id")] as [String: Any])
        case "/v1/identify/run", "/v1/library/scan": return json(["ok": true])
        default: return fail(404, L("演示模式里没有这一项"))
        }
        return json(["ok": true, "result": opt(result), "state": state()] as [String: Any])
    }

    private func setCover(_ id: Int64, _ d: Data?) -> (Data, Int) {
        edit(id) { $0.userCover = d; $0.coverRev += 1 }
    }

    // ---------- 编的曲库 ----------
    private static func library() -> [Album] {
        [
            Album(id: 1, title: "Nocturnes for Quiet Rooms", artist: "Elena Varga", year: "2019", label: "Northlight", genre: "Classical", hiRes: true, art: 0, colors: [0x1B1F3B, 0x53407A, 0xF2D9A0],
                  tracks: ["Nocturne in E minor", "Nocturne in B-flat", "Lamplight", "Nocturne in F-sharp", "The Empty Hall", "Nocturne in D-flat", "Before Sleep"]),
            Album(id: 2, title: "山水之间", artist: "林青", year: "2021", label: "清音", genre: "Folk", hiRes: true, art: 1, colors: [0xDCE5DF, 0x7FA399, 0x24443F],
                  tracks: ["入山", "听松", "溪桥", "云起", "竹里", "归舟", "月下", "远钟"]),
            Album(id: 3, title: "After the Last Train", artist: "The Midnight Trio", year: "1998", label: "Blue Lamp", genre: "Jazz", hiRes: false, art: 2, colors: [0x0E2A47, 0x1F6E8C, 0xF4B860],
                  tracks: ["Platform Nine", "After the Last Train", "Slow Rain", "Corner Table", "Two Coffees", "Streetlights", "Walk Me Home"]),
            Album(id: 4, title: "Goldberg Variations", artist: "Anna Keller", year: "2015", label: "Northlight", genre: "Classical", hiRes: true, art: 3, colors: [0xEFE6D5, 0xD9C7A3, 0x7A3E2B],
                  tracks: ["Aria", "Variation 1", "Variation 2", "Variation 3", "Variation 4", "Variation 5", "Variation 6", "Variation 7", "Variation 8", "Aria da capo"]),
            Album(id: 5, title: "Untitled Disc", artist: "Unknown Artist", year: "", label: "", genre: "", idState: "candidates", hiRes: false, art: 7, colors: [0x2C2C30, 0x3E3E45, 0x7C7C86],
                  tracks: (1...8).map { String(format: "Track %02d", $0) }),
            Album(id: 6, title: "Harbour Lights", artist: "Sea & Stone", year: "2008", label: "Tideline", genre: "Folk", hiRes: false, art: 1, colors: [0xF6C89F, 0xE07A5F, 0x3D405B],
                  tracks: ["Harbour Lights", "Salt", "The Ferryman", "North Pier", "Gulls", "Anchor Song", "Low Water", "Home by Dark"]),
            Album(id: 7, title: "夜航", artist: "周默", year: "2017", label: "清音", genre: "Pop", hiRes: false, art: 0, colors: [0x05070F, 0x1C2B4A, 0xE9EDF5],
                  tracks: ["夜航", "灯塔", "靠岸以前", "风从南来", "无人岛", "潮汐", "天亮了"]),
            Album(id: 8, title: "Cello Suites", artist: "Paul Arden", year: "2004", label: "Old Mill", genre: "Classical", hiRes: true, art: 4, colors: [0x3B1F1A, 0x7B3F2A, 0xE6B87D],
                  tracks: ["Prelude", "Allemande", "Courante", "Sarabande", "Minuet I & II", "Gigue"]),
            Album(id: 9, title: "Live at the Blue Room", artist: "Quartet Nine", year: "1987", label: "Blue Lamp", genre: "Jazz", idState: "unknown", hiRes: false, art: 5, colors: [0x2A1033, 0x6B2D5C, 0xF0A6CA],
                  tracks: ["Introduction", "Red Door", "Ballad for Ines", "Nine to Nine", "Encore"]),
            Album(id: 10, title: "Winter Light", artist: "Hanna Lind", year: "2022", label: "Northlight", genre: "Ambient", hiRes: true, art: 6, colors: [0xE8EEF4, 0xA9BED2, 0x4A6580],
                  tracks: ["Snowfield", "Winter Light", "Frost", "Birch", "Long Shadows", "Thaw", "Under Ice", "March"]),
            Album(id: 11, title: "Paper Lanterns", artist: "Kenji Aoki", year: "2012", label: "Tideline", genre: "Ambient", hiRes: false, art: 5, colors: [0xC8412F, 0x8E2323, 0xF7D488],
                  tracks: ["Paper Lanterns", "Festival Road", "Fireflies", "Riverbank", "Small Drum", "Embers"]),
            Album(id: 12, title: "Slow Motion", artist: "Kenji Aoki", year: "2020", label: "Tideline", genre: "Ambient", hiRes: true, art: 4, colors: [0x0F3D3E, 0x2B7A78, 0xDEF2F1],
                  tracks: ["Slow Motion", "Glass", "Drift", "Undertow", "Stillness", "Surface", "Exhale"]),
            Album(id: 13, title: "String Quartets", artist: "Arden Quartet", year: "2010", label: "Old Mill", genre: "Classical", hiRes: false, art: 3, colors: [0x22333B, 0x5E503F, 0xEAE0D5],
                  tracks: ["Allegro", "Adagio", "Scherzo", "Finale", "Largo", "Presto"]),
            Album(id: 14, title: "Desert Radio", artist: "Marlow & Reed", year: "1994", label: "Long Road", genre: "Rock", hiRes: false, art: 2, colors: [0xF2B134, 0xD9582B, 0x4B1D1D],
                  tracks: ["Mile Marker", "Desert Radio", "Static", "Motel Sign", "Dust", "Two Lanes", "Signal Fade"]),
        ]
    }

    // ---------- 封面：几种简单的几何图案 ----------
    private static func draw(title: String, artist: String, art: Int, colors: [UInt32], side: Int) -> Data {
        func ui(_ v: UInt32, _ a: CGFloat = 1) -> UIColor {
            UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
        }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let size = CGSize(width: side, height: side)
        return UIGraphicsImageRenderer(size: size, format: fmt).jpegData(withCompressionQuality: 0.9) { ctx in
            let g = ctx.cgContext
            g.scaleBy(x: CGFloat(side) / 100, y: CGFloat(side) / 100)     // 下面都按 100×100 画
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [ui(colors[0]).cgColor, ui(colors[1]).cgColor] as CFArray, locations: [0, 1])!
            g.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: 100), options: [])
            let ink = colors[2]
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGRect { CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2) }
            switch art {
            case 0:     // 月亮和星
                g.setFillColor(ui(ink).cgColor); g.fillEllipse(in: circle(66, 34, 15))
                for i in 0..<26 {
                    let x = CGFloat((i * 37 + 11) % 97), y = CGFloat((i * 53 + 7) % 62)
                    g.setFillColor(ui(ink, 0.25 + CGFloat(i % 4) * 0.12).cgColor); g.fillEllipse(in: circle(x, y, 0.5))
                }
            case 1:     // 几层山 / 浪
                for l in 0..<4 {
                    let y0 = 48 + CGFloat(l) * 11
                    g.beginPath(); g.move(to: CGPoint(x: 0, y: 100)); g.addLine(to: CGPoint(x: 0, y: y0))
                    for x in stride(from: CGFloat(0), through: 100, by: 2) {
                        g.addLine(to: CGPoint(x: x, y: y0 + 7 * sin(x / (11 + CGFloat(l) * 3) + CGFloat(l) * 1.7) + 3 * sin(x / 5 + CGFloat(l))))
                    }
                    g.addLine(to: CGPoint(x: 100, y: 100)); g.closePath()
                    g.setFillColor(ui(ink, 0.25 + CGFloat(l) * 0.2).cgColor); g.fillPath()
                }
                g.setFillColor(ui(ink, 0.35).cgColor); g.fillEllipse(in: circle(70, 27, 8))
            case 2:     // 半落的太阳和横条
                g.setFillColor(ui(ink).cgColor); g.fillEllipse(in: circle(50, 52, 25))
                g.setFillColor(ui(colors[1]).cgColor)
                for i in 0..<6 { g.fill(CGRect(x: 0, y: 52 + CGFloat(i) * 5, width: 100, height: 0.8 + CGFloat(i) * 0.6)) }
            case 3:     // 错开的方格
                for r in 0..<5 { for c in 0..<5 where (r * 3 + c * 2) % 4 != 0 {
                    g.setFillColor(ui(ink, 0.18 + CGFloat((r + c * 2) % 5) * 0.17).cgColor)
                    g.fill(CGRect(x: 22 + CGFloat(c) * 11.5, y: 16 + CGFloat(r) * 11.5, width: 10, height: 10))
                } }
            case 4:     // 琴弦
                g.setLineWidth(0.5)
                for i in 0..<22 {
                    g.setStrokeColor(ui(ink, 0.35 + CGFloat(i % 3) * 0.25).cgColor)
                    g.beginPath()
                    for y in stride(from: CGFloat(0), through: 74, by: 2) {
                        let p = CGPoint(x: 18 + CGFloat(i) * 3 + 9 * sin(y / 74 * .pi) * cos(CGFloat(i) / 4), y: y)
                        if y == 0 { g.move(to: p) } else { g.addLine(to: p) }
                    }
                    g.strokePath()
                }
            case 5:     // 叠在一起的圆
                for i in 0..<5 {
                    g.setFillColor(ui(ink, 0.28).cgColor)
                    g.fillEllipse(in: circle(30 + CGFloat(i) * 10, 40 + CGFloat(i % 2) * 8, 17))
                }
            case 6:     // 同心弧
                g.setLineWidth(1.1)
                for i in 1..<11 {
                    g.setStrokeColor(ui(ink, 1 - CGFloat(i) * 0.08).cgColor)
                    g.addArc(center: CGPoint(x: 50, y: 72), radius: CGFloat(i) * 5.4, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
                    g.strokePath()
                }
            default:    // 光盘
                g.setFillColor(ui(ink, 0.5).cgColor); g.fillEllipse(in: circle(50, 42, 26))
                g.setFillColor(ui(colors[0]).cgColor); g.fillEllipse(in: circle(50, 42, 7))
            }
            // 左下角：专辑名、艺人名
            let dark = ((colors[1] >> 16 & 255) * 3 + (colors[1] >> 8 & 255) * 6 + (colors[1] & 255)) / 10 < 140
            let onMountain = art == 1
            let tint: UIColor = dark || onMountain ? .white : ui(0x1A1A1A)
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingTail
            (title as NSString).draw(in: CGRect(x: 7, y: 81, width: 86, height: 8.5), withAttributes: [.font: UIFont.systemFont(ofSize: 6.2, weight: .semibold), .foregroundColor: tint, .paragraphStyle: para])
            (artist as NSString).draw(in: CGRect(x: 7, y: 89, width: 86, height: 6), withAttributes: [.font: UIFont.systemFont(ofSize: 4, weight: .regular), .foregroundColor: tint.withAlphaComponent(0.8), .paragraphStyle: para])
        }
    }
}
