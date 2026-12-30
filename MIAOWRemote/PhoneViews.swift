// 更多 → 手机里的歌：从电脑下载的专辑、手机上添加的文件夹，和“手机直连”的开关。
// 电脑是曲库的家，手机只带一部分出门：下载的可以随时从手机移除；文件夹只是引用，App 不拷贝也不删里面的文件。
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 发给我们的记录的第一行：App 版本、机型、系统版本
func appAndDeviceLine() -> String {
    let info = Bundle.main.infoDictionary
    var sys = utsname()
    uname(&sys)
    let model = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
    let version = info?["CFBundleShortVersionString"] as? String ?? "?"
    let build = info?["CFBundleVersion"] as? String ?? "?"
    return "MIAOW \(version) (\(build)), \(model), iOS \(UIDevice.current.systemVersion)"
}

struct PhoneSongsView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var lib = PhoneLibrary.shared
    @Environment(\.navPath) private var path
    @State private var picking = false
    @State private var plugged = PhoneMode.plugged
    @State private var localOnly = PhoneMode.localOnly
    @State private var showTest = false
    @State private var logCopied = false
    @State private var findCovers = PhoneLibrary.findsCovers

    private var downloaded: [PhoneAlbum] {
        PhoneLibrary.coverLast(lib.albums.filter { $0.kind == .downloaded && $0.auto != true }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
    }

    var body: some View {
        let _ = lib.rev       // 歌库一变就重画
        ScrollViewReader { proxy in
        List {
            if PhoneMode.available { direct }
            downloads
            folders
        }
        #if DEBUG
        // 自检截图用："songs end" = 翻到最底下（“自动找封面和资料”那一段）
        .onAppear { if PhoneSelfTest.songsEnd { toEnd(proxy) } }
        .onReceive(NotificationCenter.default.publisher(for: PhoneSelfTest.show)) { n in
            if (n.object as? String) == "songs end" { toEnd(proxy) }
        }
        #endif
        }
        .navigationTitle("手机里的歌")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in
            if case .success(let u) = r {
                Task { @MainActor in
                    let added = await lib.addFolder(u)
                    if !added { store.say(L("这个文件夹记不下来，请换一个再试")) }
                }
            }
        }
        .sheet(isPresented: $showTest, onDismiss: { PhoneMode.resumeAfterTest() }) { DirectTestSheet() }
        .task {
            while !Task.isCancelled {
                let p = PhoneMode.plugged
                if p != plugged { plugged = p }
                let l = PhoneMode.localOnly
                if l != localOnly { localOnly = l }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    #if DEBUG
    private func toEnd(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { proxy.scrollTo("findCovers", anchor: .top) }
    }
    #endif

    /// 两段话接在一起：中文句号后面不用空格，英文的要
    private func after(_ a: String, _ b: String) -> String {
        b.isEmpty ? a : a + (a.hasSuffix("。") ? "" : " ") + b     // 不翻译
    }

    // ---------- 手机直连 ----------

    private var direct: some View {
        Section {
            LabeledContent("转盘", value: plugged ? L("接在这台手机上") : L("没有接在手机上"))
            if store.isPhone {
                // 默认：转盘接着就从转盘出声，没接就从手机自己出声。接着转盘也想听手机自己的声音（比如测试时），打开这个
                if plugged {
                    Toggle("这次用手机自己的声音放", isOn: Binding(get: { localOnly }, set: { localOnly = $0; PhoneMode.localOnly = $0 }))
                }
                // 转盘接着（手机又驱动得了）就一律由转盘放，没有“回电脑”这一项；只有手机自己出声时才有
                if !plugged || PhoneMode.refused {
                    Button(store.computer != nil ? "回到电脑上的播放器" : "退出手机直连") { store.leavePhone() }
                }
            } else {
                // 没接转盘时手机默认是电脑的遥控器；要手机自己出声得手动点这一项
                Button { store.startPhone() } label: { Text(verbatim: plugged ? L("用手机直接放") : L("用手机自己的声音放")) }
            }
            Button("连接测试") { PhoneMode.pauseForTest(); showTest = true }
            Button {
                UIPasteboard.general.string = appAndDeviceLine() + "\n" + DirectLog.text()
                logCopied = true
            } label: { Text(verbatim: logCopied ? L("已拷贝") : L("拷贝直连记录")) }
        } header: {
            Text("手机直连")
        } footer: {
            // 没接转盘（现在发布过的固件都没有手机网卡，插上也算没接）：说平时怎么用手机听，直连还用不了。
            // 真接上了：说怎么用。“留在前台”那句只在这时候说，等真机上锁屏放过了再去掉
            Text(verbatim: plugged
                 ? L("转盘接在这台手机上，手机直接放这里的歌，不用开电脑；电脑上的 MIAOW 要是也开着，电脑里的专辑同样在专辑墙上，点了就边取边放。从转盘放的时候，请先让 MIAOW 留在前台、屏幕亮着。直连出了问题，把直连记录拷出来发给我们。")
                 : L("平时手机是电脑的遥控器。想用手机听：在下面添加一个文件夹，点开里面的专辑就能放，声音从扬声器、耳机或蓝牙出来，锁屏也接着放；从电脑下载到手机的专辑也一样。用 USB-C 线把转盘接到手机上，手机要是问能不能连接配件，点“允许”，等十几秒，歌就改从转盘出声。过了一分钟这里还写着“没有接在手机上”，先拔下来再插一次；还不行，把转盘接到电脑上更新固件。"))
        }
    }

    // ---------- 从电脑下载的 ----------

    private var downloads: some View {
        Section {
            ForEach(lib.jobs.keys.filter { !$0.hasPrefix("send|") }.sorted(), id: \.self) { k in
                if let j = lib.jobs[k] { JobRow(job: j, doing: "正在下载") { lib.clearJob(k) } }
            }
            ForEach(downloaded) { a in
                Button { open(a) } label: { PhoneAlbumRow(album: a, note: nil) }
                    .foregroundStyle(.primary)
                    .swipeActions {
                        Button("从手机移除", role: .destructive) { lib.remove(album: a.id) }
                    }
            }
            if downloaded.isEmpty, lib.jobs.isEmpty {
                Text("还没有下载。连着电脑上的播放器时，在专辑页右上角的菜单里点“下载到手机”。").font(.footnote).foregroundStyle(.secondary)
            }
            // 手机直连时点过的电脑里的歌：不是一张一张“下载”的，只说占了多少，可以一下清掉
            if lib.bytesBorrowed > 0 {
                LabeledContent("边放边取留下的", value: sizeText(lib.bytesBorrowed))
                    .swipeActions { Button("清掉", role: .destructive) { PhoneMode.clearBorrowed() } }
            }
        } header: {
            Text("从电脑下载的")
        } footer: {
            if !downloaded.isEmpty || lib.bytesBorrowed > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    if !downloaded.isEmpty {
                        Text("共 \(downloaded.count) 张，占 \(sizeText(lib.bytesDownloaded))。下载的是电脑处理好的 FLAC，和电脑写进卡里的一模一样。往左划可以从手机移除，电脑上的不受影响。")
                    }
                    if lib.bytesBorrowed > 0 {
                        Text("转盘接在手机上时放过的电脑里的歌会留在手机上，下次不用再取；超过 3 GB 时自动清掉最久没放的。往左划可以现在就清掉。")
                    }
                }
            }
        }
    }

    /// 手机直连时点进这张专辑；连着电脑时，这张要是这台电脑上的，就点进电脑上的那张；
    /// 别的情形（没连电脑，或者连着的不是它来的那台）：让手机自己放，打开这一张
    private func open(_ a: PhoneAlbum) {
        if store.isPhone {
            path.wrappedValue.append(AlbumRoute(id: a.id))
        } else if let r = a.remoteId, a.lib != nil, a.lib == store.info?.lib {
            path.wrappedValue.append(AlbumRoute(id: store.joined ? -r : r))
        } else if store.joined {
            // 走一面墙：只是打开这一张，不换出声的地方。点了放再说由哪边出声
            path.wrappedValue.append(AlbumRoute(id: a.id))
        } else {
            store.openOnPhone(a.id)
        }
    }

    // ---------- 手机上的文件夹 ----------

    private var folders: some View {
        Section {
            ForEach(lib.folders) { f in
                NavigationLink(value: PhoneFolderRoute(id: f.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.name)
                        let n = lib.albums.filter { $0.folder == f.id }.count
                        if let read = lib.progress[f.id] {
                            Text("正在扫描，已读出 \(read) 张").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(verbatim: n == 0 && lib.scanReport(f.id) != nil ? L("没有扫出专辑，点开看原因") : L("\(n) 张专辑"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions {
                    Button("不再引用", role: .destructive) { lib.removeFolder(f.id) }
                }
            }
            if !lib.progress.isEmpty {
                HStack(spacing: 10) { ProgressView(); Text("正在扫描，读出来的专辑会陆续出现").foregroundStyle(.secondary) }
            }
            Button("添加文件夹…") { picking = true }
            if !lib.folders.isEmpty {
                Button("重新扫描") { Task { await lib.rescan() } }.disabled(!lib.progress.isEmpty)
                if PhoneMode.available {
                    Toggle("自动找封面和资料", isOn: Binding(get: { findCovers }, set: { findCovers = $0; PhoneLibrary.findsCovers = $0; if $0 { lib.findCovers() } }))
                        .id("findCovers")
                }
            }
        } header: {
            Text("手机上的文件夹")
        } footer: {
            Text(verbatim: after(L("只是引用：MIAOW 不拷贝，也不会删里面的文件。文件夹里的专辑在手机直连时出现在专辑墙上。"),
                 lib.folders.isEmpty || !PhoneMode.available ? "" : L("封面先到 MIAOW 识别找；找不到的，用歌里带的或者专辑目录里的图片。作曲、指挥、演奏者、出版社，歌里没写的也到那里找。")))
        }
    }
}

/// 一个添加的文件夹里的专辑。连着电脑时可以把一张“存到电脑”
struct PhoneFolderView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var lib = PhoneLibrary.shared
    @Environment(\.navPath) private var path
    let folderId: Int64
    @State private var copied = false

    private var albums: [PhoneAlbum] {
        PhoneLibrary.coverLast(lib.albums.filter { $0.folder == folderId }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
    }

    /// 连着的这台电脑收不收手机传来的文件夹
    private var canSend: Bool { (store.joined || !store.isPhone) && !store.isDemo && store.info?.import == 1 }

    var body: some View {
        let _ = lib.rev
        let report = lib.scanReport(folderId)
        List {
            Section {
                ForEach(albums) { a in
                    let key = PhoneLibrary.sendKey(a.id)
                    if let j = lib.jobs[key] {
                        JobRow(job: j, doing: "正在存到电脑") { lib.clearJob(key) }
                    } else {
                        row(a)
                    }
                }
                if albums.isEmpty, lib.progress[folderId] == nil {
                    // 一张都没有：照上次扫描看到的，说是为什么
                    if let r = report {
                        Text(verbatim: reason(r))
                    } else {
                        Text("这个文件夹里没有找到歌").foregroundStyle(.secondary)
                    }
                }
            } footer: {
                if albums.isEmpty {
                    EmptyView()
                } else if canSend {
                    Text("“存到电脑”把原文件原样传给电脑上的播放器，它收齐以后放进曲库、照常识别。手机上的文件不动。")
                } else if store.api == nil {
                    Text("连上电脑上的播放器以后，可以把这里的专辑存到电脑。")
                } else if !store.isPhone, !store.isDemo, !store.joined || store.info?.lib != nil {
                    // （走一面墙、这次还没见到电脑的时候不说这句：它只是没开，不是版本旧）
                    Text("这台电脑上的播放器还不能收手机传来的专辑，请先把它更新到新版。")
                }
            }
            Section {
                if let read = lib.progress[folderId] {
                    HStack(spacing: 10) { ProgressView(); Text("正在扫描，已读出 \(read) 张").foregroundStyle(.secondary) }
                } else {
                    if let r = report {
                        ForEach(notes(r), id: \.self) { Text(verbatim: $0).font(.footnote).foregroundStyle(.secondary) }
                    }
                    Button("重新扫描") {
                        copied = false
                        Task { await lib.rescan(folderId) }
                    }
                    if let r = report {
                        Button {
                            UIPasteboard.general.string = record(r)
                            copied = true
                        } label: { Text(verbatim: copied ? L("已拷贝") : L("拷贝扫描记录")) }
                    }
                }
            } footer: {
                Text("歌没有扫出来或者少了，请把扫描记录拷贝下来发给我们。记录里有文件个数、格式和读不出来的文件名，没有文件夹的位置。")
            }
        }
        .navigationTitle(lib.folders.first { $0.id == folderId }?.name ?? "")
        .task {
            // 还不知道这个文件夹为什么是空的（App 重开过）：扫一遍，好说出原因
            if albums.isEmpty, lib.progress[folderId] == nil, lib.scanReport(folderId) == nil { await lib.rescan(folderId) }
        }
    }

    /// 一张专辑都没扫出来时，用人话说原因
    private func reason(_ r: PhoneLibrary.FolderScan) -> String {
        if !r.resolved { return L("系统已经找不到这个文件夹了，它可能被挪走或者改了名。请回到上一页把它左滑“不再引用”，再重新添加。") }
        if r.files == 0, r.dirs == 0 {
            if !r.granted || r.error != nil { return L("系统没有让 MIAOW 读这个文件夹。请回到上一页把它左滑“不再引用”，再重新添加一次。") }
            return L("这个文件夹是空的。")
        }
        if r.audio == 0, r.otherCount > 0 {
            // 没有直连那部分代码的版本读不了 APE、WavPack、TTA、DSD：能读什么照实说
            let text = PhoneLibrary.ownTypes.isEmpty
                ? L("这里的歌是 MIAOW 现在还读不了的格式（\(r.otherList)）。现在能读 FLAC、WAV、AIFF、M4A、MP3。")
                : L("这里的歌是 MIAOW 现在还读不了的格式（\(r.otherList)）。现在能读 FLAC、WAV、AIFF、M4A、MP3、APE、WavPack、TTA、DSD。")
            return text + (r.other["tak"] != nil ? L("TAK 手机上读不了，请用电脑上的 MIAOW 放。") : "")
        }
        if r.audio == 0 { return L("看到了 \(r.files) 个文件，但里面没有歌（\(r.typeList)）。") }
        // 名字是歌、里面只有几十个字节：下载失败时留下的
        if r.broken == r.unreadable, r.broken > 0 { return L("这里有 \(r.broken) 个歌的文件，但里面不是音乐：每个都不到 4 KB，多半是下载失败时留下的。请从原来的地方重新下载。") }
        return L("找到了 \(r.audio) 首歌，但一首也读不出来。请把扫描记录发给我们。")
    }

    /// 扫描结果下面的几行小字：读出了多少，漏了什么
    private func notes(_ r: PhoneLibrary.FolderScan) -> [String] {
        var out: [String] = []
        if r.albums > 0 {
            out.append(L("看到 \(r.files) 个文件，读出 \(r.albums) 张专辑、\(r.tracks) 首歌。"))
            if r.cloud > 0 { out.append(L("其中 \(r.cloud) 首还在云上，放到的时候才下载。")) }
            if r.otherCount > 0 { out.append(L("有 \(r.otherCount) 个文件是现在还读不了的格式（\(r.otherList)）。")) }
            if r.other["tak"] != nil { out.append(L("TAK 手机上读不了，请用电脑上的 MIAOW 放。")) }
            if r.broken > 0 { out.append(L("有 \(r.broken) 个歌的文件里面不是音乐（每个都不到 4 KB，多半是下载失败时留下的）。")) }
            if r.unreadable > r.broken { out.append(L("有 \(r.unreadable - r.broken) 个文件读不出来。")) }
        }
        if let b = r.bookmark, !b.hasPrefix("ok") { out.append(L("下次打开 MIAOW 时系统可能不让读这个文件夹，到时请重新添加一次。")) }
        return out
    }

    /// 发给我们的扫描记录：第一行是 App 版本和机型，后面是扫描看到的（PhoneLibrary.FolderScan.text）
    private func record(_ r: PhoneLibrary.FolderScan) -> String {
        appAndDeviceLine() + "\n" + r.text
    }

    @ViewBuilder private func row(_ a: PhoneAlbum) -> some View {
        let sent = a.sentLib != nil
        if store.isPhone, !store.joined {
            Button { path.wrappedValue.append(AlbumRoute(id: a.id)) } label: { PhoneAlbumRow(album: a, note: nil) }.foregroundStyle(.primary)
        } else {
            HStack(spacing: 8) {
                if PhoneMode.available {
                    // 点这张专辑 = 打开它（老办法里是先让手机自己放，再打开）。一行里有两个按钮时各自都要写明样式，不然点哪儿都算两个一起点
                    Button {
                        if store.joined { path.wrappedValue.append(AlbumRoute(id: a.id)) } else { store.openOnPhone(a.id) }
                    } label: { PhoneAlbumRow(album: a, note: sent ? L("已存到电脑") : nil) }
                        .buttonStyle(.plain)
                } else {
                    PhoneAlbumRow(album: a, note: sent ? L("已存到电脑") : nil)
                }
                if canSend {
                    Button(sent ? "再存一次" : "存到电脑") {
                        guard let api = store.computerAPI else { return }
                        let to = store.info?.lib
                        Task { await lib.send(album: a.id, api: api, lib: to) }
                    }
                    .buttonStyle(.bordered).font(.footnote)
                }
            }
        }
    }
}

/// 一行：小封面、专辑名、艺人 · 几首 · 多大
struct PhoneAlbumRow: View {
    let album: PhoneAlbum
    let note: String?
    var body: some View {
        HStack(spacing: 12) {
            PhoneCover(album: album).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title.isEmpty ? L("（无标题）") : album.title).lineLimit(2)
                Text(([album.artist, L("\(album.tracks.count) 首"), sizeText(album.bytes)] + (note.map { [$0] } ?? [])).filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// 手机里这张专辑的封面，直接从手机上读（不经过播放器）
struct PhoneCover: View {
    let album: PhoneAlbum
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let i = image {
                Image(uiImage: i).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .task(id: "\(album.id)-\(album.coverRev)") {
            let a = album
            image = await Task.detached(priority: .utility) {
                PhoneLibrary.shared.coverData(a, size: 132).flatMap { UIImage(data: $0) }
            }.value
        }
    }
}

/// 正在下载 / 正在存到电脑的一行；出了错就把原因留在这，点“知道了”收起
private struct JobRow: View {
    let job: PhoneLibrary.Job
    let doing: LocalizedStringKey
    let clear: () -> Void
    var body: some View {
        if let e = job.error {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warn)
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.title)
                    Text(e).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("知道了", action: clear).buttonStyle(.borderless).font(.footnote)
            }
        } else {
            HStack(spacing: 10) {
                ProgressView()
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.title)
                    (Text(doing) + Text(verbatim: job.total > 0 ? "  \(job.done) / \(job.total)" : "")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

func sizeText(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
