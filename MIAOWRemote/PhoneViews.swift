// 更多 → 手机里的歌：从电脑下载的专辑、手机上添加的文件夹，和“手机直连”的开关。
// 电脑是曲库的家，手机只带一部分出门：下载的可以随时从手机移除；文件夹只是引用，App 不拷贝也不删里面的文件。
import SwiftUI
import UniformTypeIdentifiers

struct PhoneSongsView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var lib = PhoneLibrary.shared
    @Environment(\.navPath) private var path
    @State private var picking = false
    @State private var plugged = PhoneMode.plugged
    @State private var showTest = false

    private var downloaded: [PhoneAlbum] {
        lib.albums.filter { $0.kind == .downloaded }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        let _ = lib.rev       // 歌库一变就重画
        List {
            if PhoneMode.available { direct }
            downloads
            folders
        }
        .navigationTitle("手机里的歌")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in
            if case .success(let u) = r { Task { await lib.addFolder(u) } }
        }
        .sheet(isPresented: $showTest, onDismiss: { PhoneMode.resumeAfterTest() }) { DirectTestSheet() }
        .task {
            while !Task.isCancelled {
                let p = PhoneMode.plugged
                if p != plugged { plugged = p }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    // ---------- 手机直连 ----------

    private var direct: some View {
        Section {
            LabeledContent("转盘", value: plugged ? L("接在这台手机上") : L("没有接在手机上"))
            if store.isPhone {
                Button(store.computer != nil ? "回到电脑上的播放器" : "退出手机直连") { store.leavePhone() }
            } else {
                Button("用手机直接放") { store.startPhone() }
            }
            Button("连接测试") { PhoneMode.pauseForTest(); showTest = true }
        } header: {
            Text("手机直连")
        } footer: {
            Text("用 USB-C 线把转盘接到手机上，手机就能自己放这里的歌，不用开电脑。放歌的时候请让 MIAOW 留在前台、屏幕亮着：手机一锁，卡就写不下去了。")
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
        } header: {
            Text("从电脑下载的")
        } footer: {
            if !downloaded.isEmpty {
                Text("共 \(downloaded.count) 张，占 \(sizeText(lib.bytesDownloaded))。下载的是电脑处理好的 FLAC，和电脑写进卡里的一模一样。往左划可以从手机移除，电脑上的不受影响。")
            }
        }
    }

    /// 手机直连时点进这张专辑；连着电脑时，这张要是这台电脑上的，就点进电脑上的那张
    private func open(_ a: PhoneAlbum) {
        if store.isPhone {
            path.wrappedValue.append(AlbumRoute(id: a.id))
        } else if let r = a.remoteId, a.lib != nil, a.lib == store.info?.lib {
            path.wrappedValue.append(AlbumRoute(id: r))
        }
    }

    // ---------- 手机上的文件夹 ----------

    private var folders: some View {
        Section {
            ForEach(lib.folders) { f in
                NavigationLink(value: PhoneFolderRoute(id: f.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.name)
                        Text("\(lib.albums.filter { $0.folder == f.id }.count) 张专辑").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    Button("不再引用", role: .destructive) { lib.removeFolder(f.id) }
                }
            }
            if let s = lib.scanning {
                HStack(spacing: 10) { ProgressView(); Text("正在扫描：\(s)").foregroundStyle(.secondary) }
            }
            Button("添加文件夹…") { picking = true }
            if !lib.folders.isEmpty {
                Button("重新扫描") { Task { await lib.rescan() } }.disabled(lib.scanning != nil)
            }
        } header: {
            Text("手机上的文件夹")
        } footer: {
            Text("只是引用：MIAOW 不拷贝，也不会删里面的文件。文件夹里的专辑在手机直连时出现在专辑墙上。")
        }
    }
}

/// 一个添加的文件夹里的专辑。连着电脑时可以把一张“存到电脑”
struct PhoneFolderView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var lib = PhoneLibrary.shared
    @Environment(\.navPath) private var path
    let folderId: Int64

    private var albums: [PhoneAlbum] {
        lib.albums.filter { $0.folder == folderId }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// 连着的这台电脑收不收手机传来的文件夹
    private var canSend: Bool { !store.isPhone && !store.isDemo && store.info?.import == 1 }

    var body: some View {
        let _ = lib.rev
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
                if albums.isEmpty {
                    Text("这个文件夹里没有找到歌").foregroundStyle(.secondary)
                }
            } footer: {
                if canSend {
                    Text("“存到电脑”把原文件原样传给电脑上的播放器，它收齐以后放进曲库、照常识别。手机上的文件不动。")
                } else if store.api == nil {
                    Text("连上电脑上的播放器以后，可以把这里的专辑存到电脑。")
                } else if !store.isPhone, !store.isDemo {
                    Text("这台电脑上的播放器还不能收手机传来的专辑，请先把它更新到新版。")
                }
            }
        }
        .navigationTitle(lib.folders.first { $0.id == folderId }?.name ?? "")
    }

    @ViewBuilder private func row(_ a: PhoneAlbum) -> some View {
        let sent = a.sentLib != nil
        if store.isPhone {
            Button { path.wrappedValue.append(AlbumRoute(id: a.id)) } label: { PhoneAlbumRow(album: a, note: nil) }.foregroundStyle(.primary)
        } else {
            HStack(spacing: 8) {
                PhoneAlbumRow(album: a, note: sent ? L("已存到电脑") : nil)
                if canSend {
                    Button(sent ? "再存一次" : "存到电脑") {
                        guard let api = store.api else { return }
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
