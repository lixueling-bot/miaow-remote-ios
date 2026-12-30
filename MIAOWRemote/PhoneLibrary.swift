// 手机里的歌。转盘用 USB-C 线直接接在手机上时（手机直连），手机放的就是这里的歌。两种来源：
//   下载的：从电脑上的 MIAOW 播放器下载的、电脑处理好的 FLAC（44.1 kHz / 16 位，和电脑写进卡里的那份一模一样）
//   文件夹：在手机上自己添加的文件夹。只是引用：不拷贝，也绝不删里面的文件
// 电脑是曲库的家，手机只带一部分出门；没有自动同步，“从手机移除”只删手机上这一份。
import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import Network
import UIKit
#if canImport(MiaowDirect)
import MiaowDirect
#endif

struct PhoneTrack: Codable, Hashable {
    var id: Int64
    var title: String
    var artist: String?
    var trackNo: Int
    var discNo: Int
    var frames: Int             // 44.1 kHz 下有多少帧
    var file: String            // 下载的：专辑目录里的文件名；文件夹的：相对那个文件夹的路径
    var key: String             // 这份声音的指纹。下载的是电脑给的；文件夹的是路径 + 大小 + 修改时间
    var sha: String?            // 下载的：解出来的 PCM 的 SHA-256 前 32 位，放之前核对
    var format: String?
    var sampleRate: Int?
    var bits: Int?
    /// 上次扫描时，这首歌的内容还在云上（iCloud 之类），手机上只有名字。
    /// 从没下载过的，长度和标签都还不知道：frames 是 0，标题是从文件名来的，放到的时候再取、再读
    var cloud: Bool?
    /// 一整张专辑存成一个文件、照 CUE 切出来的一首：从文件的哪里到哪里，单位是 1/75 秒（CUE 里就是这么记的）。
    /// end 没有 = 一直到文件结尾（这个文件的最后一首）。start 没有 = 整个文件就是这一首
    var start: Int?
    var end: Int?
    /// 边放边取的（电脑里的歌，还没取到手机上）：电脑说它大约多长，秒。取到以后以 frames 为准
    var about: Double?
    /// 文件夹的、系统读的那几种格式（M4A、MP3、AAC、WAV、AIFF、CAF）：读到的编码是不是有损压缩的
    /// （M4A 里可能是 AAC，也可能是无损的 ALAC，打开才知道）。没记 = 还没读过、老版本读的，或者是我们自己读的无损格式
    var lossy: Bool?

    var seconds: Double { Double(frames) / 44100 }
    /// 这首是有损压缩的。读到过编码的照读到的说；没读到过的照扩展名：MP3、AAC 是，别的不算
    var isLossy: Bool { lossy ?? ["MP3", "AAC"].contains((format ?? "").uppercased()) }
    /// 给人看的格式名：M4A 只是个壳，读到过里面是什么的，照里面的说（和电脑版写的一样）
    var shownFormat: String {
        let f = (format ?? "").uppercased()
        guard f == "M4A", let l = lossy else { return f }
        return l ? "AAC" : "ALAC"
    }
    /// 读过了：长度知道了，可以交给转盘
    var known: Bool { frames > 0 }
    /// 给人看的长度：读过的是准的，没读过的是电脑说的大约数，都没有就是不知道
    var length: Double? { known ? seconds : about }
}

/// 这张专辑电脑的曲库里也有（见 PhonePlayer 的 twins）：电脑那边怎么写它的。记在手机上，
/// 电脑关着的时候墙上照样是这个名字，分类也照电脑给的那份摆
struct PhoneTwin: Codable, Hashable {
    var lib: String             // 哪台电脑的曲库
    var id: Int64               // 那边的专辑号
    var title: String
    var artist: String
    var year: String
    var part: Bool?             // 电脑把套装的几碟并成了一张，这是其中一碟
}

struct PhoneAlbum: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case downloaded, folder }
    var id: Int64
    var kind: Kind
    var title: String
    var artist: String
    var year: String
    var genre: String?
    var label: String?
    var added: Int64
    var tracks: [PhoneTrack]
    var hasCover = false
    var coverRev = 0
    var bytes: Int64 = 0
    // 下载的：哪台电脑的曲库、那边的专辑号（专辑号只在同一个曲库里有意义）
    var lib: String?
    var remoteId: Int64?
    // 文件夹的：哪个添加的文件夹、里面的哪个目录
    var folder: Int64?
    var path: String?
    // 文件夹的：已经“存到电脑”过的话，存到了哪个曲库
    var sentLib: String?
    // 文件夹的、没有封面的：什么时候去 MIAOW 识别问过封面（问到了、或者那边说没有）。30 天内不再问
    var coverAsked: Int64?
    // 封面是 MIAOW 识别给的 500 像素小图时：它是哪一张发行的。点开这张专辑时凭它再要一张大的，要到了就清掉
    var coverRelease: String?
    // 文件夹的：封面是哪来的。"id" = MIAOW 识别给的（最优先），"tag" = 歌里带的，"dir" = 专辑目录里的图片（前两样都没有才用）。
    // 没记 = 老版本留下的，不知道
    var coverSource: String?
    // 文件夹的：目录里可以当封面的那张图片叫什么。"" = 看过了，没有；没记 = 还没看过（老版本扫的）
    var dirPicture: String?
    // 下载的：不是点“下载到手机”下的，是手机直连时点了电脑里的专辑、边放边取来的。歌可能只取到几首；
    // 不算“下载的专辑”，占的地方多了会自动清掉最久没取过的
    var auto: Bool?
    var played: Int64?          // 边放边取的：上一次从电脑取它的歌是什么时候
    // 电脑给它归类用的字段（作曲、指挥、出版社、流派……），电脑不在的时候“分类”那一栏照这份摆。
    // 下载的：下载时带来的；文件夹的：电脑里也有这张（twin）时记下的
    var tags: AlbumTags?
    // 文件夹的：电脑的曲库里也有这张时，那边怎么写它的
    var twin: PhoneTwin?
    // 文件夹的：封面是照电脑那张存下来的（coverSource 是 "pc"）时，电脑那张封面当时的版本
    var pcCover: String?
    // 文件夹的：手机自己从歌里读出来的作曲、指挥、乐团、出版社（电脑里没有这张时，分类照这份摆）
    var own: AlbumTags?
    // 文件夹的：那些读过没有。没记 = 还没读（新扫出来的、歌重新读过的、老版本留下的）；1 = 读过了
    var credits: Int?
    // 文件夹的：MIAOW 识别认出它是哪张唱片（唱片号）；那张唱片是谁作的曲、谁指挥、谁演奏、哪家出版的（歌里没写的用这份）；
    // 什么时候问的（问过了说没有的 30 天内不再问）
    var release: String?
    var looked: AlbumTags?
    var lookAsked: Int64?

    var seconds: Double { tracks.reduce(0) { $0 + $1.seconds } }
    /// 文件夹里的这一份整张都是有损压缩的（MP3、AAC）。电脑里同一张是无损的话，转盘接在手机上、电脑又在，就从电脑取，不放这一份
    var allLossy: Bool { kind == .folder && !tracks.isEmpty && tracks.allSatisfy { $0.isLossy } }
}

struct PhoneFolder: Codable, Identifiable, Hashable {
    var id: Int64
    var name: String
    var bookmark: Data?
    var plainPath: String?      // 截图自检用：直接给路径，不经过系统的文件夹选择
    var done: Bool? = nil       // 扫到头过。没有的（扫到一半 App 被关了）下次打开接着扫
}

/// 里面的东西都在一把锁后面，界面上那几样只在主线程上改，所以哪个线程都能用它
final class PhoneLibrary: ObservableObject, @unchecked Sendable {
    static let shared = PhoneLibrary()

    /// 这个包里有没有手机直连（直连模块编进来了才有）。没有时界面上不出现“手机里的歌”这些入口
    static var enabled: Bool {
        #if canImport(MiaowDirect)
        return true
        #else
        return UserDefaults.standard.bool(forKey: "shotPhoneLibrary")    // 截图自检用
        #endif
    }

    struct Job: Equatable {
        var title = ""
        var done = 0
        var total = 0
        var error: String?
    }

    private struct Index: Codable {
        var nextId: Int64 = 1
        var albums: [PhoneAlbum] = []
        var folders: [PhoneFolder] = []
    }

    /// 下面三样只在主线程上改，界面跟着重画
    @Published private(set) var rev = 0
    @Published private(set) var jobs: [String: Job] = [:]       // 正在下载的：“曲库|专辑号”→ 进度；正在存到电脑的：“send|专辑号”
    @Published private(set) var progress: [Int64: Int] = [:]    // 正在扫的文件夹 → 这次已经读出几张专辑
    @Published private(set) var computerLib: String?            // 现在连着的那台电脑的曲库（没连电脑时是 nil）

    /// 上一次扫一个文件夹看到了什么。一张专辑都没扫出来时，界面照它说原因；也能整段拷贝出来发给我们
    struct FolderScan {
        var seconds = 0.0
        var listing = 0.0               // 其中光是把文件夹列一遍用了多久
        var place = ""                  // 这个文件夹在哪一类地方（不带路径）
        var resolved = true             // 书签还认得这个文件夹
        var stale = false
        var granted = true              // 系统给了访问权
        var bookmark: String?           // 刚添加时验的：下次打开 App 还找不找得到它
        var error: String?              // 系统报的错
        var files = 0
        var dirs = 0
        var cloud = 0                   // 还在云上、没有下载到手机的歌（照样列出来，放到的时候再取）
        var unread = 0                  // 其中从没读过的：长度、标签还不知道
        var types: [String: Int] = [:]  // 各种扩展名各有几个
        var audio = 0                   // 格式认得、也在手机上的歌
        var albums = 0
        var tracks = 0
        var unreadable = 0
        var failed: [String: Int] = [:] // 读不出来的，各种扩展名各有几个
        var broken = 0                  // 读不出来的里面，小得不可能是歌的（不到 4 KB：下载失败留下的报错之类）
        var examples: [String] = []     // 读不出来的头几个：文件名和原因

        /// 扩展名按个数从多到少：“flac 300, jpg 40”
        var typeList: String { FolderScan.list(types) }
        /// 是歌、但 MIAOW 还读不了的格式
        var other: [String: Int] { types.filter { PhoneLibrary.otherAudio.contains($0.key) } }
        var otherCount: Int { other.values.reduce(0, +) }
        var otherList: String { FolderScan.list(other) }

        /// 发给我们的记录（给开发看的，写英文）：只有个数、格式和读不出来的文件名，没有文件夹在哪
        var text: String {
            var lines = ["folder scan: \(place.isEmpty ? "?" : place), took \(String(format: "%.1f", seconds)) s (listing \(String(format: "%.1f", listing)) s)"]
            lines.append("access: folder \(resolved ? "found" : "NOT found"), granted \(granted ? "yes" : "no"), stale \(stale ? "yes" : "no")"
                         + (bookmark.map { ", bookmark for next launch: \($0)" } ?? ""))
            lines.append("seen: \(files) files, \(dirs) folders")
            lines.append("types: \(typeList.isEmpty ? "-" : typeList)")
            lines.append("songs on the phone: \(audio), still in the cloud: \(cloud)" + (cloud > 0 ? " (listed, fetched when played; \(unread) of them never read)" : ""))
            lines.append("read: \(albums) albums, \(tracks) tracks, \(unreadable) unreadable" + (failed.isEmpty ? "" : " (\(FolderScan.list(failed)))")
                         + (broken > 0 ? ", \(broken) of them under 4 kB" : ""))
            lines += examples.map { "  " + $0 }
            if let e = error { lines.append("error: \(e)") }
            return lines.joined(separator: "\n")
        }

        private static func list(_ t: [String: Int]) -> String {
            t.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(12)
                .map { "\($0.key.isEmpty ? "(none)" : $0.key) \($0.value)" }.joined(separator: ", ")
        }
    }

    private let lock = NSLock()
    private var scans: [Int64: FolderScan] = [:]
    private struct Access { var resolved: Bool; var stale: Bool; var granted: Bool; var bookmark: String? }
    private var access: [Int64: Access] = [:]
    private var busy: Set<Int64> = []                           // 正在扫的文件夹
    private var coverTried: Set<Int64> = []                     // 这次运行里已经试着取过封面的专辑
    private var index = Index()
    private var changes = 1
    private var have = Set<String>()                            // 下载好的：“曲库|专辑号”
    private var opened: [Int64: URL] = [:]                      // 已经打开访问权的文件夹
    private let thumbs: NSCache<NSString, NSData> = {           // 缩好的小封面
        let c = NSCache<NSString, NSData>()
        c.totalCostLimit = 48 << 20
        return c
    }()
    private let root: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("phone", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("dl"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("covers"), withIntermediateDirectories: true)
        // 下载的歌可以再下，不占 iCloud 备份
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        root = dir
        if let d = try? Data(contentsOf: root.appendingPathComponent("index.json")), let i = try? JSONDecoder().decode(Index.self, from: d) {
            index = i
        }
        have = Self.keys(index)
    }

    private static func keys(_ i: Index) -> Set<String> {
        // 边放边取的不算（连着电脑时，专辑墙和专辑页照旧可以点“下载到手机”把它下全）
        Set(i.albums.compactMap { a in a.kind == .downloaded && a.auto != true ? a.lib.flatMap { l in a.remoteId.map { jobKey(lib: l, remote: $0) } } : nil })
    }

    // ---------- 读 ----------

    var albums: [PhoneAlbum] { lock.lock(); defer { lock.unlock() }; return index.albums }
    /// 歌库改过几次（哪个线程都能问；界面用上面的 rev）
    var revision: Int { lock.lock(); defer { lock.unlock() }; return changes }
    var folders: [PhoneFolder] { lock.lock(); defer { lock.unlock() }; return index.folders }
    func scanReport(_ folder: Int64) -> FolderScan? { lock.lock(); defer { lock.unlock() }; return scans[folder] }
    func album(_ id: Int64) -> PhoneAlbum? { albums.first { $0.id == id } }

    /// 电脑上的这张专辑，手机里有没有（下载好的，或者边放边取、取了一部分的）
    func downloaded(lib: String?, remote: Int64) -> PhoneAlbum? {
        guard let lib = lib else { return nil }
        return albums.first { $0.kind == .downloaded && $0.lib == lib && $0.remoteId == remote }
    }

    static func jobKey(lib: String, remote: Int64) -> String { "\(lib)|\(remote)" }
    static func sendKey(_ album: Int64) -> String { "send|\(album)" }

    /// Store 连上、换了、断开播放器时告诉这里。front：走的是“一面墙”，墙上电脑的专辑号是负的
    func setComputer(_ lib: String?, front: Bool = false) {
        if computerFront != front { computerFront = front }
        if computerLib != lib { computerLib = lib }
    }
    private var computerFront = false

