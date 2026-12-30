// 播放器遥控接口（原生播放器\遥控接口.md）回的 JSON。解码用 convertFromSnakeCase：duration_s → durationS。
// 播放器那边很多字段可能是 null，这里几乎都写成可选，免得一项对不上整个页面就打不开。
import Foundation

struct LoadInfo: Codable, Hashable {
    var state: String?      // ready 已在卡里 / writing 正在写 / none 要现写
    var pct: Int?
    var waitS: Double?
    var needErase: Bool?
}

struct Track: Codable, Identifiable, Hashable {
    var id: Int64
    var title: String?
    var artist: String?
    var albumId: Int64?
    var album: String?
    var cover: String?
    var trackNo: Int?
    var discNo: Int?
    var durationS: Double?
    var format: String?
    var sampleRate: Int?
    var bits: Int?
    var lossless: Bool?
    var load: LoadInfo?
    var cloud: Bool?            // 手机里的歌：内容还在云上，放到的时候才下载

    var name: String { title?.isEmpty == false ? title! : L("（无标题）") }

    /// 一位的 DSD 说成“DSD64”“DSD128”，不说位数和千赫。采样率可能是一位流的（2.8 MHz），也可能是解出来的（它的八分之一）
    static func dsd(bits: Int?, rate: Int?) -> String? {
        guard bits == 1, let r = rate, r > 0 else { return nil }
        let one = r >= 2_000_000 ? r : r * 8
        let n = one / (one % 44100 == 0 ? 44100 : 48000)
        return n >= 64 ? "DSD\(n)" : nil
    }

    /// 电脑的专辑清单里写的格式（quality，开头是头一首的格式名，如 “FLAC  44.1kHz / 16bit”）是不是无损的。
    /// 认不出来的名字不算无损：手机里另有一份有损的时，那就照原来的办，放手机这份
    static func isLossless(quality q: String?) -> Bool {
        guard let f = q?.split(whereSeparator: { $0 == " " || $0 == "/" }).first?.uppercased() else { return false }
        return ["FLAC", "ALAC", "WAV", "AIFF", "APE", "WV", "TTA", "DST"].contains(f) || f.hasPrefix("DSD")
    }

    var formatText: String {
        var parts: [String] = []
        if let f = format, !f.isEmpty { parts.append(f.uppercased()) }
        if let d = Track.dsd(bits: bits, rate: sampleRate) {
            parts.append(d)
        } else {
            if let b = bits, b > 0 { parts.append("\(b) bit") }
            if let r = sampleRate, r > 0 { parts.append(String(format: r % 1000 == 0 ? "%.0f kHz" : "%.1f kHz", Double(r) / 1000)) }
        }
        return parts.joined(separator: " · ")
    }
}

struct AlbumBrief: Codable, Identifiable, Hashable {
    var id: Int64
    var title: String?
    var artist: String?
    var year: String?
    var tracks: Int?
    var durationS: Double?
    var cover: String?
    var idState: String?
    var quality: String?
    var added: Int64?

    var name: String { title?.isEmpty == false ? title! : L("（无标题）") }
}

struct EditField: Codable, Hashable {
    var user: String?
    var auto: String?
}

struct EditInfo: Codable, Hashable {
    var title: EditField?
    var artist: EditField?
    var year: EditField?
    var label: EditField?
    var genre: EditField?
}

struct AlbumDetail: Codable, Identifiable, Hashable {
    var id: Int64
    var title: String?
    var artist: String?
    var year: String?
    var durationS: Double?
    var cover: String?
    var idState: String?
    var quality: String?
    var rev: Int?
    var genre: String?
    var label: String?
    var notes: String?
    var coverSource: String?
    var idMethod: String?
    var idEvidence: String?
    var candidates: Int?
    var queued: Bool?
    var playingTrack: Int64?
    var edit: EditInfo?
    var far: Int64?             // 这一页是手机里的那份，电脑里也有同一张：电脑那张在墙上的号。改资料、换封面、识别都说给它
    var tracks: [Track]

    var name: String { title?.isEmpty == false ? title! : L("（无标题）") }
    var brief: AlbumBrief {
        AlbumBrief(id: id, title: title, artist: artist, year: year, tracks: tracks.count, durationS: durationS,
                   cover: cover, idState: idState, quality: quality, added: nil)
    }
}

struct PlayerState: Codable, Hashable {
    var rev: Int?
    var output: String?         // cart / cart_offline / local
    var state: String?          // playing / paused / stopped
    var preparing: Bool?
    var positionS: Double?
    var durationS: Double?
    var canSeek: Bool?
    var track: Track?
    var pending: Track?
    var nextPick: Track?
    var nextText: String?
    var queuedAlbum: AlbumBrief?
    var single: Bool?
    var `repeat`: String?       // off / album / track
    var queueIndex: Int?
    var queueCount: Int?
    var busy: Bool?
    var firmwareBusy: Bool?
    var status: String?

    var playing: Bool { state == "playing" }

    /// 下一首的歌名。next_text 是电脑上“下一首”那一栏的原话：“下一首｜歌名｜写卡进度”，这里只要歌名。
    /// 播放器设成中文、日文时用“｜”隔开，别的语言用“ | ”
    var nextName: String? {
        if let n = nextPick { return n.name }
        guard let t = nextText, !t.isEmpty else { return nil }
        let parts = t.components(separatedBy: t.contains("｜") ? "｜" : " | ")
        return parts.count > 1 ? parts[1] : t
    }

