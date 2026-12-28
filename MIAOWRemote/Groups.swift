// 分类：专辑按艺人、作曲家、指挥家、演奏者、出版社、流派、乐器归到一起，再加“最爱听”。
// 归类和排序都在手机上做：播放器只给每张专辑归类用的字段（/v1/albums/tags）。
// 只用 Foundation（和 Models.swift 一样），在 Linux 上也能编出来测。
import Foundation

/// 一张专辑归类用的字段。名字播放器已经归并好了（大小写、繁简不同的算一个），按字面分组就和电脑上一样
struct AlbumTags: Codable, Hashable {
    var id: Int64
    var artist: String?         // 在“艺人”里归在哪个名字下
    var composers: [String]?
    var conductors: [String]?
    var performers: [String]?
    var labels: [String]?       // 一张专辑可以归在几家出版社下面
    var genre: String?          // 键：classical、jazz…（Groups.genres）；认不出就没有
    var instrument: String?     // 键：piano、guitar…（Groups.instruments）
    var plays: Int?             // 一共放过几次
    var lastPlayed: Int64?      // 最后一次是什么时候（Unix 秒）
    var folders: [AlbumFolder]? // 电脑上这张专辑在哪几个目录里（指纹）、各有几个文件：合并的专辑墙去重用
}

/// key：目录最后两级的指纹（Groups.folderPath 那一串的 SHA-256 前 32 位）；files：这个目录里属于这张专辑的音频文件数（整轨 + CUE 算一个）
struct AlbumFolder: Codable, Hashable { var key: String; var files: Int }

struct AlbumTagsPage: Codable { var rev: Int?; var albums: [AlbumTags] }

enum GroupKind: String, CaseIterable, Identifiable, Hashable {
    case loved, artist, composer, conductor, performer, label, genre, instrument
    var id: String { rawValue }

    var title: String {
        switch self {
        case .loved: return L("最爱听")
        case .artist: return L("艺人")
        case .composer: return L("作曲家")
        case .conductor: return L("指挥家")
        case .performer: return L("演奏者")
        case .label: return L("出版社")
        case .genre: return L("流派")
        case .instrument: return L("乐器")
        }
    }

    /// 是人（头像用圆的）还是出版社、流派、乐器（用方的）
    var isPeople: Bool { self == .artist || self == .composer || self == .conductor || self == .performer }
}

enum GroupSort: String { case name, loved, albums }

/// 名单里的一行：一位艺人、一家出版社、一个流派……
struct GroupItem: Identifiable, Hashable {
    var key: String             // 归类用的：名字；流派、乐器是键。"" = 没写的那一堆（未知艺人、未分类）
    var name: String            // 给人看的
    var count: Int              // 几张专辑
    var tracks: Int
    var plays: Int
    var last: Int64
    var cover: Int64?           // 头像：它第一张有封面的专辑
    var id: String { key }
}

enum Groups {
    static let genres = ["classical", "jazz", "pop", "rock", "electronic", "hiphop", "folk", "soundtrack", "other"]
    static let instruments = ["piano", "guitar", "voice", "orchestra", "strings", "winds", "percussion", "ethnic", "other"]

    static func genreName(_ key: String) -> String {
        switch key {
        case "classical": return L("古典")
        case "jazz": return L("爵士")
        case "pop": return L("流行")
        case "rock": return L("摇滚")
        case "electronic": return L("电子")
        case "hiphop": return L("说唱 / R&B")
        case "folk": return L("民谣与世界音乐")
        case "soundtrack": return L("影视原声")
        case "other": return L("其他")
        case "": return L("未分类")
        default: return key
        }
    }

    static func instrumentName(_ key: String) -> String {
        switch key {
        case "piano": return L("钢琴")
        case "guitar": return L("吉他")
        case "voice": return L("人声")
        case "orchestra": return L("交响乐")
        case "strings": return L("弦乐")
        case "winds": return L("管乐")
        case "percussion": return L("打击乐")
        case "ethnic": return L("民族乐器")
        case "other", "": return L("其他乐器")
        default: return key
        }
    }

