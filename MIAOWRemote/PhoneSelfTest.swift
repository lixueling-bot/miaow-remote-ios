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

    static func runIfAsked(_ store: Store) {
        guard let desktop = UserDefaults.standard.string(forKey: "phoneSelfTest") else { return }
        try? FileManager.default.removeItem(at: logURL)
        store.followsCable = false
        let cable = UserDefaults.standard.bool(forKey: "selfTestCable")
        let cloud = UserDefaults.standard.bool(forKey: "selfTestCloud")
        Task {
            if cloud { await runCloud(store, desktop: desktop) }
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
        do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player: \(error.localizedDescription)"); return }
        guard let libId = store.info?.lib else { check(false, "the desktop reports a library id"); return }
        guard PhoneMode.available else { log("this build has no direct module: skipped"); return }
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
            check(await wait(15) { store.isPhone && store.state != nil && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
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
        check(!a.hasCover, "no cover yet: the picture is in the cloud as well")
        let ids = a.tracks.map { $0.id }

        // ---- 2. 手机直连 ----
        do { try await store.connect(desktop) } catch { check(false, "connect to the desktop player: \(error.localizedDescription)"); return }
        await shot("12-cloud-folder", page: "folder \(fid)")
        guard PhoneMode.available else { log("this build has no direct module: the playing part is skipped"); return }
        store.startPhone()
        check(await wait(6) { store.isPhone && store.info != nil }, "phone mode entered")
        check(await wait(15) { store.isPhone && store.state != nil && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
        await store.reloadAlbums()
        await shot("13-cloud-album", page: "album \(a.id)")
        check(await wait(10) { lib.album(a.id)?.hasCover == true }, "opening the album fetches its cover picture")

        // 整张从头放：第一首先取再放，后面的提前取，一首接一首
        var asked = Date()
        await store.playAlbum(a.id)
        check(store.state?.preparing == true && store.state?.pending?.id == ids[0] && store.state?.status == L("正在从云上取这首歌"),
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
        check(await wait(15) { store.isPhone && store.state != nil && (store.state?.status ?? "x").isEmpty }, "transport connected (no notice): \(store.state?.status ?? "-")")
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
