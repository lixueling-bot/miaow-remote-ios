// 调试版里的自检（正式包里没有）：照着人会做的顺序把“手机里的歌”和手机直连走一遍，结果写进 Documents/selftest.log。
// 在模拟器上跑：-phoneSelfTest http://电脑播放器 -shotDirect 假转盘的地址:端口 -selfTestFolder 一个放着歌的文件夹
// 日志是给开发看的，所以写英文，不进界面，也不翻译。
#if DEBUG
import Foundation
import UIKit
#if canImport(MiaowDirect)
import MiaowDirect
#endif

@MainActor
enum PhoneSelfTest {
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
        store.followsCable = false
        Discovery.searches = false              // 自检只碰给它的那台假电脑：不在真的 Wi-Fi 上找播放器
        // 原来的这些跑法测的是老办法（直接连电脑，手机直连时换到手机那边）：老版本的电脑还走这条路。
        // “一面墙”有自己的一种跑法（-selfTestJoined 1）
        let joined = UserDefaults.standard.bool(forKey: "selfTestJoined")
        if !joined {
            Store.oneWallForced = false
            PhoneShelf.linger = 0                   // 老办法里电脑一不在，它的专辑马上从墙上收起来
            if store.joined { store.forget() }      // 上一次跑的是一面墙，留着那台电脑：从头来
        }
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
        let cold = joined && UserDefaults.standard.bool(forKey: "selfTestCold")
        let opened = Date()
        Task {
            if cold { await runCold(store, desktop: desktop, opened: opened) }
            else if joined { await runJoined(store, desktop: desktop) }
            else if background { await runBackground(store) }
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
        check(store.state?.preparing == true && store.state?.pending?.id == ids[0] && store.state?.status == PhoneMode.cloudWait,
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
        check(store.state?.status == PhoneMode.cloudWait, "while it waits it says that the song is being downloaded and will play by itself")
        // 底部播放栏这时候说的是短的那一句
        await shot("14b-cloud-wait", page: "album \(slow.id)")
        check(await wait(120) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == sid[1] }, "and plays it when it has arrived")
        log("slow album took \(f1(Date().timeIntervalSince(asked))) s to reach its second song")
        await store.stopPlay()
        check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")

        // 没有网：取不下来，说清楚，不卡在“正在准备”
        PhoneLibrary.pretendOffline = true
        await store.playAlbum(away.id)
        check(await wait(15) { store.state?.preparing != true && store.state?.state == "stopped" && store.state?.status == L("这首歌还在云上，现在取不下来。请看看手机的网络") },
              "without a network it says that the song cannot be fetched (\(store.state?.status ?? "-"))")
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
    /// -selfTestOld 是另一台 1.8.0 样子的替身）：“分类”那一栏（演示、老电脑、新电脑、手机直连），和合并的专辑墙去重：
    /// 同一个目录、文件数也一样的专辑，墙上只有手机这一份，名字、封面照电脑的，放的是手机这一份
    private static func runGroups(_ store: Store, desktop: String) async {
        let lib = PhoneLibrary.shared
        log("start (browse by label, conductor, most played; an album on both sides is on the wall once), desktop \(desktop)")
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

        // ---- 4. 手机直连：墙上不重复 ----
        lib.selfTestForgetTwins()       // 上一轮记下的不算：这一轮从“手机还不知道电脑里也有”开始
        guard let own = await ownAlbum(lib) else { return }
        func mine(_ dir: String) -> PhoneAlbum? { lib.albums.first { $0.folder == own.folder && $0.path == dir } }
        guard let deep = mine("Deep Album"), let flac = mine("FLAC Album"), let cd1 = mine("Box Set/CD1"), let cd2 = mine("Box Set/CD2") else {
            check(false, "the test folder has the four albums this test needs"); return
        }
        for a in lib.albums where a.kind == .downloaded && a.lib == libId { lib.remove(album: a.id) }
        guard PhoneMode.available else { log("this build has no direct module: the phone-mode part is skipped"); return }
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered")
        guard let papi = store.api else { check(false, "phone mode answers"); return }
        func onWall(_ id: Int64) -> Bool { store.albums.contains { $0.id == id } }
        check(await wait(15) { onWall(-1) && onWall(-2) }, "the computer's albums are on the phone's wall")
        log("on the wall: " + store.albums.map { "\($0.id) \($0.name)" }.joined(separator: ", "))
        check(onWall(deep.id) && !onWall(-11), "an album in the same folder on both sides, with as many files, is on the wall once (the phone's)")
        let d = store.album(deep.id)
        check(d?.title == "电脑认出的名字" && d?.artist == "电脑上的艺人" && d?.year == "1999", "it carries the name, artist and year the computer has for it (\(d?.name ?? "-") / \(d?.artist ?? "-") / \(d?.year ?? "-"))")     // 不翻译
        if deep.hasCover { log("  the phone's copy has a cover of its own: borrowing the computer's is not exercised") } else {
            // 墙上先借电脑那张（版本前面带 pc），随后存一份到手机上（见下面第 6 段）：两种都算
            check(d?.cover?.hasPrefix("pc") == true || lib.album(deep.id)?.coverSource == "pc", "the phone's copy has no cover: it shows the computer's (\(d?.cover ?? "-"))")
            let pic = try? await papi.data(papi.coverURL(album: deep.id, size: 300, rev: d?.cover))
            check(pic.flatMap { UIImage(data: $0) } != nil, "and that cover arrives")
        }
        let f = store.album(flac.id)
        check(onWall(-13) && f?.title == flac.title, "a folder with another number of files is not taken for the same album: both are shown (\(f?.name ?? "-"))")
        let s1 = store.album(cd1.id)?.title ?? "-", s2 = store.album(cd2.id)?.title ?? "-"
        check(!onWall(-12) && s1 == "一套两碟 · CD1" && s2 == "一套两碟 · CD2", "a set the computer keeps as one album: each disc on the phone is shown under the set's name (\(s1), \(s2))")     // 不翻译
        let page: AlbumDetail? = try? await papi.get("/v1/album", ["id": "-11"])
        check(page?.id == deep.id && page?.tracks.count == deep.tracks.count, "asking for the computer's album gives the phone's copy")
        let found: SearchPage? = try? await papi.get("/v1/search", ["q": "电脑认出"])     // 不翻译
        check(found?.albums.map { $0.id } == [deep.id], "searching for the computer's name finds the phone's copy, once (\(found?.albums.map { $0.id } ?? []))")
        await store.loadTags()
        let pt = tags()
        check(pt[deep.id]?.composers == ["Johann Sebastian Bach"] && pt[deep.id]?.instrument == "piano" && pt[-11] == nil, "the phone's copy is grouped the way the computer groups it")
        check(pt[-1]?.labels == ["试音唱片"] && ids(.label, "试音唱片") == [deep.id, -1, -2], "browsing by label in phone mode has both sides' albums (\(ids(.label, "试音唱片").sorted()))")     // 不翻译
        let before = pt[deep.id]?.plays ?? 0
        check(before >= 5, "plays: the computer's count is in (\(before))")
        await shot("37-wall-twins", page: "albums")
        await shot("38-twin-album", page: "album \(deep.id)")
        await shot("39-groups-phone", page: "groups label")
        await shot("40-groups-phone-loved", page: "groups loved")

        // 点电脑那张的号（别处记着的旧号）：放的是手机这一份，不去电脑取
        check(await wait(15) { store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
        await store.playAlbum(-11)
        check(await wait(20) { store.state?.track?.albumId == deep.id && store.state?.state == "playing" }, "playing the computer's number plays the phone's copy (album \(store.state?.track?.albumId ?? 0), \(store.state?.state ?? "-"))")
        check(lib.downloaded(lib: libId, remote: 11) == nil, "and nothing is fetched from the computer")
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
                check(ids(.composer, "Clara Schumann") == [b.id, c.id] && ids(.composer, "Johann Sebastian Bach").isSuperset(of: [deep.id, a.id]),
                      "browsing by composer in phone mode: what the songs say and what the computer says, side by side (\(ids(.composer, "Johann Sebastian Bach").sorted()))")
                check(ids(.label, "文件里的厂牌") == [a.id] && ids(.conductor, "试指挥丁") == [c.id] && ids(.performer, "试音乐团") == [a.id] && tags()[a.id]?.genre == "classical",     // 不翻译
                      "and by label, conductor, ensemble; the genre tag puts the album into its genre")
            }
            await shot("41-groups-phone-composer", page: "groups composer")
        } else { log("no Selftest Credits folder: reading the songs' own tags is not exercised") }

        // ---- 6. 电脑关了：两边都有的专辑，名字、封面、分类照上次电脑说的 ----
        let kept = await wait(10) { lib.album(deep.id)?.twin?.id == 11 && lib.album(deep.id)?.tags?.composers == ["Johann Sebastian Bach"] && lib.album(cd2.id)?.twin?.part == true }
        check(kept, "what the computer says about the albums both sides have is kept on the phone")
        if !deep.hasCover { check(await wait(10) { lib.album(deep.id)?.coverSource == "pc" && lib.album(deep.id)?.hasCover == true }, "and the computer's cover, for the copy that has none") }
        log("GROUPS down")
        check(await wait(30) { !onWall(-1) && !onWall(-2) }, "the computer is off: its albums have left the wall")
        let off = store.album(deep.id)
        check(off?.title == "电脑认出的名字" && off?.artist == "电脑上的艺人" && off?.year == "1999",     // 不翻译
              "with the computer off the album keeps the name, artist and year the computer had for it (\(off?.name ?? "-") / \(off?.artist ?? "-") / \(off?.year ?? "-"))")
        let o1 = store.album(cd1.id)?.title ?? "-", o2 = store.album(cd2.id)?.title ?? "-"
        check(o1 == "一套两碟 · CD1" && o2 == "一套两碟 · CD2", "and the set's discs keep the set's name (\(o1), \(o2))")     // 不翻译
        if !deep.hasCover {
            let pic = try? await papi.data(papi.coverURL(album: deep.id, size: 300, rev: off?.cover))
            check(off?.cover != nil && off?.cover?.hasPrefix("pc") == false && pic.flatMap { UIImage(data: $0) } != nil, "its cover is the copy kept on the phone (\(off?.cover ?? "-"))")
        }
        await store.loadTags()
        let ot = tags()
        check(ot[deep.id]?.composers == ["Johann Sebastian Bach"] && ot[deep.id]?.instrument == "piano" && ot[deep.id]?.labels == ["试音唱片"],     // 不翻译
              "it is still grouped the way the computer grouped it")
        check(ot[cd1.id]?.conductors == ["试指挥"] && ot[cd2.id]?.genre == "jazz", "so are the set's discs")     // 不翻译
        check(ids(.label, "试音唱片") == [deep.id] && ot[-1] == nil, "the computer's own albums are no longer listed (\(ids(.label, "试音唱片").sorted()))")     // 不翻译
        check(kinds().contains(.composer) && kinds().contains(.label) && kinds().contains(.conductor), "the ways to browse stay (\(kinds().map { $0.rawValue }.joined(separator: " ")))")
        await shot("42-groups-phone-computer-off", page: "groups label")
        await shot("43-wall-computer-off", page: "albums")

        if let f = extraId { lib.removeFolder(f) }
        lib.selfTestForgetTwins()
        store.leavePhone()
        check(await wait(6) { !store.isPhone }, "phone mode left")
    }

    /// 第十种跑法（-selfTestWall 1；电脑的替身这次有两张专辑，外面的脚本看到 DESKTOP down / DESKTOP up 这两行就关、开它）：
    /// 一面墙。手机直连时，Wi-Fi 上那台电脑里的专辑也在手机的专辑墙上；点了就边从电脑取边放，取过的留在手机里；
    /// 电脑不在了，墙上只剩手机里的，取过的照样放，没取过的说一句取不过来；回到电脑那边，“下载到手机”把它下全
    private static func runWall(_ store: Store, desktop: String) async {
        let lib = PhoneLibrary.shared
        log("start (the computer's albums on the phone's wall), desktop \(desktop), direct \(UserDefaults.standard.string(forKey: "shotDirect") ?? "-")")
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
        func status() -> String { store.state?.status ?? "-" }
        func page(_ id: Int64) async -> AlbumDetail? {
            guard let api = store.api else { return nil }
            return try? await api.get("/v1/album", ["id": String(id)])
        }
        /// 对那台假电脑说一句（只有它懂的 /test/…）
        func tell(_ path: String) async -> Bool {
            guard let u = URL(string: (desktop.hasSuffix("/") ? String(desktop.dropLast()) : desktop) + path),
                  let (_, r) = try? await URLSession.shared.data(from: u) else { return false }
            return (r as? HTTPURLResponse)?.statusCode == 200
        }

        // ---- 1. 进手机直连：电脑的专辑也在墙上 ----
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered")
        guard let papi = store.api else { check(false, "phone mode answers"); return }
        let entered = Date()
        check(await wait(15) { onWall(-one.id) && onWall(-two.id) }, "the computer's two albums are on the phone's wall")
        log("on the wall \(f1(Date().timeIntervalSince(entered))) s after entering phone mode: " + store.albums.map { "\($0.id) \($0.name)" }.joined(separator: ", "))
        check(onWall(own.id), "next to the phone's own albums")
        let shown = store.album(-one.id)
        check(shown?.cover != nil && shown?.tracks == one.tracks, "with the cover and the number of songs the computer gives")
        let p1 = await page(-one.id)
        let listed = p1?.tracks ?? []
        check(listed.count == (one.tracks ?? -1) && listed.allSatisfy({ $0.id < 0 && ($0.durationS ?? 0) > 0 }), "its album page lists the computer's songs with their lengths (\(listed.count))")
        let pic = try? await papi.data(papi.coverURL(album: -one.id, size: 300, rev: p1?.cover))
        check(pic.flatMap { UIImage(data: $0) } != nil, "its cover comes from the computer")
        let found: SearchPage? = try? await papi.get("/v1/search", ["q": String(two.name.prefix(2))])
        check(found?.albums.contains(where: { $0.id == -two.id }) == true, "searching finds the computer's album")
        // 歌要问电脑（专辑、艺人手机手上有清单，歌没有）
        let song = listed.first?.title ?? "-"
        let songs: SearchPage? = try? await papi.get("/v1/search", ["q": song])
        let hits: [Track] = songs?.tracks ?? []
        let far: [Track] = hits.filter { $0.id < 0 }
        check(far.contains(where: { $0.albumId == -one.id }) && far.contains(where: { $0.albumId == -two.id }),
              "searching for a song finds it in both of the computer's albums (\(far.count) of \(hits.count) hits are the computer's)")
        check(lib.downloaded(lib: libId, remote: one.id) == nil, "looking fetches nothing")
        await shot("20-wall", page: "albums")
        await shot("21-wall-album", page: "album \(-one.id)")

        // ---- 2. 点这张专辑：边取边放 ----
        check(await wait(15) { store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(status())")
        var asked = Date()
        await store.playAlbum(-one.id)
        guard let mine = lib.downloaded(lib: libId, remote: one.id) else { check(false, "playing it notes the album on the phone"); return }
        check(mine.auto == true && !lib.has(lib: libId, remote: one.id), "playing it notes the album on the phone as fetched while playing, not as a download")
        check(mine.hasCover, "with its cover from the first moment")
        let ids = mine.tracks.map { $0.id }
        guard ids.count >= 3 else { check(false, "the album has three songs"); return }
        check(await wait(4) { store.state?.preparing == true && store.state?.status == L("正在从电脑取这首歌") }, "while the first song is fetched it says so (\(status()))")
        check(await wait(40) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == ids[0] }, "the first song plays")
        log("first sound \(f1(Date().timeIntervalSince(asked))) s after the tap (the stand-in computer makes every song wait 5 s once)")
        check(store.state?.output == "cart", "through the transport (\(store.state?.output ?? "-"))")
        check(await wait(8) { onWall(mine.id) && !onWall(-one.id) && onWall(-two.id) }, "the album is on the wall once, now as the phone's; the other one still as the computer's")
        let p2 = await page(-one.id)
        check(p2?.id == mine.id && p2?.playingTrack == ids[0], "the album page opened from the wall follows: it shows the phone's album and the song that plays")
        check(await wait(40) { lib.album(mine.id)?.tracks.allSatisfy({ $0.known }) == true }, "the next songs are fetched ahead while the first plays")
        let size = lib.album(mine.id)?.bytes ?? 0
        check(size > 0 && lib.bytesBorrowed == size && lib.bytesDownloaded == 0, "what was fetched counts as fetched while playing (\(size) bytes), not as downloads")
        await shot("22-wall-playing", page: "album \(-one.id)")
        await store.next()
        check(await wait(20) { store.state?.playing == true && store.state?.track?.id == ids[1] }, "next: the second song plays")

        // ---- 3. 电脑不在了：墙上只剩手机里的，取过的照样放 ----
        log("DESKTOP down")
        check(await wait(45) { !onWall(-two.id) }, "the computer goes away: its albums leave the wall")
        check(onWall(mine.id) && onWall(own.id), "the fetched album and the phone's own stay")
        check(store.state?.playing == true, "and the music goes on (\(store.state?.state ?? "-"))")
        await store.playAlbum(mine.id)
        check(await wait(20) { store.state?.playing == true && store.state?.track?.id == ids[0] }, "played again with the computer away: the songs are on the phone")
        let p3 = await page(-one.id)
        check(p3?.id == mine.id, "the page opened from the wall still shows it")
        await shot("23-wall-computer-away", page: "albums")
        await store.stopPlay()
        if let all = lib.album(mine.id) {
            let bad = await decode(all)
            check(bad == nil, "every fetched song decodes to the audio the desktop prepared (frame count and SHA)" + (bad.map { ": " + $0 } ?? ""))
        }

        // ---- 4. 电脑回来了：点另一张专辑页上的一首 ----
        log("DESKTOP up")
        check(await wait(45) { onWall(-two.id) }, "the computer is back: its album is on the wall again")
        check(await wait(5) { store.away.isEmpty }, "and nothing is listed as missing any more")
        guard let p4 = await page(-two.id), p4.tracks.count >= 3 else { check(false, "the other album's page"); return }
        asked = Date()
        await store.playTrack(p4.tracks[1].id)
        guard let other = lib.downloaded(lib: libId, remote: two.id), other.tracks.count >= 3 else { check(false, "playing a song of the other album notes that album on the phone"); return }
        check(await wait(40) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == other.tracks[1].id }, "the song tapped on the computer's album page plays")
        log("first sound \(f1(Date().timeIntervalSince(asked))) s after the tap")
        check(await wait(30) { lib.album(other.id)?.tracks[2].known == true }, "the song after it is fetched ahead")
        check(lib.album(other.id)?.tracks[0].known == false, "the song before it, never asked for, is not fetched")

        // ---- 4b. 电脑说读不出来的那首：跳过去放下一首，说是哪首、为什么 ----
        check(await tell("/test/bad?id=\(-p4.tracks[0].id)"), "the stand-in computer now cannot read the first song of that album")
        await store.playAlbum(other.id)
        // （上一步点的就是第二首，可能还在放着：先等“跳过了”这句话出来，再看放的是哪首）
        check(await wait(30) { status().contains(other.tracks[0].title) && status().contains("cannot be read") },
              "the album is played from its first song, which the computer cannot read: it says which song was skipped and the computer's reason (\(status()))")
        check(await wait(30) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.id == other.tracks[1].id },
              "and the next song plays (\(store.state?.track?.title ?? "-"))")
        check(lib.album(other.id)?.tracks[0].known == false, "the skipped song is not on the phone")
        await shot("25-wall-skipped", page: "now")
        await store.next()
        check(await wait(20) { store.state?.playing == true && store.state?.track?.id == other.tracks[2].id && (store.state?.status ?? "x").isEmpty },
              "next: the song after it plays and the note is gone (\(status()))")
        check(await tell("/test/bad?id=0"), "the stand-in computer reads every song again")

        // ---- 5. 电脑又不在了：没取过的那首放不了，说一句为什么 ----
        log("DESKTOP down")
        check(await wait(45) { PhoneShelf.shared.computer == nil }, "the computer goes away again")
        await store.playTrack(other.tracks[0].id, single: true)
        check(await wait(25) { store.state?.playing != true && store.state?.preparing != true && store.state?.status == PhonePCMError.computer.localizedDescription },
              "a song that was never fetched cannot play now, and it says why (\(status()))")
        let p5 = await page(other.id)
        check(p5?.tracks.first?.cloud == true && p5?.tracks.last?.cloud != true, "its album page marks the song that is not on the phone")
        await shot("24-wall-not-fetched", page: "album \(other.id)")

        // ---- 6. 清掉边放边取留下的：排着队的那张不动 ----
        PhoneMode.clearBorrowed()
        check(lib.downloaded(lib: libId, remote: one.id) == nil && lib.downloaded(lib: libId, remote: two.id) != nil, "clearing what was fetched removes the album, except the one in the queue")
        log("DESKTOP up")
        check(await wait(45) { onWall(-one.id) && onWall(other.id) }, "with the computer back, the cleared album is on the wall as the computer's again")

        // ---- 7. 回到电脑那边：边放边取的不算下载的；“下载到手机”把它下全，还是那一张 ----
        await store.stopPlay()
        // 那张专辑的页还开着（上面截图时开的，号是手机里的）：回到电脑这边要换成电脑上那张的号，不能拿手机的号去问电脑
        let follows = "album page \(other.id): on this side (computer) it is \(two.id)"
        func followed() -> Int { DirectLog.text().components(separatedBy: follows).count - 1 }
        let before = followed()
        store.leavePhone()
        check(await wait(8) { !store.isPhone && store.info?.lib == libId }, "back to the computer")
        check(await wait(8) { followed() > before }, "the album page that was open follows to the computer's number for the same album (\(other.id) is \(two.id) there)")
        check(!lib.has(lib: libId, remote: two.id), "as the computer's remote, the album fetched while playing is not marked as downloaded")
        guard let capi = store.api else { check(false, "the computer answers"); return }
        await lib.download(remote: two.id, lib: libId, title: two.name, api: capi)
        await sleep(0.3)
        let full = lib.downloaded(lib: libId, remote: two.id)
        check(full?.id == other.id && full?.auto != true && full?.tracks.count == other.tracks.count && full?.tracks.allSatisfy({ $0.known }) == true,
              "downloading it completes the same album: all songs, now a download")
        check(lib.has(lib: libId, remote: two.id) && lib.bytesBorrowed == 0, "it is marked as downloaded, and nothing is left as fetched while playing")
        if let f = full {
            let bad = await decode(f)
            check(bad == nil, "every song of it decodes to the audio the desktop prepared (frame count and SHA)" + (bad.map { ": " + $0 } ?? ""))
        }
        lib.remove(album: other.id)
    }