    /// 墙上的这张专辑是现在连着的那台电脑的，手机里也下载了一份
    func inPhone(_ album: Int64) -> Bool {
        if computerFront { return album < 0 && has(lib: computerLib, remote: -album) }
        return has(lib: computerLib, remote: album)
    }

    /// 电脑上的这张专辑在不在手机里（专辑墙上每张都要问，所以单独记了一份）
    func has(lib: String?, remote: Int64) -> Bool {
        guard let lib = lib else { return false }
        lock.lock(); defer { lock.unlock() }
        return have.contains(Self.jobKey(lib: lib, remote: remote))
    }

    /// 这首歌的文件在哪。文件夹里的歌要先拿到那个文件夹的访问权
    func fileURL(_ a: PhoneAlbum, _ t: PhoneTrack) -> URL? {
        switch a.kind {
        case .downloaded:
            return root.appendingPathComponent("dl/\(a.id)/\(t.file)")
        case .folder:
            guard let f = a.folder, let base = open(folder: f) else { return nil }
            return base.appendingPathComponent(t.file)
        }
    }

    /// 封面。size 是长边要多少像素：专辑墙上几百张小图，给整张 1200 的大图会把内存占满，所以按要的大小缩好再给
    func coverData(_ a: PhoneAlbum, size: Int = 0) -> Data? {
        guard a.hasCover else { return nil }
        let url = coverURL(a.id, a.kind)
        guard size > 0, size < 1200 else { return try? Data(contentsOf: url) }
        let key = "\(a.id)-\(a.coverRev)-\(size)" as NSString
        if let d = thumbs.object(forKey: key) { return d as Data }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: size]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
              let d = UIImage(cgImage: img).jpegData(compressionQuality: 0.85) else { return try? Data(contentsOf: url) }
        thumbs.setObject(d as NSData, forKey: key, cost: d.count)
        return d
    }

    private func coverURL(_ id: Int64, _ kind: PhoneAlbum.Kind) -> URL {
        kind == .downloaded ? root.appendingPathComponent("dl/\(id)/cover.jpg") : root.appendingPathComponent("covers/\(id).jpg")
    }

    // ---------- 声音 ----------

    /// 一首歌的声音在缓存里叫什么：曲目号加指纹，文件换过（指纹变了）就重新解
    static func pcmKey(_ t: PhoneTrack) -> String {
        guard let from = t.start else { return "\(t.id)|\(t.key)" }
        return "\(t.id)|\(t.key)|\(from)-\(t.end ?? -1)"         // 切出来的一首：切法变了也重新解
    }

    /// 这首歌从第 frame 帧起的 count 帧，44.1 kHz / 16 位 / 立体声（PhonePCM.swift）
    func pcm(key: String, from frame: Int, count: Int) throws -> [UInt8] {
        try PhonePCM.shared.read(key: key, source: {
            guard let id = Int64(key.prefix { $0 != "|" }), let a = self.album(id / 1000), a.tracks.indices.contains(Int(id % 1000)) else { throw PhonePCMError.unreadable }
            let t = a.tracks[Int(id % 1000)]
            guard let u = self.fileURL(a, t) else { throw PhonePCMError.unreadable }
            guard t.known else { throw PhonePCMError.cloud }
            // 下载的那份是电脑转好的 44.1 kHz / 16 位，track 里记的格式是原文件的
            // prepare：真要解这首的时候（缓存里没有现成的），内容要是被系统收回云上了，先取回来
            return PhonePCM.Source(url: u, frames: t.frames, sha: a.kind == .downloaded ? t.sha : nil, bits: a.kind == .downloaded ? 16 : t.bits,
                                   cut: t.start.map { (start: $0, end: t.end) },
                                   prepare: a.kind == .folder ? {
                                       PhoneLibrary.counting(1)
                                       defer { PhoneLibrary.counting(-1) }
                                       try PhoneLibrary.fetch(u)
                                   } : nil)
        }, from: frame, count: count)
    }

    // ---------- 还在云上的歌：放到的时候再取 ----------

    #if DEBUG
    /// 自检用：假装这些文件的内容还在云上（完整路径 → 假装下载它要几秒）。fetch 等够了把它从这里拿掉，就算“下载好了”
    private static var pretendCloud: [String: Double] = [:]
    static var pretendOffline = false           // 假装没有网：取不下来
    private static let pretendLock = NSLock()
    /// seconds：nil = 不再假装（文件“在手机上”了）
    static func pretend(cloud path: String, seconds: Double?) {
        pretendLock.lock()
        pretendCloud[path] = seconds
        pretendLock.unlock()
    }
    private static func pretended(_ u: URL) -> Double? {
        pretendLock.lock()
        defer { pretendLock.unlock() }
        return pretendCloud[u.path]
    }
    #endif

    /// 这个文件的内容要是还在云上，现在把它取下来，一直等到取完。取不下来（没有网、等了很久没动静）就报错。
    /// 会等很久，别在主线程、也别在 async 函数里直接叫（用 fetched）
    static func fetch(_ u: URL) throws {
        #if DEBUG
        if let seconds = pretended(u) {
            // 两处同时要同一个文件：先来的“下载”完了，后来的也就有了
            let end = Date().addingTimeInterval(seconds)
            while pretended(u) != nil, Date() < end { Thread.sleep(forTimeInterval: 0.1) }
            if pretendOffline { throw PhonePCMError.cloud }
            pretend(cloud: u.path, seconds: nil)
            return
        }
        #endif
        func here() -> Bool { FileManager.default.fileExists(atPath: u.path) && !notDownloaded(URL(fileURLWithPath: u.path), cloud: true) }
        if here() { return }
        // iCloud：直接请它下载。别家的云盘：按规矩“协调着读”一下，系统会让那家把文件送来
        try? FileManager.default.startDownloadingUbiquitousItem(at: u)
        let asked = Asked()
        DispatchQueue.global(qos: .userInitiated).async {
            var e: NSError?
            NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &e) { _ in }
            asked.finish(failed: e != nil)
        }
        let started = Date()
        var idle = Date()               // 上一次看到它还在动是什么时候
        while true {
            if here() { return }
            Thread.sleep(forTimeInterval: 0.5)
            let v = try? URL(fileURLWithPath: u.path).resourceValues(forKeys: [.ubiquitousItemIsDownloadingKey, .ubiquitousItemDownloadingErrorKey])
            if v?.ubiquitousItemDownloadingError != nil { throw PhonePCMError.cloud }
            let (done, failed) = asked.state
            if done, failed, !here() { throw PhonePCMError.cloud }
            // iCloud 自己说“正在下载”；别家的云盘没有这个说法，那边还没答复就算它还在送
            if v?.ubiquitousItemIsDownloading == true || (v?.ubiquitousItemIsDownloading == nil && !done) { idle = Date() }
            // 一分半钟没见它在动，或者一共等了半小时：算取不下来
            if Date().timeIntervalSince(idle) > 90 || Date().timeIntervalSince(started) > 1800 { throw PhonePCMError.cloud }
        }
    }

    /// “协调着读”那一下答复了没有、成没成
    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false, failed = false
        func finish(failed f: Bool) { lock.lock(); done = true; failed = f; lock.unlock() }
        var state: (Bool, Bool) { lock.lock(); defer { lock.unlock() }; return (done, failed) }
    }

    /// 转盘正等着的那首歌，这会儿是不是正在从云上取回来（界面上好说一句“正在从云上下载这首歌…”）
    static var fetching: Int { countLock.lock(); defer { countLock.unlock() }; return count }
    private static let countLock = NSLock()
    private static var count = 0
    private static func counting(_ d: Int) { countLock.lock(); count += d; countLock.unlock() }

    /// fetch 的 async 版：等的时候不占着 Swift 自己那几条线程
    static func fetched(_ u: URL) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do { try fetch(u); c.resume() } catch { c.resume(throwing: error) }
            }
        }
    }

    /// 专辑的第 k 首内容还在云上：取下来；没读过的读出长度和标签，记进歌库，返回读好的。
    /// 在手机上的原样返回。位置不动：编号是按位置来的，放着的时候不能变
    func resolve(album id: Int64, track k: Int) async throws -> PhoneTrack {
        guard let a = album(id), a.tracks.indices.contains(k) else { throw PhonePCMError.unreadable }
        let t = a.tracks[k]
        if t.known, t.cloud != true { return t }
        if a.kind == .downloaded { return try await pull(album: a, track: k) }
        guard let f = a.folder, let u = fileURL(a, t) else { throw PhonePCMError.unreadable }
        try await PhoneLibrary.fetched(u)
        let values = try? URL(fileURLWithPath: u.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let key = "f\(f)/\(t.file)|\(Int64(values?.fileSize ?? 0))|\(Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0))"
        // 读过的歌被系统收回云上、现在取回来了，文件也没变：只把“在云上”的记号去掉
        if t.known, t.key == key {
            var back = t
            change { i in
                guard let ai = i.albums.firstIndex(where: { $0.id == id }), i.albums[ai].tracks.indices.contains(k), i.albums[ai].tracks[k].file == t.file else { return }
                i.albums[ai].tracks[k].cloud = nil
                i.albums[ai].credits = nil
                back = i.albums[ai].tracks[k]
            }
            readCredits()
            return back
        }
        guard let m = await AudioTags.read(u, picture: !a.hasCover) else { throw PhonePCMError.unreadable }
        let frames = m.sampleRate == 44100 ? Int(m.samples) : Int((Double(m.samples) * 44100 / Double(max(1, m.sampleRate))).rounded(.toNearestOrEven))
        guard frames > 0 else { throw PhonePCMError.unreadable }
        // 整轨文件切出来的一首：文件取下来了，这个文件的每一首的长度就都知道了。CUE 和文件对不上的放不了
        // （下次扫描时它会按一整个文件列出来）
        var lengths: [Int: Int] = [k: frames]
        if t.start != nil {
            let mine = a.tracks.indices.filter { a.tracks[$0].file == t.file && a.tracks[$0].start != nil }
            guard let n = PhoneLibrary.lengths(mine.map { Cut(number: 0, start: a.tracks[$0].start ?? 0, end: a.tracks[$0].end) }, rate: m.sampleRate, samples: Int(m.samples)) else {
                throw PhonePCMError.unreadable
            }
            lengths = Dictionary(uniqueKeysWithValues: zip(mine, n))
        }
        var cover = false
        if !a.hasCover, let d = m.picture, let img = UIImage(data: d), let jpg = img.scaledJPEG(maxSide: 1200) {
            cover = (try? jpg.write(to: coverURL(id, .folder), options: .atomic)) != nil
        }
        var out = t
        let folderName = folders.first { $0.id == f }?.name ?? ""
        change { i in
            guard let ai = i.albums.firstIndex(where: { $0.id == id }), i.albums[ai].tracks.indices.contains(k), i.albums[ai].tracks[k].file == t.file else { return }
            // 专辑名还是目录名（前面读过的歌都没带专辑名）：这首的标签里有就换上
            let unnamed = i.albums[ai].title == PhoneLibrary.dirTitle(i.albums[ai].path ?? "", folder: folderName)
            for (j, length) in lengths where i.albums[ai].tracks.indices.contains(j) && i.albums[ai].tracks[j].file == t.file {
                var n = i.albums[ai].tracks[j]
                n.frames = length
                n.key = key
                n.sampleRate = m.sampleRate
                n.bits = m.bits
                n.lossy = m.lossy
                n.cloud = nil
                // 切出来的一首，歌名是 CUE 里的；文件自己的标签说的是整张专辑
                if n.start == nil {
                    if let s = m.title, !s.isEmpty { n.title = s }
                    if let s = m.artist, !s.isEmpty { n.artist = s }
                }
                i.albums[ai].tracks[j] = n
            }
            let n = i.albums[ai].tracks[k]
            if unnamed, let s = m.album, !s.isEmpty { i.albums[ai].title = s }
            if let s = m.albumArtist ?? m.artist, !s.isEmpty, i.albums[ai].artist.isEmpty { i.albums[ai].artist = s }
            if let s = m.year, !s.isEmpty, i.albums[ai].year.isEmpty { i.albums[ai].year = s }
            if let s = m.genre, i.albums[ai].genre == nil { i.albums[ai].genre = s }
            if cover, !i.albums[ai].hasCover {
                i.albums[ai].hasCover = true
                i.albums[ai].coverRev += 1
                i.albums[ai].coverSource = "tag"
            }
            i.albums[ai].credits = nil
            out = n
        }
        guard out.known else { throw PhonePCMError.unreadable }
        if let now = album(id), !now.hasCover, now.tracks.allSatisfy({ $0.known }) { findCovers() }
        readCredits()
        return out
    }

    // ---------- 没有封面的专辑：去 MIAOW 识别找一张 ----------

    /// “手机里的歌”里的开关（默认开）
    static var findsCovers: Bool {
        get { UserDefaults.standard.object(forKey: "findCovers") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "findCovers") }
    }
    private var looking = false
    private var largerTried: Set<Int64> = []                    // 这次运行里已经要过大图的专辑

    /// 现在可不可以去问 MIAOW 识别：开关开着；自检、截图的时候不去问真的服务器（要测这一段时给一个假的：-coverServer）
    private func mayAsk() -> Bool {
        #if canImport(MiaowDirect)
        #if DEBUG
        let d = UserDefaults.standard
        if let fake = d.string(forKey: "coverServer") { CoverLookup.server = fake }
        else if d.string(forKey: "phoneSelfTest") != nil || d.string(forKey: "shotDirect") != nil || d.bool(forKey: "shotPhoneLibrary") { return false }
        #endif
        CoverLookup.client = "MIAOW-iOS/" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0")
        return PhoneLibrary.findsCovers
        #else
        return false
        #endif
    }
    private var lookAgain = false                               // 正找着的时候又有人叫找（又扫完了一个文件夹）：这一轮完了从头再来一轮
    private func startLooking() -> Bool { lock.lock(); defer { lock.unlock() }; if looking { lookAgain = true; return false }; looking = true; return true }
    /// 这一轮完了。true = 中间又有人叫过，要再来一轮
    private func doneLooking() -> Bool { lock.lock(); defer { lock.unlock() }; if lookAgain { lookAgain = false; return true }; looking = false; return false }
    private var askedAgain: Bool { lock.lock(); defer { lock.unlock() }; return lookAgain }
    private func firstLarger(_ id: Int64) -> Bool { lock.lock(); defer { lock.unlock() }; return largerTried.insert(id).inserted }

    /// 文件夹里的专辑的封面，先后是：MIAOW 识别认出来的，歌里带的，专辑目录里的图片。分两步做。
    /// 第一步（ownCovers）：还没有封面、目录里有图片的（图片多半还在云上），先把它自己的图片取下来用上，墙上不空着。
    /// 第二步：按每首歌的长度、专辑名和艺人去 MIAOW 识别问。认出来的换上它给的封面；认不出来、连不上的，现成的封面不动。
    /// 只问、不传任何东西上去。一次一张，一秒一张；问过了说没有的 30 天内不再问；连不上、那边忙就先停，
    /// 下次扫描或者打开 App 再接着问。每首歌的长度都知道了才问（还在云上没读过的专辑先用现成的）。
    /// “自动找封面和资料”关着时只做第一步。
    /// 认出来的专辑，接着问它是谁作的曲、谁指挥、谁演奏、哪家出版的（askCredits）：也是一次一张、每张只问一次
    func findCovers() {
        guard startLooking() else { return }
        Task.detached(priority: .utility) { [self] in
            repeat { await coverPass() } while doneLooking()
        }
    }

    private func coverPass() async {
        await ownCovers()
        #if canImport(MiaowDirect)
        // 一张专辑问一次、取一张图片，几百张专辑加起来有几十兆：只在 Wi-Fi 上做，不花手机流量（下次扫描、打开 App 再接着问）
        guard mayAsk() else { return }
        #if DEBUG
        let testing = UserDefaults.standard.string(forKey: "coverServer") != nil            // 自检问的是电脑上的假服务，不管走的什么网
        #else
        let testing = false
        #endif
        let wifi = await PhoneLibrary.onWiFi()
        guard wifi || testing else { return }
        var tried: Set<Int64> = []
        while PhoneLibrary.findsCovers, !askedAgain {
            let now = Int64(Date().timeIntervalSince1970)
            guard let a = albums.first(where: { a in
                guard a.kind == .folder, !tried.contains(a.id), !a.tracks.isEmpty, a.tracks.allSatisfy({ $0.known }) else { return false }
                guard let asked = a.coverAsked else { return true }
                // 问过了：已经用着它给的封面的不再问（老版本没记来源：问过又有封面的就是）；说没有的 30 天后再问
                if a.coverSource == "id" || a.coverSource == "pc" || (a.coverSource == nil && a.hasCover) { return false }
                return now - asked > 30 * 86400
            }) else { break }
            tried.insert(a.id)
            let ask = CoverLookup.Album(title: a.title, artist: a.artist, frames: a.tracks.map { $0.frames },
                                        exact: a.tracks.allSatisfy { $0.sampleRate == 44100 })
            var got = false
            var small: String?
            let both = await CoverLookup.findBoth(ask)
            switch both.answer {
            case let .found(image, release, how, larger):
                // 专辑自己有封面的，只有凭每首歌的长度认出来才换；光凭名字对上的可能是另一个版本，不拿它盖掉自己的
                if let mine = album(a.id), mine.hasCover, how != "lengths" || mine.coverSource == "pc" {
                    // 电脑里也有这张、封面是照电脑的：电脑是曲库的家，它那张说了算
                    DirectLog.add(mine.coverSource == "pc" ? "cover found, but the album has the computer's: kept" : "cover found by \(how) only: the album keeps its own")
                } else if let img = UIImage(data: image), let jpg = img.scaledJPEG(maxSide: 1200), (try? jpg.write(to: coverURL(a.id, .folder), options: .atomic)) != nil {
                    got = true
                    if larger { small = release }
                    DirectLog.add("cover found by \(how) (\(release))")
                }
            case .none:
                break
            case let .later(why):
                // 认出来了，但这一次图片给不出来：这张下次再问，接着问别的
                DirectLog.add("cover not handed out this time: \(why)")
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                continue
            case let .failed(why):
                DirectLog.add("cover lookup put off: \(why)")
                return
            }
            change { i in
                guard let k = i.albums.firstIndex(where: { $0.id == a.id }) else { return }
                i.albums[k].coverAsked = now
                if got {                    // 认出来的封面最优先：原来用着歌里带的、目录里的，也换成它
                    i.albums[k].hasCover = true
                    i.albums[k].coverRev += 1
                    i.albums[k].coverRelease = small
                    i.albums[k].coverSource = "id"
                }
                // 没认出是哪张唱片：演职员也就没处问，记下问过了
                if both.known == nil { i.albums[k].lookAsked = now }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            // 认出来了：顺着问它是谁作的曲、谁指挥、谁演奏、哪家出版的（电脑里也有的那些照电脑的，不问）
            if let known = both.known, album(a.id)?.twin == nil {
                guard await askCredits(a, known: (known.id, known.discs, known.tracks)) else { return }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        // 封面早先问过的（老版本问的、已经有封面的）：演职员还没问过的补问一次
        var seen: Set<Int64> = []
        while PhoneLibrary.findsCovers, !askedAgain {
            let now = Int64(Date().timeIntervalSince1970)
            guard let a = albums.first(where: { a in
                guard a.kind == .folder, a.twin == nil, !seen.contains(a.id), !a.tracks.isEmpty, a.tracks.allSatisfy({ $0.known }) else { return false }
                guard let asked = a.lookAsked else { return true }
                return a.looked == nil && now - asked > 30 * 86400
            }) else { break }
            seen.insert(a.id)
            guard await askCredits(a, known: nil) else { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        #endif
    }

    #if canImport(MiaowDirect)
    /// 这张专辑是谁作的曲、谁指挥、谁演奏、哪家出版的：去 MIAOW 识别问（“分类”那一栏用；歌里自己写了的以歌里的为准）。
    /// known 是认出来的唱片（唱片号、它有几碟、几首）；没给就先去认一次（只问、不取图）。只问、不传任何东西上去；
    /// 问过了说没有的 30 天内不再问。几十碟的大套装只问得到出版社（带着演职员的回答有好几兆，服务器也吃力）。
    /// 回 false = 那边忙、连不上：这一轮先停
    private func askCredits(_ a: PhoneAlbum, known: (id: String, discs: Int, tracks: Int)?) async -> Bool {
        let ask = CoverLookup.Album(title: a.title, artist: a.artist, frames: a.tracks.map { $0.frames },
                                    exact: a.tracks.allSatisfy { $0.sampleRate == 44100 })
        var found = known
        if found == nil {
            switch await CoverLookup.recognise(ask) {
            case let .release(id, _, discs, tracks): found = (id, discs, tracks)
            case .none: break
            case let .failed(why):
                DirectLog.add("credits lookup put off: \(why)")
                return false
            }
            if found != nil { try? await Task.sleep(nanoseconds: 1_000_000_000) }
        }
        let release = found?.id
        var looked: AlbumTags?
        if let r = release {
            switch await CoverLookup.credits(release: r, album: ask, discs: found?.discs ?? 0, tracks: found?.tracks ?? 0) {
            case let .found(c):
                func list(_ l: [String]) -> [String]? { l.isEmpty ? nil : l }
                looked = AlbumTags(id: a.id, composers: list(c.composers), conductors: list(c.conductors), performers: list(c.performers), labels: list(c.labels))
                DirectLog.add("credits found (\(r)): \(c.composers.count) composers, \(c.conductors.count) conductors, \(c.performers.count) performers, \(c.labels.count) labels")
            case .none: break
            case let .failed(why):
                DirectLog.add("credits lookup put off: \(why)")
                return false
            }
        }
        let now = Int64(Date().timeIntervalSince1970)
        change { i in
            guard let k = i.albums.firstIndex(where: { $0.id == a.id }) else { return }
            i.albums[k].release = release
            i.albums[k].looked = looked
            i.albums[k].lookAsked = now
        }
        return true
    }
    #endif

    /// 现在是不是连着 Wi-Fi（或者网线），不是手机流量、不是别人的热点
    static func onWiFi() async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            let m = NWPathMonitor()
            let once = Once()
            m.pathUpdateHandler = { p in
                guard once.first() else { return }
                m.cancel()
                c.resume(returning: p.status == .satisfied && !p.isExpensive && !p.isConstrained)
            }
            m.start(queue: DispatchQueue.global(qos: .utility))
        }
    }
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func first() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }

    /// 还没有封面、专辑目录里有图片的（图片多半还在云上，扫描时没去读）：一张一张取下来用上。
    /// 只取图片，不取歌；不经过 MIAOW 识别，所以不看“自动找封面”那个开关。
    /// 哪张取不下来就先跳过；连着三张都取不下来（多半是没有网）这一轮就停
    private func ownCovers() async {
        var tried: Set<Int64> = []
        var failed = 0
        while failed < 3 {
            let next = albums.first { a in
                guard a.kind == .folder, a.folder != nil, !tried.contains(a.id) else { return false }
                return !a.hasCover && a.dirPicture != ""
            }
            guard let a = next else { return }
            tried.insert(a.id)
            if let used = await ownCover(a) {
                if used { failed = 0 }
            } else {
                failed += 1
            }
        }
    }

    /// 还没有封面的专辑，目录里自己的封面图片（多半还在云上）：取下来用上。
    /// true = 用上了；false = 目录里没有能用的图片（或者这会儿已经有封面了）；nil = 有，但现在取不下来
    private func ownCover(_ a: PhoneAlbum) async -> Bool? {
        guard let f = a.folder, let base = open(folder: f) else { return false }
        let dir = (a.path ?? "").isEmpty ? base : base.appendingPathComponent(a.path ?? "")
        func note(_ name: String?) {
            change { i in
                guard let ai = i.albums.firstIndex(where: { $0.id == a.id }) else { return }
                i.albums[ai].dirPicture = name
            }
        }
        var name = a.dirPicture
        if name == nil {
            // 老版本扫的专辑：目录里有没有图片还没看过
            guard let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return false }
            name = PhoneLibrary.bestPicture(list)?.lastPathComponent ?? ""
            note(name)
        }
        guard let n = name, !n.isEmpty else { return false }
        let best = dir.appendingPathComponent(n)
        let placeholder = dir.appendingPathComponent("." + n + ".icloud")       // 老式的 iCloud 占位文件
        let fm = FileManager.default
        if !fm.fileExists(atPath: best.path) {
            // 图片不在了（改名、删掉了）：下次再看一遍目录
            guard fm.fileExists(atPath: placeholder.path) else { note(nil); return false }
            try? fm.startDownloadingUbiquitousItem(at: placeholder)
        }
        guard (try? await PhoneLibrary.fetched(best)) != nil else { return nil }
        guard let d = try? Data(contentsOf: best), let img = UIImage(data: d), let jpg = img.scaledJPEG(maxSide: 1200) else {
            note("")            // 取下来了，却不是一张能用的图片：不再来取它
            return false
        }
        // 等它下载的这一会儿，封面可能已经从别处来了（MIAOW 识别认出来了、读到了歌里带的）：那两样都在它前面，不换
        guard album(a.id)?.hasCover == false, (try? jpg.write(to: coverURL(a.id, .folder), options: .atomic)) != nil else { return false }
        change { i in
            guard let ai = i.albums.firstIndex(where: { $0.id == a.id }), !i.albums[ai].hasCover else { return }
            i.albums[ai].hasCover = true
            i.albums[ai].coverRev += 1
            i.albums[ai].coverSource = "dir"
        }
        return true
    }

    /// 目录里的图片，哪一张当封面。名字就叫 cover / folder / front / album 的最优先；名字最后一段是 cover、front、
    /// 或者带“封面”“正面”的其次；别的按名字排第一张（01.jpg、A.jpg）。封底、碟面、内页这些不当封面：
    /// 只有它们的时候算没有（歌里带的、MIAOW 识别给的都比它们对）。
    /// 只看名字的最后一段：专辑名里本来就可能有 CD、Back 这样的词（“BSCD-COVER.jpg”“Get Back-cover.jpg”）
    static func bestPicture(_ list: [URL]) -> URL? {
        var best: (rank: Int, url: URL)?
        let sorted = list.compactMap { u -> URL? in
            // 老式的 iCloud 占位文件 “.cover.jpg.icloud”：图片还在云上，当它在
            let name = u.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") { return u.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(7))) }
            return name.hasPrefix(".") ? nil : u
        }.filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for u in sorted {
            let r = pictureRank(u.deletingPathExtension().lastPathComponent)
            if r < 9, r < (best?.rank ?? 9) { best = (r, u) }
        }
        return best?.url
    }

    /// 0 = 就叫 cover 这类名字，1 = 看名字是封面，5 = 看不出来，7 = 看不出来、而且是另一张的副本，9 = 封底、碟面这些（不用）
    static func pictureRank(_ base: String) -> Int {
        var name = base.lowercased()
        // “Folder.jpg.jpg”“11.webp.jpg”：多带的那个扩展名不算名字
        while ["jpg", "jpeg", "png", "webp"].contains((name as NSString).pathExtension) { name = (name as NSString).deletingPathExtension }
        if imageNames.contains(name) { return 0 }
        if ["封底", "背面", "碟面", "盘面", "内页", "侧面", "侧标"].contains(where: { name.contains($0) }) { return 9 }     // 不翻译
        if ["封面", "正面", "盒面"].contains(where: { name.contains($0) }) { return 1 }     // 不翻译
        // 拆成一段一段：连着的英文字母算一段，数字、汉字各算各的（“穆特卡门幻想曲BACK”的最后一段是 back，“cover1”是 cover）
        var words: [String] = []
        var kind = 0
        for c in name {
            let k = c.isASCII && c.isLetter ? 1 : c.isNumber ? 2 : c.isLetter ? 3 : 0
            if k == 0 { kind = 0; continue }
            if k == kind, !words.isEmpty { words[words.count - 1].append(c) } else { words.append(String(c)) }
            kind = k
        }
        // 后面的编号不算：cover1、back 2
        while let w = words.last, w.allSatisfy({ $0.isNumber }) { words.removeLast() }
        let last = words.last ?? ""
        if ["back", "rear", "backcover", "rearcover", "inlay", "tray", "booklet", "inside", "disc", "disk", "cd", "dvd", "label", "matrix", "spine", "obi"].contains(last) { return 9 }
        // “Back Cover”“back_cover”是封底；“Get Back-cover”是专辑《Get Back》的封面（横线前面是专辑名）
        if last == "cover", words.count >= 2, ["back", "rear", "inside", "inner", "tray"].contains(words[words.count - 2]) {
            if words.count == 2 || name.range(of: #"(back|rear|inside|inner|tray)[ _]?cover[ _0-9]*$"#, options: .regularExpression) != nil { return 9 }
        }
        if ["cover", "front", "folder", "album"].contains(last) { return 1 }
        // “ml_001 - 副本.jpg”“cover copy.jpg”：有原件就用原件
        if last == "copy" || name.contains("副本") || name.contains("拷贝") { return 7 }     // 不翻译
        return 5
    }

    /// 封面是 MIAOW 识别给的小图：点开这张专辑时再要一张大的（那边要现去取，可能要等上一分钟）。
    /// 要到了换上；那边说没有大的就不再要；这次要不到，小的留着，下次打开 App 再要
    private func largerCover(_ a: PhoneAlbum) async {
        #if canImport(MiaowDirect)
        guard let release = a.coverRelease, mayAsk() else { return }
        var jpg: Data?
        switch await CoverLookup.larger(release: release) {
        case let .picture(d):
            jpg = UIImage(data: d)?.scaledJPEG(maxSide: 1200)
            if jpg == nil { return }
        case .none: break
        case .notNow: return
        }
        change { i in
            guard let k = i.albums.firstIndex(where: { $0.id == a.id }), i.albums[k].coverRelease == release else { return }
            i.albums[k].coverRelease = nil
            if let jpg = jpg, (try? jpg.write(to: coverURL(a.id, .folder), options: .atomic)) != nil { i.albums[k].coverRev += 1 }
        }
        #endif
    }

    /// 打开一张专辑时。还没有封面、目录里有图片的（多半还在云上）：把这一张取下来。
    /// 封面是 MIAOW 识别给的小图的：再要一张大的。每张专辑每次运行各只试一回
    func wantCover(_ id: Int64) {
        guard let a = album(id), a.kind == .folder, a.folder != nil else { return }
        let own = !a.hasCover && a.dirPicture != ""
        guard own || (a.hasCover && a.coverRelease != nil) else { return }
        lock.lock()
        let first = own ? coverTried.insert(id).inserted : true
        lock.unlock()
        guard first else { return }
        Task.detached(priority: .utility) {
            if own, await self.ownCover(a) == true { return }
            guard let now = self.album(id), now.hasCover, now.coverRelease != nil else { return }
            if self.firstLarger(id) { await self.largerCover(now) }
        }
    }

    // ---------- 电脑里也有的专辑：记下电脑怎么写它 ----------

    /// 手机直连、电脑也在的时候，认出了哪些专辑两边都有（PhonePlayer.twins）：把电脑那边的名字、归类用的字段记到专辑上，
    /// 电脑关着也照这样摆。lib 这台电脑上已经对不上的（那边删了、文件数变了）就忘掉；别的电脑记下的不动。
    /// tags 没给（1.8.0 的电脑不说这些）就不动原来记的。forget = false：只记不忘（电脑的清单还没到齐）
    func remember(twins: [Int64: PhoneTwin], tags: [Int64: AlbumTags], lib s: String, forget: Bool) {
        func differs(_ a: PhoneAlbum) -> Bool {
            if let t = twins[a.id] { return a.twin != t || (tags[a.id] != nil && a.tags != tags[a.id]) }
            return forget && a.twin?.lib == s
        }
        guard albums.contains(where: { $0.kind == .folder && differs($0) }) else { return }
        change { i in
            for k in i.albums.indices where i.albums[k].kind == .folder {
                let id = i.albums[k].id
                if let t = twins[id] {
                    i.albums[k].twin = t
                    if let g = tags[id] { i.albums[k].tags = g }
                } else if forget, i.albums[k].twin?.lib == s {
                    i.albums[k].twin = nil
                    i.albums[k].tags = nil
                }
            }
        }
    }

    /// 手机这份自己没有封面，电脑那张有：存一份下来（电脑关着也在）；rev 是电脑那张封面的版本，那边换了封面就再存一次。
    /// 手机这份有自己的封面（歌里带的、目录里的、MIAOW 识别给的）就不动
    func keepTwinCover(_ id: Int64, _ data: Data, rev: String) {
        func wanted(_ a: PhoneAlbum) -> Bool { a.kind == .folder && (!a.hasCover || a.coverSource == "pc") }
        guard let a = album(id), wanted(a), let jpg = UIImage(data: data)?.scaledJPEG(maxSide: 1200) else { return }
        change { i in
            guard let k = i.albums.firstIndex(where: { $0.id == id }), wanted(i.albums[k]),
                  (try? jpg.write(to: coverURL(id, .folder), options: .atomic)) != nil else { return }
            i.albums[k].hasCover = true
            i.albums[k].coverRev += 1
            i.albums[k].coverSource = "pc"
            i.albums[k].pcCover = rev
        }
    }

    #if DEBUG
    /// 自检用：把记下的“电脑怎么写它”都忘掉，照电脑那张存下来的封面也去掉（每一轮自检都从头来）
    func selfTestForgetTwins() {
        change { i in
            for k in i.albums.indices where i.albums[k].kind == .folder {
                i.albums[k].twin = nil
                i.albums[k].tags = nil
                guard i.albums[k].coverSource == "pc" else { continue }
                try? FileManager.default.removeItem(at: coverURL(i.albums[k].id, .folder))
                i.albums[k].hasCover = false
                i.albums[k].coverSource = nil
                i.albums[k].pcCover = nil
                i.albums[k].coverRev += 1
            }
        }
    }
    #endif

    // ---------- 手机文件夹里的专辑：读歌里写的作曲、指挥、乐团、出版社 ----------

    private var reading = false
    private var readAgain = false
    private func startReading() -> Bool { lock.lock(); defer { lock.unlock() }; if reading { readAgain = true; return false }; reading = true; return true }
    private func doneReading() -> Bool { lock.lock(); defer { lock.unlock() }; if readAgain { readAgain = false; return true }; reading = false; return false }

    /// “分类”那一栏要用的：每张专辑读一遍（歌重新读过就再读一遍）。在后台慢慢读；歌还在云上的不去碰，
    /// 等放到它、取下来了再读。和电脑版一样：乐团只认 ENSEMBLE / ORCHESTRA，不认写法很杂的 PERFORMER
    func readCredits() {
        guard startReading() else { return }
        Task.detached(priority: .utility) { [self] in
            repeat { await creditsPass() } while doneReading()
        }
    }

    private func creditsPass() async {
        var found: [Int64: AlbumTags] = [:]
        var done = Set<Int64>()
        func flush() {
            guard !done.isEmpty else { return }
            let got = found, ids = done
            found = [:]
            done = []
            change { i in
                for k in i.albums.indices where ids.contains(i.albums[k].id) {
                    i.albums[k].own = got[i.albums[k].id]
                    i.albums[k].credits = 1
                }
            }
        }
        for a in albums where a.kind == .folder && a.credits == nil {
            var names: [[String]] = [[], [], [], []]
            func add(_ k: Int, _ l: [String]) { for n in l where !names[k].contains(n) { names[k].append(n) } }
            var seen = Set<String>()
            for t in a.tracks where t.cloud != true && seen.insert(t.file).inserted {
                guard let u = fileURL(a, t), FileManager.default.fileExists(atPath: u.path), !PhoneLibrary.notDownloaded(u, cloud: true),
                      let m = await AudioTags.read(u, picture: false) else { continue }
                add(0, m.composers); add(1, m.conductors); add(2, m.ensembles); add(3, m.labels)
            }
            func list(_ k: Int) -> [String]? { names[k].isEmpty ? nil : names[k] }
            if !names.allSatisfy({ $0.isEmpty }) {
                found[a.id] = AlbumTags(id: a.id, composers: list(0), conductors: list(1), performers: list(2), labels: list(3))
            }
            done.insert(a.id)
            if done.count >= 40 { flush() }
        }
        flush()
    }

    /// 下载的歌一共占了多少
    var bytesDownloaded: Int64 { albums.filter { $0.kind == .downloaded && $0.auto != true }.reduce(0) { $0 + $1.bytes } }
    /// 边放边取的歌一共占了多少
    var bytesBorrowed: Int64 { albums.filter { $0.kind == .downloaded && $0.auto == true }.reduce(0) { $0 + $1.bytes } }

    // ---------- 改 ----------

    private func change(_ f: (inout Index) -> Void) {
        lock.lock()
        f(&index)
        have = Self.keys(index)
        changes += 1
        let data = try? JSONEncoder().encode(index)
        lock.unlock()
        try? data?.write(to: root.appendingPathComponent("index.json"), options: .atomic)
        DispatchQueue.main.async { self.rev += 1 }
    }

    private func setJob(_ key: String, _ j: Job?) {
        DispatchQueue.main.async { self.jobs[key] = j }
    }

    /// 从手机移除：只删手机上下载的这一份
    func remove(album id: Int64) {
        guard let a = album(id), a.kind == .downloaded else { return }
        try? FileManager.default.removeItem(at: root.appendingPathComponent("dl/\(id)"))
        change { $0.albums.removeAll { $0.id == id } }
    }

    // ---------- 从电脑下载 ----------

    private struct OfflineTrack: Decodable {
        var id: Int64
        var title: String?
        var artist: String?
        var trackNo: Int?
        var discNo: Int?
        var format: String?
        var sampleRate: Int?
        var bits: Int?
        var key: String?
        var ready: Bool?
        var frames: Int?
        var bytes: Int64?
        var sha: String?
        var error: String?
        var durationS: Double?
    }

    private struct OfflineAlbum: Decodable {
        var id: Int64
        var title: String?
        var artist: String?
        var year: String?
        var genre: String?
        var label: String?
        var cover: String?
        var tags: AlbumTags?        // 1.8.1 起有：和 /v1/albums/tags 里的一项一样
        var tracks: [OfflineTrack]
    }

    /// 把电脑上的一张专辑下载到手机：电脑一首一首备好（转成 44.1 kHz / 16 位的 FLAC），手机一首一首取。
    /// App 要留在前台；中途断了，再点一次接着下（已经下好的不重下）
    func download(remote: Int64, lib: String, title: String, api: API) async {
        let key = PhoneLibrary.jobKey(lib: lib, remote: remote)
        if await MainActor.run(body: { jobs[key] != nil && jobs[key]?.error == nil }) { return }
        setJob(key, Job(title: title))
        await MainActor.run { UIApplication.shared.isIdleTimerDisabled = true }
        defer { Task { @MainActor in if self.jobs.values.allSatisfy({ $0.error != nil }) { UIApplication.shared.isIdleTimerDisabled = false } } }
        do {
            var m: OfflineAlbum = try await api.post("/v1/offline/prepare", ["album": remote])
            let old = downloaded(lib: lib, remote: remote)
            let id = old?.id ?? newId()
            let dir = root.appendingPathComponent("dl/\(id)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var tracks: [PhoneTrack] = []
            var bytes: Int64 = 0
            var skipped: String?
            for (n, t) in m.tracks.enumerated() {
                setJob(key, Job(title: title, done: n, total: m.tracks.count))
                let name = "\(t.id).flac"
                let dest = dir.appendingPathComponent(name)
                // 这首手机里已经有、而且还是最新的（指纹一样）：不重下
                if let o = old?.tracks.first(where: { $0.file == name }), o.key == t.key, FileManager.default.fileExists(atPath: dest.path) {
                    tracks.append(o)
                    bytes += Self.size(dest)
                    continue
                }
                do { try await fetch(api.url("/v1/offline/track", ["id": String(t.id)]), to: dest, session: api.session) } catch let e as APIError {
                    skipped = e.message       // 源文件不在了、读不出来：跳过这一首，别的照下
                    continue
                }
                // 帧数、SHA 要电脑转完才有：下完再问一次清单
                m = try await api.get("/v1/offline/album", ["id": String(remote)])
                guard let r = m.tracks.first(where: { $0.id == t.id }), let frames = r.frames, frames > 0 else {
                    skipped = L("电脑没有给出这首歌的长度")
                    continue
                }
                if let b = r.bytes, b != Self.size(dest) {
                    try? FileManager.default.removeItem(at: dest)
                    throw APIError(message: L("下载到的文件大小不对，请再下一次"))
                }
                bytes += Self.size(dest)
                tracks.append(PhoneTrack(id: id * 1000 + Int64(tracks.count), title: r.title ?? "", artist: r.artist, trackNo: r.trackNo ?? n + 1,
                                         discNo: r.discNo ?? 0, frames: frames, file: name, key: r.key ?? "", sha: r.sha,
                                         format: r.format, sampleRate: r.sampleRate, bits: r.bits))
            }
            guard !tracks.isEmpty else { throw APIError(message: skipped ?? L("这张专辑一首也没有下载到")) }
            for i in tracks.indices { tracks[i].id = id * 1000 + Int64(i) }
            var hasCover = false
            if let d = try? await api.data(api.url("/v1/cover", ["album": String(remote), "size": "1200"])) {
                hasCover = (try? d.write(to: dir.appendingPathComponent("cover.jpg"), options: .atomic)) != nil
            }
            var a = PhoneAlbum(id: id, kind: .downloaded, title: m.title ?? "", artist: m.artist ?? "", year: m.year ?? "", genre: m.genre, label: m.label,
                               added: old?.added ?? Int64(Date().timeIntervalSince1970), tracks: tracks, hasCover: hasCover, coverRev: (old?.coverRev ?? 0) + 1,
                               bytes: bytes, lib: lib, remoteId: remote)
            a.tags = m.tags ?? old?.tags
            // 下的这一会儿，手机直连时又点过这张（边放边取记了另一笔）：只留下好的这一份
            var extra: [Int64] = []
            change { i in
                extra = i.albums.filter { $0.kind == .downloaded && $0.auto == true && $0.lib == lib && $0.remoteId == remote && $0.id != id }.map { $0.id }
                i.albums.removeAll { $0.id == id || extra.contains($0.id) }
                i.albums.append(a)
            }
            for e in extra { try? FileManager.default.removeItem(at: root.appendingPathComponent("dl/\(e)")) }
            if let s = skipped { setJob(key, Job(title: title, done: tracks.count, total: m.tracks.count, error: L("有的歌没有下载到：\(s)"))) } else { setJob(key, nil) }
        } catch {
            setJob(key, Job(title: title, error: (error as? APIError)?.message ?? error.localizedDescription))
        }
    }

    /// 出过错的那条提示，看过了
    func clearJob(_ key: String) { setJob(key, nil) }

    // ---------- 边放边取：手机直连时放电脑里的专辑 ----------

    /// 边放边取的歌最多占这么多，多了清掉最久没取过的专辑
    static let borrowedCap: Int64 = 3 << 30

    /// 手机直连时点了电脑里的一张专辑：在手机里给它记一笔（歌一首都还没取），放到哪首再从电脑取哪首。
    /// 已经在手机里的（下载过的、以前边放边取过的）原样返回
    func borrow(remote: Int64, lib: String, api: API) async throws -> PhoneAlbum {
        if let a = downloaded(lib: lib, remote: remote) { return a }
        let m: OfflineAlbum = try await api.get("/v1/offline/album", ["id": String(remote)], timeout: 8)
        guard !m.tracks.isEmpty else { throw APIError(message: L("电脑上的这张专辑现在取不到")) }
        let id = newId()
        let now = Int64(Date().timeIntervalSince1970)
        let tracks = m.tracks.enumerated().map { n, t in
            PhoneTrack(id: id * 1000 + Int64(n), title: t.title ?? "", artist: t.artist, trackNo: t.trackNo ?? n + 1, discNo: t.discNo ?? 0, frames: 0,
                       file: "\(t.id).flac", key: "", sha: nil, format: t.format, sampleRate: t.sampleRate, bits: t.bits, about: t.durationS)
        }
        // 封面先取好（就在同一个网里，一下就到）：这张专辑从记下的那一刻起就有封面，不会在墙上先掉到“没封面”的最后面去
        let dir = root.appendingPathComponent("dl/\(id)", isDirectory: true)
        var hasCover = false
        if let d = try? await api.data(api.url("/v1/cover", ["album": String(remote), "size": "1200"])) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            hasCover = (try? d.write(to: dir.appendingPathComponent("cover.jpg"), options: .atomic)) != nil
        }
        var a = PhoneAlbum(id: id, kind: .downloaded, title: m.title ?? "", artist: m.artist ?? "", year: m.year ?? "", genre: m.genre, label: m.label,
                           added: now, tracks: tracks, hasCover: hasCover, coverRev: hasCover ? 1 : 0, lib: lib, remoteId: remote, auto: true, played: now)
        a.tags = m.tags
        var mine = false
        change { i in
            // 等清单、等封面的这一会儿，另一处（连点了两下）可能已经记好了
            guard !i.albums.contains(where: { $0.kind == .downloaded && $0.lib == lib && $0.remoteId == remote }) else { return }
            i.albums.append(a)
            mine = true
        }
        if mine { return a }
        try? FileManager.default.removeItem(at: dir)
        guard let there = downloaded(lib: lib, remote: remote) else { throw APIError(message: L("电脑上的这张专辑现在取不到")) }
        return there
    }

    /// 边放边取的专辑里的一首：从电脑取下来（电脑现转，要等几秒到几十秒），核对大小，记下长度
    private func pull(album a: PhoneAlbum, track k: Int) async throws -> PhoneTrack {
        let t = a.tracks[k]
        guard let lib = a.lib, let remote = a.remoteId, let rid = Int64((t.file as NSString).deletingPathExtension),
              let api = await PhoneShelf.shared.reach(lib: lib) else { throw PhonePCMError.computer }
        let dir = root.appendingPathComponent("dl/\(a.id)", isDirectory: true)
        let dest = dir.appendingPathComponent(t.file)
        var frames = 0, key = "", sha: String?
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // 电脑正在转的时候最多让连接等 50 秒：60 秒没有一点动静就是它不在了
            try await fetch(api.url("/v1/offline/track", ["id": String(rid)]), to: dest, session: api.session, patience: 120, idle: 60)
            // 帧数、SHA 要电脑转完才有：取完再问一次清单
            let m: OfflineAlbum = try await api.get("/v1/offline/album", ["id": String(remote)])
            guard let r = m.tracks.first(where: { $0.id == rid }), let n = r.frames, n > 0 else { throw APIError(message: L("电脑没有给出这首歌的长度")) }
            if let b = r.bytes, b != Self.size(dest) {
                try? FileManager.default.removeItem(at: dest)
                throw APIError(message: L("下载到的文件大小不对，请再下一次"))
            }
            (frames, key, sha) = (n, r.key ?? "", r.sha)
        } catch {
            DirectLog.add("! \(t.title): not fetched from the computer: \((error as? APIError)?.message ?? error.localizedDescription)")
            // 电脑没连上、半路断了：是“取不过来”；电脑答了话但给不出这首（源文件不在了、读不出来）：是这首歌的事。
            // 它回 500 是说这个文件它读不出来、转不了，再问也一样：放到这首时跳过去
            if let e = error as? APIError, !e.unreachable { throw PhonePCMError.source(e.message, skip: e.status == 500) }
            throw PhonePCMError.computer
        }
        var out = t
        let size = Self.size(dest)
        change { i in
            guard let ai = i.albums.firstIndex(where: { $0.id == a.id }), i.albums[ai].tracks.indices.contains(k), i.albums[ai].tracks[k].file == t.file else { return }
            if !i.albums[ai].tracks[k].known { i.albums[ai].bytes += size }
            i.albums[ai].tracks[k].frames = frames
            i.albums[ai].tracks[k].key = key
            i.albums[ai].tracks[k].sha = sha
            i.albums[ai].tracks[k].cloud = nil
            i.albums[ai].played = Int64(Date().timeIntervalSince1970)
            out = i.albums[ai].tracks[k]
        }
        guard out.known else { throw PhonePCMError.unreadable }
        return out
    }

    /// 边放边取的歌占得太多了：清掉最久没取过的专辑。一首都没取到的那几笔也清掉（再点还会再记）。
    /// keep：正在放、排着队的专辑，不动
    func trimBorrowed(keep: Set<Int64>) {
        let mine = albums.filter { $0.kind == .downloaded && $0.auto == true && !keep.contains($0.id) }
        for a in mine where !a.tracks.contains(where: { $0.known }) { remove(album: a.id) }
        var total = bytesBorrowed
        for a in mine.filter({ $0.bytes > 0 }).sorted(by: { ($0.played ?? $0.added) < ($1.played ?? $1.added) }) where total > PhoneLibrary.borrowedCap {
            remove(album: a.id)
            total -= a.bytes
        }
    }

    /// 把边放边取的歌都清掉（keep 里的不动）
    func clearBorrowed(keep: Set<Int64> = []) {
        for a in albums where a.kind == .downloaded && a.auto == true && !keep.contains(a.id) { remove(album: a.id) }
    }

    // ---------- 存到电脑 ----------

    private struct ImportBegin: Decodable { var token: String }
    private struct ImportState: Decodable {
        var state: String?
        var have: [String]?
        var albums: [Int64]?
        var error: String?
    }

    /// 把手机文件夹里的一张专辑存到电脑：原文件原样传过去，电脑收齐以后放进曲库、照常识别。
    /// 手机上的文件不动。App 要留在前台
    /// 回电脑上收成的那张专辑的号（没存成、电脑两分钟还没收好是 nil）
    @discardableResult
    func send(album id: Int64, api: API, lib: String?) async -> Int64? {
        guard let a = album(id), a.kind == .folder, let f = a.folder, let base = open(folder: f) else { return nil }
        let key = PhoneLibrary.sendKey(id)
        if await MainActor.run(body: { jobs[key] != nil && jobs[key]?.error == nil }) { return nil }
        setJob(key, Job(title: a.title))
        await MainActor.run { UIApplication.shared.isIdleTimerDisabled = true }
        defer { Task { @MainActor in if self.jobs.values.allSatisfy({ $0.error != nil }) { UIApplication.shared.isIdleTimerDisabled = false } } }
        do {
            // 这张专辑所在的目录里的歌、cue、log 和图片；别的文件电脑不收
            let dir = (a.path ?? "").isEmpty ? base : base.appendingPathComponent(a.path ?? "")
            let wanted = PhoneLibrary.audioTypes.union(["cue", "log", "jpg", "jpeg", "png"])
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles])) ?? [])
                .filter { wanted.contains($0.pathExtension.lowercased()) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            guard !files.isEmpty else { throw APIError(message: L("这个文件夹里没有能传的文件")) }
            guard files.count <= 500 else { throw APIError(message: L("这张专辑的文件超过 500 个，一次传不了")) }
            let list = files.map { ["name": $0.lastPathComponent, "bytes": Self.size($0)] as [String: Any] }
            let begin: ImportBegin = try await api.post("/v1/import/begin", ["album": a.title, "artist": a.artist, "files": list])
            for (n, u) in files.enumerated() {
                setJob(key, Job(title: a.title, done: n, total: files.count))
                try await PhoneLibrary.fetched(u)       // 内容还在云上的先取下来再传
                var req = URLRequest(url: api.url("/v1/import/file", ["token": begin.token, "name": u.lastPathComponent]))
                req.httpMethod = "POST"
                req.timeoutInterval = 600
                req.setValue("1", forHTTPHeaderField: "X-MIAOW-Remote")
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                let (d, resp): (Data, URLResponse)
                do { (d, resp) = try await api.session.upload(for: req, fromFile: u) } catch {
                    throw APIError(message: L("连不上播放器：确认电脑开着、遥控已打开、手机和电脑在同一个 Wi-Fi"), unreachable: true)
                }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200 else {
                    if let e = try? JSONDecoder().decode(ErrorBody.self, from: d), let m = e.error { throw APIError(message: m) }
                    throw APIError(message: L("播放器回了 HTTP \(code)"))
                }
            }
            setJob(key, Job(title: a.title, done: files.count, total: files.count))
            let _: OkResult = try await api.post("/v1/import/end", ["token": begin.token])
            // 电脑在扫描：等它放进曲库（最多等 2 分钟；识别在后面自己跑，不等）
            var there: Int64?
            for _ in 0..<60 {
                let s: ImportState = try await api.get("/v1/import", ["token": begin.token])
                if s.state == "done" { there = s.albums?.first; break }
                if s.state == "error" { throw APIError(message: s.error ?? L("电脑没有收好这张专辑")) }
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
            change { i in
                if let k = i.albums.firstIndex(where: { $0.id == id }) { i.albums[k].sentLib = lib ?? "" }
            }
            setJob(key, nil)
            return there
        } catch {
            setJob(key, Job(title: a.title, error: (error as? APIError)?.message ?? error.localizedDescription))
            return nil
        }
    }

    private func newId() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let id = index.nextId
        index.nextId += 1
        return id
    }

    private static func size(_ u: URL) -> Int64 {
        Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// 取一首歌。电脑还没备好时回 503（它最多让连接等 50 秒）：过几秒再要，最多等 patience 秒（下载时 10 分钟）
    private func fetch(_ url: URL, to dest: URL, session: URLSession, patience: TimeInterval = 600, idle: TimeInterval = 120) async throws {
        let deadline = Date().addingTimeInterval(patience)
        while true {
            var req = URLRequest(url: url)
            req.timeoutInterval = idle
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let (tmp, resp): (URL, URLResponse)
            do { (tmp, resp) = try await session.download(for: req) } catch {
                throw APIError(message: L("连不上播放器：确认电脑开着、遥控已打开、手机和电脑在同一个 Wi-Fi"), unreachable: true)
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                return
            }
            let body = try? Data(contentsOf: tmp)
            try? FileManager.default.removeItem(at: tmp)
            if code == 503, Date() < deadline {
                try await Task.sleep(nanoseconds: 5_000_000_000)
                continue
            }
            if let b = body, let e = try? JSONDecoder().decode(ErrorBody.self, from: b), let m = e.error { throw APIError(message: m, status: code) }
            throw APIError(message: code == 503 ? L("电脑一直没有把这首歌备好") : L("播放器回了 HTTP \(code)"), status: code)
        }
    }

    // ---------- 手机上的文件夹 ----------

    /// 添加一个文件夹（系统的文件夹选择给的地址）。只记下它在哪，以后每次从这里读。记不下来时回 false
    @discardableResult
    func addFolder(_ url: URL) async -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        guard let mark = try? url.bookmarkData() else {
            if scoped { url.stopAccessingSecurityScopedResource() }
            return false
        }
        let f = PhoneFolder(id: newId(), name: url.lastPathComponent, bookmark: mark, plainPath: nil)
        hold(f.id, url, scoped: scoped, mark: mark)
        change { $0.folders.append(f) }
        await scan(f)
        return true
    }

    /// 系统刚给的这个地址，这次运行一直用它（访问权不交回去）。书签是给下次打开 App 用的，这里顺手验一下它管不管用
    private func hold(_ id: Int64, _ url: URL, scoped: Bool, mark: Data) {
        var stale = false
        var later = "cannot be resolved"
        if let r = try? URL(resolvingBookmarkData: mark, bookmarkDataIsStale: &stale) {
            let ok = r.startAccessingSecurityScopedResource()
            if ok { r.stopAccessingSecurityScopedResource() }
            // 本来就不用另给访问权的地址（App 自己的文件夹）：拿不到“访问权”是正常的
            later = ok ? "ok" : scoped ? "resolves, access not granted" : "ok, needs no grant"
        }
        lock.lock()
        opened[id] = url
        access[id] = Access(resolved: true, stale: false, granted: scoped, bookmark: later)
        lock.unlock()
    }

    /// 截图自检用：直接按路径加文件夹
    func addFolder(path: String, scan now: Bool = true) async {
        if folders.contains(where: { $0.plainPath == path }) { return }
        let f = PhoneFolder(id: newId(), name: (path as NSString).lastPathComponent, bookmark: nil, plainPath: path)
        change { $0.folders.append(f) }
        if now { await scan(f) }
    }

    /// 不再引用这个文件夹：它里面的专辑从 App 里消失，文件原样不动
    func removeFolder(_ id: Int64) {
        let gone = albums.filter { $0.folder == id }
        for a in gone { try? FileManager.default.removeItem(at: coverURL(a.id, .folder)) }
        lock.lock()
        if let u = opened.removeValue(forKey: id) { u.stopAccessingSecurityScopedResource() }
        lock.unlock()
        change { i in
            i.albums.removeAll { $0.folder == id }
            i.folders.removeAll { $0.id == id }
        }
    }

    func rescan() async {
        await scan(all: folders)
    }

    /// 上次没扫到头的文件夹（扫到一半 App 被系统关了），接着扫。已经读好的歌不再读，所以很快就接上
    func resume() async {
        await scan(all: folders.filter { $0.done != true })
    }

    /// 几个文件夹同时扫，谁也不等谁
    private func scan(all list: [PhoneFolder]) async {
        await withTaskGroup(of: Void.self) { g in
            for f in list { g.addTask { await self.scan(f) } }
        }
    }

    /// 拿到文件夹的访问权（整个 App 运行期间留着：放歌时随时要读）。拿的时候怎么样记在 access 里，扫描记录要用
    private func open(folder id: Int64) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        if let u = opened[id] { return u }
        guard let f = index.folders.first(where: { $0.id == id }) else { return nil }
        if let p = f.plainPath {
            let u = URL(fileURLWithPath: p, isDirectory: true)
            opened[id] = u
            access[id] = Access(resolved: true, stale: false, granted: true, bookmark: nil)
            return u
        }
        var stale = false
        guard let mark = f.bookmark, let u = try? URL(resolvingBookmarkData: mark, bookmarkDataIsStale: &stale) else {
            access[id] = Access(resolved: false, stale: false, granted: false, bookmark: nil)
            return nil
        }
        let granted = u.startAccessingSecurityScopedResource()
        access[id] = Access(resolved: true, stale: stale, granted: granted, bookmark: nil)
        // 书签旧了（文件夹挪过、系统升过级）：趁现在还认得，换一张新的
        if stale, let fresh = try? u.bookmarkData(), let k = index.folders.firstIndex(where: { $0.id == id }) {
            index.folders[k].bookmark = fresh
            if let data = try? JSONEncoder().encode(index) { try? data.write(to: root.appendingPathComponent("index.json"), options: .atomic) }
        }
        // 读不了的不记成“已经打开”：下次重新扫描时再试一次
        if granted || FileManager.default.isReadableFile(atPath: u.path) { opened[id] = u }
        return u
    }

    /// 系统解不了、MIAOW 自己读的无损格式（APE、WavPack、TTA、DSD 的 dsf / dff）。没有直连那部分代码的版本里是空的
    #if canImport(MiaowDirect)
    static let ownTypes: Set<String> = Lossless.types
    #else
    static let ownTypes: Set<String> = []
    #endif
    /// 是歌，但系统解不了、MIAOW 现在也读不了的格式：扫描时只数个数，好告诉人为什么没有扫出来
    static let otherAudio: Set<String> = Set(["dsf", "dff", "ape", "wv", "ogg", "oga", "opus", "wma", "tta", "tak", "dts", "mka", "mpc", "iso"]).subtracting(ownTypes)
    private static let audioTypes: Set<String> = Set(["flac", "wav", "aif", "aiff", "m4a", "mp3", "aac", "caf", "alac"]).union(ownTypes)
    /// 只是个壳的格式：里面的声音可能是有损压缩的，也可能是无损的，打开才知道
    static let shells: Set<String> = ["m4a", "caf"]
    private static let imageNames = ["cover", "folder", "front", "album"]

    /// 和电脑上一样：有封面的在前、没封面的在后，两边各自保持原来的顺序。
    /// 专辑墙、艺人页、搜索结果、“手机里的歌”里的列表，排完序都过这一道（2026-12-27：手机上没封面的也排到最后）
    static func coverLast(_ l: [PhoneAlbum]) -> [PhoneAlbum] {
        l.filter { $0.hasCover } + l.filter { !$0.hasCover }
    }

    /// 扫一个文件夹：每个直接放着歌的目录算一张专辑。以前扫过的专辑留着原来的编号。
    /// 读出几张就存几张、显示几张：扫到一半 App 被切走、被关掉，读好的也都在，下次接着来
    private func scan(_ f: PhoneFolder) async {
        guard begin(f.id) else { return }
        defer { end(f.id) }
        let started = Date()
        var report = FolderScan()
        let base = open(folder: f.id)
        let how = accessNote(f.id)
        report.resolved = how?.resolved ?? false
        report.stale = how?.stale ?? false
        report.granted = how?.granted ?? false
        report.bookmark = how?.bookmark
        guard let base = base else { keep(report, for: f, since: started); return }
        report.place = PhoneLibrary.place(base)
        show(f.id, 0)
        defer { show(f.id, nil) }
        let inCloud = report.place == "iCloud Drive"
        let seen = await Task.detached(priority: .utility) { PhoneLibrary.look(under: base, cloud: inCloud) }.value
        report.listing = Date().timeIntervalSince(started)
        report.error = seen.error
        report.files = seen.files; report.dirs = seen.dirs; report.cloud = seen.cloud; report.types = seen.types
        report.audio = seen.byDir.values.reduce(0) { $0 + $1.count } - seen.away.count
        let before = albums.filter { $0.folder == f.id }
        // 这次什么都没看到（多半是没拿到访问权）：以前扫出来的先留着，别清空
        if seen.files == 0, seen.dirs == 0, !before.isEmpty { keep(report, for: f, since: started); return }
        var now: [PhoneAlbum] = []
        var visited: Set<String> = []
        var shown = Date()
        for (rel, files) in seen.byDir.sorted(by: { $0.key.localizedStandardCompare($1.key) == .orderedAscending }) {
            let old = before.first { ($0.path ?? "") == rel }
            let id = old?.id ?? newId()
            if let a = await readAlbum(id: id, folder: f, base: base, rel: rel, files: files, cues: seen.cues[rel] ?? [], cloud: inCloud, away: seen.away, old: old, report: &report) { now.append(a) }
            visited.insert(rel)
            show(f.id, now.count)
            if Date().timeIntervalSince(shown) > 1.5 {
                shown = Date()
                // 还没轮到的目录，先留着上次读出来的
                put(now + before.filter { !visited.contains($0.path ?? "") }, into: f.id)
            }
        }
        report.albums = now.count
        report.tracks = now.reduce(0) { $0 + $1.tracks.count }
        let kept = Set(now.map { $0.id })
        for a in before where !kept.contains(a.id) { try? FileManager.default.removeItem(at: coverURL(a.id, .folder)) }
        put(now, into: f.id, done: true)
        keep(report, for: f, since: started)
        findCovers()
        readCredits()
    }

    /// 这个文件夹的专辑换成这些（文件夹在扫的时候被拿掉了就不放）。done：这次扫到头了
    private func put(_ list: [PhoneAlbum], into folder: Int64, done: Bool = false) {
        change { i in
            guard let k = i.folders.firstIndex(where: { $0.id == folder }) else { return }
            if done { i.folders[k].done = true }
            i.albums.removeAll { $0.folder == folder }
            i.albums.append(contentsOf: list)
        }
    }

    /// 界面上这个文件夹的进度：n 张；nil = 不在扫了
    private func show(_ folder: Int64, _ n: Int?) {
        DispatchQueue.main.async {
            if let n = n { self.progress[folder] = n } else { self.progress.removeValue(forKey: folder) }
        }
    }

    private func begin(_ id: Int64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return busy.insert(id).inserted
    }

    private func end(_ id: Int64) {
        lock.lock()
        busy.remove(id)
        lock.unlock()
    }

    private func accessNote(_ id: Int64) -> Access? {
        lock.lock()
        defer { lock.unlock() }
        return access[id]
    }

    private func keep(_ r: FolderScan, for f: PhoneFolder, since: Date) {
        var r = r
        r.seconds = Date().timeIntervalSince(since)
        lock.lock()
        scans[f.id] = r
        lock.unlock()
        DispatchQueue.main.async { self.rev += 1 }
        #if DEBUG
        print("FOLDERSCAN \(f.id) \(f.name)\n\(r.text)")       // 调试版用线装在手机上时，在 Mac 上直接看得到
        #endif
    }

    #if DEBUG
    /// 调试版用线装在手机上时（-debugFolders 1）：打开就把每个文件夹重扫一遍，再每种格式各解一首歌，结果打印出来，Mac 上看得到。
    /// -debugDecode N：每种格式解 N 首（默认 1）
    func debugFolders() async {
        #if canImport(MiaowDirect)
        // 这台手机上，我们自己的转换算出来的是不是和电脑版一样（内置的测试信号）
        let differs = await Task.detached { Convert441.check() }.value
        print("FOLDERDECODE conversion check on this device: " + (differs.isEmpty ? "ALL THE SAME as the computer" : "DIFFERENT: " + differs.joined(separator: "; ")))
        #endif
        await rescan()
        // 每种“格式 + 采样率 + 位数”各解几首（从短的挑起），解出来的和原文件对一遍：读头上几帧看不出整首成了噪音（2026-12-27）。
        // 还打印整首解出来的 SHA-256 和文件的位置：Mac 上拿同一个文件用电脑的算法转一遍，两边应当一样
        let each = max(1, UserDefaults.standard.integer(forKey: "debugDecode"))
        var tried: [String: Int] = [:]
        var all: [(PhoneFolder, PhoneAlbum, PhoneTrack)] = []
        for f in folders {
            let list = albums.filter { $0.folder == f.id }
            if list.isEmpty { print("FOLDERDECODE \(f.id) \(f.name): no albums") }
            for a in list { for t in a.tracks { all.append((f, a, t)) } }
        }
        for (f, a, t) in all.sorted(by: { $0.2.frames < $1.2.frames }) {
            let kind = "\(t.format ?? "?") \(t.sampleRate ?? 0) Hz \(t.bits ?? 0) bit"
            guard t.frames > 441000, t.cloud != true, t.start == nil, tried[kind, default: 0] < each, let u = fileURL(a, t) else { continue }
            tried[kind, default: 0] += 1
            let started = Date()
            let place = f.name + "/" + t.file
            do {
                _ = try pcm(key: PhoneLibrary.pcmKey(t), from: 0, count: 16)
                let took = String(format: "%.1f", Date().timeIntervalSince(started))
                let m = PhonePCM.audit(u, frames: t.frames) { from, count in try self.pcm(key: PhoneLibrary.pcmKey(t), from: from, count: count) }
                var hash = SHA256()
                var at = 0
                while at < t.frames {
                    let n = min(65536, t.frames - at)
                    hash.update(data: Data(try pcm(key: PhoneLibrary.pcmKey(t), from: at, count: n)))
                    at += n
                }
                let sha = hash.finalize().map { String(format: "%02x", $0) }.joined()
                print("FOLDERDECODE \(f.id) \(kind), \(t.frames) frames, decoded in \(took) s: \(m) | sha256 \(sha) | \(place)")
            } catch {
                print("FOLDERDECODE \(f.id) \(kind): FAILED \(AudioTags.text(error)) | \(place)")
            }
        }
        print("FOLDERDEBUG done")
    }
    #endif

    /// 只重新扫一个文件夹
    func rescan(_ id: Int64) async {
        if let f = folders.first(where: { $0.id == id }) { await scan(f) }
    }

    /// 这个文件夹在哪一类地方。只说类别，不带路径（路径里有人名、账号）
    private static func place(_ u: URL) -> String {
        let p = u.path
        if p.contains("/CoreSimulator/") { return "simulator" }
        if p.contains("/Mobile Documents/") { return "iCloud Drive" }
        if p.contains("/File Provider Storage") { return "On My iPhone" }
        if p.contains("/LiveFiles/") { return "external or network drive" }
        if p.contains("/Containers/Shared/AppGroup/") || p.contains("/Containers/Data/Application/") { return "another app's folder" }
        return "other"
    }

    private struct Seen {
        var byDir: [String: [String]] = [:]     // 目录（相对文件夹）→ 里面的歌（相对文件夹的路径）
        var away: Set<String> = []              // 其中内容还在云上的
        var cues: [String: [String]] = [:]      // 目录 → 里面的 CUE（整轨文件怎么切成一首一首）
        var files = 0, dirs = 0, cloud = 0
        var types: [String: Int] = [:]
        var error: String?
    }

    /// 文件夹底下有什么：能读的歌按所在的目录分开，别的只数个数
    private static func look(under base: URL, cloud: Bool) -> Seen {
        var seen = Seen()
        walk(base, cloud: cloud, into: &seen)
        return seen
    }

    private static func walk(_ dir: URL, cloud: Bool, into seen: inout Seen) {
        // 先列一下最上面这层：列不出来时系统在这里说原因（没有权限、文件夹不在了……）
        do { _ = try FileManager.default.contentsOfDirectory(atPath: dir.path) } catch {
            if seen.error == nil { seen.error = AudioTags.text(error) }
        }
        guard let e = FileManager.default.enumerator(atPath: dir.path) else {
            if seen.error == nil { seen.error = "cannot list the folder" }
            return
        }
        while let rel = e.nextObject() as? String {
            let name = (rel as NSString).lastPathComponent
            let isDir = (e.fileAttributes?[.type] as? FileAttributeType) == .typeDirectory
            if name.hasPrefix(".") {
                // 老式的 iCloud 占位文件 “.歌名.flac.icloud”：歌还在云上
                if !isDir, name.hasSuffix(".icloud") {
                    let real = String(name.dropFirst().dropLast(7))
                    let ext = (real as NSString).pathExtension.lowercased()
                    seen.files += 1
                    seen.types[ext, default: 0] += 1
                    if audioTypes.contains(ext) {
                        let dirRel = (rel as NSString).deletingLastPathComponent
                        let realRel = dirRel.isEmpty ? real : dirRel + "/" + real
                        seen.cloud += 1
                        seen.away.insert(realRel)
                        seen.byDir[dirRel, default: []].append(realRel)
                    }
                }
                if isDir { e.skipDescendants() }
                continue
            }
            if isDir { seen.dirs += 1; continue }
            let ext = (name as NSString).pathExtension.lowercased()
            seen.files += 1
            seen.types[ext, default: 0] += 1
            if ext == "cue" { seen.cues[(rel as NSString).deletingLastPathComponent, default: []].append(rel) }
            guard audioTypes.contains(ext) else { continue }
            // 只有名字在手机上、内容还在云上的：一读就会把整首下载下来，几百首就是几十 G。
            // 扫描时不读它，只按名字列出来；放到的时候才取（resolve、fetch）
            if notDownloaded(dir.appendingPathComponent(rel), cloud: cloud) { seen.cloud += 1; seen.away.insert(rel) }
            seen.byDir[(rel as NSString).deletingLastPathComponent, default: []].append(rel)
        }
    }

    /// 这个文件只有名字在手机上、内容还在云上
    private static func notDownloaded(_ u: URL, cloud: Bool) -> Bool {
        #if DEBUG
        if pretended(u) != nil { return true }
        #endif
        var st = stat()
        if lstat(u.path, &st) == 0, st.st_flags & 0x4000_0000 != 0 { return true }      // SF_DATALESS
        guard cloud else { return false }
        if let v = try? u.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
           let d = v.ubiquitousItemDownloadingStatus, d == .notDownloaded { return true }
        return false
    }

    /// 标签里没有专辑名时，专辑叫什么：它那个目录的名字。目录只是“CD1”“Disc 2”这种的，前面带上上一层的名字
    static func dirTitle(_ rel: String, folder: String) -> String {
        let bare = rel.isEmpty ? folder : (rel as NSString).lastPathComponent
        let above = ((rel as NSString).deletingLastPathComponent as NSString).lastPathComponent
        let disc = bare.range(of: "^(cd|disc|disk|碟)[ _-]?[0-9]+$", options: [.regularExpression, .caseInsensitive]) != nil     // 不翻译
        return disc && !above.isEmpty ? above + " " + bare : bare
    }

    /// 整轨文件里的一首：CUE 里的曲号、歌名、艺人，从哪里到哪里（1/75 秒；end 没有 = 到文件结尾）
    struct Cut {
        var number: Int
        var title: String?
        var performer: String?
        var start: Int
        var end: Int?
    }

    /// 一个整轨文件照 CUE 怎么切，加上 CUE 里写的专辑名、艺人、年份、流派
    struct Sheet {
        var title: String?
        var performer: String?
        var year: String?
        var genre: String?
        var cuts: [Cut]
    }

    /// 这个目录里的 CUE 各管哪个声音文件（相对文件夹的路径 → 怎么切）。只有一首的不算（它自己就是一首歌）。
    /// CUE 还在云上的：请系统取下来，下次扫描就有了
    private static func sheets(base: URL, files: [String], cues: [String], cloud: Bool) -> [String: Sheet] {
        #if canImport(MiaowDirect)
        var out: [String: Sheet] = [:]
        let names = files.map { ($0 as NSString).lastPathComponent }
        for rel in cues.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            let u = base.appendingPathComponent(rel)
            if notDownloaded(u, cloud: cloud) { try? FileManager.default.startDownloadingUbiquitousItem(at: u); continue }
            guard let d = try? Data(contentsOf: u), d.count < 1 << 20 else { continue }
            let sheet = CueSheet.parse(d)
            for (name, cuts) in sheet.cuts(audio: names, sheet: u.lastPathComponent) {
                guard let i = names.firstIndex(of: name), out[files[i]] == nil else { continue }
                out[files[i]] = Sheet(title: sheet.title, performer: sheet.performer, year: sheet.year, genre: sheet.genre,
                                      cuts: cuts.map { Cut(number: $0.number, title: $0.title, performer: $0.performer, start: $0.start, end: $0.end) })
            }
        }
        return out
        #else
        return [:]
        #endif
    }

    /// 文件自己带的 CUE（APE、WavPack、FLAC 的标签里可以放一份）
    private static func sheet(inside text: String?, file: String) -> Sheet? {
        #if canImport(MiaowDirect)
        guard let text = text, !text.isEmpty else { return nil }
        let sheet = CueSheet.parse(text)
        guard let cuts = sheet.cuts(audio: [file], sheet: file)[file] else { return nil }
        return Sheet(title: sheet.title, performer: sheet.performer, year: sheet.year, genre: sheet.genre,
                     cuts: cuts.map { Cut(number: $0.number, title: $0.title, performer: $0.performer, start: $0.start, end: $0.end) })
        #else
        return nil
        #endif
    }

    /// 切出来的每一首转成 44.1 kHz 以后各有多少帧（加起来正好是整个文件的帧数）。
    /// 有哪一首在文件里放不下（CUE 不是这个文件的），整个不算：nil
    static func lengths(_ cuts: [Cut], rate: Int, samples: Int) -> [Int]? {
        #if canImport(MiaowDirect)
        var out: [Int] = []
        for c in cuts {
            guard let s = CueSheet.span(start: c.start, end: c.end, rate: rate, frames: samples) else { return nil }
            let n = Convert441.stretch(rate: rate, from: s.from, to: s.to, total: samples).count
            guard n > 0 else { return nil }
            out.append(n)
        }
        return out.isEmpty ? nil : out
        #else
        return nil
        #endif
    }

    private func readAlbum(id: Int64, folder: PhoneFolder, base: URL, rel: String, files: [String], cues: [String], cloud: Bool, away: Set<String>, old: PhoneAlbum?, report: inout FolderScan) async -> PhoneAlbum? {
        struct Item {
            var track: PhoneTrack
            var album: String?
            var albumArtist: String?
            var year: String?
            var genre: String?
            var picture: Data?
            var name: String
        }
        var items: [Item] = []
        var bytes: Int64 = 0
        // 一整张专辑存成一个文件的：旁边的 CUE 说它怎么切成一首一首
        let sheets = PhoneLibrary.sheets(base: base, files: files, cues: cues, cloud: cloud)
        /// 照 CUE 切出来的一首。歌名没写的叫“文件名 03”
        func piece(_ c: Cut, of sheet: Sheet, file relFile: String, key: String, frames: Int, rate: Int?, bits: Int?, lossy: Bool? = nil, inCloud: Bool) -> PhoneTrack {
            let u = base.appendingPathComponent(relFile)
            let title = c.title ?? (u.deletingPathExtension().lastPathComponent + String(format: " %02d", c.number))
            return PhoneTrack(id: 0, title: title, artist: c.performer ?? sheet.performer, trackNo: c.number, discNo: 0, frames: frames, file: relFile, key: key, sha: nil,
                              format: u.pathExtension.uppercased(), sampleRate: rate, bits: bits, cloud: inCloud ? true : nil, start: c.start, end: c.end, lossy: lossy)
        }
        for relFile in files {
            let u = base.appendingPathComponent(relFile)
            let values = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            bytes += size
            let key = "f\(folder.id)/\(relFile)|\(size)|\(Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0))"
            let inCloud = away.contains(relFile)
            let sheet = sheets[relFile]
            // 文件没变过：用上次读好的，不再打开。读过以后又被系统收回云上的也在这里：长度、标签都还留着
            // （老式占位文件没有大小和日期，指纹对不上：按文件名认）
            let before = old?.tracks.filter { $0.file == relFile } ?? []
            let wasCut = before.contains { $0.start != nil }
            if !before.isEmpty, before.allSatisfy({ $0.key == key }) || (inCloud && size == 0), before.allSatisfy({ $0.known }) || inCloud {
                // 上次的切法和现在的 CUE 一样（都没有切，或者切在同样的地方）。
                // 上次是照文件自己带的 CUE 切的、文件又在手机上：再读一遍文件（往下走），看它带的 CUE 还在不在
                let same = sheet.map { s in wasCut && before.count == s.cuts.count && zip(before, s.cuts).allSatisfy { $0.start == $1.start && $0.end == $1.end } } ?? (!wasCut || inCloud)
                if same {
                    // 壳里可能是有损、也可能是无损的那几种（M4A、CAF）：老版本读的时候没记里面是什么编码。
                    // 文件在手机上的，打开看一眼记下来（只看编码，不读标签；打不开就下次再看）
                    var inside: (lossy: Bool, bits: Int)?
                    if !inCloud, PhoneLibrary.shells.contains(u.pathExtension.lowercased()), before.contains(where: { $0.lossy == nil }) {
                        inside = AudioTags.coding(u)
                    }
                    for (n, var o) in before.enumerated() {
                        o.cloud = inCloud ? true : nil
                        if let i = inside {
                            o.lossy = i.lossy
                            if (o.bits ?? 0) == 0, i.bits > 0 { o.bits = i.bits }
                        }
                        var it = Item(track: o, name: u.lastPathComponent)
                        if let s = sheet {
                            // 歌名、艺人照现在的 CUE（它可能改过字）
                            let now = piece(s.cuts[n], of: s, file: relFile, key: o.key, frames: o.frames, rate: o.sampleRate, bits: o.bits, lossy: o.lossy, inCloud: inCloud)
                            it.track.title = now.title; it.track.artist = now.artist; it.track.trackNo = now.trackNo
                            it.album = s.title; it.albumArtist = s.performer; it.year = s.year; it.genre = s.genre
                        }
                        items.append(it)
                    }
                    if inCloud, before.contains(where: { !$0.known }) { report.unread += 1 }
                    continue
                }
            }
            // 内容还在云上、从没读过的整轨文件：照 CUE 把每一首列出来，长度等放到的时候取下来才知道
            if inCloud, let s = sheet {
                for c in s.cuts {
                    items.append(Item(track: piece(c, of: s, file: relFile, key: key, frames: 0, rate: nil, bits: nil, inCloud: true),
                                      album: s.title, albumArtist: s.performer, year: s.year, genre: s.genre, name: u.lastPathComponent))
                }
                report.unread += 1
                continue
            }
            // 内容还在云上、从没读过：先按文件名记下来（开头的数字当曲号），放到的时候再下载、再读长度和标签
            if inCloud {
                let stem = u.deletingPathExtension().lastPathComponent
                let (disc, no) = AudioTags.numbersFromName(stem)
                let t = PhoneTrack(id: 0, title: AudioTags.titleFromName(stem), artist: nil, trackNo: no, discNo: disc,
                                   frames: 0, file: relFile, key: key, sha: nil, format: u.pathExtension.uppercased(), sampleRate: nil, bits: nil, cloud: true)
                report.unread += 1
                items.append(Item(track: t, name: u.lastPathComponent))
                continue
            }
            // 内嵌的封面一张专辑只要一张：后面的歌不再读（大的有好几 MB，几千首读下来很慢）
            let wantPicture = !items.contains(where: { $0.picture != nil })
            guard let m = await AudioTags.read(u, picture: wantPicture) else {
                report.unreadable += 1
                if size < 4096 { report.broken += 1 }
                report.failed[u.pathExtension.lowercased(), default: 0] += 1
                if report.examples.count < 5 { report.examples.append("\(u.lastPathComponent): \(AudioTags.why(u))") }
                continue
            }
            // 恰好半帧时取偶数：和电脑版算的帧数一样
            let frames = m.sampleRate == 44100 ? Int(m.samples) : Int((Double(m.samples) * 44100 / Double(m.sampleRate)).rounded(.toNearestOrEven))
            guard frames > 0 else {
                report.unreadable += 1
                report.failed[u.pathExtension.lowercased(), default: 0] += 1
                if report.examples.count < 5 { report.examples.append("\(u.lastPathComponent): no audio in it") }
                continue
            }
            // 整轨文件：旁边有 CUE 的照它切，没有的看文件自己带没带。CUE 和文件对不上的（哪一首在文件里放不下）不切
            if let s = sheet ?? PhoneLibrary.sheet(inside: m.cueSheet, file: u.lastPathComponent),
               let lengths = PhoneLibrary.lengths(s.cuts, rate: m.sampleRate, samples: Int(m.samples)) {
                for (n, c) in s.cuts.enumerated() {
                    items.append(Item(track: piece(c, of: s, file: relFile, key: key, frames: lengths[n], rate: m.sampleRate, bits: m.bits, lossy: m.lossy, inCloud: false),
                                      album: s.title ?? m.album, albumArtist: s.performer ?? m.albumArtist, year: s.year ?? m.year, genre: s.genre ?? m.genre,
                                      picture: n == 0 ? m.picture : nil, name: u.lastPathComponent))
                }
                continue
            }
            let t = PhoneTrack(id: 0, title: m.title ?? AudioTags.titleFromName(u.deletingPathExtension().lastPathComponent), artist: m.artist,
                               trackNo: m.trackNo ?? 0, discNo: m.discNo ?? 0, frames: frames, file: relFile, key: key, sha: nil,
                               format: u.pathExtension.uppercased(), sampleRate: m.sampleRate, bits: m.bits, lossy: m.lossy)
            items.append(Item(track: t, album: m.album, albumArtist: m.albumArtist, year: m.year, genre: m.genre, picture: m.picture, name: u.lastPathComponent))
        }
        guard !items.isEmpty else { return nil }
        // 好几张碟各存成一个整轨文件、放在同一个目录里：按文件名分碟（每个文件里的曲号都是从 1 起的）
        let images = Set(items.filter { $0.track.start != nil }.map { $0.track.file }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for i in items.indices where items[i].track.start != nil {
            items[i].track.discNo = images.count > 1 ? (images.firstIndex(of: items[i].track.file) ?? 0) + 1 : 0
        }
        // 一张专辑里可能有的歌读过标签、有的只有文件名（还在云上）：碟号只有两边都有时才比。
        // 有哪首连曲号都没有，整张就按文件名排，免得排出来前后矛盾
        let numbered = items.allSatisfy { $0.track.trackNo > 0 }
        let discs = items.allSatisfy { $0.track.discNo > 0 }
        items.sort {
            if discs, $0.track.discNo != $1.track.discNo { return $0.track.discNo < $1.track.discNo }
            if numbered, $0.track.trackNo != $1.track.trackNo { return $0.track.trackNo < $1.track.trackNo }
            if $0.track.file == $1.track.file { return ($0.track.start ?? 0) < ($1.track.start ?? 0) }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        var tracks = items.map { $0.track }
        for i in tracks.indices {
            tracks[i].id = id * 1000 + Int64(i)
            if tracks[i].trackNo == 0 { tracks[i].trackNo = i + 1 }
        }
        // 专辑名、艺人：标签里有就用标签的，没有就用目录名。目录只是“CD1”“Disc 2”这种的，前面带上上一层的名字
        let bare = rel.isEmpty ? folder.name : (rel as NSString).lastPathComponent
        let dirName = PhoneLibrary.dirTitle(rel, folder: folder.name)
        let fresh = items.first { $0.album != nil || $0.albumArtist != nil || $0.picture != nil }
        let title = items.compactMap { $0.album }.first ?? old.map { $0.title == bare ? dirName : $0.title } ?? dirName
        let artists = items.compactMap { $0.track.artist }.filter { !$0.isEmpty }
        let artist = items.compactMap { $0.albumArtist }.first ?? (Set(artists).count == 1 ? artists[0] : old?.artist ?? "")
        var hasCover = old?.hasCover ?? false
        var coverRev = old?.coverRev ?? 0
        let asked = old?.coverAsked
        let small = old?.coverRelease
        // 老版本没记来源：去 MIAOW 识别问过、又有封面的，就是它给的
        var source = old?.coverSource ?? (hasCover && asked != nil ? "id" : nil)
        var dirPicture = old?.dirPicture
        // 目录里哪张图片可以当封面，每次扫都看一遍、记下来（后来才放进目录的、改了名的，这样才跟得上）
        let dir = rel.isEmpty ? base : base.appendingPathComponent(rel)
        var best: URL?
        if let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            best = PhoneLibrary.bestPicture(list)
            dirPicture = best?.lastPathComponent ?? ""
        }
        // 专辑自己的封面：歌里带的在前，目录里的图片在后。MIAOW 识别给的封面比这两样都优先，扫描不动它；
        // 电脑里也有这张、封面是照电脑那张存下来的（"pc"），也不动。
        // 什么时候再看一遍：新专辑；这次读到了新的歌（可能带着图片）；还没有封面；用着目录里的图片而那张图片换了
        let repicked = source == "dir" && old?.dirPicture != dirPicture
        if source != "id", source != "pc", old == nil || fresh != nil || !hasCover || repicked || source == nil {
            var data = items.compactMap { $0.picture }.first
            var from = "tag"
            // 图片还在云上的不去读（一读就要等它下载）：扫完以后 findCovers 会把它取下来
            if data == nil, source != "tag", let b = best, FileManager.default.fileExists(atPath: b.path), !PhoneLibrary.notDownloaded(b, cloud: true) {
                data = try? Data(contentsOf: b)
                from = "dir"
            }
            if let d = data, let img = UIImage(data: d), let jpg = img.scaledJPEG(maxSide: 1200) {
                if (try? jpg.write(to: coverURL(id, .folder), options: .atomic)) != nil {
                    hasCover = true
                    source = from
                    coverRev += 1
                }
            } else if hasCover, source == nil, dirPicture == "" {
                source = "tag"          // 老版本留下的封面，目录里又没有图片：只能是歌里带的
            }
        }
        var a = PhoneAlbum(id: id, kind: .folder, title: title, artist: artist, year: items.compactMap { $0.year }.first ?? old?.year ?? "",
                          genre: items.compactMap { $0.genre }.first ?? old?.genre, label: nil, added: old?.added ?? Int64(Date().timeIntervalSince1970),
                          tracks: tracks, hasCover: hasCover, coverRev: coverRev, bytes: bytes, folder: folder.id, path: rel, sentLib: old?.sentLib, coverAsked: asked, coverRelease: small,
                          coverSource: source, dirPicture: dirPicture)
        // 电脑那边说的、手机自己从歌里读出来的作曲这些：扫描不动它们
        a.tags = old?.tags
        a.twin = old?.twin
        a.pcCover = old?.pcCover
        a.own = old?.own
        // 歌换过了（多了、少了，哪个文件的大小、日期变了）：是哪张唱片要重新认，作曲这些等扫完再读一遍（readCredits）。
        // 只是又打开读了一遍不算换过（文件自己带着 CUE 的，每次扫描都要读一遍）
        func fileKeys(_ l: [PhoneTrack]) -> Set<String> { Set(l.map { $0.file + "|" + $0.key }) }
        // 歌里的作曲这些另外还要看：上次还在云上（没读过）的歌，现在到手机上了，大小、日期可能一点没变，但里面的标签是头一回能读
        func onPhone(_ l: [PhoneTrack]) -> Set<String> { Set(l.filter { $0.cloud != true && $0.known }.map { $0.file }) }
        if let o = old, fileKeys(o.tracks) == fileKeys(tracks) {
            a.release = o.release; a.looked = o.looked; a.lookAsked = o.lookAsked
            if onPhone(tracks).isSubset(of: onPhone(o.tracks)) { a.credits = o.credits }
        }
        return a
    }
}