    /// 播放器状态栏那句话。“已连接 MIAOW 卡带库：…”这类日常的不显示。
    /// 只看第一个冒号前面：“播放出错：MIAOW 卡带库没有回应”“没装上卡带库固件：…”要让人看到
    var notice: String? {
        guard let t = status, !t.isEmpty else { return nil }
        let head = String(t.prefix(while: { $0 != ":" && $0 != "：" }))
        return head.contains("MIAOW") && Self.cardWords.contains(where: { head.localizedCaseInsensitiveContains($0) }) ? nil : t
    }

    /// 播放器界面有几十种语言，这是每种语言里“卡带”的词干（照播放器的译文列的），拿来认它发来的话
    private static let cardWords = [
        "卡带", "卡帶", "カートリッジ", "카트리지", "ตลับ", "कार्ट्रिज", "خراطيش", "מחסניות", "κασετ", "картридж",   // 不翻译
        "cartridge", "cartutx", "cartuch", "cartouche", "cartucce", "cartuș", "cassette",
        "kartrid", "kartrij", "kertridž", "kartuš", "kartuş", "uložak",
        "kasset", "kasett", "kazet", "kaziet", "kaseč", "kaseš",
    ]
}

struct ServerInfo: Codable {
    var name: String?
    var api: Int?
    var build: String?
    var host: String?
    var urls: [String]?
    var pairing: Bool?
    var offline: Int?           // 1 = 这台播放器能把专辑备好给手机下载
    var `import`: Int?          // 1 = 能收手机传来的文件夹
    var lib: String?            // 曲库的编号：专辑号只在同一个曲库里有意义
    var tags: Int?              // 1 = 有 /v1/albums/tags（每张专辑归类用的字段，“分类”那一栏用）
}

struct ErrorBody: Codable { var ok: Bool?; var error: String? }

struct ControlResult: Codable {
    var ok: Bool?
    var result: String?         // play：queued_next = 排成了下一首；playing = 马上放
    var state: PlayerState?
}

struct AlbumResult: Codable { var ok: Bool?; var album: AlbumDetail? }
struct AcrossResult: Codable { var track: Track }      // 手机里的一首歌在电脑上是哪一首（/v1/across）
struct OkResult: Codable { var ok: Bool? }
struct JobResult: Codable { var ok: Bool?; var job: Int }

struct AlbumsPage: Codable {
    var rev: Int?
    var sort: String?
    var total: Int?
    var offset: Int?
    var albums: [AlbumBrief]
    var away: [AlbumBrief]?     // 走一面墙、电脑不在的时候：电脑里有、墙上现在没有的专辑
}

struct ArtistItem: Codable, Identifiable, Hashable {
    var name: String
    var albums: Int?
    var tracks: Int?
    var coverAlbum: Int64?
    var id: String { name }
}

struct ArtistsPage: Codable { var rev: Int?; var artists: [ArtistItem] }
struct ArtistAlbums: Codable { var name: String?; var albums: [AlbumBrief] }

struct SearchPage: Codable {
    var q: String?
    var artists: [ArtistItem]
    var albums: [AlbumBrief]
    var tracks: [Track]
    var away: Int?              // 走一面墙、电脑不在的时候：电脑里对得上的专辑还有几张
}

struct Slot: Codable, Identifiable {
    var n: Int
    var group: String?
    var state: String?          // BLANK / READY / ……（卡带库报的原样）
    var routedTo: String?       // A / B = 接在播放机的哪个口
    var title: String?
    var track: Track?
    var part: Int?
    var current: Bool?
    var protected: Bool?
    var writingPct: Int?
    var erasingS: Double?
    var id: Int { n }
}

struct CardsPage: Codable {
    var connected: Bool
    var wanted: Bool?
    var firmware: String?
    var writing: String?
    var slots: [Slot]
    var ready: [Track]
}

struct QueuePage: Codable {
    var index: Int?
    var single: Bool?
    var count: Int?
    var tracks: [Track]
    var nextPick: Track?
    var queuedAlbum: AlbumBrief?
}

struct HistoryItem: Codable, Identifiable {
    var playedAt: Int64
    var track: Track
    var id: String { "\(playedAt)-\(track.id)" }
}

struct IdentifySummary: Codable {
    var rev: Int?
    var matched: Int?
    var candidates: Int?
    var unknown: Int?
    var none: Int?
    var canIdentify: Bool?
    var catalog: String?
    var online: String?
    var busy: Bool?
    var status: String?
}

struct OurTrack: Codable, Hashable {
    var id: Int64?
    var title: String?
    var lengthMs: Int64?
}

struct CandTrack: Codable, Hashable {
    var title: String?
    var lengthMs: Int64?
}

struct Candidate: Codable, Identifiable, Hashable {
    var token: String
    var title: String?
    var artist: String?
    var year: String?
    var score: Int?
    var method: String?
    var reason: String?
    var release: String?
    var hasCover: Bool?
    var tracks: [CandTrack]?
    var id: String { token }
}

struct CandidatesPage: Codable {
    var album: AlbumBrief?
    var idEvidence: String?
    var ours: [OurTrack]
    var candidates: [Candidate]
}

struct SearchJobPage: Codable {
    var done: Bool
    var elapsedS: Double?
    var album: AlbumBrief?
    var ours: [OurTrack]?
    var candidates: [Candidate]?
}

func timeText(_ s: Double?) -> String {
    guard let s = s, s.isFinite, s >= 0 else { return "--:--" }
    let t = Int(s.rounded())
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}