    /// 刚打开 App、上次连着的那台电脑关着（-selfTestJoined 1 -selfTestCold 1，同样的参数开两次）。
    /// 头一次：连上假电脑、走一面墙，就停在那里（日志里写 COLD prepared）。外面的脚本把假电脑关掉，再开一次 App。
    /// 第二次：手机里的歌多久出现在墙上（要在 5 秒内），墙顶那一行说不说得出电脑里还有几张。量完不再连这台
    private static func runCold(_ store: Store, desktop: String, opened: Date) async {
        let lib = PhoneLibrary.shared
        guard PhoneMode.available else { log("this build has no direct module: skipped"); return }
        if !store.joined {
            log("start (cold start, first launch: connect and stay), desktop \(desktop)")
            guard await ownAlbum(lib) != nil else { return }
            do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player: \(error.localizedDescription)"); return }
            check(store.joined && store.api?.isPhone == true, "one wall with this computer")
            await store.reloadAlbums()
            check(await wait(15) { store.albums.contains { $0.id < 0 } && store.albums.contains { $0.id > 0 } },
                  "the wall has the computer's albums and the phone's own (\(store.albums.count))")
            log("COLD prepared: \(store.albums.filter { $0.id < 0 }.count) of the computer's albums are on the wall. Stop the computer, then start the app again with the same arguments")
            return
        }
        log("start (cold start, second launch: the computer is off), server \(store.server)")
        // 不替界面去要墙：量的就是人打开 App 以后看到的
        let ok = await wait(20) { store.albums.contains { $0.id > 0 } }
        let took = Date().timeIntervalSince(opened)
        check(ok && took < 5, "the phone's own albums are on the wall \(f1(took)) s after the app opened (\(store.albums.count) on the wall; the limit is 5 s)")
        check(!store.albums.contains { $0.id < 0 }, "none of the computer's albums is listed as if it could play")
        let told = await wait(20) { !store.away.isEmpty }
        check(told, "the line on top says how many of the computer's albums are not on the wall, \(f1(Date().timeIntervalSince(opened))) s after the app opened: \(store.awayLine)")
        await shot("39-cold-start-computer-off", page: "albums")
        store.forget()
    }