/// 一个音频文件的长度、格式和标签。FLAC 自己读文件头（系统读不全它的标签），别的格式问系统
struct AudioTags {
    var sampleRate = 0
    var bits = 0
    var lossy: Bool?            // 系统读的格式：编码是不是有损压缩的。我们自己读的（FLAC 和那几种无损格式）不记
    var samples: Int64 = 0
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var year: String?
    var genre: String?
    var trackNo: Int?
    var discNo: Int?
    var picture: Data?
    var cueSheet: String?       // 文件自己带的 CUE（整轨文件怎么切）
    // 谁作的曲、谁指挥、哪个乐团、哪家出版社：文件里写了几个就是几个
    var composers: [String] = []
    var conductors: [String] = []
    var ensembles: [String] = []
    var labels: [String] = []

    /// 一个标签里写了几个名字的（用分号隔开），拆开；空的、重复的不要
    static func names(_ values: [String]) -> [String] {
        var out: [String] = []
        for v in values {
            for part in v.split(separator: ";") {
                let n = part.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty, !out.contains(n) { out.append(n) }
            }
        }
        return out
    }

    static func read(_ url: URL, picture: Bool = true) async -> AudioTags? {
        if url.pathExtension.lowercased() == "flac", let t = flac(url, picture: picture) { return t }
        #if canImport(MiaowDirect)
        if PhoneLibrary.ownTypes.contains(url.pathExtension.lowercased()) { return own(url, picture: picture) }
        #endif
        return await system(url, picture: picture)
    }

