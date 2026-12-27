// 手机里的歌。转盘用 USB-C 线直接接在手机上时（手机直连），手机放的就是这里的歌。两种来源：
//   下载的：从电脑上的 MIAOW 播放器下载的、电脑处理好的 FLAC（44.1 kHz / 16 位，和电脑写进卡里的那份一模一样）
//   文件夹：在手机上自己添加的文件夹。只是引用：不拷贝，也绝不删里面的文件
// 电脑是曲库的家，手机只带一部分出门；没有自动同步，“从手机移除”只删手机上这一份。
import AVFoundation
import Foundation
import ImageIO
import UIKit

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

    var seconds: Double { Double(frames) / 44100 }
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

    var seconds: Double { tracks.reduce(0) { $0 + $1.seconds } }
}

struct PhoneFolder: Codable, Identifiable, Hashable {
    var id: Int64
    var name: String
    var bookmark: Data?
    var plainPath: String?      // 截图自检用：直接给路径，不经过系统的文件夹选择
}

final class PhoneLibrary: ObservableObject {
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
    @Published private(set) var scanning: String?               // 正在扫哪个文件夹
    @Published private(set) var computerLib: String?            // 现在连着的那台电脑的曲库（没连电脑时是 nil）

    private let lock = NSLock()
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
        Set(i.albums.compactMap { a in a.kind == .downloaded ? a.lib.flatMap { l in a.remoteId.map { jobKey(lib: l, remote: $0) } } : nil })
    }

    // ---------- 读 ----------

    var albums: [PhoneAlbum] { lock.lock(); defer { lock.unlock() }; return index.albums }
    /// 歌库改过几次（哪个线程都能问；界面用上面的 rev）
    var revision: Int { lock.lock(); defer { lock.unlock() }; return changes }
    var folders: [PhoneFolder] { lock.lock(); defer { lock.unlock() }; return index.folders }
    func album(_ id: Int64) -> PhoneAlbum? { albums.first { $0.id == id } }

    /// 电脑上的这张专辑，手机里有没有下载好的
    func downloaded(lib: String?, remote: Int64) -> PhoneAlbum? {
        guard let lib = lib else { return nil }
        return albums.first { $0.kind == .downloaded && $0.lib == lib && $0.remoteId == remote }
    }

    static func jobKey(lib: String, remote: Int64) -> String { "\(lib)|\(remote)" }
    static func sendKey(_ album: Int64) -> String { "send|\(album)" }

    /// Store 连上、换了、断开播放器时告诉这里
    func setComputer(_ lib: String?) { if computerLib != lib { computerLib = lib } }

    /// 现在连着的电脑上的这张专辑，手机里有没有
    func inPhone(_ remote: Int64) -> Bool { has(lib: computerLib, remote: remote) }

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
    static func pcmKey(_ t: PhoneTrack) -> String { "\(t.id)|\(t.key)" }

    /// 这首歌从第 frame 帧起的 count 帧，44.1 kHz / 16 位 / 立体声（PhonePCM.swift）
    func pcm(key: String, from frame: Int, count: Int) throws -> [UInt8] {
        try PhonePCM.shared.read(key: key, source: {
            guard let id = Int64(key.prefix { $0 != "|" }), let a = self.album(id / 1000), a.tracks.indices.contains(Int(id % 1000)) else { throw PhonePCMError.unreadable }
            let t = a.tracks[Int(id % 1000)]
            guard let u = self.fileURL(a, t) else { throw PhonePCMError.unreadable }
            // 下载的那份是电脑转好的 44.1 kHz / 16 位，track 里记的格式是原文件的
            return PhonePCM.Source(url: u, frames: t.frames, sha: a.kind == .downloaded ? t.sha : nil, bits: a.kind == .downloaded ? 16 : t.bits)
        }, from: frame, count: count)
    }

    /// 下载的歌一共占了多少
    var bytesDownloaded: Int64 { albums.filter { $0.kind == .downloaded }.reduce(0) { $0 + $1.bytes } }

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
    }

    private struct OfflineAlbum: Decodable {
        var id: Int64
        var title: String?
        var artist: String?
        var year: String?
        var genre: String?
        var label: String?
        var cover: String?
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
            let a = PhoneAlbum(id: id, kind: .downloaded, title: m.title ?? "", artist: m.artist ?? "", year: m.year ?? "", genre: m.genre, label: m.label,
                               added: old?.added ?? Int64(Date().timeIntervalSince1970), tracks: tracks, hasCover: hasCover, coverRev: (old?.coverRev ?? 0) + 1,
                               bytes: bytes, lib: lib, remoteId: remote)
            change { i in
                i.albums.removeAll { $0.id == id }
                i.albums.append(a)
            }
            if let s = skipped { setJob(key, Job(title: title, done: tracks.count, total: m.tracks.count, error: L("有的歌没有下载到：\(s)"))) } else { setJob(key, nil) }
        } catch {
            setJob(key, Job(title: title, error: (error as? APIError)?.message ?? error.localizedDescription))
        }
    }

    /// 出过错的那条提示，看过了
    func clearJob(_ key: String) { setJob(key, nil) }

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
    func send(album id: Int64, api: API, lib: String?) async {
        guard let a = album(id), a.kind == .folder, let f = a.folder, let base = open(folder: f) else { return }
        let key = PhoneLibrary.sendKey(id)
        if await MainActor.run(body: { jobs[key] != nil && jobs[key]?.error == nil }) { return }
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
            for _ in 0..<60 {
                let s: ImportState = try await api.get("/v1/import", ["token": begin.token])
                if s.state == "done" { break }
                if s.state == "error" { throw APIError(message: s.error ?? L("电脑没有收好这张专辑")) }
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
            change { i in
                if let k = i.albums.firstIndex(where: { $0.id == id }) { i.albums[k].sentLib = lib ?? "" }
            }
            setJob(key, nil)
        } catch {
            setJob(key, Job(title: a.title, error: (error as? APIError)?.message ?? error.localizedDescription))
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

    /// 取一首歌。电脑还没备好时回 503（它最多让连接等 50 秒）：过几秒再要，最多等 10 分钟
    private func fetch(_ url: URL, to dest: URL, session: URLSession) async throws {
        let deadline = Date().addingTimeInterval(600)
        while true {
            var req = URLRequest(url: url)
            req.timeoutInterval = 120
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
            if let b = body, let e = try? JSONDecoder().decode(ErrorBody.self, from: b), let m = e.error { throw APIError(message: m) }
            throw APIError(message: code == 503 ? L("电脑一直没有把这首歌备好") : L("播放器回了 HTTP \(code)"))
        }
    }

    // ---------- 手机上的文件夹 ----------

    /// 添加一个文件夹（系统的文件夹选择给的地址）。只记下它在哪，以后每次从这里读
    func addFolder(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let mark = try? url.bookmarkData() else { return }
        let f = PhoneFolder(id: newId(), name: url.lastPathComponent, bookmark: mark, plainPath: nil)
        change { $0.folders.append(f) }
        await scan(f)
    }

    /// 截图自检用：直接按路径加文件夹
    func addFolder(path: String) async {
        if folders.contains(where: { $0.plainPath == path }) { return }
        let f = PhoneFolder(id: newId(), name: (path as NSString).lastPathComponent, bookmark: nil, plainPath: path)
        change { $0.folders.append(f) }
        await scan(f)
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
        for f in folders { await scan(f) }
    }

    /// 拿到文件夹的访问权（整个 App 运行期间留着：放歌时随时要读）
    private func open(folder id: Int64) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        if let u = opened[id] { return u }
        guard let f = index.folders.first(where: { $0.id == id }) else { return nil }
        if let p = f.plainPath {
            let u = URL(fileURLWithPath: p, isDirectory: true)
            opened[id] = u
            return u
        }
        var stale = false
        guard let mark = f.bookmark, let u = try? URL(resolvingBookmarkData: mark, bookmarkDataIsStale: &stale) else { return nil }
        _ = u.startAccessingSecurityScopedResource()
        opened[id] = u
        return u
    }

    private static let audioTypes: Set<String> = ["flac", "wav", "aif", "aiff", "m4a", "mp3", "aac", "caf", "alac"]
    private static let imageNames = ["cover", "folder", "front", "album"]

    /// 扫一个文件夹：每个直接放着歌的目录算一张专辑。以前扫过的专辑留着原来的编号
    private func scan(_ f: PhoneFolder) async {
        guard let base = open(folder: f.id) else { return }
        await MainActor.run { scanning = f.name }
        defer { Task { @MainActor in self.scanning = nil } }
        let found = await Task.detached(priority: .utility) { PhoneLibrary.audioFiles(under: base) }.value
        let before = albums.filter { $0.folder == f.id }
        var now: [PhoneAlbum] = []
        for (rel, files) in found.sorted(by: { $0.key.localizedStandardCompare($1.key) == .orderedAscending }) {
            let old = before.first { $0.path == rel }
            let id = old?.id ?? newId()
            if let a = await readAlbum(id: id, folder: f, base: base, rel: rel, files: files, old: old) { now.append(a) }
        }
        let kept = Set(now.map { $0.id })
        for a in before where !kept.contains(a.id) { try? FileManager.default.removeItem(at: coverURL(a.id, .folder)) }
        change { i in
            i.albums.removeAll { $0.folder == f.id }
            i.albums.append(contentsOf: now)
        }
    }

    /// base 底下的歌，按所在的目录（相对 base 的路径）分开
    private static func audioFiles(under base: URL) -> [String: [URL]] {
        var byDir: [String: [URL]] = [:]
        guard let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return byDir }
        let root = base.standardizedFileURL.path
        while let u = e.nextObject() as? URL {
            guard audioTypes.contains(u.pathExtension.lowercased()) else { continue }
            let dir = u.deletingLastPathComponent().standardizedFileURL.path
            let rel = dir.hasPrefix(root) ? String(dir.dropFirst(root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : dir
            byDir[rel, default: []].append(u)
        }
        return byDir
    }

    private func readAlbum(id: Int64, folder: PhoneFolder, base: URL, rel: String, files: [URL], old: PhoneAlbum?) async -> PhoneAlbum? {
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
        let root = base.standardizedFileURL.path
        for u in files {
            let path = u.standardizedFileURL.path
            let relFile = path.hasPrefix(root) ? String(path.dropFirst(root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : u.lastPathComponent
            let values = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            bytes += size
            let key = "f\(folder.id)/\(relFile)|\(size)|\(Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0))"
            // 文件没变过：用上次读好的，不再打开
            if let o = old?.tracks.first(where: { $0.key == key }) {
                items.append(Item(track: o, name: u.lastPathComponent))
                continue
            }
            guard let m = await AudioTags.read(u) else { continue }
            let frames = m.sampleRate == 44100 ? Int(m.samples) : Int((Double(m.samples) * 44100 / Double(m.sampleRate)).rounded())
            guard frames > 0 else { continue }
            let t = PhoneTrack(id: 0, title: m.title ?? AudioTags.titleFromName(u.deletingPathExtension().lastPathComponent), artist: m.artist,
                               trackNo: m.trackNo ?? 0, discNo: m.discNo ?? 0, frames: frames, file: relFile, key: key, sha: nil,
                               format: u.pathExtension.uppercased(), sampleRate: m.sampleRate, bits: m.bits)
            items.append(Item(track: t, album: m.album, albumArtist: m.albumArtist, year: m.year, genre: m.genre, picture: m.picture, name: u.lastPathComponent))
        }
        guard !items.isEmpty else { return nil }
        items.sort {
            if $0.track.discNo != $1.track.discNo { return $0.track.discNo < $1.track.discNo }
            if $0.track.trackNo != $1.track.trackNo, $0.track.trackNo > 0, $1.track.trackNo > 0 { return $0.track.trackNo < $1.track.trackNo }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        var tracks = items.map { $0.track }
        for i in tracks.indices {
            tracks[i].id = id * 1000 + Int64(i)
            if tracks[i].trackNo == 0 { tracks[i].trackNo = i + 1 }
        }
        // 专辑名、艺人：标签里有就用标签的，没有就用目录名
        let dirName = rel.isEmpty ? folder.name : (rel as NSString).lastPathComponent
        let fresh = items.first { $0.album != nil || $0.albumArtist != nil || $0.picture != nil }
        let title = items.compactMap { $0.album }.first ?? old?.title ?? dirName
        let artists = items.compactMap { $0.track.artist }.filter { !$0.isEmpty }
        let artist = items.compactMap { $0.albumArtist }.first ?? (Set(artists).count == 1 ? artists[0] : old?.artist ?? "")
        // 封面：目录里的图片文件优先，没有就用歌里带的
        var hasCover = old?.hasCover ?? false
        var coverRev = old?.coverRev ?? 0
        if old == nil || fresh != nil {
            let dir = rel.isEmpty ? base : base.appendingPathComponent(rel)
            var data: Data?
            if let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                let images = list.filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
                let best = images.first { PhoneLibrary.imageNames.contains($0.deletingPathExtension().lastPathComponent.lowercased()) } ?? images.first
                data = best.flatMap { try? Data(contentsOf: $0) }
            }
            data = data ?? items.compactMap { $0.picture }.first
            if let d = data, let img = UIImage(data: d), let jpg = img.scaledJPEG(maxSide: 1200) {
                hasCover = (try? jpg.write(to: coverURL(id, .folder), options: .atomic)) != nil
                coverRev += 1
            }
        }
        return PhoneAlbum(id: id, kind: .folder, title: title, artist: artist, year: items.compactMap { $0.year }.first ?? old?.year ?? "",
                          genre: items.compactMap { $0.genre }.first ?? old?.genre, label: nil, added: old?.added ?? Int64(Date().timeIntervalSince1970),
                          tracks: tracks, hasCover: hasCover, coverRev: coverRev, bytes: bytes, folder: folder.id, path: rel, sentLib: old?.sentLib)
    }
}

/// 一个音频文件的长度、格式和标签。FLAC 自己读文件头（系统读不全它的标签），别的格式问系统
struct AudioTags {
    var sampleRate = 0
    var bits = 0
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

    static func read(_ url: URL) async -> AudioTags? {
        if url.pathExtension.lowercased() == "flac", let t = flac(url) { return t }
        return await system(url)
    }

    /// “01 - 歌名”“01. 歌名”“1 歌名”→ 歌名
    static func titleFromName(_ name: String) -> String {
        var s = Substring(name)
        let digits = s.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3, digits.count < s.count {
            s = s.dropFirst(digits.count)
            s = s.drop { $0 == " " || $0 == "." || $0 == "-" || $0 == "_" }
        }
        return s.isEmpty ? name : String(s)
    }

    private static func number(_ s: String?) -> Int? {
        guard let s = s else { return nil }
        return Int(s.prefix { $0.isNumber })
    }

    private static func flac(_ url: URL) -> AudioTags? {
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
        var last = false
        while !last {
            guard let b = take(4) else { break }
            last = b[0] & 0x80 != 0
            let type = b[0] & 0x7F
            let len = Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            if type == 0 || type == 4 || (type == 6 && t.picture == nil) {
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
        return t
    }

    private static func system(_ url: URL) async -> AudioTags? {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0 else { return nil }
        var t = AudioTags()
        t.sampleRate = Int(f.fileFormat.sampleRate)
        t.samples = f.length
        t.bits = (f.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int) ?? 0
        guard t.sampleRate > 0 else { return nil }
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return t }
        for i in items {
            guard let k = i.commonKey else { continue }
            if k == .commonKeyArtwork {
                if t.picture == nil { t.picture = try? await i.load(.dataValue) }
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
        return t
    }
}