    /// 第十三种跑法（-selfTestJoined 1；电脑的替身和 -selfTestWall 那次一样有两张专辑，外面的脚本看到 DESKTOP down / DESKTOP up 就关、开它。
    /// 这次它还要会放歌：/v1/play、/v1/toggle、/v1/pause、/v1/stop 照实回在 /v1/state 里；会改资料：/v1/album/edit，改了曲库版本要加一）：
    /// 一面墙。连着电脑时 App 始终问手机这边：当遥控器时墙上也有手机里的专辑，电脑的专辑照旧由电脑放；
    /// 转盘插到手机上只换出声的地方，墙和开着的专辑页不动；只在手机里的专辑点了放先问一句；
    /// 电脑不在了，它的专辑过一会儿才从墙上收起来，这时点手机里的专辑不问、直接由手机放
    private static func runJoined(_ store: Store, desktop: String) async {
        let lib = PhoneLibrary.shared
        let extra = UserDefaults.standard.bool(forKey: "selfTestJoinedExtra")
        log("start (one wall), desktop \(desktop), direct \(UserDefaults.standard.string(forKey: "shotDirect") ?? "-")")
        guard PhoneMode.available else { log("this build has no direct module: skipped"); return }
        PhoneShelf.linger = 20
        store.forget()
        guard let own = await ownAlbum(lib) else { return }
        guard let u = API.normalize(desktop) else { check(false, "the desktop's address"); return }
        // 直接问那台假电脑：看它那边到底怎么样了
        let far = API(base: u)
        func farState() async -> PlayerState? { try? await far.get("/v1/state", timeout: 4) }
        func farAlbum(_ id: Int64) async -> AlbumDetail? { try? await far.get("/v1/album", ["id": String(id)]) }
        func onWall(_ id: Int64) -> Bool { store.albums.contains { $0.id == id } }
        func page(_ id: Int64) async -> AlbumDetail? {
            guard let api = store.api else { return nil }
            return try? await api.get("/v1/album", ["id": String(id)])
        }
        func state() -> String { "\(store.state?.state ?? "-") / \(store.state?.output ?? "-") / \(store.state?.track?.title ?? "-")" }
        func hushes() -> Int { DirectLog.text().components(separatedBy: "the computer was playing: asked it to pause").count - 1 }

        // ---- 1. 连上电脑：走一面墙 ----
        do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player: \(error.localizedDescription)"); return }
        check(store.joined && store.api?.isPhone == true && !store.isPhone, "connected to a desktop that prepares songs for the phone: the app asks the phone-side front, and the computer is the player")
        guard let libId = store.info?.lib, let front = store.api else { check(false, "the front passes on the computer's library id"); return }
        check(store.info?.offline == 1 && store.hasComputer && store.server == u.absoluteString, "the info shown is the computer's (\(store.info?.host ?? "-"), \(store.info?.build ?? "-"))")
        check(UserDefaults.standard.bool(forKey: "joined"), "and it is remembered for the next launch")
        guard let listed: AlbumsPage = try? await far.get("/v1/albums", ["sort": "title"]), listed.albums.count >= 2 else { check(false, "the desktop has two albums"); return }
        let one = listed.albums[0], two = listed.albums[1]
        for a in lib.albums where a.kind == .downloaded && a.lib == libId { lib.remove(album: a.id) }

        // ---- 2. 当遥控器：墙上是电脑的两张（负号）加手机里的 ----
        await store.reloadAlbums()
        check(await wait(15) { onWall(-one.id) && onWall(-two.id) && onWall(own.id) }, "as a remote, the wall has the computer's two albums and the phone's own")
        log("on the wall: " + store.albums.map { "\($0.id) \($0.name)" }.joined(separator: ", "))
        // 手机自己的专辑有自己的正号，也可能是 1、2：凭名字分开
        check(!store.albums.contains { ($0.id == one.id && $0.title == one.title) || ($0.id == two.id && $0.title == two.title) }, "the computer's albums are there once, under negative numbers")
        let shown = store.album(-one.id)
        check(shown?.cover != nil && shown?.tracks == one.tracks && shown?.title == one.title, "with the name, cover and number of songs the computer gives")
        let p1 = await page(-one.id)
        let t1 = p1?.tracks ?? []
        check(p1?.id == -one.id && t1.count == (one.tracks ?? -1) && t1.allSatisfy({ $0.id < 0 && $0.albumId == -one.id }),
              "its album page is the computer's own page, numbers written the wall's way (\(t1.count) songs)")
        guard t1.count >= 3 else { check(false, "the album has three songs"); return }
        let pic = try? await front.data(front.coverURL(album: -one.id, size: 300, rev: p1?.cover))
        check(pic.flatMap { UIImage(data: $0) } != nil, "its cover comes through the front")
        let found: SearchPage? = try? await front.get("/v1/search", ["q": String(two.name.prefix(2))])
        check(found?.albums.contains(where: { $0.id == -two.id }) == true, "searching finds the computer's album")
        let mineToo: SearchPage? = try? await front.get("/v1/search", ["q": own.title])
        check(mineToo?.albums.contains(where: { $0.id == own.id }) == true, "and the phone's own album (\(mineToo?.albums.count ?? -1) albums for its name)")
        check(await wait(6) { store.state != nil && store.linkError == nil }, "the state comes from the computer (\(state()))")
        await shot("30-joined-wall", page: "albums")
        // 量一下（质检要看的）：当遥控器时多转的这一道（App 问手机这边，手机这边再问电脑）慢多少；整面墙取一次要多久。
        // 状态各问 20 次、暂停键各按 10 次（电脑这会儿没在放，按了什么都不变），取中间的那个数
        func median(_ l: [Double]) -> Double { l.isEmpty ? -1 : l.sorted()[l.count / 2] }
        var viaFront: [Double] = [], straight: [Double] = [], keyFront: [Double] = [], keyStraight: [Double] = []
        for _ in 0..<20 {
            var t = Date()
            let a: PlayerState? = try? await front.get("/v1/state", timeout: 4)
            if a != nil { viaFront.append(Date().timeIntervalSince(t) * 1000) }
            t = Date()
            let b: PlayerState? = try? await far.get("/v1/state", timeout: 4)
            if b != nil { straight.append(Date().timeIntervalSince(t) * 1000) }
        }
        for _ in 0..<10 {
            var t = Date()
            let a: ControlResult? = try? await front.post("/v1/pause", timeout: 5)
            if a != nil { keyFront.append(Date().timeIntervalSince(t) * 1000) }
            t = Date()
            let b: ControlResult? = try? await far.post("/v1/pause", timeout: 5)
            if b != nil { keyStraight.append(Date().timeIntervalSince(t) * 1000) }
        }
        log(String(format: "as a remote, asking the state: %.1f ms through the phone-side front, %.1f ms straight from the computer (median of %d and %d)",
                   median(viaFront), median(straight), viaFront.count, straight.count))
        log(String(format: "as a remote, a key (pause): %.1f ms through the front, %.1f ms straight (median of %d and %d)",
                   median(keyFront), median(keyStraight), keyFront.count, keyStraight.count))
        check(viaFront.count == 20 && keyFront.count == 10 && median(viaFront) - median(straight) < 50 && median(keyFront) - median(keyStraight) < 50,
              "the extra hop costs under 50 ms, for the state and for a key")
        let reload = Date()
        await store.reloadAlbums()
        log(String(format: "the wall of %d albums (%d of them the computer's) loads in %.0f ms", store.albums.count, store.albums.filter { $0.id < 0 }.count,
                   Date().timeIntervalSince(reload) * 1000))

        // ---- 3. 点电脑的专辑：电脑放 ----
        await store.playAlbum(-one.id)
        check(await wait(8) { store.state?.playing == true && store.state?.track?.albumId == -one.id }, "picking the computer's album: the state shows it playing, numbers the wall's way (\(state()))")
        var fs = await farState()
        check(fs?.playing == true && fs?.track?.albumId == one.id, "and it is the computer that plays it (\(fs?.state ?? "-"), album \(fs?.track?.albumId ?? 0))")
        check(!store.isPhone && lib.downloaded(lib: libId, remote: one.id) == nil, "the phone did not take over and fetched nothing")
        await store.playTrack(t1[1].id)
        check(await wait(8) { store.state?.track?.id == t1[1].id }, "picking one of its songs (\(state()))")
        fs = await farState()
        check(fs?.track?.id == -t1[1].id, "the computer plays that song (\(fs?.track?.id ?? 0))")
        await store.toggle()
        check(await wait(6) { store.state?.state == "paused" }, "pause from the phone (\(state()))")
        fs = await farState()
        check(fs?.state == "paused", "the computer is paused (\(fs?.state ?? "-"))")
        await store.toggle()
        check(await wait(6) { store.state?.playing == true }, "and goes on again (\(state()))")
        await shot("31-joined-computer-plays", page: "now")

        // ---- 4. 只在手机里的专辑：电脑放不了，问一句 ----
        await store.playAlbum(own.id)
        check(store.phoneOnly?.album == own.id, "picking an album that is only on the phone while the computer plays: a question comes up")
        check(store.phoneOnly?.canSend == (store.info?.import == 1), "it offers to save the album to the computer when the computer takes folders (import \(store.info?.import ?? 0))")
        fs = await farState()
        check(!store.isPhone && fs?.playing == true, "until it is answered nothing changes: the computer goes on playing")
        await shot("32-joined-phone-only-question", page: "album \(own.id)")
        store.phoneOnly = nil

        // ---- 5. 转盘插到手机上：只换出声的地方 ----
        let before = hushes()
        store.forgetCableChoice()
        store.followsCable = true
        check(await wait(8) { store.isPhone }, "the transport is plugged into the phone: the phone becomes the player by itself (toast: \(store.toast ?? "-"))")
        check(store.api === front && store.joined && store.info?.lib == libId, "the app goes on asking the same front and still knows the computer")
        check(await wait(15) { store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
        check(await wait(8) { onWall(-one.id) && onWall(-two.id) && onWall(own.id) }, "the wall is the same as before")
        let p2 = await page(-one.id)
        check(p2?.tracks.count == t1.count, "an album page opened before still answers under the same number")
        check(await wait(5) { store.carry?.track.albumId == -one.id && store.state?.state == "paused" && store.state?.track?.id == store.carry?.track.id },
              "nothing starts by itself, but the song the computer was playing stays on the play bar, paused (\(state()), kept at \(f1(store.carry?.position ?? -1)) s)")
        var asked = Date()
        await store.playAlbum(-one.id)
        check(store.carry == nil, "picking something else drops the kept song")
        guard let mine = lib.downloaded(lib: libId, remote: one.id) else { check(false, "a pick of the computer's album is now fetched by the phone"); return }
        check(await wait(60) { store.state?.playing == true && store.state?.preparing != true && store.state?.output == "cart" && store.state?.track?.albumId == mine.id },
              "the pick sounds from the transport on the phone (\(state()))")
        log("first sound \(f1(Date().timeIntervalSince(asked))) s after the tap")
        check(await wait(8) { hushes() > before }, "the computer, which was playing, was asked to pause")
        fs = await farState()
        check(fs?.playing != true, "so the two never sound together (the computer: \(fs?.state ?? "-"))")
        await shot("33-joined-on-transport", page: "now")
        let p5 = await page(-one.id)
        check(p5?.id == mine.id && p5?.far == -one.id, "the page of the album being played is the phone's copy, and it knows which album of the computer it is (\(p5?.id ?? 0), far \(p5?.far ?? 0))")
        check(await wait(8) { onWall(mine.id) && !onWall(-one.id) && store.album(mine.id)?.title == one.title }, "on the wall it is there once, under the computer's name")

        // ---- 6. 插着转盘、手机放着歌，电脑的专辑照样改得了（转给电脑），歌不停 ----
        let renamed = (two.title ?? "") + " (edited)"
        func edit(_ id: Int64, _ title: String) async -> String? {
            do {
                let _: OkResult = try await front.post("/v1/album/edit", ["id": id, "title": title, "artist": two.artist ?? "", "year": two.year ?? "", "label": "", "genre": ""])
                return nil
            } catch { return error.localizedDescription }
        }
        let e1 = await edit(-two.id, renamed)
        check(e1 == nil, "changing the title of the computer's album while the phone plays" + (e1.map { ": " + $0 } ?? ""))
        let fa = await farAlbum(two.id)
        check(fa?.title == renamed, "the computer has the new title (\(fa?.title ?? "-"))")
        check(await wait(20) { store.album(-two.id)?.title == renamed }, "and the wall shows it (\(store.album(-two.id)?.title ?? "-"))")
        check(store.state?.playing == true && store.state?.track?.albumId == mine.id, "the music goes on (\(state()))")
        let e2 = await edit(own.id, "x")
        check(e2 == L("手机里的专辑没有这一项"), "the same for an album that is only on the phone is refused (\(e2 ?? "no error"))")
        _ = await edit(-two.id, two.title ?? "")
        check(await wait(20) { store.album(-two.id)?.title == two.title }, "the title is put back")
        // 正在放的这张（手机里的那份）：改的是电脑上的那一张，墙上手机这份跟着换名字
        let renamedOne = (one.title ?? "") + " (edited)"
        func editOne(_ title: String) async -> String? {
            do {
                let _: OkResult = try await front.post("/v1/album/edit", ["id": mine.id, "title": title, "artist": one.artist ?? "", "year": one.year ?? "", "label": "", "genre": ""])
                return nil
            } catch { return error.localizedDescription }
        }
        let e3 = await editOne(renamedOne)
        check(e3 == nil, "changing the title of the album the phone is playing, asked under the phone's number" + (e3.map { ": " + $0 } ?? ""))
        let fo = await farAlbum(one.id)
        check(fo?.title == renamedOne, "it is the computer's album that changed (\(fo?.title ?? "-"))")
        check(await wait(20) { store.album(mine.id)?.title == renamedOne }, "and the phone's copy on the wall carries the new name (\(store.album(mine.id)?.title ?? "-"))")
        check(store.state?.playing == true && store.state?.track?.albumId == mine.id, "the music still goes on (\(state()))")
        _ = await editOne(one.title ?? "")
        check(await wait(20) { store.album(mine.id)?.title == one.title }, "put back")

        // ---- 7. 拔掉转盘：回到电脑出声，墙不动，什么都不自己响；刚才那首留着，点一下接着放 ----
        check(await wait(40) { store.state?.playing == true && store.state?.preparing != true && store.position(at: Date()) >= 8 }, "the phone is 8 s into a song (\(f1(store.position(at: Date()))) s of \(f1(store.state?.durationS ?? 0)) s)")
        store.followsCable = false
        store.leavePhone(byHand: false)
        check(!store.isPhone && store.api === front && store.joined, "the transport is unplugged: the computer is the player again, the same front")
        check(await wait(8) { store.state != nil && store.state?.playing != true && store.state?.output != nil }, "nothing starts by itself (\(state()))")
        check(await wait(10) { onWall(-one.id) && !onWall(mine.id) && onWall(-two.id) && onWall(own.id) }, "the album fetched meanwhile is on the wall once, as the computer's")
        check(await wait(8) { store.carry?.track.albumId == -one.id && store.state?.state == "paused" && store.state?.track?.albumId == -one.id },
              "the song the phone was playing stays on the play bar, paused, under the computer's numbers (\(state()), kept at \(f1(store.carry?.position ?? -1)) s)")
        if extra { await shot("36-joined-kept-song", page: "now") }
        let keptAt = store.carry?.position ?? 0, keptId = store.carry?.track.id ?? 0
        await store.toggle()
        check(await wait(10) { store.state?.playing == true && store.state?.track?.id == keptId }, "one tap on play: the computer goes on with that song (\(state()))")
        var there = 0.0
        for _ in 0..<12 where there < keptAt - 2 {
            await sleep(0.5)
            fs = await farState()
            there = fs?.positionS ?? 0
        }
        check(fs?.playing == true && fs?.track?.id == -keptId && there >= keptAt - 2, "from where the phone had got to (\(f1(there)) s on the computer, \(f1(keptAt)) s kept)")
        let p3 = await page(mine.id)
        check(p3?.id == -one.id, "its page opened under the phone's number shows the computer's album (\(p3?.id ?? 0))")
        await store.playAlbum(-one.id)
        check(await wait(8) { store.state?.playing == true && store.state?.track?.albumId == -one.id }, "a pick now plays on the computer again (\(state()))")
        fs = await farState()
        check(fs?.playing == true && !store.isPhone, "the computer plays, the phone does not (\(fs?.state ?? "-"))")

        // ---- 7b. 电脑放着，转盘插到手机上：不自己响；点一下播放，手机从转盘接着放电脑那首，电脑停下 ----
        await sleep(6)       // 让电脑那首走出几秒，接过来时才看得出是不是从那里接的
        fs = await farState()
        check(fs?.playing == true, "the computer is playing (\(f1(fs?.positionS ?? 0)) s into its song)")
        store.forgetCableChoice()
        store.followsCable = true
        check(await wait(8) { store.isPhone && store.carry != nil }, "the transport goes to the phone: the computer's song is kept (\(state()))")
        let farId = store.carry?.track.id ?? 0
        let farBefore = (await farState())?.positionS ?? 0
        await store.toggle()
        // 点了以后马上看：位置摆在电脑放到的地方（还在写卡也是），不是 0:00
        check(store.position(at: Date()) >= farBefore - 1,
              "one tap on play: at once the position shown is where the computer had got to, not 0:00 (\(f1(store.position(at: Date()))) s shown, the computer was at \(f1(farBefore)) s)")
        if extra { await shot("37-joined-resume-preparing", page: "now") }
        // 头一声就得是从那里起的：响起来的那一刻就看位置（先从头响几秒再跳过去的话，这里是零点几秒）
        var first = -1.0
        check(await wait(60) {
            guard store.state?.playing == true, store.state?.preparing != true, store.state?.output == "cart", store.state?.track?.albumId == mine.id else { return false }
            first = store.position(at: Date())
            return true
        }, "the phone plays it from the transport (\(state()), the computer's song was \(farId))")
        fs = await farState()
        check(fs?.playing != true, "and the computer was asked to pause (\(fs?.state ?? "-"))")
        let farAt = fs?.positionS ?? 0
        if extra { await shot("37a-joined-resume-sounds", page: "now") }
        check(first >= farAt - 1, "its first sound is from where the computer had got to, not from the beginning of the song (\(f1(first)) s on the phone at its first sound, the computer stopped at \(f1(farAt)) s)")
        store.followsCable = false
        store.leavePhone(byHand: false)
        check(await wait(8) { !store.isPhone && store.state != nil }, "unplugged again: the computer is the player")

        // ---- 7c. 播放栏上摆着留下来的那首时按“下一首”：电脑接着它放后面的那一首（不是去动电脑原来排着的） ----
        check(await wait(8) { store.carry?.track.albumId == -one.id && store.state?.state == "paused" }, "the song the phone was playing is kept again (\(state()), kept at \(f1(store.carry?.position ?? -1)) s)")
        let keptRow = t1.firstIndex { $0.id == store.carry?.track.id } ?? -1
        await store.next()
        check(await wait(10) { store.carry == nil && store.state?.playing == true && t1.indices.contains(keptRow + 1) && store.state?.track?.id == t1[keptRow + 1].id },
              "'next' while a kept song is shown: the computer plays the song after it (\(state()), the kept one was number \(keptRow + 1) of the album)")
        fs = await farState()
        check(fs?.playing == true && !store.isPhone, "and it is the computer that plays (\(fs?.state ?? "-"))")

        // ---- 7d. 反过来：电脑放着，转盘插到手机上，按“下一首”：手机从转盘放它后面的那一首，从头放；电脑停下 ----
        let nowRow = t1.firstIndex { $0.id == store.state?.track?.id } ?? -1
        store.forgetCableChoice()
        store.followsCable = true
        check(await wait(8) { store.isPhone && store.carry != nil }, "the transport goes to the phone again: the computer's song is kept (\(state()))")
        await store.next()
        let wantRow = min(nowRow + 1, t1.count - 1)
        var firstNext = -1.0
        check(await wait(60) {
            guard store.state?.playing == true, store.state?.preparing != true, store.state?.output == "cart",
                  store.state?.track?.id == mine.id * 1000 + Int64(wantRow) else { return false }
            firstNext = store.position(at: Date())
            return true
        }, "'next' while the computer's song is shown: the phone plays the song after it from the transport (\(state()), row \(wantRow + 1); the computer was on row \(nowRow + 1))")
        check(firstNext >= 0 && firstNext < 4, "from its beginning (\(f1(firstNext)) s at its first sound)")
        var hush2 = false
        for _ in 0..<16 where !hush2 {
            fs = await farState()
            hush2 = fs != nil && fs?.playing != true
            if !hush2 { await sleep(0.5) }
        }
        check(hush2, "and the computer was asked to pause (\(fs?.state ?? "-"))")
        store.followsCable = false
        store.leavePhone(byHand: false)
        check(await wait(8) { !store.isPhone && store.state != nil }, "unplugged once more: the computer is the player")

        // ---- 7e 起：少见的几种，另一种跑法里才做（-selfTestJoinedExtra 1）。替身电脑要多一张手机文件夹里也有的专辑 ----
        if extra {
            await joinedExtra(store, desktop: desktop, libId: libId, mine: mine, t1: t1)
            await store.stopPlay()
            store.forget()
            return
        }

        // ---- 8. 那一问答“用手机放” ----
        await store.playAlbum(own.id)
        guard let q = store.phoneOnly else { check(false, "the question comes up again"); return }
        store.phoneOnly = nil
        asked = Date()
        store.playOnPhone(q)
        check(await wait(60) { store.isPhone && store.state?.playing == true && store.state?.preparing != true && store.state?.track?.albumId == own.id },
              "answered 'play on the phone': the phone plays the album (\(state()))")
        log("first sound \(f1(Date().timeIntervalSince(asked))) s after the answer")
        var quiet = false
        for _ in 0..<16 where !quiet {
            fs = await farState()
            quiet = fs != nil && fs?.playing != true
            if !quiet { await sleep(0.5) }
        }
        check(quiet, "and the computer was asked to pause (\(fs?.state ?? "-"))")
        await store.stopPlay()
        check(await wait(5) { store.state?.state == "stopped" && store.state?.preparing != true }, "stop")
        store.leavePhone()
        check(await wait(6) { !store.isPhone && store.state != nil }, "back to the computer as the player")

        // ---- 9. 电脑不在了：说一声；它的专辑过一会儿才从墙上收起来（开着专辑页的时候不收）；墙顶说还有几张；这时点手机里的专辑不问 ----
        check(store.away.isEmpty, "while the computer is there, nothing is listed as missing from the wall")
        NotificationCenter.default.post(name: show, object: "album \(own.id)")       // 开着一张专辑页
        await sleep(1.5)
        log("DESKTOP down")
        check(await wait(20) { store.linkError != nil }, "the computer goes away: the play bar says it cannot be reached (\(store.linkError ?? "-"))")
        check(await wait(45) { PhoneShelf.shared.computer == nil }, "the phone notices")
        let noticed = Date()
        await sleep(8)
        check(onWall(-two.id), "for the first moments its albums stay on the wall (20 s in this run, 60 s normally)")
        await sleep(27)
        check(onWall(-two.id) && onWall(-one.id), "35 s on they are still there: the wall is left alone while an album page is open")
        NotificationCenter.default.post(name: show, object: "albums")                // 回到墙上
        let back = Date()
        check(await wait(40) { !onWall(-two.id) && !onWall(-one.id) }, "back on the wall, they leave it")
        log("left the wall \(f1(Date().timeIntervalSince(noticed))) s after the phone noticed, \(f1(Date().timeIntervalSince(back))) s after the album page was closed")
        check(onWall(own.id) && onWall(mine.id), "the phone's own album and the fetched one stay")
        check(await wait(5) { store.away.map { $0.id } == [-two.id] }, "the line on top of the wall counts what is missing: the computer's other album, not the one the phone has (\(store.away.map { $0.id }))")
        log("the line: \(store.awayLine)")
        let lost: SearchPage? = try? await front.get("/v1/search", ["q": String(two.name.prefix(2))])
        check(lost?.away == 1 && lost?.albums.contains(where: { $0.id == -two.id }) == false, "searching for it finds nothing to play and says one more is on the computer (\(lost?.away ?? 0))")
        await store.playAlbum(own.id)
        check(store.phoneOnly == nil && store.isPhone, "picking the phone's album with the computer away: no question, the phone plays")
        check(await wait(60) { store.state?.playing == true && store.state?.preparing != true && store.state?.track?.albumId == own.id }, "it plays (\(state()))")
        check(await wait(6) { store.linkError == nil }, "and the play bar no longer complains (\(store.linkError ?? "-"))")
        await shot("34-joined-computer-away", page: "albums")

        // ---- 10. 电脑回来了 ----
        log("DESKTOP up")
        check(await wait(45) { onWall(-two.id) }, "the computer is back: its album is on the wall again")
        check(await wait(5) { store.away.isEmpty }, "and nothing is listed as missing any more")
        check(store.state?.playing == true, "the phone's music went on (\(state()))")
        check(store.info?.lib == libId, "it is still the same computer")
        await store.stopPlay()
        store.leavePhone()
        check(await wait(10) { !store.isPhone && store.linkError == nil && store.state != nil }, "back to the computer as the player (\(store.linkError ?? "-"))")
        check(await wait(10) { onWall(-one.id) && !onWall(mine.id) }, "and the wall lists the computer's copy again")

        // ---- 11. 不连这台了 ----
        lib.remove(album: mine.id)
        store.forget()
        check(!store.joined && store.api == nil && !UserDefaults.standard.bool(forKey: "joined"), "forgetting the computer ends it")
    }

    /// “一面墙”里少见的几种，接在 runJoined 的 7d 后面（-selfTestJoined 1 -selfTestJoinedExtra 1）：摆着留下来的那首时，在一张专辑的头尾按
    /// 下一首、上一首；电脑用转盘放（只能从头放、不能拖）；电脑放的那张手机文件夹里也有；点放时电脑没答话，隔几秒再问（7j）；
    /// 停下不止一分钟再换边（7k）；手机那份是有损的、电脑那张是无损的（7l）。
    /// 替身电脑要带 --player 和 --twins（11 号专辑 = 手机的 Deep Album，十首，第五首在电脑上长 5 秒）；/test/player?do=… 当作有人在电脑上点。
    /// 进来时电脑在出声的那一边（转盘没插着）；mine 是手机里取来的 1 号专辑，t1 是它在电脑上的三首（号是墙上的写法）
    private static func joinedExtra(_ store: Store, desktop: String, libId: String, mine: PhoneAlbum, t1: [Track]) async {
        let lib = PhoneLibrary.shared
        guard let u = API.normalize(desktop), t1.count == 3 else { check(false, "the desktop's first album has three songs"); return }
        let far = API(base: u)
        func farState() async -> PlayerState? { try? await far.get("/v1/state", timeout: 4) }
        func atComputer(_ what: String) async { if let q = URL(string: desktop + "/test/player?do=" + what) { _ = try? await URLSession.shared.data(from: q) } }
        func state() -> String { "\(store.state?.state ?? "-") / \(store.state?.output ?? "-") / \(store.state?.track?.title ?? "-")" }
        func song() -> Int64 { store.state?.track?.id ?? 0 }
        func at() -> Double { store.position(at: Date()) }
        /// 电脑上放起这一首（曲目号是电脑上的），等界面跟上
        func computerPlays(_ id: Int64) async -> Bool {
            await atComputer("play&track=\(id)")
            return await wait(8) { song() == -id && store.state?.playing == true && !store.isPhone }
        }
        func plug() async -> Bool { store.forgetCableChoice(); store.followsCable = true; return await wait(8) { store.isPhone && store.carry != nil } }
        func unplug() async { store.followsCable = false; store.leavePhone(byHand: false); _ = await wait(8) { !store.isPhone && store.state != nil } }
        /// 这一首从手机上的转盘响起来的那一刻，位置在几秒；一直没响是 -1
        func firstSound(_ id: Int64) async -> Double {
            var p = -1.0
            _ = await wait(60) {
                guard store.isPhone, store.state?.playing == true, store.state?.preparing != true, store.state?.output == "cart", song() == id else { return false }
                p = at()
                return true
            }
            return p
        }
        let last = -t1[2].id, row0 = mine.id * 1000, row2 = mine.id * 1000 + 2

        // 7e. 最后一首 + 下一首，手机这边：什么都不放，照旧摆着它；整张循环：放第一首
        check(await computerPlays(last), "7e the computer plays the last song of the album (\(state()))")
        await sleep(5)
        check(await plug(), "7e the transport goes to the phone: it is kept (\(state()))")
        await store.next()
        await sleep(3)
        check(store.isPhone && store.carry?.track.id == -last && store.state?.state == "paused" && song() == -last, "7e 'next' on the last song, phone side: nothing plays, the song stays shown (\(state()))")
        await store.setRepeat("album")
        check(await wait(5) { store.state?.repeat == "album" }, "7e repeat the album (\(store.state?.repeat ?? "-"))")
        check(store.carry?.track.id == -last, "7e the song is still kept after that")
        await store.next()
        var p = await firstSound(row0)
        check(p >= 0 && p < 3, "7e 'next' on the last song with the album repeated, phone side: the first song of the album (\(state()), \(f1(p)) s at its first sound)")
        await store.setRepeat("off")
        await unplug()

        // 7f. 上一首，手机这边。留着的超过 3 秒：它自己从头来；不到 3 秒：它前面的那一首
        check(await computerPlays(last), "7f the computer plays the last song again (\(state()))")
        await sleep(5)
        check(await plug(), "7f it is kept, more than 3 s into it (\(state()))")
        await store.prev()
        p = await firstSound(row2)
        check(p >= 0 && p < 3, "7f 'previous' with more than 3 s kept, phone side: the same song from its start (\(state()), \(f1(p)) s at its first sound)")

        // 7g. 电脑这边：最后一首 + 下一首；上一首，不到 3 秒和超过 3 秒
        await unplug()
        check(await wait(8) { store.carry?.track.id == -last }, "7g the cable is pulled: the last song is kept for the computer (\(state()), \(f1(store.carry?.position ?? -1)) s)")
        await store.next()
        await sleep(2)
        var fs = await farState()
        check(store.carry?.track.id == -last && song() == -last && fs?.playing != true, "7g 'next' on the last song, computer side: nothing plays, the song stays shown (\(state()), the computer: \(fs?.state ?? "-"))")
        let short = store.carry?.position ?? 99
        check(short < 3, "7g less than 3 s of it were played (\(f1(short)) s)")
        await store.prev()
        check(await wait(8) { store.state?.playing == true && song() == t1[1].id }, "7g 'previous' with less than 3 s kept, computer side: the song before it (\(state()))")
        check(await computerPlays(-t1[1].id), "7g the computer plays the second song from its start (\(state()))")
        check(await plug(), "7g the transport goes to the phone at once (\(state()))")
        await store.prev()
        p = await firstSound(row0)
        check(p >= 0 && p < 3, "7g 'previous' with less than 3 s kept, phone side: the song before it (\(state()), \(f1(p)) s at its first sound)")
        _ = await wait(20) { at() >= 6 }
        await unplug()
        check(await wait(8) { store.carry?.track.id == t1[0].id }, "7g the cable is pulled again: kept at \(f1(store.carry?.position ?? -1)) s (\(state()))")
        await store.prev()
        check(await wait(8) { store.state?.playing == true && song() == t1[0].id }, "7g 'previous' with more than 3 s kept, computer side: the same song (\(state()))")
        await sleep(2)
        fs = await farState()
        check(fs?.track?.id == -t1[0].id && (fs?.positionS ?? 99) < 5, "7g from its start (\(f1(fs?.positionS ?? -1)) s after about 2 s)")

        // 7h. 电脑用它自己的转盘放（只能从头放、不能拖）：留着的摆在 0:00，点了从头放，不叫它跳
        await sleep(5)
        check(await plug(), "7h the transport goes to the phone (\(state()))")
        await store.toggle()
        p = await firstSound(row0)
        check(p >= 5, "7h one tap: the phone plays on (\(state()), \(f1(p)) s at its first sound)")
        await atComputer("cart")
        await unplug()
        check(await wait(8) { store.carry != nil && store.state?.output == "cart" }, "7h the computer now plays through its own transport (\(state()), kept at \(f1(store.carry?.position ?? -1)) s)")
        check(at() == 0 && store.state?.canSeek == false && store.state?.state == "paused", "7h the kept song is shown at 0:00 and cannot be moved (\(f1(at())) s)")
        await shot("38-kept-song-computer-transport", page: "now")
        await store.toggle()
        check(await wait(8) { store.state?.playing == true && song() == t1[0].id }, "7h one tap: the computer plays it (\(state()))")
        await sleep(4)
        fs = await farState()
        check((fs?.positionS ?? 99) < 7, "7h from its start (\(f1(fs?.positionS ?? -1)) s after about 4 s)")
        await atComputer("local")

        // 7i. 电脑放的那张，手机文件夹里也有：对得准是第几首，就放手机自己的那一份；长度差得多的那一首，还是从电脑取
        guard let deep = lib.albums.first(where: { $0.kind == .folder && $0.path == "Deep Album" }), deep.tracks.count == 10 else { check(false, "7i the phone has the ten songs of Deep Album"); return }
        // 电脑出声时搜歌：两边都有的这一张，墙上列的是电脑那张，它的歌照样搜得到（给的是手机这一份里的那一首）
        if let api = store.api, let title = deep.tracks.first?.title, !title.isEmpty {
            let hits: SearchPage? = try? await api.get("/v1/search", ["q": title])
            let n = hits?.tracks.filter { $0.title == title }.count ?? 0
            check(n >= 1, "7i with the computer as the player, a song of an album both sides have is found in the search (\(n) row(s) for '\(title)')")
        }
        check(await computerPlays(1102), "7i the computer plays the third song of an album the phone has in a folder (\(state()))")
        await sleep(6)
        check(await plug(), "7i the transport goes to the phone (\(state()))")
        fs = await farState()
        let got = fs?.positionS ?? 99
        await store.toggle()
        p = await firstSound(deep.id * 1000 + 2)
        check(p >= got - 1, "7i one tap: the phone plays its own copy of that song, from there (\(state()), \(f1(p)) s at its first sound, the computer was at \(f1(got)) s)")
        check(lib.downloaded(lib: libId, remote: 11) == nil, "7i and nothing of it was fetched from the computer")
        await unplug()
        check(await wait(8) { store.carry?.track.id == -1102 }, "7i the cable is pulled: kept under the computer's number (\(store.carry?.track.id ?? 0))")
        check(await computerPlays(1104), "7i the computer plays the fifth song, 5 s longer there (\(state()))")
        await sleep(6)
        check(await plug(), "7i the transport goes to the phone again (\(state()))")
        await store.toggle()
        check(await wait(60) { store.isPhone && store.state?.playing == true && store.state?.preparing != true && store.state?.output == "cart" }, "7i one tap: it plays (\(state()))")
        let fetched = lib.downloaded(lib: libId, remote: 11)
        check(fetched != nil && store.state?.track?.albumId == fetched?.id && at() >= 5, "7i fetched from the computer, not the phone's own fifth song, and from where it was (album \(store.state?.track?.albumId ?? 0), fetched \(fetched?.id ?? 0), own \(deep.id); \(f1(at())) s)")
        await unplug()

        // 7j. 点放的那一下电脑没答话（刚插上线、它正忙）：点放以后约 3 秒、10 秒各再问一次，问到了照样请它暂停。
        // 替身电脑：/test/player?do=deaf&s=6，往后 6 秒它的 /v1/state 和 /v1/pause 都马上回 503
        func said(_ s: String) -> Int { DirectLog.text().components(separatedBy: s).count - 1 }
        func onWall(_ id: Int64) -> Bool { store.albums.contains { $0.id == id } }
        check(await computerPlays(-t1[0].id), "7j the computer plays the first song (\(state()))")
        await sleep(3)
        check(await plug(), "7j the transport goes to the phone (\(state()))")
        let unanswered = said("the computer did not answer when asked whether it is playing"), later = said("the computer answered when asked again")
        await atComputer("deaf&s=6")
        let tapped = Date()
        await store.toggle()
        p = await firstSound(row0)
        check(p >= 0, "7j one tap while the computer does not answer: the phone plays all the same (\(state()))")
        var quiet = false
        for _ in 0..<40 where !quiet {
            fs = await farState()
            quiet = fs != nil && fs?.playing != true
            if !quiet { await sleep(0.5) }
        }
        check(quiet, "7j asked again later, the computer was paused \(f1(Date().timeIntervalSince(tapped))) s after the tap (\(fs?.state ?? "-"))")
        check(said("the computer did not answer when asked whether it is playing") == unanswered + 1 && said("the computer answered when asked again") == later + 1,
              "7j the record has the unanswered first question once and the later, answered one once")
        await unplug()

        // 7k. 电脑那边自己停了（有人在电脑上按了停止、它的转盘被拔了），过了不止一分钟才把转盘插到手机上：那首还留着（十分钟以内都留）；
        // 过了时限就不留。替身电脑：/test/player?do=stop
        check(await computerPlays(-t1[1].id), "7k the computer plays the second song (\(state()))")
        await sleep(6)
        await atComputer("stop")
        check(await wait(8) { store.state?.playing != true && store.state?.state != "paused" }, "7k the computer stops by itself (\(state()))")
        await sleep(65)
        check(await plug(), "7k 65 s later the transport goes to the phone: the song is still kept (\(state()))")
        check(store.carry?.track.id == t1[1].id && (store.carry?.position ?? 0) >= 4, "7k it is the second song, at about where it stopped (\(store.carry?.track.id ?? 0), \(f1(store.carry?.position ?? -1)) s)")
        await unplug()
        Store.keeps = 3
        check(await computerPlays(-t1[1].id), "7k the computer plays it again (\(state()))")
        await sleep(6)
        await atComputer("stop")
        check(await wait(8) { store.state?.playing != true && store.state?.state != "paused" }, "7k and stops again (\(state()))")
        await sleep(5)
        store.forgetCableChoice()
        store.followsCable = true
        check(await wait(8) { store.isPhone }, "7k the transport goes to the phone after the limit (3 s in this step, ten minutes normally)")
        await sleep(2)
        check(store.carry == nil, "7k nothing is kept (\(state()))")
        Store.keeps = 600
        await unplug()

        // 7l. 手机里那一份是有损的（MP3），电脑里同一张是无损的：手机出声、电脑又在，墙上列的是电脑那张，点了从电脑取，不放手机那份；
        // 电脑不在才列、才放手机那份，播放页照实写它是 MP3。
        // 替身电脑要多一张专辑：目录 …/Selftest Credits/MP3 Album、文件数和手机那边一样、quality 写 FLAC，曲目能取
        let credits = ((UserDefaults.standard.string(forKey: "selfTestFolder") ?? "") as NSString).deletingLastPathComponent + "/Selftest Credits"
        guard FileManager.default.fileExists(atPath: credits) else { check(false, "7l the folder 'Selftest Credits' is next to the test folder"); return }
        await lib.addFolder(path: credits)
        let cf = lib.folders.first { $0.plainPath == credits }?.id ?? -1
        defer { lib.removeFolder(cf) }
        func lossyCopy() -> PhoneAlbum? { lib.albums.first { $0.folder == cf && $0.path == "MP3 Album" } }
        check(await wait(20) { lossyCopy()?.tracks.allSatisfy { $0.known } == true }, "7l the phone has read its MP3 album (\(lossyCopy()?.tracks.count ?? 0) songs)")
        guard let mp3 = lossyCopy() else { check(false, "7l the phone has the MP3 album"); return }
        check(mp3.allLossy, "7l it knows that copy is lossy (\(mp3.tracks.map { $0.shownFormat }.joined(separator: " ")))")
        if let t = lib.albums.first(where: { $0.folder == cf && $0.path == "M4A Album" })?.tracks.first {
            check(t.shownFormat == "ALAC" && !t.isLossy && t.bits == 16, "7l the M4A album next to it is Apple Lossless, and the phone says so (\(t.shownFormat), \(t.bits ?? 0) bit)")
        }
        await store.loadTags()
        await store.reloadAlbums()
        check(await wait(20) { lib.album(mp3.id)?.twin != nil }, "7l the computer has the same album (in the same folder, with as many files)")
        guard let farId = lib.album(mp3.id)?.twin?.id else { return }
        check(Track.isLossless(quality: store.album(-farId)?.quality), "7l and says its copy is lossless (\(store.album(-farId)?.quality ?? "-"))")
        check(await wait(10) { onWall(-farId) && !onWall(mp3.id) }, "7l while the computer is the player the wall lists the computer's copy, as for every album both sides have")
        store.forgetCableChoice()
        store.followsCable = true
        check(await wait(8) { store.isPhone }, "7l the transport goes to the phone")
        check(await wait(15) { store.state?.output == "cart" && (store.state?.status ?? "x").isEmpty }, "7l transport connected (no notice): \(store.state?.status ?? "-")")
        await store.reloadAlbums()
        check(await wait(10) { onWall(-farId) && !onWall(mp3.id) }, "7l with the phone as the player the wall still lists the computer's lossless album, not the phone's lossy copy")
        var old: AlbumDetail?
        if let api = store.api { old = try? await api.get("/v1/album", ["id": String(mp3.id)]) }
        check(old?.id == -farId, "7l a page opened under the lossy copy's number now shows the computer's album (\(old?.id ?? 0))")
        await store.playAlbum(-farId)
        check(await wait(20) { lib.downloaded(lib: libId, remote: farId) != nil }, "7l picking it fetches the album from the computer")
        guard let flac = lib.downloaded(lib: libId, remote: farId) else { return }
        check(await wait(60) { store.isPhone && store.state?.playing == true && store.state?.preparing != true && store.state?.output == "cart" && store.state?.track?.albumId == flac.id },
              "7l and the fetched copy sounds from the transport, not the phone's MP3 (\(state()), album \(store.state?.track?.albumId ?? 0), fetched \(flac.id), lossy copy \(mp3.id))")
        check(store.state?.track?.format == "flac" && store.state?.track?.lossless == true, "7l the play page says FLAC (\(store.state?.track?.formatText ?? "-"))")
        check(await wait(8) { onWall(flac.id) && !onWall(-farId) && !onWall(mp3.id) }, "7l on the wall the album is there once")
        await store.stopPlay()
        // 用手机那份里的旧曲目号点一首（“最近播放”里记着的、还没换过来的那一页上的）：换成电脑那张里的同一首。
        // 替身电脑的那张要和手机这份首数一样（一首），那一首说的长度和手机这首差不到两秒
        _ = await wait(5) { store.state?.playing != true }
        await store.playTrack(mp3.id * 1000)
        var swapped: Track?
        check(await wait(60) {
            guard store.state?.playing == true, store.state?.preparing != true, store.state?.output == "cart" else { return false }
            swapped = store.state?.track
            return true
        }, "7l a song picked under the lossy copy's old number plays (\(state()))")
        check(swapped?.albumId == flac.id && swapped?.format == "flac",
              "7l and it is the computer's lossless song, not the MP3 (album \(swapped?.albumId ?? 0), fetched \(flac.id), \(swapped?.formatText ?? "-"))")
        await store.stopPlay()
        log("DESKTOP down")
        check(await wait(45) { PhoneShelf.shared.computer == nil }, "7l the computer goes away: the phone notices")
        check(await wait(60) { onWall(mp3.id) && !onWall(-farId) && !onWall(flac.id) }, "7l its albums leave the wall: now the phone's own copy is listed, once")
        await store.playAlbum(mp3.id)
        // 这首只有两秒：响起来的那一刻就把它记下来
        var heard: Track?
        check(await wait(60) {
            guard store.state?.playing == true, store.state?.preparing != true, store.state?.track?.albumId == mp3.id else { return false }
            heard = store.state?.track
            return true
        }, "7l with the computer away the phone's copy plays (\(state()))")
        check(heard?.format == "mp3" && heard?.lossless == false, "7l and the play page says truthfully that it is MP3 (\(heard?.formatText ?? "-"))")
        await store.stopPlay()
        log("DESKTOP up")
        check(await wait(45) { onWall(flac.id) && !onWall(mp3.id) }, "7l the computer is back: the wall lists the lossless copy again")
        await unplug()
        lib.remove(album: flac.id)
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
            let c: CardsPage? = try? await papi.get("/v1/cards")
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

        // 最近播放、卡带库页用的接口
        if let papi = store.api {
            let h: [HistoryItem]? = try? await papi.get("/v1/history", ["n": "50"])
            check((h?.count ?? 0) >= 3, "history has \(h?.count ?? 0) plays")
            let c: CardsPage? = try? await papi.get("/v1/cards")
            check(c?.connected == true && (c?.slots.count ?? 0) > 0, "cards page: connected, \(c?.slots.count ?? 0) slots, firmware \(c?.firmware ?? "-")")
            let q: QueuePage? = try? await papi.get("/v1/queue")
            check(q != nil, "queue page answers")
        }
        await shot("10-phone-more", page: "more")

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
