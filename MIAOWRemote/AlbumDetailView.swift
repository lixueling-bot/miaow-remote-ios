// 专辑页：曲目表、播放、接着放这张、改资料、换封面、识别
import SwiftUI
import PhotosUI

struct AlbumDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.windowHeight) private var windowHeight
    @Environment(\.navPath) private var path
    @Environment(\.dismiss) private var dismiss
    /// 开这一页时的专辑号。电脑那边和手机直连各有各的专辑号：这页开着的时候换了边（插上、拔掉转盘），
    /// 同一张专辑那边也有的，换成那边的号（moved）；那边没有这张，这页就退回去
    let albumId: Int64
    @State private var moved: Int64?
    @State private var side: String?        // 现在这个号是哪边的："phone"，或者电脑曲库的编号
    @State private var gone = false         // 换了边，那边没有这张
    private var nowId: Int64 { moved ?? albumId }
    @State private var album: AlbumDetail?
    @State private var error: String?
    @State private var showEdit = false
    @State private var showIdentify = UserDefaults.standard.bool(forKey: "shotIdentify")   // 截图自检用
    @State private var photo: PhotosPickerItem?
    @State private var showPhotos = false
    @State private var uploading = false
    /// 下面两样露过一次面就把位置留住：点了“播放”它们一消失，曲目表会往上跳，字调大时跳得更多
    @State private var hadQueueButton = false
    @State private var lastWait: String?
    /// 手机里的歌：这张下载了没有、正在下载到第几首
    @ObservedObject private var phone = PhoneLibrary.shared

    var body: some View {
        Group {
            if gone {
                NoteView(icon: "square.stack", text: L("这张专辑不在现在连着的这一边，请返回"))
            } else if let a = album {
                content(a)
            } else if let e = error {
                NoteView(icon: "exclamationmark.triangle", text: e) { Task { await load() } }
            } else {
                ProgressView()
            }
        }
        // 标题一开始就要有字：空着的话系统先不留标题栏的位置，取到名字后标题栏才冒出来，整页往下掉一截
        .navigationTitle(album?.name ?? store.album(nowId)?.name ?? " ")
        .navigationBarTitleDisplayMode(.inline)
        // 手机直连时菜单里只有“从手机移除”；文件夹里的专辑连这一项也没有，就不放菜单
        .toolbar { ToolbarItem(placement: .primaryAction) { if let a = album, !(store.isPhone && phoneItem(a) == .none) { menu(a) } } }
        .sheet(isPresented: $showEdit) {
            if let a = album { EditAlbumView(album: a) { album = $0 }.environmentObject(store) }
        }
        .sheet(isPresented: $showIdentify) {
            if let a = album { NavigationStack { CandidatesView(albumId: a.id) { album = $0 } }.environmentObject(store) }
        }
        // 相册从页面上打开。PhotosPicker 直接放进菜单里的话，菜单一收起它也没了，常常点了没反应
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
        .onChange(of: photo) { item in
            guard let item = item else { return }
            Task { await upload(item) }
        }
        // 换了边：这页上的号是那一边的，先收起来（留着的话点“播放”会放到另一边同号的专辑），马上按新的一边再取
        .onChange(of: store.server) { _ in
            album = nil
            Task { await load() }
        }
        // 回到电脑那边时，它是哪个曲库要问一下才知道：问到了马上再取，不等下一个 3 秒
        .onChange(of: store.info == nil) { none in
            if !none, album == nil { Task { await load() } }
        }
        .task {
            await store.openedAlbum(nowId)
            // 正在放哪首、点了要等多久会变：在这页时每 3 秒刷新一次
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    /// 窄的时候封面和曲目表一起滚；横着、展开时分两栏：左边封面和按钮不动，右边曲目表自己滚
    private func content(_ a: AlbumDetail) -> some View {
        GeometryReader { geo in
            // 封面大小看整个窗口多高，不看这一页量到的高度（见 windowHeight）
            let low = windowHeight < 520       // 手机横着：换紧凑的排法，“播放”按钮不滚就要看得到
            let p = Panes(geo, share: low ? 0.46 : 0.42)
            p.layout {
                if p.axis == .horizontal {
                    ScrollView {
                        header(a, low ? .compact : .stack, cover: low ? 76 : min(p.first - 56, windowHeight * 0.34))
                            .padding(.horizontal, low ? 12 : 20)
                            .frame(minHeight: low ? nil : geo.size.height)
                    }
                    .softTopEdge(p.axis == .horizontal)
                    .firstPane(p)
                }
                tracks(a, header: p.axis == .horizontal ? nil : geo.size)
                    .softTopEdge(p.axis == .horizontal)
            }
        }
    }

    private func tracks(_ a: AlbumDetail, header size: CGSize?) -> some View {
        List {
            if let size {
                let row = size.width >= 560
                Section {
                    // 左右各让 16：这一行会被系统裁成大圆角，贴边的话封面的角会缺一块
                    header(a, row ? .row : .stack, cover: row ? 240 : min(360, size.width - 96, windowHeight * 0.34))
                        .padding(.horizontal, row ? 16 : 0)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
            }
            Section {
                ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                    Button { Task { await store.playTrack(t.id) } } label: {
                        TrackLine(index: i, track: t, playing: a.playingTrack == t.id, multiDisc: Set(a.tracks.compactMap { $0.discNo }).count > 1)
                    }
                    .foregroundStyle(.primary)
                    .contextMenu {
                        Button { Task { await store.playTrack(t.id) } } label: { Label("从这首起放", systemImage: "play") }
                        Button { Task { await store.playTrack(t.id, single: true) } } label: { Label("只播这一首", systemImage: "1.circle") }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    // 有的歌还在云上、没读过长度：总时长先不写
                    Text((a.durationS == nil ? L("\(a.tracks.count) 首") : L("\(a.tracks.count) 首 · \(timeText(a.durationS))")) + (a.quality.map { $0.isEmpty ? "" : " · " + $0 } ?? ""))
                    if let n = a.notes, !n.isEmpty { Text(n) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await load() }
    }

    /// stack：上下排、居中；row：封面在左、资料和按钮在右；compact：小封面挨着资料，按钮在下面
    private enum HeaderStyle { case stack, row, compact }

    private func header(_ a: AlbumDetail, _ style: HeaderStyle, cover side: CGFloat) -> some View {
        let wide = style != .stack
        let align: HorizontalAlignment = wide ? .leading : .center
        let textAlign: TextAlignment = wide ? .leading : .center
        let cover = ZStack {
            CoverView(album: a.id, rev: a.cover, size: 1000, corner: 8)
            if uploading { ProgressView().scaleEffect(1.4).padding(30).background(.ultraThinMaterial, in: Circle()) }
        }
        .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
        let info = VStack(alignment: align, spacing: 4) {
            Text(a.name).font(style == .row ? .title.weight(.semibold) : style == .stack ? .title3.weight(.semibold) : .headline)
                .lineLimit(style == .compact ? 3 : nil).multilineTextAlignment(textAlign)
            if let ar = a.artist, !ar.isEmpty {
                Button { path.wrappedValue.append(GroupRoute(kind: .artist, key: store.tags?[nowId]?.artist ?? ar, name: ar)) } label: { Text(ar).font(style == .compact ? .subheadline : .body).foregroundStyle(Theme.accentText).multilineTextAlignment(textAlign) }.buttonStyle(.borderless)
            }
            Text([a.year, a.label, a.genre].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(textAlign)
            if let s = a.idState, s != "matched" {
                Button { showIdentify = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "questionmark.circle")
                        Text(s == "candidates" ? "有 \(a.candidates ?? 0) 个识别候选待确认" : s == "unknown" ? "没认出来，手动找" : "还没识别")
                    }
                    .font(.caption)
                }
                .buttonStyle(.borderless)     // 不写的话，列表里整行（连封面）都会变成这个按钮
                .padding(.top, 2)
            }
            phoneLine(a).padding(.top, 2)
            if store.canGoBack {
                // 遥控着电脑时点了手机里的专辑，手机就成了播放机：说一声，也给一条回去的路
                VStack(alignment: align, spacing: 0) {
                    Text("现在由手机自己放，不再遥控电脑").foregroundStyle(.secondary)
                    Button { store.leavePhone() } label: {
                        Text("回到电脑上的播放器").underline().foregroundStyle(Theme.accentText).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
                .font(.caption).multilineTextAlignment(textAlign).padding(.top, 2)
            }
        }
        let now = waitText(a)
        let wait = Text(now ?? lastWait ?? " ").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(textAlign)
            .opacity(now == nil ? 0 : 1).accessibilityHidden(now == nil)
        return Group {
            switch style {
            case .row:
                HStack(alignment: .center, spacing: 28) {
                    cover.frame(width: side, height: side)
                    VStack(alignment: .leading, spacing: 14) { info; buttons(a); wait }.frame(maxWidth: .infinity, alignment: .leading)
                }
            case .stack:
                VStack(spacing: 14) {
                    cover.frame(width: max(side, 120), height: max(side, 120))
                    info
                    buttons(a)
                    wait
                }
            case .compact:
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 12) { cover.frame(width: side, height: side); info }
                    buttons(a)       // 放得下就并排，省一行：手机横着时下面那句话才不会被播放栏盖住
                    wait
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: style == .compact ? .leading : .center)
        .padding(.vertical, 12)
    }

    /// “播放”和“接着放这张”：放得下就并排，放不下就上下排，字不折行
    private func buttons(_ a: AlbumDetail) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { playButton(a, fill: false); queueButton(a, fill: false) }
            VStack(spacing: 10) { playButton(a, fill: true); queueButton(a, fill: true) }
        }
    }

    private func playButton(_ a: AlbumDetail, fill: Bool) -> some View {
        Button { Task { await store.playAlbum(a.id) } } label: {
            HStack(spacing: 6) { Image(systemName: "play.fill"); Text("播放").lineLimit(1) }
                .frame(minWidth: 110, maxWidth: fill ? .infinity : nil).padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
    }

    @ViewBuilder private func queueButton(_ a: AlbumDetail, fill: Bool) -> some View {
        let other = store.state?.track.map { $0.albumId != a.id } ?? false      // 正在放的是别的专辑，才谈得上“接着放”
        if other || hadQueueButton {
            Button { Task { await store.queueAlbum(a.id, on: a.queued != true); await load() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: a.queued == true ? "checkmark" : "text.append")
                    Text(a.queued == true ? "已排好" : "接着放这张").lineLimit(1)
                }
                .frame(maxWidth: fill ? .infinity : nil).padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .disabled(!other)
            .onAppear { hadQueueButton = true }
        }
    }

    /// 第一首要等一会儿才出声时说一声
    private func waitText(_ a: AlbumDetail) -> String? {
        // 这张专辑里点的歌还在云上、取不下来：整句话放在这里，一直留到下一次点播放
        if store.isPhone, let s = store.state, s.notice == PhoneMode.cloudFailed, (s.track ?? s.pending)?.albumId == a.id { return s.notice }
        guard let l = a.tracks.first?.load, l.state != "ready", let w = l.waitS, w >= 1 else { return nil }
        return L("现在点，第一首大约 \(Int(w)) 秒后出声")
    }

    private func menu(_ a: AlbumDetail) -> some View {
        AlbumMenu(ownCover: a.coverSource == "user", local: store.isPhone, phone: phoneItem(a)) { item in
            switch item {
            case .edit: showEdit = true
            case .cover: showPhotos = true
            case .resetCover: Task { await post("/v1/album/cover_reset", L("恢复了原来的封面")) }
            case .candidates: showIdentify = true
            case .identify: Task { await runIdentify() }
            case .download: download(a)
            case .removeDownload: removeDownload(a)
            }
        }
        .equatable()
    }

    // ---------- 手机里的歌 ----------

    /// 这台电脑上这张专辑的下载任务（正在下，或者出过错）
    private func job(_ a: AlbumDetail) -> PhoneLibrary.Job? {
        guard !store.isPhone, let l = store.info?.lib else { return nil }
        return phone.jobs[PhoneLibrary.jobKey(lib: l, remote: a.id)]
    }

    /// 菜单里关于手机的那一项：下载到手机 / 正在下载 / 从手机移除，或者没有
    private func phoneItem(_ a: AlbumDetail) -> AlbumMenu.Phone {
        guard PhoneLibrary.enabled, !store.isDemo else { return .none }
        if store.isPhone { return phone.album(a.id)?.kind == .downloaded ? .remove : .none }
        guard store.info?.offline == 1, let l = store.info?.lib else { return .none }     // 电脑上的播放器太旧，不会备歌
        if let j = job(a), j.error == nil { return .downloading }
        return phone.has(lib: l, remote: a.id) ? .remove : .download
    }

    /// 资料下面的一小行：正在下载到第几首、哪里没下成、已经在手机里
    @ViewBuilder private func phoneLine(_ a: AlbumDetail) -> some View {
        if let j = job(a) {
            if let e = j.error {
                HStack(spacing: 4) { Image(systemName: "exclamationmark.triangle"); Text(e) }.font(.caption).foregroundStyle(Theme.warn)
            } else {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text(j.total > 0 ? L("正在下载到手机：\(j.done) / \(j.total)") : L("正在下载到手机…"))
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        } else if phoneItem(a) == .remove, !store.isPhone {
            HStack(spacing: 4) { Image(systemName: "arrow.down.circle.fill"); Text("在手机里") }.font(.caption).foregroundStyle(.secondary)
        }
    }

    private func download(_ a: AlbumDetail) {
        guard let api = store.api, let l = store.info?.lib else { return }
        store.say(L("开始下载到手机。下完之前请让 MIAOW 留在前台"))
        Task {
            await phone.download(remote: a.id, lib: l, title: a.name, api: api)
            if phone.has(lib: l, remote: a.id) { store.say(L("“\(a.name)”已经在手机里了")) }
        }
    }

    /// 只删手机上下载的这一份，电脑上的不动
    private func removeDownload(_ a: AlbumDetail) {
        if store.isPhone {
            phone.remove(album: a.id)
            if !path.wrappedValue.isEmpty { path.wrappedValue.removeLast() }
        } else if let p = phone.downloaded(lib: store.info?.lib, remote: a.id) {
            phone.remove(album: p.id)
        }
        store.say(L("已从手机移除"))
    }


    /// 这张专辑在另一边的号；那边没有就是 nil
    private func across(from was: String, to now: String) -> Int64? {
        let n = nowId
        if now == "phone" {
            // 电脑 → 手机当播放机：播放机只放手机里的歌。这张从这台电脑下载过，就换成手机里的那一份；没下载过，这页退回去
            guard n > 0, let a = phone.downloaded(lib: was, remote: n), a.auto != true else { return nil }
            return a.id
        }
        guard was == "phone" else { return nil }        // 换了一台电脑
        // 手机里从这台电脑下载的：电脑上的那一张。手机上文件夹里的，电脑上没有
        if let a = phone.album(n), a.kind == .downloaded, let r = a.remoteId, a.lib != nil, a.lib == store.info?.lib { return r }
        return nil
    }

    private func load() async {
        guard let api = store.api else { return }
        // 刚换到电脑那边时，它是哪个曲库还没问回来：等问到了再说
        guard store.isPhone || store.info != nil else { return }
        let now = store.isPhone ? "phone" : (store.info?.lib ?? "pc")
        if let was = side, was != now {
            guard let n = across(from: was, to: now) else {
                // 那边没有这张：退回上一页。（这页上面还盖着别的页时退不掉，就留一句话；换回原来那边，这页又能用）
                if !gone {
                    DirectLog.add("album page \(nowId): not on this side (\(now == "phone" ? "phone" : "computer")), closed")
                    album = nil
                    gone = true
                    dismiss()
                }
                return
            }
            DirectLog.add("album page \(nowId): on this side (\(now == "phone" ? "phone" : "computer")) it is \(n)")
            moved = n
            side = now
            gone = false
            album = nil
            error = nil
            await store.openedAlbum(n)
        } else {
            if side == nil { side = now }
            if gone { gone = false }
        }
        let asked = store.server
        do {
            let a: AlbumDetail = try await api.get("/v1/album", ["id": String(nowId)])
            guard asked == store.server else { return }      // 问的时候还在那一边，答回来已经换了边：不算数
            if a != album { album = a }     // 每 3 秒来一次，没变就别重画
            if let w = waitText(a), w != lastWait { lastWait = w }
            if error != nil { error = nil }
        }
        catch { if album == nil { self.error = error.localizedDescription } }
    }

    private func post(_ path: String, _ done: String) async {
        guard let api = store.api else { return }
        do {
            let r: AlbumResult = try await api.post(path, ["id": nowId])
            if let a = r.album { album = a }
            store.say(done)
        } catch { store.say(error.localizedDescription) }
    }

    private func runIdentify() async {
        guard let api = store.api else { return }
        do {
            let _: OkResult = try await api.post("/v1/identify/run", ["id": nowId])
            store.say(L("正在重新识别，好了专辑墙会自己更新"))
        } catch { store.say(error.localizedDescription) }
    }

    /// 相册里的图（HEIC 也行）→ 长边缩到 2400 → JPEG 传给播放器
    private func upload(_ item: PhotosPickerItem) async {
        defer { photo = nil; uploading = false }
        uploading = true
        guard let api = store.api else { return }
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else {
                store.say(L("读不出这张图")); return
            }
            guard let jpg = img.scaledJPEG(maxSide: 2400) else { store.say(L("这张图转不成 JPEG")); return }
            let r = try await api.uploadCover(album: nowId, jpeg: jpg)
            if let a = r.album { album = a }
            store.say(L("封面换好了"))
        } catch { store.say(error.localizedDescription) }
    }
}

struct TrackLine: View {
    let index: Int
    let track: Track
    let playing: Bool
    let multiDisc: Bool

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if playing { Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.accent) }
                else { Text(number).foregroundStyle(.secondary) }
            }
            .font(.callout.monospacedDigit())
            .frame(width: 34, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.name).lineLimit(2).foregroundStyle(playing ? Theme.accentText : .primary)
            }
            Spacer(minLength: 4)
            TrackTime(track: track)
        }
        .padding(.vertical, 2)
    }

    private var number: String {
        let n = track.trackNo ?? (index + 1)
        if multiDisc, let d = track.discNo, d > 0 { return "\(d)-\(n)" }
        return "\(n)"
    }
}