    #if canImport(MiaowDirect)
    /// 我们自己读的无损格式：长度、格式、标签、封面都从我们的读法里来。
    /// DSD 记成 1 位，采样率记解出来的那个（一位流的八分之一，DSD64 是 352.8 kHz），长度按它算
    private static func own(_ url: URL, picture: Bool) -> AudioTags? {
        guard let i = try? Lossless.info(url, picture: picture), i.frames > 0, i.sampleRate > 0 else { return nil }
        var t = AudioTags()
        t.sampleRate = i.sampleRate
        t.bits = i.bits
        t.samples = Int64(i.frames)
        t.title = i.tags.title
        t.artist = i.tags.artist
        t.album = i.tags.album
        t.albumArtist = i.tags.albumArtist
        t.year = i.tags.year
        t.genre = i.tags.genre
        t.trackNo = i.tags.trackNo
        t.discNo = i.tags.discNo
        t.picture = i.tags.picture
        t.cueSheet = i.tags.cueSheet
        t.composers = i.tags.composers
        t.conductors = i.tags.conductors
        t.ensembles = i.tags.ensembles
        t.labels = i.tags.labels
        return t
    }
    #endif

    /// 系统报的错，带上是哪一类、第几号（记录里用）
    static func text(_ error: Error) -> String {
        let e = error as NSError
        return "\(e.domain) \(e.code): \(e.localizedDescription)"
    }