    /// 文件标签里五花八门的流派归到那九类里；认不出的回 nil（未分类）。手机自己读的文件夹用，电脑里的专辑电脑已经归好了
    static func genreKey(ofTag s: String?) -> String? {
        guard let t = s?.lowercased().trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        func any(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        if any(["soundtrack", "ost", "score", "film", "movie", "game", "anime", "musical", "原声", "影视", "电影", "電影", "配乐", "配樂", "动漫", "動漫", "游戏", "遊戲"]) { return "soundtrack" }   // 不翻译
        if any(["classical", "baroque", "opera", "symphon", "chamber", "concerto", "choral", "romantic", "古典", "歌剧", "歌劇", "交响", "交響", "室内乐", "室內樂"]) { return "classical" }   // 不翻译
        if any(["jazz", "blues", "swing", "bossa", "bop", "爵士", "蓝调", "藍調", "布鲁斯", "布魯斯"]) { return "jazz" }   // 不翻译
        if any(["hip hop", "hip-hop", "hiphop", "rap", "r&b", "rnb", "soul", "funk", "说唱", "說唱", "嘻哈", "节奏布鲁斯"]) { return "hiphop" }   // 不翻译
        if any(["electro", "techno", "house", "trance", "ambient", "dance", "edm", "synth", "drum and bass", "dubstep", "电子", "電子", "舞曲"]) { return "electronic" }   // 不翻译
        if any(["rock", "metal", "punk", "grunge", "indie", "alternative", "摇滚", "搖滾", "金属", "金屬", "朋克"]) { return "rock" }   // 不翻译
        if any(["folk", "world", "country", "celtic", "latin", "reggae", "new age", "ethnic", "traditional", "民谣", "民謠", "民族", "民歌", "世界", "乡村", "鄉村", "戏曲", "戲曲", "新世纪", "新世紀"]) { return "folk" }   // 不翻译
        if any(["pop", "流行", "华语", "華語", "国语", "國語", "粤语", "粵語", "歌谣", "歌謡", "ballad", "vocal", "easy listening", "singer"]) { return "pop" }   // 不翻译
        return nil
    }

    private static func clean(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespaces) }