/// 一行歌最右边：时长。内容还在云上的（手机里的文件夹）前面带一朵小云；长度还不知道的只有云
struct TrackTime: View {
    let track: Track

    var body: some View {
        HStack(spacing: 5) {
            if track.cloud == true {
                Image(systemName: "icloud").font(.caption2).foregroundStyle(.tertiary).accessibilityLabel(Text(L("还在云上")))
            }
            if track.cloud != true || track.durationS != nil {
                Text(timeText(track.durationS)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
}

extension UIImage {
    func scaledJPEG(maxSide: CGFloat, quality: CGFloat = 0.9) -> Data? {
        let longSide = max(size.width, size.height) * scale
        guard longSide > 0 else { return nil }
        let k = min(1, maxSide / longSide)
        let target = CGSize(width: (size.width * scale * k).rounded(), height: (size.height * scale * k).rounded())
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let out = UIGraphicsImageRenderer(size: target, format: fmt).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
        return out.jpegData(compressionQuality: quality)
    }
}

/// 改专辑资料：留空 = 用自动的（文件标签 / 识别结果）。只存在播放器里，原文件不动
struct EditAlbumView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let album: AlbumDetail
    var saved: (AlbumDetail) -> Void
    @State private var title = ""
    @State private var artist = ""
    @State private var year = ""
    @State private var label = ""
    @State private var genre = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("专辑名", $title, album.edit?.title)
                    field("艺人名", $artist, album.edit?.artist)
                    field("年份", $year, album.edit?.year).keyboardType(.numberPad)
                    field("出版社", $label, album.edit?.label)
                    field("流派", $genre, album.edit?.genre)
                } footer: {
                    Text("留空就用自动的（灰字）。只改播放器里的资料，音乐文件不动。")
                }
                if let e = error { Section { Text(e).foregroundStyle(Theme.error) } }
            }
            .navigationTitle("编辑资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button("保存") { Task { await save() } }.bold() }
                }
            }
            .onAppear {
                title = album.edit?.title?.user ?? ""
                artist = album.edit?.artist?.user ?? ""
                year = album.edit?.year?.user ?? ""
                label = album.edit?.label?.user ?? ""
                genre = album.edit?.genre?.user ?? ""
            }
        }
    }

    private func field(_ name: LocalizedStringKey, _ text: Binding<String>, _ f: EditField?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            TextField(f?.auto ?? "", text: text)
        }
    }

    private func save() async {
        guard let api = store.api else { return }
        busy = true
        defer { busy = false }
        do {
            let r: AlbumResult = try await api.post("/v1/album/edit", ["id": album.id, "title": title, "artist": artist, "year": year, "label": label, "genre": genre])
            if let a = r.album { saved(a) }
            store.say(L("资料改好了"))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

/// 右上角的菜单。播放状态每秒刷新，专辑页跟着重画；菜单正开着时要是也被重建，点菜单项就会落空。
/// 所以单独成一个视图，只有菜单里的内容真变了才重画
private struct AlbumMenu: View, Equatable {
    enum Item { case edit, cover, resetCover, candidates, identify, download, removeDownload }
    enum Phone { case none, download, downloading, remove }
    let ownCover: Bool
    /// 手机直连：资料、封面、识别都是电脑上的事，这里只留手机的那一项
    let local: Bool
    let phone: Phone
    let pick: (Item) -> Void

    /// iOS 26 起按钮自带圆底，再套一个圈就重了
    private var moreIcon: String { if #available(iOS 26.0, *) { return "ellipsis" } else { return "ellipsis.circle" } }

    static func == (a: Self, b: Self) -> Bool { a.ownCover == b.ownCover && a.local == b.local && a.phone == b.phone }

    var body: some View {
        Menu {
            if !local {
                Button { pick(.edit) } label: { Label("编辑资料", systemImage: "pencil") }
                Button { pick(.cover) } label: { Label("换封面（从相册选）", systemImage: "photo") }
                if ownCover {
                    Button { pick(.resetCover) } label: { Label("恢复原来的封面", systemImage: "arrow.uturn.backward") }
                }
                Divider()
                Button { pick(.candidates) } label: { Label("识别：对照候选", systemImage: "list.bullet.rectangle") }
                Button { pick(.identify) } label: { Label("重新识别", systemImage: "arrow.clockwise") }
                if phone != .none { Divider() }
            }
            switch phone {
            case .none: EmptyView()
            case .download: Button { pick(.download) } label: { Label("下载到手机", systemImage: "arrow.down.circle") }
            case .downloading: Button {} label: { Label("正在下载到手机…", systemImage: "arrow.down.circle") }.disabled(true)
            case .remove: Button(role: .destructive) { pick(.removeDownload) } label: { Label("从手机移除", systemImage: "iphone.slash") }
            }
        } label: { Label("更多", systemImage: moreIcon) }
    }
}