    /// “01 - 歌名”“01. 歌名”“1 歌名”→ 歌名
    static func titleFromName(_ name: String) -> String {
        var s = Substring(name)
        let digits = s.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3, digits.count < s.count {
            s = s.dropFirst(digits.count)
            // “2-07 歌名”：碟号后面还有曲号
            if numbersFromName(name).disc > 0 { s = s.dropFirst(); s = s.drop { $0.isNumber } }
            s = s.drop { $0 == " " || $0 == "." || $0 == "-" || $0 == "_" }
        }
        return s.isEmpty ? name : String(s)
    }

    /// 文件名开头的曲号：“07 歌名”“07. 歌名”是 7；没有、或者不像曲号的是 0
    /// 文件名开头的数字：“07 歌名”是第 7 首，“2-07 歌名”是第 2 张碟的第 7 首。没有就是 0
    static func numbersFromName(_ name: String) -> (disc: Int, track: Int) {
        let first = name.prefix { $0.isNumber }
        guard !first.isEmpty, first.count <= 3, first.count < name.count, let a = Int(first) else { return (0, 0) }
        let rest = name.dropFirst(first.count)
        if first.count <= 2, let sep = rest.first, sep == "-" || sep == "." {
            let second = rest.dropFirst().prefix { $0.isNumber }
            if second.count == 2 || second.count == 3, second.count < rest.count - 1, let b = Int(second) { return (a, b) }
        }
        return (0, a)
    }