    private static func list(_ l: [String]?) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for n in l ?? [] {
            let c = clean(n)
            if !c.isEmpty, seen.insert(c).inserted { out.append(c) }
        }
        return out
    }

    /// 这张专辑在这一类里归在哪几个名下。作曲家、指挥家、演奏者、出版社没写就哪儿也不归；
    /// 艺人、流派没写的归到 ""，乐器认不出的归到 "other"（电脑上也是这样）
    static func keys(_ kind: GroupKind, _ a: AlbumBrief, _ t: AlbumTags?) -> [String] {
        switch kind {
        case .loved: return []
        case .artist: return [clean(t?.artist ?? a.artist)]
        case .composer: return list(t?.composers)
        case .conductor: return list(t?.conductors)
        case .performer: return list(t?.performers)
        case .label: return list(t?.labels)
        case .genre: return [clean(t?.genre)]
        case .instrument:
            let k = clean(t?.instrument)
            return [k.isEmpty ? "other" : k]
        }
    }

    static func name(_ kind: GroupKind, _ key: String) -> String {
        switch kind {
        case .genre: return genreName(key)
        case .instrument: return instrumentName(key)
        case .artist: return key.isEmpty ? L("未知艺人") : key
        default: return key
        }
    }

    /// 名单，还没排序（照专辑墙里先出现的在前）
    static func make(_ kind: GroupKind, albums: [AlbumBrief], tags: [Int64: AlbumTags]) -> [GroupItem] {
        var at: [String: Int] = [:], out: [GroupItem] = []
        for a in albums {
            let t = tags[a.id]
            for k in keys(kind, a, t) {
                let i: Int
                if let had = at[k] { i = had } else {
                    i = out.count; at[k] = i
                    out.append(GroupItem(key: k, name: name(kind, k), count: 0, tracks: 0, plays: 0, last: 0, cover: nil))
                }
                out[i].count += 1
                out[i].tracks += a.tracks ?? 0
                out[i].plays += t?.plays ?? 0
                out[i].last = max(out[i].last, t?.lastPlayed ?? 0)
                if out[i].cover == nil, a.cover?.isEmpty == false { out[i].cover = a.id }
            }
        }
        // 一张有封面的都没有：头像那格照样要一张专辑的号（画成没封面的样子）
        for i in out.indices where out[i].cover == nil {
            out[i].cover = albums.first { keys(kind, $0, tags[$0.id]).contains(out[i].key) }?.id
        }
        return out
    }

    /// 排名字用的写法：中文换成拼音（“蔡琴”排在 C 里，和电脑上一样），别的文字也换成拉丁字母，去掉声调和大小写。
    /// 换一次不便宜，名单里几千个名字每个只换一次
    private static var sortKeys: [String: String] = [:]
    private static let sortLock = NSLock()

    static func sortKey(_ name: String) -> String {
        if name.unicodeScalars.allSatisfy({ $0.isASCII }) { return name.lowercased() }
        sortLock.lock(); defer { sortLock.unlock() }
        if let k = sortKeys[name] { return k }
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        let k = latin.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        sortKeys[name] = k
        return k
    }

    static func before(_ a: String, _ b: String) -> Bool {
        let r = sortKey(a).compare(sortKey(b), options: [.numeric])
        return r == .orderedSame ? a < b : r == .orderedAscending
    }

    static func sorted(_ l: [GroupItem], _ kind: GroupKind, by: GroupSort) -> [GroupItem] {
        // 没写的那一堆（未知艺人、未分类、其他乐器）不管怎么排都在最后
        func rest(_ g: GroupItem) -> Bool { g.key.isEmpty || (kind == .instrument && g.key == "other") }
        let fixed: [String]? = kind == .genre ? genres : kind == .instrument ? instruments : nil
        func byName(_ a: GroupItem, _ b: GroupItem) -> Bool {
            if let f = fixed {
                let x = f.firstIndex(of: a.key) ?? f.count, y = f.firstIndex(of: b.key) ?? f.count
                if x != y { return x < y }
            }
            return before(a.name, b.name)
        }
        return l.sorted { a, b in
            if rest(a) != rest(b) { return rest(b) }
            switch by {
            case .name: return byName(a, b)
            case .loved:
                if a.plays != b.plays { return a.plays > b.plays }
                if a.last != b.last { return a.last > b.last }
                return byName(a, b)
            case .albums:
                if a.count != b.count { return a.count > b.count }
                return byName(a, b)
            }
        }
    }

    /// 这一位（这一家、这一类）的专辑，顺序照专辑墙现在的排法
    static func albums(_ kind: GroupKind, key: String, albums: [AlbumBrief], tags: [Int64: AlbumTags]) -> [AlbumBrief] {
        albums.filter { keys(kind, $0, tags[$0.id]).contains(key) }
    }

    /// 最爱听：放过的专辑，放得多的在前，一样多的最近放过的在前。一张都没放过就是空的
    static func loved(albums: [AlbumBrief], tags: [Int64: AlbumTags], limit: Int = 60) -> [AlbumBrief] {
        let played = albums.enumerated().filter { (tags[$0.element.id]?.plays ?? 0) > 0 }
        let l = played.sorted { x, y in
            let a = tags[x.element.id], b = tags[y.element.id]
            if a?.plays != b?.plays { return (a?.plays ?? 0) > (b?.plays ?? 0) }
            if a?.lastPlayed != b?.lastPlayed { return (a?.lastPlayed ?? 0) > (b?.lastPlayed ?? 0) }
            return x.offset < y.offset
        }
        return l.prefix(limit).map { $0.element }
    }

    /// 顶上摆哪几项：最爱听和艺人总在；别的要曲库里真有才摆（一张专辑都没写指挥的，就不摆“指挥家”）。
    /// 流派全是未分类、乐器全是认不出的，也不摆
    static func kinds(albums: [AlbumBrief], tags: [Int64: AlbumTags]) -> [GroupKind] {
        var has = Set<GroupKind>([.loved, .artist])
        for a in albums {
            guard let t = tags[a.id] else { continue }
            if !list(t.composers).isEmpty { has.insert(.composer) }
            if !list(t.conductors).isEmpty { has.insert(.conductor) }
            if !list(t.performers).isEmpty { has.insert(.performer) }
            if !list(t.labels).isEmpty { has.insert(.label) }
            if !clean(t.genre).isEmpty { has.insert(.genre) }
            let i = clean(t.instrument)
            if !i.isEmpty, i != "other" { has.insert(.instrument) }
        }
        return GroupKind.allCases.filter { has.contains($0) }
    }

    /// 手机和电脑里是不是同一张专辑（合并的专辑墙去重用）：首数一样、总时长差不到两秒，专辑名或者艺人有一样对得上。
    /// 名字只比字母、数字和汉字，不管大小写、空格和标点。电脑认过的专辑名字可能改过，所以两样里对上一样就算
    static func sameAlbum(title: String, artist: String, tracks: Int, seconds: Double,
                          title2: String, artist2: String, tracks2: Int, seconds2: Double) -> Bool {
        guard tracks > 0, tracks == tracks2, seconds > 0, abs(seconds - seconds2) < 2 else { return false }
        let t = plain(title), t2 = plain(title2), a = plain(artist), a2 = plain(artist2)
        return (!t.isEmpty && t == t2) || (!a.isEmpty && a == a2)
    }

    /// 目录的最后两级，用 / 连起来（“CD/蔡琴 - 老歌”“某套装/CD1”），只有一级就是一级；字符的拆合写法统一成合起来的（NFC），大小写不动。
    /// 电脑给每张专辑的目录指纹就是这一串的 SHA-256（遥控接口不带路径，只给指纹），手机照同样的算法算自己的目录来比：
    /// 还在云里、没读过的专辑不知道长度和标签，只能凭目录和里面的文件数认它和电脑里的是不是同一张
    static func folderPath(_ path: String) -> String {
        let parts = path.precomposedStringWithCanonicalMapping.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
        return parts.suffix(2).joined(separator: "/")
    }

    static func plain(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }
}
