// 调试版里的自检（正式包里没有）：照着人会做的顺序把“手机里的歌”和手机直连走一遍，结果写进 Documents/selftest.log。
// 在模拟器上跑：-phoneSelfTest http://电脑播放器 -shotDirect 假转盘的地址:端口 -selfTestFolder 一个放着歌的文件夹
// 日志是给开发看的，所以写英文，不进界面，也不翻译。
#if DEBUG
import AVFoundation
import Foundation
import UIKit
#if canImport(MiaowDirect)
import MiaowDirect
#endif

@MainActor
enum PhoneSelfTest {
    private struct Transport: Codable { var connected: Bool; var firmware: String? }      // 转盘接没接上
    private static var failures: [String] = []
    private static var logURL: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("selftest.log") }
    private static let t0 = Date()
    /// 主界面听这个通知，走到某一页（MainView.show）
    static let show = Notification.Name("PhoneSelfTest.show")
    /// “手机里的歌”那一页要翻到最底下再截图
    @MainActor static var songsEnd = false
    /// 主界面替“手机里的歌”打开一张专辑时记下：开在第几栏、它底下压着几页（"tab 3 under 2"）
    @MainActor static var opened = ""

    static func runIfAsked(_ store: Store) {
        guard let desktop = UserDefaults.standard.string(forKey: "phoneSelfTest") else { return }
        try? FileManager.default.removeItem(at: logURL)
        Discovery.searches = false              // 自检只碰给它的那台假电脑：不在真的 Wi-Fi 上找播放器
        store.followsCable = false
        let cable = UserDefaults.standard.bool(forKey: "selfTestCable")
        let cloud = UserDefaults.standard.bool(forKey: "selfTestCloud")
        let local = UserDefaults.standard.bool(forKey: "selfTestLocal")
        let handover = UserDefaults.standard.bool(forKey: "selfTestHandover")
        let formats = UserDefaults.standard.bool(forKey: "selfTestFormats")
        let cue = UserDefaults.standard.bool(forKey: "selfTestCue")
        let covers = UserDefaults.standard.bool(forKey: "selfTestCovers")
        let wall = UserDefaults.standard.bool(forKey: "selfTestWall")
        let groups = UserDefaults.standard.bool(forKey: "selfTestGroups")
        let background = UserDefaults.standard.bool(forKey: "selfTestBackground")
        Task {
            if background { await runBackground(store) }
            else if groups { await runGroups(store, desktop: desktop) }
            else if wall { await runWall(store, desktop: desktop) }
            else if covers { await runCovers() }
            else if cue { await runCue() }
            else if formats { await runFormats() }
            else if handover { await runHandover(store, desktop: desktop) }
            else if local { await runLocal(store, desktop: desktop) }
            else if cloud { await runCloud(store, desktop: desktop) }
            else if cable { await runCable(store, desktop: desktop) } else { await run(store, desktop: desktop) }
            log(failures.isEmpty ? "RESULT PASS" : "RESULT FAIL \(failures.count): " + failures.joined(separator: " | "))
        }
    }

    private static func log(_ s: String) {
        let line = String(format: "%7.2f ", Date().timeIntervalSince(t0)) + s + "\n"
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: logURL)
        }
        print("SELFTEST " + line, terminator: "")
    }

    private static func check(_ ok: Bool, _ what: String) {
        log((ok ? "ok    " : "FAIL  ") + what)
        if !ok { failures.append(what) }
    }

    private static func wait(_ seconds: Double, _ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return cond()
    }

    private static func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    /// 走到某一页，等它画好，记一行 SHOT（外面的脚本看到这行就截图），再留够截图的时间
    private static func shot(_ name: String, page: String) async {
        NotificationCenter.default.post(name: show, object: page)
        await sleep(1.5)
        log("SHOT " + name)
        await sleep(3)
    }
    private static func f1(_ x: Double) -> String { String(format: "%.1f", x) }

    private static func line(_ r: PhoneLibrary.FolderScan?) -> String {
        guard let r = r else { return "no scan report" }
        return "seen \(r.files) files in \(r.dirs) folders (\(r.typeList)), songs \(r.audio), cloud \(r.cloud), other formats \(r.otherCount), "
            + "albums \(r.albums), tracks \(r.tracks), unreadable \(r.unreadable)\(r.examples.isEmpty ? "" : " " + r.examples.joined(separator: "; ")), "
            + "under 4 kB \(r.broken), place \(r.place), found \(r.resolved), granted \(r.granted), bookmark \(r.bookmark ?? "-"), error \(r.error ?? "-"), \(f1(r.seconds)) s"
    }

    /// 专辑自己的封面：目录里的哪一张图片算封面；歌里带的排在目录图片前面
    private static func pictures(_ lib: PhoneLibrary, folder: Int64, album a: PhoneAlbum, dir: URL) async {
        func pick(_ names: [String]) -> String { PhoneLibrary.bestPicture(names.map { URL(fileURLWithPath: "/x/" + $0) })?.lastPathComponent ?? "-" }
        let cases: [([String], String)] = [
            (["李小沛 竹吟BSCD-CD.jpg", "李小沛 竹吟BSCD-BACK.jpg", "李小沛 竹吟BSCD-COVER.jpg"], "李小沛 竹吟BSCD-COVER.jpg"),     // 不翻译
            (["封底.jpg", "封面.jpg"], "封面.jpg"), (["back.jpg", "Folder.jpg.jpg"], "Folder.jpg.jpg"), (["B.jpg", "C.jpg", "A.jpg"], "A.jpg"),     // 不翻译
            (["02.jpg", "01.jpg"], "01.jpg"), (["封底.jpg", "CD.jpg"], "-"), (["碟面.jpg", "盒面.jpg"], "盒面.jpg"),     // 不翻译
            (["Get Back-back.png", "Get Back-cover.png"], "Get Back-cover.png"), (["a.jpg", "cover.jpg", "front cover.jpg"], "cover.jpg"),
            ([".cover.jpg.icloud", "01 song.flac"], "cover.jpg"), ([".DS_Store", "notes.txt"], "-"), (["Back Cover.jpg"], "-"),
            (["Disc1.jpg", "Booklet03.jpg", "IMG_0412.jpg"], "IMG_0412.jpg"),
            (["穆特卡门幻想曲BACK.jpg", "穆特卡门幻想曲COVER.jpg"], "穆特卡门幻想曲COVER.jpg"), (["ml_001 - 副本.jpg", "ml_001.jpg", "CD.jpg"], "ml_001.jpg"),     // 不翻译
            (["11.webp.jpg", "22.webp.jpg"], "11.webp.jpg"), (["cd.jpg"], "-"), (["云淡风清.jpg"], "云淡风清.jpg"), (["a.jpg", "Folder.jpg.jpg"], "Folder.jpg.jpg"),     // 不翻译
        ]
        let wrong = cases.filter { pick($0.0) != $0.1 }.map { "\($0.0) gives \(pick($0.0))" }
        check(wrong.isEmpty, "which picture of a directory is the cover (\(cases.count) sets of names)" + (wrong.isEmpty ? "" : ": " + wrong.joined(separator: "; ")))

        check(a.coverSource == "tag" && a.dirPicture == "", "the cover came from inside the file, the directory has no picture (\(a.coverSource ?? "-"), \(a.dirPicture ?? "-"))")
        // 后来目录里放进了两张图片（一张封底、一张封面）：记下哪张是封面，可是歌里带的排在目录图片前面，封面不换
        func picture(_ c: UIColor) -> Data? {
            UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { g in c.setFill(); g.fill(CGRect(x: 0, y: 0, width: 300, height: 300)) }.jpegData(compressionQuality: 0.9)
        }
        let front = dir.appendingPathComponent("selftest-COVER.jpg"), back = dir.appendingPathComponent("selftest-BACK.jpg")
        guard (try? picture(.systemTeal)?.write(to: front)) != nil, (try? picture(.systemRed)?.write(to: back)) != nil else { check(false, "two pictures written into the album's directory"); return }
        await lib.rescan(folder)
        await sleep(3)
        let b = lib.album(a.id)
        check(b?.dirPicture == "selftest-COVER.jpg", "of two pictures put into the directory later, the cover is noted, not the back cover (\(b?.dirPicture ?? "-"))")
        check(b?.coverSource == "tag" && b?.coverRev == a.coverRev, "the cover from inside the file stays: it comes before the directory's picture (\(b?.coverSource ?? "-"))")
    }

    /// 文件夹扫描：FLAC（带标签和内嵌封面的、不带的）、认不得的格式、照系统给的地址加的文件夹、只有读不了的格式的文件夹
    private static func folders(_ lib: PhoneLibrary, first path: String) async {
        let firstId = lib.folders.first { $0.plainPath == path }?.id ?? -1
        let r = lib.scanReport(firstId)
        log("  scan: " + line(r))
        check(r != nil && r?.unreadable == 0 && r?.cloud == 0, "the folder scan read every song it saw")
        if let a = lib.albums.first(where: { $0.folder == firstId && $0.path == "FLAC Album" }) {
            check(a.tracks.count == 2 && a.tracks.allSatisfy { $0.format == "FLAC" }, "the FLAC album has its 2 tracks (\(a.tracks.count))")
            check(a.title == "自检专辑" && a.artist == "自检乐队", "album name and artist come from the FLAC tags (\(a.title) / \(a.artist))")     // 不翻译
            check(a.tracks.first?.title == "带标签的一首" && a.tracks.first?.trackNo == 1, "track title and number come from the FLAC tags (\(a.tracks.first?.title ?? "-"))")     // 不翻译
            check(a.hasCover, "the cover inside the FLAC file is used")
            check(r?.otherCount == 1, "a format MIAOW cannot read is counted, not read (\(r?.otherCount ?? -1))")
            let bad = await decode(a)
            check(bad == nil, "every FLAC folder track decodes" + (bad.map { ": " + $0 } ?? ""))
            await pictures(lib, folder: firstId, album: a, dir: URL(fileURLWithPath: path).appendingPathComponent("FLAC Album"))
        } else {
            log("  no \"FLAC Album\" inside the test folder: the FLAC checks are skipped")
        }
        #if canImport(MiaowDirect)
        // 手机自己的转换（换采样率、抖动、取整）：内置的测试信号转出来要和电脑版算的校验值一样
        let differs = await Task.detached { Convert441.check() }.value
        check(differs.isEmpty, "the phone's own conversion gives the computer's results on the built-in test signals" + (differs.isEmpty ? "" : ": " + differs.joined(separator: "; ")))
        #endif
        // 24 位的、别的采样率的、单声道的：解出来要和 16 位的原曲是同一段声音。
        // （2026-12-27：真手机上 24 位的歌整首解成了满音量的噪音，而以前这里只读头上 16 帧，看不出来）
        if let deep = lib.albums.first(where: { $0.folder == firstId && $0.path == "Deep Album" }),
           let ref = lib.albums.first(where: { $0.folder == firstId && ($0.path ?? "").isEmpty })?.tracks.first {
            check(deep.tracks.count >= 3, "the album of 24-bit files is listed (\(deep.tracks.count) tracks)")
            // 这几首是把 16 位的原曲原样装进更宽的文件里的：出来应当一位不差（不抖动）
            let untouched = ["deep 24", "deep float", "deep aiff", "deep alac"]
            for t in deep.tracks {
                // 单声道的文件，转出来左右各加各的抖动（和电脑版一样），所以不能靠“左右相等”认，看歌名
                let m = await alike(t, ref, mono: t.title.contains("mono"))
                let kind = "\(t.format ?? "?") \(t.bits ?? 0) bit \(t.sampleRate ?? 0) Hz"
                check(m.r > 0.99, "\(t.title) (\(kind)) decodes to the same sound as the 16-bit original (match \(String(format: "%.4f", m.r))\(m.note))")
                if untouched.contains(t.title) {
                    check(m.diff == 0, "\(t.title): 16-bit content inside a wider file comes out untouched (largest difference \(m.diff))")
                } else if t.title == "deep low bits" {
                    // 真 24 位的（原曲下面加了不到半个刻度的低位）：抖动、取整以后离原曲不超过一个刻度
                    check(m.diff == 1, "\(t.title): real 24-bit samples are dithered and stay within one 16-bit step of the original (largest difference \(m.diff))")
                }
            }
            for name in untouched + ["deep low bits", "deep mono", "deep 96"] {
                check(deep.tracks.contains { $0.title == name }, "the test album has the track \"\(name)\"")
            }
        } else {
            log("  no \"Deep Album\" inside the test folder: the 24-bit checks are skipped")
        }
        // 再扫一遍：专辑和编号都不变（没变过的歌不重读）
        let ids = lib.albums.filter { $0.folder == firstId }.map { $0.id }
        await lib.rescan(firstId)
        check(lib.albums.filter { $0.folder == firstId }.map { $0.id } == ids && !ids.isEmpty, "a second scan keeps the same albums and numbers")
        check(lib.folders.first { $0.id == firstId }?.done == true, "the folder is marked as scanned to its end")
        // 上次没扫完的文件夹（这里：加了还没扫），打开 App 时接着扫
        let later = (path as NSString).deletingLastPathComponent + "/Selftest Bookmark"
        if FileManager.default.fileExists(atPath: later) {
            await lib.addFolder(path: later, scan: false)
            let f = lib.folders.first { $0.plainPath == later }
            check(f != nil && f?.done != true && !lib.albums.contains { $0.folder == f?.id }, "a folder that was never scanned has no albums yet")
            await lib.resume()
            check(lib.folders.first { $0.plainPath == later }?.done == true && lib.albums.filter { $0.folder == f?.id }.count == 1, "the unfinished folder is scanned when the app comes back")
            if let id = f?.id { lib.removeFolder(id) }
        }
        // 照系统的文件夹选择给的那种地址加（书签那条路）；再加一个里面只有读不了的格式的
        let parent = (path as NSString).deletingLastPathComponent
        for (name, albums) in [("Selftest Bookmark", 1), ("Selftest Unsupported", 0), ("Selftest Broken", 0)] {
            let dir = parent + "/" + name
            guard FileManager.default.fileExists(atPath: dir) else { log("  no \(name) folder: skipped"); continue }
            let added = await lib.addFolder(URL(fileURLWithPath: dir, isDirectory: true))
            let f = lib.folders.first { $0.name == name }
            let n = lib.albums.filter { $0.folder == f?.id }.count
            let rep = f.flatMap { lib.scanReport($0.id) }
            log("  \(name): " + line(rep))
            check(added && f != nil && n == albums, "\(name): added by its address, \(albums) album(s) (\(n))")
            if name == "Selftest Unsupported" {
                check(rep?.audio == 0 && (rep?.otherCount ?? 0) > 0, "\(name): says the songs are in formats it cannot read")
                if let id = f?.id { await shot("3b-folder-unreadable", page: "folder \(id)") }
            } else if name == "Selftest Broken" {
                // 名字是歌、里面是一句报错的文件（下载失败留下的）
                check(rep?.audio == 2 && rep?.unreadable == 2 && rep?.broken == 2, "\(name): the two files that hold an error text instead of music are told apart")
                if let id = f?.id { await shot("3c-folder-broken", page: "folder \(id)") }
            } else {
                check(rep?.bookmark?.hasPrefix("ok") == true, "\(name): the bookmark for the next launch resolves (\(rep?.bookmark ?? "-"))")
            }
            if let id = f?.id {
                lib.removeFolder(id)
                check(!lib.folders.contains { $0.id == id } && !lib.albums.contains { $0.folder == id }, "\(name): removed again, its albums are gone")
            }
        }
    }

    /// 这首解出来的声音和 ref 那首（同一段音乐的 16 位 / 44.1 kHz 原曲）有多像：取第 5 到第 8 秒，
    /// r = 左声道的相关系数（前后错开 64 个采样以内取最像的；mono：这首是单声道的，和原曲左右相加的比），diff = 不错开时两个声道逐个采样的最大差
    private static func alike(_ t: PhoneTrack, _ ref: PhoneTrack, mono: Bool) async -> (r: Double, diff: Int, note: String) {
        await Task.detached { () -> (Double, Int, String) in
            let from = 220500, n = 132300
            func samples(_ x: PhoneTrack) -> [Int16]? {
                guard let d = try? PhoneLibrary.shared.pcm(key: PhoneLibrary.pcmKey(x), from: from, count: n), d.count == n * 4 else { return nil }
                return d.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            }
            guard let a = samples(ref), let b = samples(t) else { return (0, Int.max, ", could not be decoded") }
            var diff = 0
            for i in 0..<(2 * n) { diff = max(diff, abs(Int(a[i]) - Int(b[i]))) }
            let x = (0..<n).map { mono ? Double(a[2 * $0]) + Double(a[2 * $0 + 1]) : Double(a[2 * $0]) }
            let y = (0..<n).map { Double(b[2 * $0]) }
            var best = 0.0, bestLag = 0
            for lag in -64...64 {
                let lo = max(0, -lag), hi = min(n, n - lag)
                var xy = 0.0, xx = 0.0, yy = 0.0
                for i in lo..<hi { xy += x[i] * y[i + lag]; xx += x[i] * x[i]; yy += y[i + lag] * y[i + lag] }
                let r = xx > 0 && yy > 0 ? xy / (xx * yy).squareRoot() : 0
                if r > best { best = r; bestLag = lag }
            }
            return (best, diff, (mono ? ", against left + right" : "") + (bestLag != 0 ? ", \(bestLag) samples apart" : ""))
        }.value
    }

    /// 每首歌读头上几帧：第一次读会把整首解出来，下载的还要和电脑给的 SHA 对上
    private static func decode(_ a: PhoneAlbum) async -> String? {
        await Task.detached { () -> String? in
            for t in a.tracks {
                do { _ = try PhoneLibrary.shared.pcm(key: PhoneLibrary.pcmKey(t), from: 0, count: 16) }
                catch { return "\(t.title): \(error.localizedDescription)" }
            }
            return nil
        }.value
    }

    /// 第二种跑法（-selfTestCable 1）：线在谁手上谁放。连着电脑、转盘“插”在手机上（-shotDirect）时应当自己切到手机直连；
    /// 那块转盘要是手机驱动不了（-selfTestRefused 1，-shotDirect 指向一块停在安全模式里的板子），应当自己回到电脑
    private static func runCable(_ store: Store, desktop: String) async {
        let refused = UserDefaults.standard.bool(forKey: "selfTestRefused")
        log("start (cable\(refused ? ", a transport that cannot be driven" : "")), desktop \(desktop), direct \(UserDefaults.standard.string(forKey: "shotDirect") ?? "-")")
        guard PhoneMode.available else { log("this build has no direct module: skipped"); return }

        // ---- 一台电脑也不认得，停在找电脑的首页：转盘插在手机上，也自己进手机直连 ----
        store.forget()
        check(store.api == nil && store.computer == nil, "no computer known: the app is on the opening page")
        store.followsCable = true
        let opened = Date()
        check(await wait(8) { store.isPhone }, "on the opening page with the transport on the phone, phone mode starts by itself")
        log("switched after \(f1(Date().timeIntervalSince(opened))) s, toast: \(store.toast ?? "-")")
        if refused {
            check(await wait(25) { !store.isPhone && store.api == nil }, "the phone cannot drive this transport: back to the opening page by itself")
            log("back after \(f1(Date().timeIntervalSince(opened))) s, toast: \(store.toast ?? "-")")
        } else {
            check(await wait(15) { store.isPhone && store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
            store.leavePhone()
            check(await wait(8) { !store.isPhone && store.api == nil }, "leaving by hand returns to the opening page")
        }
        await sleep(4)
        check(!store.isPhone && store.api == nil, "and it stays on the opening page while the cable is in")
        log(refused ? "SHOT 10-open-refused-row" : "SHOT 10-open-cable-row")
        await sleep(3)
        store.followsCable = false
        store.forgetCableChoice()

        // ---- 认得一台电脑 ----
        do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player: \(error.localizedDescription)"); return }
        guard let libId = store.info?.lib else { check(false, "the desktop reports a library id"); return }
        store.followsCable = true
        let asked = Date()
        check(await wait(8) { store.isPhone }, "with the transport on the phone, phone mode starts by itself")
        log("switched after \(f1(Date().timeIntervalSince(asked))) s, toast: \(store.toast ?? "-")")
        if refused {
            check(await wait(25) { !store.isPhone && store.info?.lib == libId }, "the phone cannot drive this transport: back to the computer by itself")
            log("back after \(f1(Date().timeIntervalSince(asked))) s, toast: \(store.toast ?? "-")")
            await shot("11-cable-refused", page: "albums")
            await sleep(3)
            check(!store.isPhone, "and it stays on the computer while the cable is in")
        } else {
            check(await wait(15) { store.isPhone && store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
            await sleep(6)
            check(store.isPhone, "and it stays in phone mode")
            // 手机里一首歌都没有时插上转盘：墙是空的，那句话要让人照着做得成（先拔下来、连上电脑、下载、再插回来）。
            // 只有手机里真的没有歌才看得到这一页（刚装上的模拟器）；有歌就只记一行
            await store.reloadAlbums()
            if store.albums.isEmpty { await shot("11b-player-wall-empty", page: "albums") }
            else { log("the phone has \(store.albums.count) albums: no shot of the empty player wall") }
            check(store.albums.allSatisfy({ $0.id > 0 }), "plugged in with the computer on: the wall has none of the computer's albums (\(store.albums.count) of the phone's)")
            store.leavePhone()
            check(await wait(8) { !store.isPhone && store.info?.lib == libId }, "leaving by hand returns to the computer")
            await sleep(4)
            check(!store.isPhone, "left by hand with the cable in: stays on the computer")
        }
        store.followsCable = false
    }

    /// 第三种跑法（-selfTestCloud 1，-selfTestFolder 指向一个文件夹）：里面的歌和封面“还在云上”（假装的，PhoneLibrary.pretend）。
    /// 应当照样列出来；放到哪首取哪首，后面的提前取；来不及就等；取不下来要说清楚；读过以后又被收回云上的，长度不丢、还能放
    private static func runCloud(_ store: Store, desktop: String) async {
        let lib = PhoneLibrary.shared
        guard let path = UserDefaults.standard.string(forKey: "selfTestFolder") else { check(false, "a folder for the cloud test was given"); return }
        log("start (cloud), desktop \(desktop), direct \(UserDefaults.standard.string(forKey: "shotDirect") ?? "-")")
        let all = (FileManager.default.enumerator(atPath: path)?.allObjects as? [String] ?? []).sorted()
        let songs = all.filter { ["wav", "flac"].contains(($0 as NSString).pathExtension) }
        // “02 late” 下载得特别慢：上一首放完了它还没到
        for f in all where songs.contains(f) || f.hasSuffix(".jpg") {
            PhoneLibrary.pretend(cloud: path + "/" + f, seconds: f.contains("late") ? 30 : 1.5)
        }
        log("  pretending these are still in the cloud: \(songs.joined(separator: ", "))")

        // ---- 1. 扫描：一首都没下载，也都列出来 ----
        await lib.addFolder(path: path)
        let fid = lib.folders.first { $0.plainPath == path }?.id ?? -1
        let r = lib.scanReport(fid)
        log("  scan: " + line(r))
        check(r?.cloud == songs.count && r?.audio == 0 && r?.unread == songs.count && r?.unreadable == 0, "the scan sees \(songs.count) songs, all in the cloud, and reads none of them")
        func album(_ dir: String) -> PhoneAlbum? { lib.albums.first { $0.folder == fid && $0.path == dir } }
        guard let a = album("Cloud Album"), let slow = album("Slow Album"), let away = album("Away Album") else {
            check(false, "albums whose songs are all in the cloud are listed (\(lib.albums.filter { $0.folder == fid }.map { $0.path ?? "" }))"); return
        }
        check(a.tracks.count == 3 && a.tracks.allSatisfy { !$0.known && $0.cloud == true }, "the album is listed with its 3 songs, none read yet")
        check(a.title == "Cloud Album" && a.tracks.map { $0.title } == ["one", "two", "three"] && a.tracks.map { $0.trackNo } == [1, 2, 3],
              "names and numbers come from the file names (\(a.title): \(a.tracks.map { "\($0.trackNo) \($0.title)" }))")
        check(!a.hasCover && a.dirPicture == "cover.jpg", "no cover yet: the picture is in the cloud as well (noted: \(a.dirPicture ?? "-"))")
        check(await wait(10) { lib.album(a.id)?.hasCover == true && lib.album(a.id)?.coverSource == "dir" },
              "the cover picture is fetched by itself after the scan: no song read, the album not opened")
        check(lib.album(a.id)?.tracks.allSatisfy { !$0.known && $0.cloud == true } == true, "and the songs stay in the cloud")
        let ids = a.tracks.map { $0.id }

        // ---- 2. 手机直连 ----
        do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player: \(error.localizedDescription)"); return }
        await shot("12-cloud-folder", page: "folder \(fid)")
        guard PhoneMode.available else { log("this build has no direct module: the playing part is skipped"); return }
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered")
        check(await wait(15) { store.isPhone && store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
        await store.reloadAlbums()
        await shot("13-cloud-album", page: "album \(a.id)")
        check(await wait(10) { lib.album(a.id)?.hasCover == true }, "the album page has its cover picture")

        // 整张从头放：第一首先取再放，后面的提前取，一首接一首
        var asked = Date()
        await store.playAlbum(a.id)
        check(store.state?.preparing == true && store.state?.pending?.id == ids[0] && store.state?.awaitingCloud == true && store.state?.status.map { s in !s.isEmpty } == true,
              "says that it is getting the song from the cloud (\(store.state?.status ?? "-"))")
        check(await wait(180) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[0] }, "the first song is fetched, then plays")
        log("first sound \(f1(Date().timeIntervalSince(asked))) s after play")
        let one = lib.album(a.id)?.tracks[0]
        check(one?.known == true && one?.frames == 529200 && one?.cloud == nil, "its length is known now (\(one?.frames ?? -1) frames)")
        check(await wait(20) { lib.album(a.id)?.tracks[1].known == true }, "the next song is fetched ahead while the first plays")
        await shot("14-cloud-album-playing", page: "album \(a.id)")
        check(await wait(60) { store.state?.playing == true && store.state?.track?.id == ids[1] }, "the second song follows by itself")
        check(await wait(60) { store.state?.playing == true && store.state?.track?.id == ids[2] }, "and the third")
        check(await wait(60) { store.state?.state == "stopped" && store.state?.preparing != true }, "the queue ends after the last song")
        let done = lib.album(a.id)
        check(done?.tracks.allSatisfy { $0.known && $0.cloud == nil } == true, "all three have been read")
        check(done?.title == "自检专辑" && done?.artist == "自检乐队", "album name and artist come from the tags of the one song that has them (\(done?.title ?? "-") / \(done?.artist ?? "-"))")     // 不翻译
        check(done?.tracks.map { $0.id } == ids && done?.tracks.map { $0.trackNo } == [1, 2, 3], "numbers stay as they were")

        // 下一首来不及取：上一首放完，等它，取到了接着放
        let sid = slow.tracks.map { $0.id }
        asked = Date()
        await store.playAlbum(slow.id)
        check(await wait(180) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == sid[0] }, "slow album: the first song plays")
        check(await wait(40) { store.state?.preparing == true && store.state?.pending?.id == sid[1] }, "its next song is not there in time: the player waits for it")
        log("  waiting, notice: \(store.state?.status ?? "-")")
        check(store.state?.awaitingCloud == true && store.state?.status.map { s in !s.isEmpty } == true, "while it waits it says that the song is being downloaded and will play by itself")
        // 底部播放栏这时候说的是短的那一句
        await shot("14b-cloud-wait", page: "album \(slow.id)")
        check(await wait(120) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == sid[1] }, "and plays it when it has arrived")
        log("slow album took \(f1(Date().timeIntervalSince(asked))) s to reach its second song")
        await store.stopPlay()
        check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")

        // 没有网：取不下来，说清楚，不卡在“正在准备”
        PhoneLibrary.pretendOffline = true
        await store.playAlbum(away.id)
        check(await wait(15) { store.state?.preparing != true && store.state?.state == "stopped" && store.state?.status == PhoneMode.cloudFailed },
              "without a network it says that the song cannot be fetched (\(store.state?.status ?? "-"))")
        check(store.state?.failedAlbum == away.id, "and which album it belongs to, for the line on the album page")
        await shot("15-cloud-offline", page: "album \(away.id)")
        PhoneLibrary.pretendOffline = false
        await store.toggle()
        check(await wait(180) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == away.tracks[0].id }, "with the network back, play fetches and plays it")
        await store.stopPlay()
        check(await wait(5) { store.state?.state == "stopped" }, "stop")

        // 读过的歌被系统收回云上：重新扫描，长度和名字都还在，只多一个“在云上”的记号；再放，取回来照样放
        if let t = lib.album(a.id)?.tracks[0], let al = lib.album(a.id), let u = lib.fileURL(al, t) {
            PhoneLibrary.pretend(cloud: u.path, seconds: 1.5)
            await lib.rescan(fid)
            let back = lib.album(a.id)?.tracks[0]
            check(back?.id == t.id && back?.known == true && back?.frames == t.frames && back?.cloud == true && back?.title == t.title,
                  "a song the system took back to the cloud keeps its length and name, and is marked as in the cloud")
            check(lib.scanReport(fid)?.cloud == 1 && lib.scanReport(fid)?.unread == 0, "the scan counts it as in the cloud, already read")
            check(lib.album(a.id)?.title == "自检专辑" && lib.album(a.id)?.hasCover == true, "the album keeps its name and cover")     // 不翻译
            PhonePCM.shared.forget(PhoneLibrary.pcmKey(t))
            await shot("16-cloud-evicted", page: "album \(a.id)")
            asked = Date()
            await store.playTrack(t.id, single: true)
            check(await wait(180) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == t.id }, "playing it fetches it again and plays")
            log("evicted song took \(f1(Date().timeIntervalSince(asked))) s")
            await sleep(3)
            await store.stopPlay()
            check(await wait(5) { store.state?.state == "stopped" }, "stop")
        } else {
            check(false, "the first song's file is known")
        }
        await shot("17-cloud-folder-after", page: "folder \(fid)")
        store.leavePhone()
        check(await wait(8) { !store.isPhone }, "leaving phone mode returns to the computer")
    }

    /// 自检里“手机自己放”用的那张专辑：文件夹自己的那两首
    private static func ownAlbum(_ lib: PhoneLibrary) async -> PhoneAlbum? {
        guard let path = UserDefaults.standard.string(forKey: "selfTestFolder") else { check(false, "a folder for this test was given"); return nil }
        await lib.addFolder(path: path)
        let fid = lib.folders.first { $0.plainPath == path }?.id ?? -1
        guard let a = lib.albums.first(where: { $0.folder == fid && ($0.path ?? "").isEmpty }), a.tracks.count >= 2, a.tracks.allSatisfy({ $0.known }) else {
            check(false, "the folder's own album has two songs"); return nil
        }
        return a
    }

    /// 第十二种跑法（-selfTestBackground 1）：转盘接在手机上放着歌，切到后台也接着放。记录里写一行 TO BACKGROUND，
    /// 外面的脚本看到就把别的 App 调到前面，45 秒后再把这个 App 调回来。在后台的这段时间里：App 一直在跑、下一首接上了、
    /// 锁屏上的歌名跟着换了。再带 -selfTestNoKeeper 1 跑一遍是对照：不放那一路无声的声音，系统应当把 App 停下
    /// （要是没停，上面那一遍通过了也说明不了什么）
    private static func runBackground(_ store: Store) async {
        final class Ticks { var gap = 0.0; var last = Date() }
        let lib = PhoneLibrary.shared
        let control = UserDefaults.standard.bool(forKey: "selfTestNoKeeper")
        log("start (playing goes on in the background\(control ? ", control: without the silent sound" : "")), direct \(UserDefaults.standard.string(forKey: "shotDirect") ?? "-")")
        guard let own = await ownAlbum(lib) else { return }
        guard PhoneMode.available else { log("this build has no direct module: nothing to test"); return }
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered")
        check(await wait(15) { store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
        check(!PhoneKeeper.shared.debugRunning, "nothing is playing: the silent sound is off")
        await store.playAlbum(own.id)
        check(await wait(40) { store.state?.playing == true && store.state?.track?.albumId == own.id }, "the first song plays (\(store.state?.track?.title ?? "-"))")
        guard let first = store.state?.track else { return }
        await sleep(1.5)
        check(PhoneKeeper.shared.debugRunning == !control, control ? "control: the silent sound stays off" : "while the transport plays, the phone plays its silent sound")
        check(PhoneNowPlaying.shared.debugTitle == first.title, "the lock screen is told the song (\(PhoneNowPlaying.shared.debugTitle ?? "-"))")

        let ticks = Ticks()
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                let now = Date()
                ticks.gap = max(ticks.gap, now.timeIntervalSince(ticks.last))
                ticks.last = now
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        let left = Date()
        log("TO BACKGROUND")
        check(await wait(15) { UIApplication.shared.applicationState == .background }, "the app is in the background")
        // 第一首 20 秒：在后台等到第二首响起来
        let moved = await wait(40) { store.state?.playing == true && store.state?.track != nil && store.state?.track?.id != first.id }
        let stillBack = UIApplication.shared.applicationState == .background
        let second = store.state?.track
        let told = PhoneNowPlaying.shared.debugTitle
        let keeping = PhoneKeeper.shared.debugRunning
        log("  in the background for \(f1(Date().timeIntervalSince(left))) s: next song \(moved ? "started" : "did not start"), still in the background \(stillBack), longest pause \(f1(ticks.gap)) s")
        _ = await wait(60) { UIApplication.shared.applicationState == .active }
        ticker.cancel()
        let pause = ticks.gap
        if control {
            check(pause > 5, "control: without the silent sound the system stops the app in the background (longest pause \(f1(pause)) s)")
        } else {
            check(moved && stillBack, "the next song started while the app was in the background (\(second?.title ?? "-"))")
            check(pause < 3, "the app was never stopped while in the background (longest pause \(f1(pause)) s)")
            check(keeping, "the silent sound was still on")
            check(moved && told == second?.title, "the lock screen was told the new song (\(told ?? "-"))")
        }
        check(UIApplication.shared.applicationState == .active, "the app is in front again")
        await store.stopPlay()
        check(await wait(5) { !PhoneKeeper.shared.debugRunning }, "stopped: the silent sound is off")
        check(await wait(5) { PhoneNowPlaying.shared.debugTitle == nil }, "and the lock screen shows nothing")
        store.leavePhone()
    }

    /// 第十一种跑法（-selfTestGroups 1；电脑的替身这次是 1.8.1 的样子：会回 /v1/albums/tags，另有几张“手机文件夹里也有”的专辑；
    /// -selfTestOld 是另一台 1.8.0 样子的替身）：“分类”那一栏（演示、老电脑、新电脑、手机当播放机）。
    /// 手机当播放机时墙上、分类里只有手机里的专辑；电脑里也有同一张的，照手机自己读到的摆；以前的版本记下的电脑的写法，还照它摆
    private static func runGroups(_ store: Store, desktop: String) async {
        let lib = PhoneLibrary.shared
        log("start (browse by label, conductor, most played; as the player only the phone's albums), desktop \(desktop)")
        func tags() -> [Int64: AlbumTags] { store.tags ?? [:] }
        func kinds() -> [GroupKind] { Groups.kinds(albums: store.albums, tags: tags()) }
        func names(_ k: GroupKind, by: GroupSort = .name) -> [String] { Groups.sorted(Groups.make(k, albums: store.albums, tags: tags()), k, by: by).map { $0.name } }
        func ids(_ k: GroupKind, _ key: String) -> Set<Int64> { Set(Groups.albums(k, key: key, albums: store.albums, tags: tags()).map { $0.id }) }
        func loved() -> [Int64] { Groups.loved(albums: store.albums, tags: tags()).map { $0.id } }
        func go(_ url: String, _ what: String) async -> Bool {
            do { try await store.connect(url) } catch { check(false, "connect to \(what): \(error.localizedDescription)"); return false }
            await store.reloadAlbums()
            await store.loadTags()
            return true
        }

        // ---- 1. 演示 ----
        guard await go(API.demoURL.absoluteString, "the demo") else { return }
        check(store.info?.tags == 1 && tags().count == store.albums.count && !store.albums.isEmpty, "demo: every album comes with what it is grouped by (\(tags().count) of \(store.albums.count))")
        check(kinds() == GroupKind.allCases, "demo: all eight ways to browse are offered (\(kinds().map { $0.rawValue }.joined(separator: " ")))")
        let demoLoved = loved()
        check(demoLoved.count >= 3 && zip(demoLoved, demoLoved.dropFirst()).allSatisfy { (tags()[$0]?.plays ?? 0) >= (tags()[$1]?.plays ?? 0) },
              "demo: the most played albums come first (\(demoLoved.prefix(5).map { "\($0)×\(tags()[$0]?.plays ?? 0)" }.joined(separator: ", ")))")
        let labels = names(.label)
        check(labels.count >= 2 && labels == labels.sorted(by: Groups.before), "demo: labels are listed by name (\(labels.prefix(4).joined(separator: ", ")))")
        check(ids(.conductor, "Marta Solberg") == [10], "demo: a conductor's albums are found")
        await shot("30-groups-demo", page: "groups loved")
        await shot("31-groups-demo-label", page: "groups label")
        await shot("32-groups-demo-composer", page: "groups composer")
        if let first = names(.composer).first { await shot("33-groups-demo-one", page: "group composer " + first) }

        // ---- 2. 老版本的电脑（1.8.0）：没有这些字段，只有艺人 ----
        if let old = UserDefaults.standard.string(forKey: "selfTestOld"), await go(old, "the 1.8.0 computer") {
            check(store.info?.tags == nil && store.tags == nil, "a 1.8.0 computer gives no grouping fields, and the app asks for none")
            var ar: ArtistsPage?
            if let api = store.api { ar = try? await api.get("/v1/artists") }
            check(ar?.artists.isEmpty == false, "its artists are listed the old way (\(ar?.artists.count ?? 0))")
            await shot("34-groups-old", page: "groups label")
        }

        // ---- 3. 1.8.1 的电脑 ----
        guard await go(desktop, "the 1.8.1 computer") else { return }
        guard let libId = store.info?.lib else { check(false, "the desktop reports a library id"); return }
        let t = tags()
        check(store.info?.tags == 1 && t.count == store.albums.count, "a 1.8.1 computer says what every album is grouped by (\(t.count) of \(store.albums.count))")
        check(t[1]?.composers == ["Ludwig van Beethoven"] && t[1]?.conductors == ["试指挥"] && t[1]?.labels == ["试音唱片"] && t[1]?.genre == "classical"     // 不翻译
              && t[1]?.instrument == "orchestra" && t[1]?.plays == 3 && (t[1]?.lastPlayed ?? 0) > 0 && t[1]?.folders?.first?.files == 3,
              "its answer is read: composer, conductor, label, genre, instrument, plays, folder")
        let k = kinds()
        check(k.contains(.composer) && k.contains(.conductor) && k.contains(.label) && k.contains(.genre) && k.contains(.instrument) && !k.contains(.performer),
              "what nobody is listed under is not offered (\(k.map { $0.rawValue }.joined(separator: " ")))")
        check(ids(.label, "试音唱片") == [1, 2, 11] && ids(.label, "另一家唱片") == [2], "an album under two labels is in both")     // 不翻译
        check(loved() == [11, 1], "most played: the two albums that were played, the one played more first (\(loved()))")
        check(names(.genre) == [Groups.genreName("classical"), Groups.genreName("jazz"), Groups.genreName("pop"), Groups.genreName("")],
              "genres in their fixed order, what has none last (\(names(.genre).joined(separator: ", ")))")
        await shot("35-groups-computer", page: "groups label")
        await shot("36-groups-computer-loved", page: "groups loved")

        // ---- 4. 手机当播放机：墙上、分类里只有手机里的专辑，电脑开着也一样 ----
        lib.selfTestForgetTwins()       // 以前的版本记下的“电脑里也有这张”不算：这一轮从没记过开始
        guard let own = await ownAlbum(lib) else { return }
        func mine(_ dir: String) -> PhoneAlbum? { lib.albums.first { $0.folder == own.folder && $0.path == dir } }
        guard let deep = mine("Deep Album") else { check(false, "the test folder has the album this test needs"); return }
        for a in lib.albums where a.kind == .downloaded && a.lib == libId { lib.remove(album: a.id) }
        guard PhoneMode.available else { log("this build has no direct module: the phone-mode part is skipped"); return }
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered")
        guard let papi = store.api else { check(false, "phone mode answers"); return }
        func onWall(_ id: Int64) -> Bool { store.albums.contains { $0.id == id } }
        // 以前的版本里电脑的专辑几秒内就上了墙，两边都有的那张换成电脑写的名字：多等一会儿再看
        await sleep(12)
        await store.reloadAlbums()
        log("on the wall: " + store.albums.map { "\($0.id) \($0.name)" }.joined(separator: ", "))
        check(onWall(deep.id) && !store.albums.contains(where: { $0.id < 0 }), "as the player the wall has the phone's albums and none of the computer's")
        let d = store.album(deep.id), asRead = lib.album(deep.id)
        check(asRead != nil && d?.title == asRead?.title && d?.artist == asRead?.artist, "an album the computer has too is listed under what the phone itself read (\(d?.name ?? "-") / \(d?.artist ?? "-"))")
        check(lib.album(deep.id)?.twin == nil, "and nothing about the computer's copy is noted on the phone")
        let found: SearchPage? = try? await papi.get("/v1/search", ["q": "电脑认出"])     // 不翻译
        check(found != nil && found?.albums.isEmpty == true, "searching for the name the computer has for it finds nothing")
        await store.loadTags()
        let pt = tags()
        check(pt[deep.id] != nil && !pt.keys.contains(where: { $0 < 0 }), "browsing in phone mode has only the phone's albums (\(pt.count))")
        let before = pt[deep.id]?.plays ?? 0
        await shot("37-player-wall", page: "albums")
        await shot("38-player-album", page: "album \(deep.id)")
        await shot("39-groups-phone", page: "groups label")
        await shot("40-groups-phone-loved", page: "groups loved")

        // 放它：算手机上的一次
        check(await wait(15) { store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
        await store.playAlbum(deep.id)
        check(await wait(20) { store.state?.track?.albumId == deep.id && store.state?.state == "playing" }, "the phone's copy plays (album \(store.state?.track?.albumId ?? 0), \(store.state?.state ?? "-"))")
        var counted = false
        for _ in 0..<10 where !counted {
            await store.loadTags()
            counted = (tags()[deep.id]?.plays ?? 0) == before + 1
            if !counted { await sleep(0.5) }
        }
        check(counted, "playing it on the phone counts one more play (\(tags()[deep.id]?.plays ?? 0), was \(before))")
        await store.stopPlay()

        // ---- 5. 只在手机里的专辑：照歌里写的作曲、指挥、乐团、出版社归类 ----
        let extra = ((UserDefaults.standard.string(forKey: "selfTestFolder") ?? "") as NSString).deletingLastPathComponent + "/Selftest Credits"
        var extraId: Int64?
        if FileManager.default.fileExists(atPath: extra) {
            await lib.addFolder(path: extra)
            let cf = lib.folders.first { $0.plainPath == extra }?.id ?? -1
            extraId = cf
            func credit(_ dir: String) -> PhoneAlbum? { lib.albums.first { $0.folder == cf && $0.path == dir } }
            func said(_ l: [String]?) -> String { l?.joined(separator: " | ") ?? "-" }
            let read = await wait(20) { let l = lib.albums.filter { $0.folder == cf }; return l.count == 3 && l.allSatisfy { $0.credits == 1 } }
            check(read, "the songs of the three albums that are only on the phone were read for who composed, conducted, played and published them (\(lib.albums.filter { $0.folder == cf }.count) albums)")
            let mass = credit("Mass")?.own, m4a = credit("M4A Album")?.own, mp3 = credit("MP3 Album")?.own
            check(mass?.composers == ["Johann Sebastian Bach", "Antonio Vivaldi"], "FLAC: two composer tags give two composers, each once (\(said(mass?.composers)))")
            check(mass?.conductors == ["试指挥甲", "试指挥乙"], "FLAC: two names in one tag are taken apart (\(said(mass?.conductors)))")     // 不翻译
            check(mass?.performers == ["试音合唱团", "试音乐团"], "FLAC: ensemble and orchestra count as who plays, PERFORMER does not (\(said(mass?.performers)))")     // 不翻译
            check(mass?.labels == ["文件里的厂牌", "另一个厂牌"], "FLAC: the label, from LABEL and from ORGANIZATION (\(said(mass?.labels)))")     // 不翻译
            check(m4a?.composers == ["Clara Schumann"] && m4a?.conductors == ["试指挥丙"] && m4a?.labels == ["M4A 厂牌"],     // 不翻译
                  "M4A: composer, conductor, label (\(said(m4a?.composers)) / \(said(m4a?.conductors)) / \(said(m4a?.labels)))")
            check(mp3?.composers == ["Fanny Hensel", "Clara Schumann"] && mp3?.conductors == ["试指挥丁"] && mp3?.labels == ["MP3 厂牌"],     // 不翻译
                  "MP3: composer, conductor, label (\(said(mp3?.composers)) / \(said(mp3?.conductors)) / \(said(mp3?.labels)))")
            await store.reloadAlbums()
            await store.loadTags()
            if let a = credit("Mass"), let b = credit("M4A Album"), let c = credit("MP3 Album") {
                check(ids(.composer, "Clara Schumann") == [b.id, c.id] && ids(.composer, "Johann Sebastian Bach").contains(a.id),
                      "browsing by composer in phone mode: what the songs themselves say (\(ids(.composer, "Johann Sebastian Bach").sorted()))")
                check(ids(.label, "文件里的厂牌") == [a.id] && ids(.conductor, "试指挥丁") == [c.id] && ids(.performer, "试音乐团") == [a.id] && tags()[a.id]?.genre == "classical",     // 不翻译
                      "and by label, conductor, ensemble; the genre tag puts the album into its genre")
            }
            await shot("41-groups-phone-composer", page: "groups composer")
        } else { log("no Selftest Credits folder: reading the songs' own tags is not exercised") }

        // ---- 6. 以前的版本记下的“电脑怎么写这张”：还照它摆；现在不再去问电脑，记下的既不添也不忘 ----
        lib.selfTestRemember(deep.id, PhoneTwin(lib: libId, id: 11, title: "电脑认出的名字", artist: "电脑上的艺人", year: "1999", part: nil))     // 不翻译
        await store.reloadAlbums()
        let kept = store.album(deep.id)
        check(kept?.title == "电脑认出的名字" && kept?.artist == "电脑上的艺人" && kept?.year == "1999",     // 不翻译
              "what an earlier version noted about an album the computer has too is still shown (\(kept?.name ?? "-") / \(kept?.artist ?? "-") / \(kept?.year ?? "-"))")
        await sleep(12)
        check(lib.album(deep.id)?.twin?.id == 11, "and it is not forgotten while the computer is on")
        await shot("43-player-wall-noted", page: "albums")

        if let f = extraId { lib.removeFolder(f) }
        lib.selfTestForgetTwins()
        store.leavePhone()
        check(await wait(6) { !store.isPhone }, "phone mode left")
    }

    /// 第十种跑法（-selfTestWall 1；电脑的替身这次有两张专辑，外面的脚本看到 DESKTOP down / DESKTOP up 这两行就关、开它）：
    /// 两种角色，各管各的专辑。当遥控器时墙上是电脑里的专辑；手机当播放机时墙上只有手机里的（添加的文件夹、从电脑下载的），
    /// 电脑开着也不列它的专辑、搜不到它的歌、不从它那里取歌，电脑关了也不受影响。
    /// 开着的专辑页跟着换边：下载过的换成另一边的那一份，没下载过的退回去。以前的版本边放边取留下的，开 App 时清掉
    private static func runWall(_ store: Store, desktop: String) async {
        let lib = PhoneLibrary.shared
        log("start (two roles, each with its own albums), desktop \(desktop), direct \(UserDefaults.standard.string(forKey: "shotDirect") ?? "-")")
        guard let own = await ownAlbum(lib) else { return }
        do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player: \(error.localizedDescription)"); return }
        guard let libId = store.info?.lib else { check(false, "the desktop reports a library id"); return }
        await store.reloadAlbums()
        let there = store.albums
        guard there.count >= 2 else { check(false, "the desktop has two albums (\(there.count))"); return }
        let one = there[0], two = there[1]
        // 别的跑法下载过的：这里要从“手机里没有”开始
        for a in lib.albums where a.kind == .downloaded && a.lib == libId { lib.remove(album: a.id) }
        guard PhoneMode.available else { log("this build has no direct module: the playing part is skipped"); return }
        func onWall(_ id: Int64) -> Bool { store.albums.contains { $0.id == id } }
        func wallIds() -> [Int64] { store.albums.map { $0.id }.sorted() }
        /// 手机里的专辑（边放边取留下的不算）
        func mine() -> [Int64] { lib.albums.filter { !($0.kind == .downloaded && $0.auto == true) }.map { $0.id }.sorted() }
        func wallText() -> String { store.albums.map { "\($0.id) \($0.name)" }.joined(separator: ", ") }
        func page(_ id: Int64) async -> AlbumDetail? {
            guard let api = store.api else { return nil }
            return try? await api.get("/v1/album", ["id": String(id)])
        }
        /// 直连记录里这句话出现过几次
        func said(_ s: String) -> Int { DirectLog.text().components(separatedBy: s).count - 1 }
        /// 那台假电脑现在答不答话
        func answers() async -> Bool {
            guard let u = URL(string: (desktop.hasSuffix("/") ? String(desktop.dropLast()) : desktop) + "/v1/info") else { return false }
            var r = URLRequest(url: u)
            r.timeoutInterval = 2
            guard let (_, resp) = try? await URLSession.shared.data(for: r) else { return false }
            return (resp as? HTTPURLResponse)?.statusCode == 200
        }
        func up(_ yes: Bool, within s: Double) async -> Bool {
            let end = Date().addingTimeInterval(s)
            while Date() < end {
                if await answers() == yes { return true }
                await sleep(1)
            }
            return false
        }

        // ---- 1. 手机当播放机：墙上只有手机里的专辑，电脑开着也一样 ----
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered")
        guard let papi = store.api else { check(false, "phone mode answers"); return }
        await store.reloadAlbums()
        check(onWall(own.id) && wallIds() == mine(), "as the player the wall lists the phone's own albums (\(store.albums.count))")
        // 以前的版本里电脑的专辑几秒内就上了墙：多等一会儿再看
        await sleep(12)
        await store.reloadAlbums()
        check(wallIds() == mine() && !store.albums.contains(where: { $0.id < 0 }), "and none of the computer's, also 12 s later with the computer on (\(wallText()))")
        let found: SearchPage? = try? await papi.get("/v1/search", ["q": String(two.name.prefix(2))])
        check(found != nil && found?.albums.contains(where: { $0.id < 0 }) == false && found?.tracks.contains(where: { $0.id < 0 }) == false,
              "searching finds nothing of the computer's")
        await store.loadTags()
        check(store.tags?.keys.contains(where: { $0 < 0 }) != true, "browsing by label and the like has only the phone's albums")
        let p0 = await page(-one.id)
        check(p0 == nil, "the computer's album cannot be opened from the player")
        await store.playAlbum(-one.id)
        await sleep(2)
        check(lib.downloaded(lib: libId, remote: one.id) == nil && store.state?.playing != true && store.state?.preparing != true,
              "nor played: nothing is fetched from the computer")
        await shot("20-player-wall", page: "albums")

        // ---- 2. 回去当遥控器：墙上是电脑里的专辑；把一张下载到手机 ----
        store.leavePhone()
        check(await wait(8) { !store.isPhone && store.info?.lib == libId }, "back to being the computer's remote")
        await store.reloadAlbums()
        check(wallIds() == there.map { $0.id }.sorted(), "as the remote the wall lists the computer's albums (\(wallText()))")
        guard let rapi = store.api else { check(false, "the computer answers"); return }
        await lib.download(remote: one.id, lib: libId, title: one.name, api: rapi)
        await sleep(0.3)
        guard let down = lib.downloaded(lib: libId, remote: one.id), down.auto != true, !down.tracks.isEmpty else { check(false, "the album is downloaded to the phone"); return }
        check(lib.has(lib: libId, remote: one.id) && down.tracks.allSatisfy({ $0.known }), "downloaded to the phone as a remote: all \(down.tracks.count) songs")

        // ---- 3. 开着电脑那张专辑的页换成播放机：下载过的那张换成手机里的那一份，照手机里的放 ----
        await shot("21-remote-album", page: "album \(one.id)")
        let follows = "album page \(one.id): on this side (phone) it is \(down.id)"
        var before = said(follows)
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered again")
        check(await wait(8) { said(follows) > before }, "the open page of a downloaded album follows to the phone's copy (\(one.id) is \(down.id) here)")
        await store.reloadAlbums()
        check(onWall(down.id) && wallIds() == mine(), "the downloaded album is on the player's wall, next to the phone's own (\(wallText()))")
        check(await wait(15) { store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
        let asked = Date()
        await store.playAlbum(down.id)
        check(await wait(60) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == down.tracks[0].id }, "it plays from the phone")
        log("first sound \(f1(Date().timeIntervalSince(asked))) s after the tap")
        check(store.state?.output == "cart", "through the transport (\(store.state?.output ?? "-"))")
        await shot("22-player-album", page: "album \(down.id)")

        // ---- 4. 电脑关了：播放机不受影响 ----
        log("DESKTOP down")
        check(await up(false, within: 45), "the stand-in computer is off")
        await sleep(8)
        check(store.state?.playing == true, "the computer goes away: the music goes on (\(store.state?.state ?? "-"))")
        await store.reloadAlbums()
        check(wallIds() == mine(), "and the player's wall stays as it is (\(wallText()))")
        await shot("23-player-wall-computer-off", page: "albums")
        await store.stopPlay()
        log("DESKTOP up")
        check(await up(true, within: 45), "the stand-in computer is back")

        // ---- 5. 开着手机里那张的页回去当遥控器：换回电脑上的号。没下载过的那张的页，换成播放机就退回去 ----
        await shot("24-player-album-again", page: "album \(down.id)")
        let back = "album page \(down.id): on this side (computer) it is \(one.id)"
        before = said(back)
        store.leavePhone()
        check(await wait(8) { !store.isPhone && store.info?.lib == libId }, "back to the computer")
        check(await wait(8) { said(back) > before }, "the open page follows back to the computer's number (\(down.id) is \(one.id) there)")
        await shot("25-remote-other-album", page: "album \(two.id)")
        let closed = "album page \(two.id): not on this side (phone), closed"
        before = said(closed)
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered a third time")
        check(await wait(8) { said(closed) > before }, "the open page of an album that was not downloaded closes: the player has only the phone's songs")
        check(lib.downloaded(lib: libId, remote: two.id) == nil, "and nothing of it is fetched")
        store.leavePhone()
        check(await wait(8) { !store.isPhone && store.info?.lib == libId }, "back to the computer once more")

        // ---- 6. 以前的版本边放边取留下的：不上墙，下次打开 App 时清掉 ----
        let left = lib.selfTestLeftover(remote: two.id, lib: libId)
        check(left.auto == true && lib.downloaded(lib: libId, remote: two.id)?.id == left.id, "a leftover of the old way (an album fetched while playing) is on the phone")
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered a fourth time")
        await store.reloadAlbums()
        check(!onWall(left.id) && wallIds() == mine(), "the leftover is not on the player's wall (\(wallText()))")
        store.leavePhone()
        check(await wait(8) { !store.isPhone && store.info?.lib == libId }, "back to the computer for the last time")
        do {
            let again = Store()
            again.followsCable = false
            check(await wait(8) { lib.downloaded(lib: libId, remote: two.id) == nil }, "opening the app again clears the leftover")
            check(lib.downloaded(lib: libId, remote: one.id)?.id == down.id && lib.album(own.id) != nil, "and leaves the downloaded album and the phone's own alone")
            again.stop()
        }
        lib.remove(album: down.id)
    }

    /// 第六种跑法（-selfTestHandover 1，-shotDirect 指着一台还没开的假转盘；外面的脚本看到 BOARD up / BOARD down 这两行就开、关它）：
    /// 线插着、转盘还没连上时点播放：等 10 秒，先用手机自己的声音放；转盘连上了：这首不打断，下一首起走转盘；
    /// 转盘放着的时候断了：停下，说一句；两分钟内又接上：从那首的开头接着放；插着转盘也可以这一次用手机自己的声音
    private static func runHandover(_ store: Store, desktop: String) async {
        let lib = PhoneLibrary.shared
        log("start (hand-over between the phone's own output and the transport), desktop \(desktop), direct \(UserDefaults.standard.string(forKey: "shotDirect") ?? "-")")
        guard let a = await ownAlbum(lib) else { return }
        do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player: \(error.localizedDescription)"); return }
        guard PhoneMode.available else { log("this build has no direct module: the playing part is skipped"); return }
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered")
        guard let papi = store.api else { check(false, "phone mode answers"); return }
        func connected() async -> Bool {
            let c: Transport? = try? await papi.get("/v1/cards")
            return c?.connected == true
        }
        func status() -> String { store.state?.status ?? "-" }
        let ids = a.tracks.map { $0.id }
        check(PhoneMode.plugged, "the cable counts as plugged in")
        check(await connected() == false, "the transport is not connected yet")

        // ---- 1. 转盘还没连上：点播放先等，10 秒后用手机自己的声音放 ----
        var asked = Date()
        await store.playAlbum(a.id)
        check(await wait(5) { store.state?.preparing == true && store.state?.status == L("正在连接转盘") }, "play while the transport is not connected yet: it waits and says so (\(status()))")
        check(await wait(25) { store.state?.playing == true && store.state?.output == "local" && store.state?.track?.id == ids[0] }, "then it plays through the phone's own output")
        let waited = Date().timeIntervalSince(asked)
        check(waited >= 9 && waited < 17, "it waited about 10 s for the transport (\(f1(waited)) s)")
        check(store.state?.status == L("转盘还没连上，先用手机自己的声音放"), "and says why the sound is the phone's own (\(status()))")

        // ---- 2. 转盘连上了：这首不打断，下一首起走转盘 ----
        log("BOARD up")
        var up = false, tries = 0
        while !up, tries < 40 {
            up = await connected()
            tries += 1
            if !up { await sleep(0.25) }
        }
        check(up, "the transport connects while the phone's own output plays")
        check(store.state?.playing == true && store.state?.output == "local" && store.state?.track?.id == ids[0], "the song is not interrupted (\(store.state?.state ?? "-") / \(store.state?.output ?? "-"))")
        await shot("19-handover-local", page: "now")
        check(await wait(50) { store.state?.track?.id == ids[1] || store.state?.pending?.id == ids[1] }, "the first song ends and the second is asked for")
        asked = Date()
        check(await wait(40) { store.state?.playing == true && store.state?.output == "cart" && store.state?.track?.id == ids[1] }, "the second song plays through the transport")
        log("hand-over: \(f1(Date().timeIntervalSince(asked))) s between the end of the first song and sound from the transport")
        await sleep(4)

        // ---- 3. 转盘放着的时候断了：停下，说一句，不自己改从手机出声 ----
        log("BOARD down")
        check(await wait(15) { store.state?.state == "stopped" && store.state?.preparing != true && store.state?.output == "local" }, "the transport goes away while it plays: playback stops (\(store.state?.state ?? "-") / \(store.state?.output ?? "-"))")
        check(store.state?.status == L("转盘断开了，已经停下。再点播放，就用手机自己的声音放"), "and says so (\(status()))")
        await shot("20-handover-lost", page: "now")
        await sleep(3)
        check(store.state?.state == "stopped", "nothing starts by itself through the phone's own output")

        // ---- 4. 两分钟内又接上：从那首的开头接着放 ----
        log("BOARD up")
        asked = Date()
        check(await wait(60) { store.state?.playing == true && store.state?.output == "cart" && store.state?.track?.id == ids[1] }, "the transport is back within two minutes: the same song plays again through it")
        let p = store.position(at: Date())
        check(p < 6, "from the start of that song (\(f1(p)) s in)")
        log("back: sound \(f1(Date().timeIntervalSince(asked))) s after the transport returned")
        await store.stopPlay()
        check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")

        // ---- 5. 插着转盘，这一次也用手机自己的声音 ----
        check(await wait(5) { store.state?.output == "cart" }, "at rest with the transport there, the output is the transport")
        PhoneMode.localOnly = true
        check(await wait(5) { store.state?.output == "local" }, "asked for the phone's own output this once: the output changes at rest")
        await store.playAlbum(a.id)
        check(await wait(30) { store.state?.playing == true && store.state?.output == "local" && store.state?.track?.id == ids[0] }, "play: the phone's own output although the transport is connected")
        check(await connected(), "the transport is still connected")
        PhoneMode.localOnly = false
        await sleep(1.5)
        check(store.state?.playing == true && store.state?.output == "local", "back to the default while a song plays: the song is not interrupted")
        await store.next()
        check(await wait(40) { store.state?.playing == true && store.state?.output == "cart" && store.state?.track?.id == ids[1] }, "next: the following song plays through the transport")
        await store.stopPlay()
        check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")
        store.leavePhone()
        check(await wait(8) { !store.isPhone }, "leaving phone mode returns to the computer")
    }

    /// 第七种跑法（-selfTestFormats 1，-selfTestFolder 指向放着各种无损格式小文件的文件夹，里面有 expected.json）：
    /// 系统读不了、MIAOW 自己读的格式（APE、WavPack、TTA、DSD）。要扫得出来，长度和标签要对，
    /// 每个文件送到卡里的声音（44.1 kHz / 16 位）要和事先算好的逐字节相同（16 位 / 44.1 kHz 的就是文件里原来的数）
    private static func runFormats() async {
        struct Want: Decodable { let file: String; let frames: Int; let crc32: UInt32; let title: String? }
        let lib = PhoneLibrary.shared
        log("start (lossless formats MIAOW reads itself)")
        guard let path = UserDefaults.standard.string(forKey: "selfTestFolder") else { check(false, "a folder for this test was given"); return }
        #if canImport(MiaowDirect)
        guard let list = try? JSONDecoder().decode([Want].self, from: Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("expected.json"))), !list.isEmpty else {
            check(false, "the list of expected results is in the folder"); return
        }
        await lib.addFolder(path: path)
        let fid = lib.folders.first { $0.plainPath == path }?.id ?? -1
        let r = lib.scanReport(fid)
        log("  scan: " + line(r))
        check(r != nil && r?.unreadable == 0 && r?.otherCount == 0, "every song in the folder is in a format the phone reads")
        let albums = lib.albums.filter { $0.folder == fid }
        let all = albums.flatMap { a in a.tracks.map { (album: a, track: $0) } }
        check(all.count == list.count, "every file is listed as a song (\(all.count) of \(list.count))")
        check(albums.contains { $0.hasCover }, "the cover inside a file is used")
        for w in list {
            guard let t = all.first(where: { ($0.track.file as NSString).lastPathComponent == w.file })?.track else { check(false, "\(w.file) is listed"); continue }
            var notes: [String] = []
            if t.frames != w.frames { notes.append("\(t.frames) frames, expected \(w.frames)") }
            if let title = w.title, t.title != title { notes.append("title \(t.title), expected \(title)") }
            // 整首读出来（第一次读会把它解好、转好）
            let frames = t.frames
            let got = await Task.detached { () -> (crc: UInt32, error: String?) in
                var bytes = [UInt8]()
                var from = 0
                while from < frames {
                    let n = min(65536, frames - from)
                    do { bytes += try PhoneLibrary.shared.pcm(key: PhoneLibrary.pcmKey(t), from: from, count: n) } catch { return (0, error.localizedDescription) }
                    from += n
                }
                return (CRC32.checksum(bytes), nil)
            }.value
            if let e = got.error { notes.append("cannot be decoded: \(e)") }
            else if got.crc != w.crc32 { notes.append(String(format: "the sound differs (crc %08x, expected %08x)", got.crc, w.crc32)) }
            let kind = Track.dsd(bits: t.bits, rate: t.sampleRate) ?? "\(t.bits ?? 0) bit \(t.sampleRate ?? 0) Hz"
            check(notes.isEmpty, "\(w.file) (\(t.format ?? "?") \(kind)): length, title and the sound for the cards are the expected ones" + (notes.isEmpty ? "" : ": " + notes.joined(separator: "; ")))
        }
        // 一位的 DSD 说成 DSD64 / DSD128
        let dsd = all.filter { ["DSF", "DFF"].contains($0.track.format ?? "") }.map { Track.dsd(bits: $0.track.bits, rate: $0.track.sampleRate) ?? "-" }
        check(!dsd.isEmpty && dsd.allSatisfy { $0 == "DSD64" || $0 == "DSD128" }, "DSD files are shown as DSD64 / DSD128 (\(Set(dsd).sorted().joined(separator: ", ")))")
        await shot("21-formats-folder", page: "folder \(fid)")
        #else
        log("this build has no direct module: the lossless formats are not read, skipped")
        #endif
    }

    /// 第八种跑法（-selfTestCue 1）：一整张专辑存成一个文件、带 CUE 的（CUE 在旁边的、在文件自己的标签里的；
    /// 我们自己读的格式和系统读的格式；一个目录里两张碟）。要照 CUE 切成一首一首，专辑名、歌名、曲号、长度要对，
    /// 每一首送到卡里的声音要和事先算好的逐字节相同。第一张的整轨文件假装还在云上：先照 CUE 把每一首列出来，
    /// 取下来以后长度才知道
    private static func runCue() async {
        struct Song: Decodable { let file: String; let no: Int; let disc: Int; let title: String; let frames: Int; let crc32: UInt32 }
        struct Album: Decodable { let folder: String; let album: String; let artist: String; let tracks: [Song] }
        let lib = PhoneLibrary.shared
        log("start (albums kept in one file with a CUE sheet)")
        guard let path = UserDefaults.standard.string(forKey: "selfTestFolder") else { check(false, "a folder for this test was given"); return }
        #if canImport(MiaowDirect)
        guard let list = try? JSONDecoder().decode([Album].self, from: Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("expected.json"))),
              let away = list.first, let awayFile = away.tracks.first?.file else {
            check(false, "the list of expected results is in the folder"); return
        }
        PhoneLibrary.pretend(cloud: path + "/" + away.folder + "/" + awayFile, seconds: 1)
        await lib.addFolder(path: path)
        let fid = lib.folders.first { $0.plainPath == path }?.id ?? -1
        let r = lib.scanReport(fid)
        log("  scan: " + line(r))
        check(r != nil && r?.unreadable == 0 && r?.otherCount == 0 && r?.cloud == 1 && r?.unread == 1, "every audio file in the folder is read, the one in the cloud is listed")
        func album(_ dir: String) -> PhoneAlbum? { lib.albums.first { $0.folder == fid && $0.path == dir } }
        let found = lib.albums.filter { $0.folder == fid }
        check(found.count == list.count, "one album for each folder (\(found.count) of \(list.count))")

        // ---- 整轨文件还在云上：照 CUE 列出来；取下来一首，这个文件的每一首就都知道长度了 ----
        if let a = album(away.folder) {
            check(a.tracks.count == away.tracks.count && a.tracks.allSatisfy { !$0.known && $0.cloud == true },
                  "the file still in the cloud is listed by its sheet: \(a.tracks.count) songs, their lengths not known yet")
            check(a.tracks.map { $0.title } == away.tracks.map { $0.title }, "they have the names from the sheet (\(a.tracks.map { $0.title }.joined(separator: ", ")))")
            do {
                let t = try await lib.resolve(album: a.id, track: min(1, a.tracks.count - 1))
                check(t.known && album(away.folder)?.tracks.allSatisfy { $0.known && $0.cloud == nil } == true,
                      "fetching one song of the file makes the lengths of all its songs known")
            } catch {
                check(false, "the file in the cloud is fetched: \(error.localizedDescription)")
            }
        } else {
            check(false, "the album whose file is still in the cloud is listed")
        }

        // ---- 每张专辑：名字、每一首的歌名、曲号、长度、送到卡里的声音 ----
        for w in list {
            guard let a = album(w.folder) else { check(false, "\(w.folder) is listed as an album"); continue }
            check(a.title == w.album && a.artist == w.artist, "\(w.folder): album name and artist come from the sheet (\(a.title) / \(a.artist))")
            check(a.tracks.count == w.tracks.count, "\(w.folder): cut into \(w.tracks.count) songs (\(a.tracks.count))")
            for (n, want) in w.tracks.enumerated() where n < a.tracks.count {
                let t = a.tracks[n]
                var notes: [String] = []
                if t.title != want.title { notes.append("title \(t.title), expected \(want.title)") }
                if t.trackNo != want.no || t.discNo != want.disc { notes.append("number \(t.discNo)-\(t.trackNo), expected \(want.disc)-\(want.no)") }
                if (t.file as NSString).lastPathComponent != want.file { notes.append("cut from \(t.file), expected \(want.file)") }
                if t.frames != want.frames { notes.append("\(t.frames) frames, expected \(want.frames)") }
                let frames = t.frames
                let got = await Task.detached { () -> (crc: UInt32, error: String?) in
                    var bytes = [UInt8]()
                    var from = 0
                    while from < frames {
                        let n = min(65536, frames - from)
                        do { bytes += try PhoneLibrary.shared.pcm(key: PhoneLibrary.pcmKey(t), from: from, count: n) } catch { return (0, error.localizedDescription) }
                        from += n
                    }
                    return (CRC32.checksum(bytes), nil)
                }.value
                if let e = got.error { notes.append("cannot be decoded: \(e)") }
                else if got.crc != want.crc32 { notes.append(String(format: "the sound differs (crc %08x, expected %08x)", got.crc, want.crc32)) }
                check(notes.isEmpty, "\(w.folder) \(n + 1) \"\(want.title)\" (\(t.format ?? "?") \(t.bits ?? 0) bit \(t.sampleRate ?? 0) Hz): name, number, length and the sound for the cards are the expected ones"
                      + (notes.isEmpty ? "" : ": " + notes.joined(separator: "; ")))
            }
        }

        // ---- 再扫一遍：每一首都和刚才一样（编号、切法、长度都不变） ----
        let before = lib.albums.filter { $0.folder == fid }.sorted { $0.id < $1.id }
        await lib.rescan(fid)
        let after = lib.albums.filter { $0.folder == fid }.sorted { $0.id < $1.id }
        check(before.map { $0.id } == after.map { $0.id } && before.map { $0.tracks } == after.map { $0.tracks }, "scanning the folder again leaves every song as it was")
        await shot("22-cue-folder", page: "folder \(fid)")
        #else
        log("this build has no direct module: whole-album files are not cut, skipped")
        #endif
    }

    /// 第九种跑法（-selfTestCovers 1 -coverServer http://假服务器）：每张专辑都去问封面，认出来的用它给的（比专辑自己的优先）。
    /// 问的是脚本起的假服务器：它只认得 “Two Discs” 这一张（凭每首歌的长度，给的专辑名和艺人都对不上），别的都说没有。
    /// “Two Discs” 的目录里先放一张图片：它先当封面，认出来以后换成服务给的
    private static func runCovers() async {
        let lib = PhoneLibrary.shared
        log("start (covers for albums that have none), stand-in service \(UserDefaults.standard.string(forKey: "coverServer") ?? "-")")
        guard let path = UserDefaults.standard.string(forKey: "selfTestFolder") else { check(false, "a folder for this test was given"); return }
        #if canImport(MiaowDirect)
        let own = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { g in UIColor.systemOrange.setFill(); g.fill(CGRect(x: 0, y: 0, width: 300, height: 300)) }
        let ownFile = URL(fileURLWithPath: path).appendingPathComponent("Two Discs/cover.jpg")
        check((try? own.jpegData(compressionQuality: 0.9)?.write(to: ownFile)) != nil, "a picture of its own put into the directory of \"Two Discs\"")
        // 另一张也放一张自己的图片：假服务只凭名字认得它（两首歌，凭长度认不了），它自己的封面不该被换掉
        let byName = URL(fileURLWithPath: path).appendingPathComponent("Inside WV/cover.jpg")
        check((try? own.jpegData(compressionQuality: 0.8)?.write(to: byName)) != nil, "and one into the directory of \"Inside WV\"")
        let began = Date()
        let net = await PhoneLibrary.onWiFi()
        check(Date().timeIntervalSince(began) < 3, "the app can tell what network it is on: \(net ? "Wi-Fi or a cable" : "mobile data, a hotspot, or none") (\(f1(Date().timeIntervalSince(began))) s)")
        await lib.addFolder(path: path)
        let fid = lib.folders.first { $0.plainPath == path }?.id ?? -1
        log("  scan: " + line(lib.scanReport(fid)))
        func mine() -> [PhoneAlbum] { lib.albums.filter { $0.folder == fid }.sorted { $0.id < $1.id } }
        func two() -> PhoneAlbum? { mine().first { $0.path == "Two Discs" } }
        func sheet() -> PhoneAlbum? { mine().first { $0.path == "Inside WV" } }
        check(mine().count >= 3 && mine().allSatisfy { $0.path == "Two Discs" || $0.path == "Inside WV" || !$0.hasCover }, "the other albums of the folder come without covers (\(mine().count) albums)")
        let sheetRev = sheet()?.coverRev ?? -1
        check(sheet()?.hasCover == true && sheet()?.coverSource == "dir", "the second album with a picture in its directory uses it (\(sheet()?.coverSource ?? "-"))")
        check(two()?.hasCover == true && two()?.dirPicture == "cover.jpg", "the album with a picture in its directory has a cover from the start (\(two()?.coverSource ?? "-"))")
        check(await wait(40) { two()?.coverSource == "id" && (two()?.coverRev ?? 0) >= 2 },
              "the album the service knows by its track lengths gets the service's cover in place of its own picture (\(two()?.coverSource ?? "-"), cover changed \(two()?.coverRev ?? 0) times)")
        check(await wait(40) { mine().allSatisfy { $0.coverAsked != nil } }, "every album was asked about")
        check(sheet()?.coverSource == "dir" && sheet()?.coverRev == sheetRev && sheet()?.coverAsked != nil,
              "the album the service knows by its name only keeps its own picture (\(sheet()?.coverSource ?? "-"), cover changed \((sheet()?.coverRev ?? 0) - sheetRev) times)")
        let without = mine().filter { !$0.hasCover }
        check(without.count == mine().count - 2, "the albums the service does not know stay without a cover (\(without.map { $0.path ?? "" }.joined(separator: ", ")))")
        // 认出来的专辑：接着问它是谁作的曲、谁指挥、谁演奏、哪家出版的（“分类”那一栏用）
        check(await wait(40) { mine().allSatisfy { $0.lookAsked != nil } }, "every album was asked who made it, or noted as not recognised")
        let who = two()?.looked
        func said(_ l: [String]?) -> String { l?.joined(separator: " | ") ?? "-" }
        check(two()?.release != nil && who?.composers == ["识别来的作曲家"] && who?.conductors == ["识别来的指挥"] && who?.labels == ["识别来的厂牌"],     // 不翻译
              "the album the service knows by its track lengths gets composer, conductor and label from it (\(said(who?.composers)) / \(said(who?.conductors)) / \(said(who?.labels)))")
        check(who?.performers == ["识别来的乐团"], "and who plays: the orchestra on every track, not the guest on one, not the engineer (\(said(who?.performers)))")     // 不翻译
        check(sheet()?.release != nil && sheet()?.looked == nil, "a release the service has nothing of this kind for leaves the album as it is (release \(sheet()?.release ?? "-"))")
        check(mine().filter { $0.path != "Two Discs" }.allSatisfy { $0.looked == nil } && mine().filter { $0.release != nil }.count == 2, "the albums the service does not know get nothing")
        if let a = mine().first(where: { $0.path == "Two Discs" }) {
            check(lib.coverData(a) != nil && UIImage(data: lib.coverData(a) ?? Data()) != nil, "the cover is a picture the app can show")
            // 给的是小图：点开这张专辑时再要一张大的，要到了就不再要
            check(a.coverRelease != nil, "the picture is the small one; a larger one is still to be asked for")
            let rev = a.coverRev
            lib.wantCover(a.id)
            check(await wait(20) { lib.album(a.id)?.coverRelease == nil && (lib.album(a.id)?.coverRev ?? 0) > rev }, "opening the album brings the larger picture")
        }
        // 再扫一遍：问过的不再问，封面还在
        let asked = mine().map { $0.coverAsked }, looks = mine().map { $0.lookAsked }
        await lib.rescan(fid)
        await sleep(4)
        check(mine().map { $0.coverAsked } == asked && two()?.hasCover == true && two()?.coverSource == "id" && sheet()?.coverSource == "dir",
              "scanning again keeps the service's cover (the directory's picture does not take it back) and asks nothing a second time")
        check(mine().map { $0.lookAsked } == looks && two()?.looked == who, "and keeps who made the album, without asking again")
        await shot("23-covers-folder", page: "folder \(fid)")
        #else
        log("this build has no direct module: covers are not looked up, skipped")
        #endif
    }

    /// 第五种跑法（-selfTestLocal 1 -selfTestNoTransport 1：线上没有转盘）：手机用自己的声音输出放，和电脑上没接卡带库时走声卡一样。
    /// -selfTestMute 1：不出声（模拟器的声音会从电脑的喇叭出来）
    /// 一段 44.1 kHz / 16 位两路的声音（两路一样）：sample(第几帧) 给出这一帧的值，−1 到 1
    private static func tone(_ frames: Int, _ sample: (Int) -> Double) -> [UInt8] {
        var d = [UInt8]()
        d.reserveCapacity(frames * 4)
        for k in 0..<frames {
            let v = UInt16(bitPattern: Int16(max(-32767, min(32767, (sample(k) * 32767).rounded()))))
            let lo = UInt8(v & 0xFF), hi = UInt8(v >> 8)
            d.append(lo); d.append(hi); d.append(lo); d.append(hi)
        }
        return d
    }

    /// 把它存成一个 WAV 文件
    private static func wav(_ url: URL, _ pcm: [UInt8]) -> Bool {
        func le32(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)] }
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        var d = [UInt8]()
        d.reserveCapacity(44 + pcm.count)
        d.append(contentsOf: "RIFF".utf8); d.append(contentsOf: le32(36 + pcm.count)); d.append(contentsOf: "WAVEfmt ".utf8)
        for v in [le32(16), le16(1), le16(2), le32(44100), le32(176400), le16(4), le16(16)] { d.append(contentsOf: v) }
        d.append(contentsOf: "data".utf8); d.append(contentsOf: le32(pcm.count)); d.append(contentsOf: pcm)
        return (try? Data(d).write(to: url)) != nil
    }

    /// 手机自己出声时，两首歌之间静一秒，免得连在一起听不出换了歌。只在歌尾收干净了的后面加（最后 0.05 秒的有效值
    /// 不到 −60 分贝），歌尾还响着的照旧紧接着放；这一秒不算进歌长，位置停在歌尾；点下一首不等它。
    /// 文件夹里那两首歌尾都还响着（上面那些“紧接着响”的检查靠的就是这个），所以这里自己做一张五首的专辑：
    /// 收干净的、歌尾只剩很轻的底噪的、歌尾还有很轻的弦乐的、响着结束的、最后再一首收干净的
    private static func gap(_ store: Store, _ lib: PhoneLibrary) async {
        let rate = 44100.0
        func sine(_ hz: Double, _ k: Int) -> Double { sin(2 * Double.pi * hz * Double(k) / rate) }
        // 不用系统的随机数：每回跑出来的歌都一样
        var seed: UInt32 = 12345
        func noise() -> Double { seed = seed &* 1664525 &+ 1013904223; return Double(seed >> 8) / Double(1 << 23) - 1 }
        func said(_ r: (db: Double, quiet: Bool)?) -> String { r.map { String(format: "%.1f dB", $0.db) + ($0.quiet ? ", ended" : ", still sounding") } ?? "-" }

        // ---- 歌尾怎么量 ----
        let look = 2205
        let zero = PhoneMode.tailLevel(tone(look) { _ in 0 })
        check(zero?.quiet == true && zero?.db == -200, "song end: digital silence counts as ended (\(said(zero)))")
        let hall = PhoneMode.tailLevel(tone(look) { _ in 0.0003 * noise() })
        check(hall?.quiet == true, "song end: very soft hall noise counts as ended (\(said(hall)))")
        let strings = PhoneMode.tailLevel(tone(look) { 0.004 * sine(660, $0) })
        check(strings?.quiet == false, "song end: soft strings do not (\(said(strings)))")
        let loud = PhoneMode.tailLevel(tone(look) { 0.25 * sine(330, $0) })
        check(loud?.quiet == false, "song end: a song that ends loud does not (\(said(loud)))")
        let under = PhoneMode.tailLevel(tone(look) { 0.0012 * sine(882, $0) }), over = PhoneMode.tailLevel(tone(look) { 0.0017 * sine(882, $0) })
        check(under?.quiet == true && over?.quiet == false, "song end: the line is at -60 dB (\(said(under)) / \(said(over)))")
        check(PhoneMode.tailLevel([]) == nil, "song end: nothing to measure is not taken for a quiet end")

        // ---- 五首歌的专辑 ----
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Selftest Gap")
        if let old = lib.folders.first(where: { $0.plainPath == dir.path }) { lib.removeFolder(old.id) }
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        /// 一个音，从 fade 秒前开始往下收，收到 rest（歌尾最后 0.3 秒就是 rest）
        func song(_ seconds: Double, _ hz: Double, fade: Double, rest: (Int) -> Double) -> [UInt8] {
            let n = Int(seconds * rate), down = n - Int((fade + 0.3) * rate), tail = n - Int(0.3 * rate)
            return tone(n) { k in
                if k >= tail { return rest(k) }
                let a = k < down ? 1 : 1 - Double(k - down) / Double(tail - down)
                return 0.25 * a * sine(hz, k)
            }
        }
        let made = wav(dir.appendingPathComponent("01 faded.wav"), song(6, 440, fade: 0.5) { _ in 0 })
            && wav(dir.appendingPathComponent("02 hall.wav"), song(5, 550, fade: 0.5) { _ in 0.0003 * noise() })
            && wav(dir.appendingPathComponent("03 strings.wav"), song(5, 660, fade: 0.5) { 0.004 * sine(660, $0) })
            && wav(dir.appendingPathComponent("04 loud.wav"), tone(Int(5 * rate)) { 0.25 * sine(330, $0) })
            && wav(dir.appendingPathComponent("05 last.wav"), song(4, 495, fade: 0.5) { _ in 0 })
        check(made, "silence between songs: the five test songs are written")
        await lib.addFolder(path: dir.path)
        let fid = lib.folders.first { $0.plainPath == dir.path }?.id ?? -1
        func tidy() {
            lib.removeFolder(fid)
            try? FileManager.default.removeItem(at: dir)
        }
        guard let g = lib.albums.first(where: { $0.folder == fid }), g.tracks.count == 5, g.tracks.allSatisfy({ $0.known }) else {
            check(false, "silence between songs: the test album of five songs is read")
            tidy()
            return
        }
        let t = g.tracks, ids = t.map { $0.id }, secs = t.map { $0.seconds }
        func sounding(_ k: Int) -> Bool { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[k] }
        func stopped() -> Bool { store.state?.state == "stopped" && store.state?.preparing != true }
        func f2(_ x: Double?) -> String { x.map { String(format: "%.2f", $0) } ?? "-" }

        // ---- 从头放到尾，谁也不碰 ----
        let dry = PhoneMode.localDry()
        await store.playAlbum(g.id)
        check(await wait(30) { sounding(0) }, "silence between songs: the faded song plays")
        check(await wait(secs[0] + 5) { PhoneMode.localSilence(t[0]) > 0 }, "silence between songs: after the faded song a silence begins")
        // 静的这一秒里：界面上还是这首歌，在放，不是“正在准备”；位置停在歌尾，不超过歌长
        let p = store.position(at: Date())
        check(store.state?.track?.id == ids[0] && store.state?.playing == true && store.state?.preparing != true,
              "in the silence the faded song is still the one shown, playing, not being prepared")
        check(p <= secs[0] + 0.001 && p > secs[0] - 1.5, "and its position stands at its end, never past it (\(f2(p)) of \(f2(secs[0])) s)")
        check(await wait(5) { sounding(1) }, "silence between songs: the second song follows")
        check(PhoneMode.localSilence(t[0]) == 44100, "exactly one second of silence went out after the faded song (\(PhoneMode.localSilence(t[0])) frames)")
        check(abs((PhoneMode.localGap(t[0]) ?? 0) - 1) < 0.25, "and the second song began one second after the last sound of the first (\(f2(PhoneMode.localGap(t[0]))) s)")
        check(await wait(secs[1] + 6) { sounding(2) }, "silence between songs: the third song follows the one that ends in very soft noise")
        check(PhoneMode.localSilence(t[1]) == 44100 && abs((PhoneMode.localGap(t[1]) ?? 0) - 1) < 0.25,
              "very soft noise at the end counts as ended: one second of silence (\(PhoneMode.localSilence(t[1])) frames, \(f2(PhoneMode.localGap(t[1]))) s)")
        check(await wait(secs[2] + 6) { sounding(3) }, "silence between songs: the fourth song follows the one that ends with soft strings")
        check(PhoneMode.localSilence(t[2]) == 0 && (PhoneMode.localGap(t[2]) ?? 9) < 0.1,
              "soft strings at the end still sound: no silence, the next song joins (\(PhoneMode.localSilence(t[2])) frames, \(f2(PhoneMode.localGap(t[2]))) s)")
        check(await wait(secs[3] + 6) { sounding(4) }, "silence between songs: the fifth song follows the one that ends loud")
        check(PhoneMode.localSilence(t[3]) == 0 && (PhoneMode.localGap(t[3]) ?? 9) < 0.1,
              "a song that ends loud: no silence, the next song joins (\(PhoneMode.localSilence(t[3])) frames, \(f2(PhoneMode.localGap(t[3]))) s)")
        check(await wait(secs[4] + 8) { stopped() }, "silence between songs: the queue ends after the last song")
        check(PhoneMode.localSilence(t[4]) == 44100, "the last song is faded too: its second of silence went out before the stop (\(PhoneMode.localSilence(t[4])) frames)")
        let sent = t.map { PhoneMode.localFrames($0) }
        check(sent == t.map { $0.frames }, "every frame of the five songs went to the output once, the silence is not counted as song (\(sent.map { String($0) }.joined(separator: ", ")))")
        check(PhoneMode.localDry() == dry, "nothing ran dry on the way (\(PhoneMode.localDry() - dry) times)")

        // ---- 静的那一秒里按下一首：不等它 ----
        await store.playAlbum(g.id)
        check(await wait(30) { sounding(0) }, "next in the silence: the faded song plays")
        await store.seek(secs[0] - 2)
        check(await wait(8) { PhoneMode.localSilence(t[0]) > 0 }, "next in the silence: the silence after it begins")
        let pressed = Date()
        await store.next()
        check(await wait(4) { sounding(1) && PhoneMode.localFrames(t[1]) > 0 }, "next in the silence: the second song sounds (\(f2(Date().timeIntervalSince(pressed))) s after the press)")
        check(PhoneMode.localSilence(t[0]) < 44100, "and the rest of the second was not waited for (\(PhoneMode.localSilence(t[0])) frames of silence had sounded)")
        await store.stopPlay()
        check(await wait(5) { stopped() }, "stop")

        // ---- 静的那一秒里暂停：停在歌尾；接着放，就是下一首 ----
        await store.playAlbum(g.id)
        check(await wait(30) { sounding(0) }, "pause in the silence: the faded song plays")
        await store.seek(secs[0] - 2)
        check(await wait(8) { PhoneMode.localSilence(t[0]) > 0 }, "pause in the silence: the silence after it begins")
        await store.toggle()
        check(await wait(5) { store.state?.state == "paused" }, "pause in the silence: paused")
        let q = store.position(at: Date())
        check(store.state?.track?.id == ids[0] && abs(q - secs[0]) < 0.3, "pause in the silence: still the faded song, at its end (\(f2(q)) of \(f2(secs[0])) s)")
        await store.toggle()
        check(await wait(5) { sounding(1) && PhoneMode.localFrames(t[1]) > 0 }, "pause in the silence: going on, the second song sounds")
        await store.stopPlay()
        check(await wait(5) { stopped() }, "stop")

        // ---- 后面没有东西可排的时候，在静的那一秒里暂停再接着放：不能就此停住（1.1.1 (207) 会停住）----
        /// 第 k 首放起来，拖到离结尾 2 秒，等到它后面那一秒无声开始
        func intoSilence(_ k: Int, _ what: String) async {
            await store.playTrack(ids[k], single: false)
            check(await wait(30) { sounding(k) }, what + ": the song plays")
            await store.seek(secs[k] - 2)
            check(await wait(8) { PhoneMode.localSilence(t[k]) > 0 }, what + ": the silence after it begins")
        }
        /// 这首从头又响起来了：位置回到开头，声音也排进去了
        func again(_ k: Int) -> Bool { sounding(k) && store.position(at: Date()) < 3 && PhoneMode.localFrames(t[k]) > 0 && PhoneMode.localSilence(t[k]) == 0 }
        // 单曲循环：接着放，就是这首再来一遍
        await store.setRepeat("track")
        await intoSilence(0, "repeat one, pause in the silence")
        await store.toggle()
        check(await wait(5) { store.state?.state == "paused" }, "repeat one, pause in the silence: paused")
        await store.toggle()
        check(await wait(6) { again(0) }, "repeat one, pause in the silence: going on, the same song starts again")
        // 单曲循环，谁也不碰：放完静一秒，再来一遍
        await store.seek(secs[0] - 2)
        check(await wait(8) { PhoneMode.localSilence(t[0]) > 0 }, "repeat one: the silence after the song begins")
        check(await wait(6) { again(0) }, "repeat one: after the silence the same song starts again by itself")
        await store.stopPlay()
        check(await wait(5) { stopped() }, "stop")
        // 专辑循环，最后一首后面：接着放，回到第一首
        await store.setRepeat("album")
        await intoSilence(4, "repeat album, pause in the silence after the last song")
        await store.toggle()
        check(await wait(5) { store.state?.state == "paused" }, "repeat album, pause in the silence after the last song: paused")
        await store.toggle()
        check(await wait(6) { sounding(0) && PhoneMode.localFrames(t[0]) > 0 }, "repeat album, pause in the silence after the last song: going on, the first song sounds")
        await store.stopPlay()
        check(await wait(5) { stopped() }, "stop")
        // 不循环，静的那一秒里才打开单曲循环（后面那首已经排进去了，这下用不上了）：这首再来一遍
        await store.setRepeat("off")
        await intoSilence(0, "repeat one switched on in the silence")
        await store.setRepeat("track")
        check(await wait(6) { again(0) }, "repeat one switched on in the silence: that song starts again, the next one does not sound")
        await store.stopPlay()
        check(await wait(5) { stopped() }, "stop")
        // 最后一首后面静的那一秒里打开（后面没有排着别的）：静完这一秒，这首再来一遍
        await store.setRepeat("off")
        await intoSilence(4, "repeat one switched on in the silence after the last song")
        await store.setRepeat("track")
        check(await wait(6) { again(4) }, "repeat one switched on in the silence after the last song: that song starts again")
        await store.stopPlay()
        check(await wait(5) { stopped() }, "stop")
        // 不循环，最后一首后面：接着放，没有可放的了，好好停下；再点播放照常放
        await store.setRepeat("off")
        await intoSilence(4, "no repeat, pause in the silence after the last song")
        await store.toggle()
        check(await wait(5) { store.state?.state == "paused" }, "no repeat, pause in the silence after the last song: paused")
        await store.toggle()
        check(await wait(6) { stopped() }, "no repeat, pause in the silence after the last song: going on, nothing is left, it stops")
        await store.playTrack(ids[3], single: false)
        check(await wait(10) { sounding(3) && PhoneMode.localFrames(t[3]) > 0 }, "and a song picked after that plays as usual")
        await store.stopPlay()
        check(await wait(5) { stopped() }, "stop")
        tidy()
    }

    private static func runLocal(_ store: Store, desktop: String) async {
        let lib = PhoneLibrary.shared
        log("start (the phone's own output), desktop \(desktop)")
        guard let a = await ownAlbum(lib) else { return }
        do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player: \(error.localizedDescription)"); return }
        guard PhoneMode.available else { log("this build has no direct module: the playing part is skipped"); return }
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered")
        check(!PhoneMode.plugged, "nothing counts as plugged in")
        check(await wait(10) { store.state?.output == "local" && (store.state?.status ?? "x").isEmpty },
              "no transport on the cable: the phone's own output, and nothing complains (\(store.state?.output ?? "-") / \(store.state?.status ?? "-"))")
        let ids = a.tracks.map { $0.id }
        let seconds = a.tracks.map { $0.seconds }
        var asked = Date()
        await store.playAlbum(a.id)
        check(await wait(60) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[0] }, "the first song plays through the phone's own output")
        let began = Date()
        log("first sound \(f1(began.timeIntervalSince(asked))) s after play")
        check(store.state?.output == "local", "the state says the sound is the phone's own (\(store.state?.output ?? "-"))")
        await shot("18-local-playing", page: "now")
        await sleep(1)
        // 位置要跟着真的时间走：从出声到现在过了多久，位置就该是多少（差不到一秒半）
        let p1 = store.position(at: Date()), passed = Date().timeIntervalSince(began)
        check(p1 > 1 && abs(p1 - passed) < 1.5, "the position moves with the clock (\(f1(p1)) s, \(f1(passed)) s after the first sound)")
        await store.toggle()
        check(await wait(5) { store.state?.state == "paused" }, "pause")
        let p2 = store.position(at: Date())
        await sleep(2)
        let p3 = store.position(at: Date())
        check(abs(p3 - p2) < 0.3 && p2 >= p1 - 0.5, "paused: the position stays (\(f1(p2)) then \(f1(p3)))")
        await store.toggle()
        check(await wait(5) { store.state?.playing == true && store.state?.track?.id == ids[0] }, "resume")
        await sleep(1.5)
        let p4 = store.position(at: Date())
        check(p4 > p3 + 0.8 && p4 < p3 + 4, "it goes on from where it was (\(f1(p4)))")
        // 拖到离结尾 4 秒：下一首自己接上
        await store.seek(seconds[0] - 4)
        check(await wait(5) { store.position(at: Date()) >= seconds[0] - 4.5 }, "seek near the end (\(f1(store.position(at: Date()))) of \(f1(seconds[0])))")
        asked = Date()
        check(await wait(15) { store.state?.playing == true && store.state?.track?.id == ids[1] }, "the second song follows by itself")
        log("second song \(f1(Date().timeIntervalSince(asked))) s after the seek")
        check(await wait(seconds[1] + 20) { store.state?.state == "stopped" && store.state?.preparing != true }, "the queue ends after the last song")
        #if DEBUG
        let sent = PhoneMode.localFrames(a.tracks[1])
        check(sent == a.tracks[1].frames, "every frame of the second song went to the output once (\(sent) of \(a.tracks[1].frames))")
        #endif
        // 下一首第一次读得很慢（高采样率的长歌要把整首转出来；这里让它 12 秒才到手）：正在放的这首不能因此断，
        // 下一首照样紧接着响。1.1.0 (188) 以前，这首会在排好的八秒放完以后静下来，一直等到下一首转完
        if let al = lib.album(a.id), let u = lib.fileURL(al, a.tracks[1]), seconds[0] >= 16 {
            PhonePCM.shared.forget(PhoneLibrary.pcmKey(a.tracks[1]))
            PhoneLibrary.pretend(cloud: u.path, seconds: 12)
            let dry = PhoneMode.localDry()
            await store.playAlbum(a.id)
            check(await wait(30) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[0] }, "slow next song: the first song plays")
            let first = Date()
            check(await wait(seconds[0] + 25) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[1] }, "slow next song: the second song follows")
            let took = Date().timeIntervalSince(first)
            check(PhoneMode.localDry() == dry, "the first song never ran dry while the next one took 12 s to get ready (\(PhoneMode.localDry() - dry) times)")
            check(abs(took - seconds[0]) < 2, "and the second song came right at the end of the first (\(f1(took)) s after its first sound, the song is \(f1(seconds[0])) s long)")
            PhoneLibrary.pretend(cloud: u.path, seconds: nil)
            await store.stopPlay()
            check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")
            // 反过来：下一首要 12 秒、正在放的这首只剩 4 秒。这回是真的来不及，要照实说“正在准备”，转好了自己接上
            PhonePCM.shared.forget(PhoneLibrary.pcmKey(a.tracks[1]))
            PhoneLibrary.pretend(cloud: u.path, seconds: 12)
            await store.playTrack(ids[0], single: false)
            check(await wait(30) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[0] }, "next song too slow: the first song plays")
            await store.seek(seconds[0] - 4)
            check(await wait(12) { store.state?.preparing == true && store.state?.pending?.id == ids[1] }, "next song too slow: when the first song is over it says the second is being prepared")
            check(await wait(20) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[1] }, "and plays it by itself once it is ready")
            await sleep(1.5)
            let p = store.position(at: Date())
            check(p > 0.5 && p < 4, "its position starts when its sound starts (\(f1(p)) s)")
            PhoneLibrary.pretend(cloud: u.path, seconds: nil)
            await store.stopPlay()
            check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")
        } else { log("slow next song: skipped (the first song is shorter than 16 s)") }
        // 后面的歌还在云上：手机自己出声时不急着取，等现在这首响够一阵再取；这首快完了就马上取（PhonePlayer.prefetch）。
        // 平时是“响了 30 秒”和“剩下不到 90 秒”。自检的歌只有二三十秒，所以先照平时的数放一遍（短歌：和以前一样马上取），
        // 再把这两个数改小，看它等不等
        if let al = lib.album(a.id), let u0 = lib.fileURL(al, a.tracks[0]), let u1 = lib.fileURL(al, a.tracks[1]), let fid = a.folder, seconds[0] >= 16 {
            func aheadLines() -> Int { DirectLog.text().components(separatedBy: "fetching ahead: ").count - 1 }
            func second() -> PhoneTrack? { lib.album(a.id)?.tracks[1] }
            func sounding(_ k: Int) -> Bool { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[k] }
            /// 让第二首（first：连第一首）回到云上，下载要 1.5 秒；转好的那一份也没了
            func away(first: Bool = false) async {
                PhoneLibrary.pretend(cloud: u1.path, seconds: 1.5)
                PhonePCM.shared.forget(PhoneLibrary.pcmKey(a.tracks[1]))
                if first {
                    PhoneLibrary.pretend(cloud: u0.path, seconds: 1.5)
                    PhonePCM.shared.forget(PhoneLibrary.pcmKey(a.tracks[0]))
                }
                await lib.rescan(fid)
            }
            func stop() async {
                await store.stopPlay()
                check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")
            }

            // (a) 两首都在云上，数照平时：第一首取到就去取第二首，两首之间不停
            await away(first: true)
            check(second()?.cloud == true && lib.album(a.id)?.tracks[0].cloud == true, "read-ahead: both songs are back in the cloud")
            await store.playAlbum(a.id)
            check(await wait(30) { sounding(0) }, "read-ahead, short songs all in the cloud: the first song is fetched and plays")
            var first = Date()
            var dry = PhoneMode.localDry()
            check(await wait(5) { second()?.cloud == nil }, "read-ahead, short songs: the next one is fetched at once, as before (there \(f1(Date().timeIntervalSince(first))) s after the first sound)")
            check(await wait(seconds[0] + 10) { sounding(1) }, "read-ahead, short songs: the second song follows")
            var took = Date().timeIntervalSince(first)
            check(PhoneMode.localDry() == dry && abs(took - seconds[0]) < 2,
                  "and it came right at the end of the first, nothing ran dry (\(f1(took)) s after its first sound, the song is \(f1(seconds[0])) s long)")
            await stop()

            // (b) “响了 6 秒再取，剩下不到 8 秒就马上取”：前 4 秒不去取，过了 6 秒才取，第二首照样紧接着响
            PhoneMode.aheadTiming(after: 6, near: 8)
            await away()
            var lines = aheadLines()
            await store.playAlbum(a.id)
            check(await wait(30) { sounding(0) }, "read-ahead waits: the first song plays")
            first = Date()
            dry = PhoneMode.localDry()
            await sleep(4)
            check(second()?.cloud == true && aheadLines() == lines, "read-ahead waits: 4 s into the song the next one has not been asked for")
            check(await wait(8) { second()?.cloud == nil }, "read-ahead waits: it is fetched after the song has sounded for 6 s (there \(f1(Date().timeIntervalSince(first))) s after the first sound)")
            check(aheadLines() == lines + 1, "read-ahead waits: asked for once (\(aheadLines() - lines) times)")
            check(await wait(seconds[0] + 10) { sounding(1) }, "read-ahead waits: the second song follows")
            took = Date().timeIntervalSince(first)
            check(PhoneMode.localDry() == dry && abs(took - seconds[0]) < 2,
                  "and it came right at the end of the first, nothing ran dry (\(f1(took)) s after its first sound, the song is \(f1(seconds[0])) s long)")
            await stop()

            // (c) 还没响够 6 秒就暂停：暂停着不取；接着放，响够了才取
            await away()
            lines = aheadLines()
            await store.playAlbum(a.id)
            check(await wait(30) { sounding(0) }, "read-ahead, paused: the first song plays")
            await sleep(1.5)
            await store.toggle()
            check(await wait(5) { store.state?.state == "paused" }, "read-ahead, paused: pause")
            await sleep(7)
            check(second()?.cloud == true && aheadLines() == lines, "read-ahead, paused: nothing is fetched while the song is paused before its 6 s")
            await store.toggle()
            let resumed = Date()
            check(await wait(10) { second()?.cloud == nil }, "read-ahead, paused: once it plays on, the next song is fetched (there \(f1(Date().timeIntervalSince(resumed))) s after it went on)")
            check(Date().timeIntervalSince(resumed) > 2.5, "read-ahead, paused: and not right when it went on: the song had not sounded for 6 s yet")
            await stop()

            // (d) “响了 30 秒再取”（这首没那么长），但剩下不到 8 秒就马上取：拖到离结尾 7 秒，马上去取，第二首照样接上
            PhoneMode.aheadTiming(after: 30, near: 8)
            await away()
            lines = aheadLines()
            await store.playAlbum(a.id)
            check(await wait(30) { sounding(0) }, "read-ahead, near the end: the first song plays")
            await sleep(2)
            check(second()?.cloud == true && aheadLines() == lines, "read-ahead, near the end: not asked for at the start of the song")
            await store.seek(seconds[0] - 7)
            let sought = Date()
            check(await wait(4) { second()?.cloud == nil }, "read-ahead, near the end: with 7 s left it is fetched at once (there \(f1(Date().timeIntervalSince(sought))) s after the seek)")
            dry = PhoneMode.localDry()
            check(await wait(15) { sounding(1) }, "read-ahead, near the end: the second song follows")
            took = Date().timeIntervalSince(sought)
            check(PhoneMode.localDry() == dry && took < 9.5, "and it came at the end of the first, nothing ran dry (\(f1(took)) s after the seek to 7 s before the end)")
            await stop()
            PhoneMode.aheadTiming()
            PhoneLibrary.pretend(cloud: u0.path, seconds: nil)
            PhoneLibrary.pretend(cloud: u1.path, seconds: nil)
        } else { log("read-ahead: skipped (the first song is shorter than 16 s)") }
        // 第一首还在转（这里让它 12 秒才到手）的时候改点第二首：第二首早就转好了，应该马上响，不等第一首转完。
        // 1.1.0 (192) 以前要等：两回读歌排在同一条队列上
        if let al = lib.album(a.id), let u = lib.fileURL(al, a.tracks[0]) {
            PhonePCM.shared.forget(PhoneLibrary.pcmKey(a.tracks[0]))
            PhoneLibrary.pretend(cloud: u.path, seconds: 12)
            await store.playTrack(ids[0], single: false)
            await sleep(1.5)
            check(store.state?.playing != true || store.state?.preparing == true, "another song while one is prepared: the first is still being prepared after 1.5 s")
            let tapped = Date()
            await store.playTrack(ids[1], single: false)
            check(await wait(4) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[1] },
                  "another song while one is prepared: the one chosen last sounds without waiting for the first (\(f1(Date().timeIntervalSince(tapped))) s)")
            PhoneLibrary.pretend(cloud: u.path, seconds: nil)
            await store.stopPlay()
            check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")
        }
        // 1.2.0：等云上那首的时候按钮是“暂停”，按了就停下、不再取；改点别的歌，原来那首也不再取
        if let fid = a.folder, let al = lib.album(a.id), let u = lib.fileURL(al, a.tracks[0]) {
            func away() async {
                PhonePCM.shared.forget(PhoneLibrary.pcmKey(a.tracks[0]))
                PhoneLibrary.pretend(cloud: u.path, seconds: 12)
                await lib.rescan(fid)
            }
            await away()
            await store.playTrack(ids[0], single: false)
            check(await wait(4) { store.state?.awaitingCloud == true && store.state?.showsPause == true }, "a song in the cloud is being waited for: the button shows pause")
            check(CloudTransfers.shared.waiting(u.path) == 1, "and its download is known to be running")
            await shot("44-local-cloud-wait", page: "now")
            check((store.state?.cloudPct ?? 0) > 0, "how far the download is, is shown (\(store.state?.cloudPct ?? -1) %)")
            await store.toggle()
            check(await wait(4) { store.state?.showsPause != true && store.state?.preparing != true }, "pressing it stops the waiting")
            await sleep(1)
            check(CloudTransfers.shared.waiting(u.path) == 1, "but not the download: play will be quicker")
            await store.playTrack(ids[0], single: false)
            check(await wait(4) { store.state?.awaitingCloud == true }, "played again: it waits again")
            await store.playTrack(ids[1], single: true)
            check(await wait(3) { CloudTransfers.shared[u.path] == nil }, "another song is picked: the download of the first stops")
            check(await wait(5) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[1] }, "and the one picked plays")
            PhoneLibrary.pretend(cloud: u.path, seconds: nil)
            await lib.rescan(fid)

            await shot("45-local-go-back", page: "album \(a.id)")
            // 来电话：停；挂了、系统说可以接着来：从停下的地方自己接着放。系统没这么说的、人自己按了暂停的：停着
            func call(_ began: Bool, resume: Bool = false) {
                var i: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: (began ? AVAudioSession.InterruptionType.began : .ended).rawValue]
                if resume { i[AVAudioSessionInterruptionOptionKey] = AVAudioSession.InterruptionOptions.shouldResume.rawValue }
                NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), userInfo: i)
            }
            func sounding() -> Bool { store.state?.playing == true && store.state?.preparing != true }
            await sleep(1)
            call(true)
            check(await wait(4) { store.state?.playing != true }, "a phone call comes: it pauses")
            let at = store.position(at: Date())
            call(false, resume: true)
            check(await wait(4) { sounding() }, "the call is over: it plays on by itself")
            let on = store.position(at: Date())
            check(on >= at - 0.5 && on < at + 5, "from where it stopped (\(f1(at)) s, now \(f1(on)) s)")
            call(true)
            check(await wait(4) { store.state?.playing != true }, "another interruption: it pauses")
            call(false)
            await sleep(2)
            check(store.state?.playing != true, "the system does not ask to go on: it stays paused")
            await store.toggle()
            check(await wait(4) { sounding() }, "play goes on")
            await store.toggle()
            check(await wait(4) { store.state?.playing != true }, "paused by hand")
            call(true); await sleep(0.5); call(false, resume: true)
            await sleep(2)
            check(store.state?.playing != true, "a call during a pause made by hand does not start the music")
            await store.stopPlay()
            check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")
        }
        // 第一首真的在转（这里让它转得和放一样慢）的时候改点第二首：第一首没人要了，转换应该停下、半截的不留，
        // 不跟现在要的那首抢处理器；回头再点第一首，从头重新转，照样放
        if seconds[0] >= 6 {
            let k0 = PhoneLibrary.pcmKey(a.tracks[0])
            PhonePCM.shared.forget(k0)
            PhonePCM.debugSlow = 1
            let stopped = PhonePCM.shared.debugStopped
            await store.playTrack(ids[0], single: false)
            await sleep(1.5)
            check(store.state?.playing != true || store.state?.preparing == true, "dropped conversion: the first song is still being converted after 1.5 s")
            await store.playTrack(ids[1], single: false)
            check(await wait(4) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[1] },
                  "dropped conversion: the song chosen last sounds")
            check(await wait(5) { PhonePCM.shared.debugStopped == stopped + 1 },
                  "dropped conversion: the conversion nobody waits for was stopped (\(PhonePCM.shared.debugStopped - stopped) times)")
            check(!PhonePCM.shared.has(k0, frames: a.tracks[0].frames), "dropped conversion: it left no converted file behind")
            PhonePCM.debugSlow = 0
            await store.playTrack(ids[0], single: false)
            // 刚点完的一瞬间，状态里还是上一首“正在放”的样子（出声那边还没来得及说“正在准备”），不能只看状态：
            // 等转好的那份真的出现，再等这首的声音真的排进去
            check(await wait(10) { PhonePCM.shared.has(k0, frames: a.tracks[0].frames) }, "dropped conversion: chosen again, the first song is converted anew")
            check(await wait(5) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[0] && PhoneMode.localFrames(a.tracks[0]) > 0 },
                  "dropped conversion: and its sound goes to the output (\(PhoneMode.localFrames(a.tracks[0])) frames)")
            await store.stopPlay()
            check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")
        } else { log("dropped conversion: skipped (the first song is shorter than 6 s)") }
        // 下一首、上一首、停
        await store.playAlbum(a.id)
        check(await wait(30) { store.state?.playing == true && store.state?.track?.id == ids[0] }, "play again")
        await store.next()
        check(await wait(10) { store.state?.playing == true && store.state?.track?.id == ids[1] }, "next")
        await sleep(4)
        await store.prev()
        check(await wait(10) { store.state?.playing == true && store.state?.track?.id == ids[1] && store.position(at: Date()) < 3 }, "previous after 4 s starts the song again")
        await store.prev()
        check(await wait(10) { store.state?.playing == true && store.state?.track?.id == ids[0] }, "previous again goes to the song before")
        await store.stopPlay()
        check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")
        // 两首歌之间静一秒（歌尾收干净了的才加）
        await gap(store, lib)
        // 没有转盘时手机是遥控器还是播放机：自己点进来的（上面那样）留在手机这边；不是自己点的，认得电脑就回电脑
        store.followsCable = true
        await sleep(7)
        check(store.isPhone, "chosen by hand without a transport: the phone stays the player")
        store.leavePhone()
        check(await wait(8) { !store.isPhone && store.info != nil }, "leaving phone mode returns to the computer")
        store.startPhone(byCable: true)
        check(await wait(6) { store.isPhone }, "phone mode that nobody chose by hand, no transport there")
        check(await wait(10) { !store.isPhone && store.info != nil }, "no transport and not chosen by hand: back to being the computer's remote by itself")
        store.followsCable = false

        // 上次停在手机直连、关掉 App 再打开：不接着当播放机。认得电脑的回电脑，一台也不认得的回找电脑的首页
        let d = UserDefaults.standard
        let server = d.string(forKey: "server"), computer = d.string(forKey: "computer")
        d.set(PhoneMode.url.absoluteString, forKey: "server")
        do {
            let again = Store()
            check(!again.isPhone && again.api != nil && again.server == computer, "reopened after phone mode with a computer known: the computer's remote (\(again.server))")
        }
        d.set(PhoneMode.url.absoluteString, forKey: "server")
        d.removeObject(forKey: "computer")
        do {
            let again = Store()
            check(!again.isPhone && again.api == nil && again.server.isEmpty, "reopened after phone mode with no computer known: the opening page")
        }
        d.set(server, forKey: "server")
        d.set(computer, forKey: "computer")

        // 一台电脑也不认得时：不是手动选的、又没有转盘，回找电脑的首页
        store.forget()
        store.followsCable = true
        store.startPhone(byCable: true)
        check(await wait(6) { store.isPhone }, "no computer known: phone mode that nobody chose by hand, no transport there")
        check(await wait(10) { !store.isPhone && store.api == nil }, "no transport, not chosen by hand, no computer known: back to the opening page by itself")
        await sleep(3)
        check(!store.isPhone && store.api == nil, "and it stays on the opening page")

        // ---- “手机里的歌”里点一张专辑：手机就自己放它 ----
        // 一台电脑也不认得，从首页打开的那一页里点
        NotificationCenter.default.post(name: show, object: "open songs")
        await sleep(2.5)
        log("SHOT 19-open-songs-sheet")
        await sleep(3)
        opened = ""
        store.openOnPhone(a.id)
        check(await wait(6) { store.isPhone && store.info != nil }, "opening page: tapping an album in Songs on This Device makes the phone the player")
        check(await wait(5) { store.albumToOpen == nil }, "and the main view opens that album")
        check(opened == "tab \(AppSection.albums.rawValue) under 0", "on the Albums tab, straight on the album wall (\(opened))")
        await sleep(3)
        log("SHOT 19b-open-tapped-album")
        await sleep(3)
        await sleep(5)
        check(store.isPhone, "tapping an album counts as chosen by hand: the phone stays the player with no transport")
        asked = Date()
        await store.playAlbum(a.id)
        check(await wait(60) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[0] && store.state?.output == "local" },
              "play on that page: the first song sounds through the phone's own output")
        log("first sound \(f1(Date().timeIntervalSince(asked))) s after play")
        await store.stopPlay()
        store.leavePhone()
        check(await wait(8) { !store.isPhone && store.api == nil }, "leaving returns to the opening page")
        check(store.albumToOpen == nil, "nothing is left waiting to be opened")

        // 连着电脑当遥控器，在文件夹那一页里点
        do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player again: \(error.localizedDescription)"); return }
        await sleep(3)          // 主界面刚换上来：等它摆好了再叫它翻页，不然这一声它听不到
        await shot("19c-folder-as-remote", page: a.folder.map { "folder \($0)" } ?? "folder")
        opened = ""
        store.openOnPhone(a.id)
        check(await wait(6) { store.isPhone && store.info != nil }, "connected to a computer: tapping an album in a phone folder makes the phone the player")
        check(await wait(5) { store.albumToOpen == nil }, "and the main view opens that album")
        check(opened == "tab \(AppSection.more.rawValue) under 2", "on top of the folder page, on the More tab (\(opened))")
        await sleep(3)
        log("SHOT 19d-folder-tapped-album")
        await sleep(3)
        await sleep(5)
        check(store.isPhone, "and it stays the player")
        store.leavePhone()
        check(await wait(8) { !store.isPhone && store.info != nil }, "leaving returns to the computer")
        store.followsCable = false
    }

    private static func run(_ store: Store, desktop: String) async {
        let lib = PhoneLibrary.shared
        log("start, desktop \(desktop), direct \(UserDefaults.standard.string(forKey: "shotDirect") ?? "-")")

        // ---- 1. 连电脑，下载一张 ----
        do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player: \(error.localizedDescription)"); return }
        guard let api = store.api, let libId = store.info?.lib else { check(false, "the desktop reports a library id"); return }
        check(store.info?.offline == 1, "desktop offers downloads (offline=1)")
        await store.reloadAlbums()
        guard let remote = store.albums.first else { check(false, "the desktop has an album"); return }
        log("downloading album \(remote.id) \(remote.name)")
        let started = Date()
        await lib.download(remote: remote.id, lib: libId, title: remote.name, api: api)
        await sleep(0.3)
        let job = lib.jobs[PhoneLibrary.jobKey(lib: libId, remote: remote.id)]
        check(job == nil, "download finished without an error" + (job?.error.map { ": " + $0 } ?? ""))
        guard let down = lib.downloaded(lib: libId, remote: remote.id) else { check(false, "the album is in the phone library"); return }
        log("downloaded in \(f1(Date().timeIntervalSince(started))) s: \(down.tracks.count) tracks, \(down.bytes) bytes, cover \(down.hasCover ? "yes" : "no")")
        for t in down.tracks { log("  track \(t.id) \(t.title) frames \(t.frames) sha \(t.sha ?? "-") file \(t.file)") }
        check(down.tracks.count == (remote.tracks ?? -1), "all \(remote.tracks ?? -1) tracks downloaded")
        check(down.hasCover, "cover downloaded")
        check(lib.inPhone(remote.id), "the album wall marks it as on the phone")
        let bad = await decode(down)
        check(bad == nil, "every downloaded track decodes to the audio the desktop prepared (frame count and SHA)" + (bad.map { ": " + $0 } ?? ""))

        // ---- 2. 手机上的文件夹，存到电脑 ----
        var folderAlbum: PhoneAlbum?
        if let path = UserDefaults.standard.string(forKey: "selfTestFolder") {
            await lib.addFolder(path: path)
            let found = lib.albums.filter { $0.kind == .folder }
            check(!found.isEmpty, "the folder gives at least one album")
            for a in found {
                log("  folder album \(a.id) \(a.title) / \(a.artist), cover \(a.hasCover ? "yes" : "no")")
                for t in a.tracks { log("    track \(t.id) \(t.title) frames \(t.frames) \(t.format ?? "?") \(t.sampleRate ?? 0) Hz \(t.bits ?? 0) bit") }
            }
            folderAlbum = found.first
            await folders(lib, first: path)
            if let a = folderAlbum {
                let bad = await decode(a)
                check(bad == nil, "every folder track decodes" + (bad.map { ": " + $0 } ?? ""))
                check(store.info?.import == 1, "desktop takes folders from the phone (import=1)")
                await lib.send(album: a.id, api: api, lib: libId)
                await sleep(0.3)
                let j = lib.jobs[PhoneLibrary.sendKey(a.id)]
                check(j == nil && lib.album(a.id)?.sentLib == libId, "the folder album was saved to the computer" + (j?.error.map { ": " + $0 } ?? ""))
            }
        }

        await shot("1-computer-album", page: "album \(remote.id)")
        await shot("2-computer-songs", page: "songs")
        if folderAlbum != nil { await shot("3-computer-folder", page: "folder") }
        await shot("4-computer-albums", page: "albums")

        // ---- 3. 手机直连 ----
        guard PhoneMode.available else { log("this build has no direct module: the playing part is skipped"); return }
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered")
        check(await wait(15) { store.isPhone && store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
        await store.reloadAlbums()
        check(await wait(6) { store.albums.count == lib.albums.count }, "album wall shows the phone's \(lib.albums.count) albums (\(store.albums.count))")
        // 没封面的排在最后：第一张没封面的之后，不该再有带封面的
        let bare = store.albums.firstIndex { $0.cover == nil } ?? store.albums.count
        check(!store.albums.isEmpty && store.albums[bare...].allSatisfy { $0.cover == nil }, "albums without a cover come last on the album wall (\(store.albums.count - bare) of \(store.albums.count) have none)")
        check(bare < store.albums.count && bare > 0, "the test library has albums with and without a cover (\(bare) with)")
        await shot("5-phone-albums", page: "albums")

        // 整张专辑从头放
        let ids = down.tracks.map { $0.id }
        var asked = Date()
        await store.playAlbum(down.id)
        check(await wait(180) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[0] }, "album plays from its first track")
        log("first sound \(f1(Date().timeIntervalSince(asked))) s after play")
        await sleep(6)
        let p1 = store.position(at: Date())
        check(p1 > 4 && p1 < 9, "position advances (\(f1(p1)) s after 6 s)")
        await shot("6-phone-album-playing", page: "album \(down.id)")
        await shot("7-phone-now-playing", page: "now")
        await shot("8-phone-songs", page: "songs")
        await shot("8b-phone-songs-end", page: "songs end")
        await shot("9-phone-albums-playing", page: "albums")

        // 下一首
        if ids.count > 1 {
            asked = Date()
            await store.next()
            check(await wait(120) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[1] }, "next goes to the second track")
            log("next took \(f1(Date().timeIntervalSince(asked))) s")
            await sleep(5)
        }

        // 暂停、继续
        await store.toggle()
        asked = Date()
        check(await wait(5) { store.state?.state == "paused" }, "pause")
        log("pause shown after \(f1(Date().timeIntervalSince(asked))) s, position \(f1(store.position(at: Date())))")
        await sleep(2)
        asked = Date()
        await store.toggle()
        check(await wait(120) { store.state?.playing == true && store.state?.preparing != true }, "resume")
        log("resume took \(f1(Date().timeIntervalSince(asked))) s, position \(f1(store.position(at: Date()))) (a board without segments starts the card again)")
        await sleep(4)

        // 拖到第 10 秒
        asked = Date()
        await store.seek(10)
        check(await wait(120) { store.state?.playing == true && store.state?.preparing != true && store.position(at: Date()) >= 10 }, "seek to 10 s")
        log("seek took \(f1(Date().timeIntervalSince(asked))) s, position \(f1(store.position(at: Date())))")
        await sleep(4)

        // 点最后一首，一直放到完
        if let last = down.tracks.last {
            asked = Date()
            await store.playTrack(last.id)
            check(await wait(120) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == last.id }, "picking the last track plays it")
            log("pick took \(f1(Date().timeIntervalSince(asked))) s")
            check(await wait(last.seconds + 60) { store.state?.state == "stopped" && store.state?.preparing != true }, "the queue ends after the last track")
        }

        // 文件夹里的一首，只播这一首
        if let a = folderAlbum, let t = a.tracks.first {
            asked = Date()
            await store.playTrack(t.id, single: true)
            check(await wait(180) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == t.id }, "a folder track plays")
            log("folder track took \(f1(Date().timeIntervalSince(asked))) s")
            await sleep(6)
            await store.stopPlay()
            check(await wait(5) { store.state?.state == "stopped" }, "stop")
        }

        // 最近播放用的接口，转盘接没接上
        if let papi = store.api {
            let h: [HistoryItem]? = try? await papi.get("/v1/history", ["n": "50"])
            check((h?.count ?? 0) >= 3, "history has \(h?.count ?? 0) plays")
            let c: Transport? = try? await papi.get("/v1/cards")
            check(c?.connected == true, "transport connected, firmware \(c?.firmware ?? "-")")
            let q: QueuePage? = try? await papi.get("/v1/queue")
            check(q != nil, "queue page answers")
        }
        await shot("10-phone-more", page: "more")
        await shot("10b-phone-about", page: "about")

        // ---- 4. 回到电脑；线在谁手上谁放 ----
        store.leavePhone()
        check(await wait(8) { !store.isPhone && store.info?.lib == libId }, "leaving phone mode returns to the computer")
        store.followsCable = true
        await sleep(3.5)
        check(!store.isPhone, "left by hand with the cable in: stays on the computer")
        // 从手机移除
        lib.remove(album: down.id)
        check(!lib.inPhone(remote.id) && lib.album(down.id) == nil, "remove from the phone")
        store.followsCable = false
    }
}
#endif