    private static func number(_ s: String?) -> Int? {
        guard let s = s else { return nil }
        return Int(s.prefix { $0.isNumber })
    }

    private static func flac(_ url: URL, picture: Bool) -> AudioTags? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        func take(_ n: Int) -> [UInt8]? {
            guard n >= 0, let d = try? h.read(upToCount: n), d.count == n else { return nil }
            return [UInt8](d)
        }
        guard var head = take(4) else { return nil }
        if head[0] == 0x49, head[1] == 0x44, head[2] == 0x33 {          // 前面带着 ID3v2 的
            guard let rest = take(6) else { return nil }
            let size = Int(rest[2] & 0x7F) << 21 | Int(rest[3] & 0x7F) << 14 | Int(rest[4] & 0x7F) << 7 | Int(rest[5] & 0x7F)
            guard (try? h.seek(toOffset: UInt64(10 + size))) != nil, let again = take(4) else { return nil }
            head = again
        }
        guard head == [0x66, 0x4C, 0x61, 0x43] else { return nil }     // fLaC
        var t = AudioTags()
        var tags: [String: String] = [:]
        var many: [String: [String]] = [:]
        var last = false
        while !last {
            guard let b = take(4) else { break }
            last = b[0] & 0x80 != 0
            let type = b[0] & 0x7F
            let len = Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            if type == 0 || type == 4 || (type == 6 && picture && t.picture == nil) {
                guard let d = take(len) else { break }
                if type == 0, d.count >= 18 {
                    t.sampleRate = Int(d[10]) << 12 | Int(d[11]) << 4 | Int(d[12]) >> 4
                    t.bits = (Int(d[12] & 1) << 4 | Int(d[13]) >> 4) + 1
                    t.samples = Int64(d[13] & 0x0F) << 32 | Int64(d[14]) << 24 | Int64(d[15]) << 16 | Int64(d[16]) << 8 | Int64(d[17])
                } else if type == 4 {
                    var p = 0
                    func le() -> Int? {
                        guard p + 4 <= d.count else { return nil }
                        defer { p += 4 }
                        return Int(d[p]) | Int(d[p + 1]) << 8 | Int(d[p + 2]) << 16 | Int(d[p + 3]) << 24
                    }
                    guard let vendor = le(), p + vendor <= d.count else { continue }
                    p += vendor
                    guard let count = le() else { continue }
                    for _ in 0..<count {
                        guard let n = le(), n >= 0, p + n <= d.count else { break }
                        let s = String(decoding: d[p..<p + n], as: UTF8.self)
                        p += n
                        if let eq = s.firstIndex(of: "=") {
                            let k = s[..<eq].uppercased()
                            if tags[k] == nil { tags[k] = String(s[s.index(after: eq)...]) }
                            // 作曲、指挥这些，同一个名字的标签可以有好几条：都留着
                            if ["COMPOSER", "CONDUCTOR", "ENSEMBLE", "ORCHESTRA", "LABEL", "ORGANIZATION", "PUBLISHER"].contains(k) {
                                many[k, default: []].append(String(s[s.index(after: eq)...]))
                            }
                        }
                    }
                } else if type == 6 {
                    var p = 4
                    func be() -> Int? {
                        guard p + 4 <= d.count else { return nil }
                        defer { p += 4 }
                        return Int(d[p]) << 24 | Int(d[p + 1]) << 16 | Int(d[p + 2]) << 8 | Int(d[p + 3])
                    }
                    guard let mime = be(), p + mime <= d.count else { continue }
                    p += mime
                    guard let desc = be(), p + desc <= d.count else { continue }
                    p += desc + 16
                    guard let n = be(), n > 0, p + n <= d.count else { continue }
                    t.picture = Data(d[p..<p + n])
                }
            } else {
                guard let off = try? h.offset(), (try? h.seek(toOffset: off + UInt64(len))) != nil else { break }
            }
        }
        guard t.sampleRate > 0, t.samples > 0 else { return nil }
        func tag(_ k: String) -> String? {
            guard let v = tags[k]?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
            return v
        }
        t.title = tag("TITLE")
        t.artist = tag("ARTIST")
        t.album = tag("ALBUM")
        t.albumArtist = tag("ALBUMARTIST") ?? tag("ALBUM ARTIST")
        t.year = (tag("DATE") ?? tag("YEAR")).map { String($0.prefix(4)) }
        t.genre = tag("GENRE")
        t.trackNo = number(tag("TRACKNUMBER"))
        t.discNo = number(tag("DISCNUMBER"))
        t.cueSheet = tags["CUESHEET"]
        t.composers = names(many["COMPOSER"] ?? [])
        t.conductors = names(many["CONDUCTOR"] ?? [])
        t.ensembles = names((many["ENSEMBLE"] ?? []) + (many["ORCHESTRA"] ?? []))
        t.labels = names((many["LABEL"] ?? []) + (many["ORGANIZATION"] ?? []) + (many["PUBLISHER"] ?? []))
        return t
    }

    /// 读不出来时的现场（只在出错时问，给扫描记录用）：文件多大、什么标志、开头几个字节是什么、系统怎么说
    static func why(_ url: URL) -> String {
        var st = stat()
        var out = lstat(url.path, &st) == 0 ? "size \(st.st_size), flags 0x\(String(st.st_flags, radix: 16))" : "lstat error \(errno)"
        if let h = try? FileHandle(forReadingFrom: url) {
            let d = try? h.read(upToCount: 12)
            try? h.close()
            out += ", head " + (d.map { $0.isEmpty ? "empty" : $0.map { String(format: "%02x", $0) }.joined() } ?? "unreadable")
        } else {
            out += ", cannot open"
        }
        #if canImport(MiaowDirect)
        if PhoneLibrary.ownTypes.contains(url.pathExtension.lowercased()) {
            // 我们自己读的格式：说出我们的读法卡在哪（比如 DST 压缩的 DSD、多声道）
            do {
                let i = try Lossless.info(url, picture: false)
                out += ", opens: \(i.frames) frames at \(i.sampleRate) Hz"
            } catch { out += ", \(error)" }
            return out
        }
        #endif
        do {
            let f = try AVAudioFile(forReading: url)
            out += f.length > 0 ? ", opens: no usable length or sample rate" : ", opens: length 0"
        } catch { out += ", " + text(error) }
        return out
    }

    /// 系统读的文件里面是什么编码：没压缩的 PCM、ALAC、FLAC 是无损的，别的（AAC、MP3……）都是有损的。
    /// 位数：PCM 的照文件说的；ALAC、FLAC 的记在格式标志里（1 = 16 位，2 = 20，3 = 24，4 = 32）；有损的没有位数，是 0
    private static func coding(_ f: AVAudioFile) -> (lossy: Bool, bits: Int) {
        let d = f.fileFormat.streamDescription.pointee
        let lossless = d.mFormatID == kAudioFormatLinearPCM || d.mFormatID == kAudioFormatAppleLossless || d.mFormatID == kAudioFormatFLAC
        var bits = (f.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int) ?? 0
        if d.mFormatID == kAudioFormatAppleLossless || d.mFormatID == kAudioFormatFLAC, bits == 0 { bits = [1: 16, 2: 20, 3: 24, 4: 32][Int(d.mFormatFlags)] ?? 0 }
        return (!lossless, bits)
    }

    /// 只看一眼编码，不读标签（老版本读过的 M4A、CAF 补记用）。打不开是 nil
    static func coding(_ url: URL) -> (lossy: Bool, bits: Int)? {
        guard let f = try? AVAudioFile(forReading: url) else { return nil }
        return coding(f)
    }

    private static func system(_ url: URL, picture: Bool) async -> AudioTags? {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0 else { return nil }
        var t = AudioTags()
        t.sampleRate = Int(f.fileFormat.sampleRate)
        t.samples = f.length
        let inside = coding(f)
        t.bits = inside.bits
        t.lossy = inside.lossy
        guard t.sampleRate > 0 else { return nil }
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return t }
        for i in items {
            guard let k = i.commonKey else { continue }
            if k == .commonKeyArtwork {
                if picture, t.picture == nil { t.picture = try? await i.load(.dataValue) }
                continue
            }
            guard let s = try? await i.load(.stringValue), !s.isEmpty else { continue }
            switch k {
            case .commonKeyTitle: t.title = s
            case .commonKeyArtist: t.artist = s
            case .commonKeyAlbumName: t.album = s
            case .commonKeyCreationDate: t.year = String(s.prefix(4))
            case .commonKeyType: t.genre = s
            default: break
            }
        }
        // 作曲、指挥、出版社：各种格式自己的写法（M4A 的、MP3 / AIFF / WAV 里 ID3 的）
        if let all = try? await asset.load(.metadata) {
            let composer: [AVMetadataIdentifier] = [.iTunesMetadataComposer, .id3MetadataComposer, .quickTimeMetadataComposer]
            let conductor: [AVMetadataIdentifier] = [.id3MetadataConductor, .iTunesMetadataConductor]
            let label: [AVMetadataIdentifier] = [.id3MetadataPublisher, .iTunesMetadataPublisher, .iTunesMetadataRecordCompany, .quickTimeMetadataPublisher]
            var got: [[String]] = [[], [], []]
            for i in all {
                guard let id = i.identifier, let k = [composer, conductor, label].firstIndex(where: { $0.contains(id) }),
                      let s = try? await i.load(.stringValue), !s.isEmpty else { continue }
                got[k].append(s)
            }
            t.composers = names(got[0]); t.conductors = names(got[1]); t.labels = names(got[2])
        }
        return t
    }
}
