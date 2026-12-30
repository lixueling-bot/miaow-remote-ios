// 专辑页：上面一排“最近播放”横着拉，下面是全部专辑。
// 不放“卡里有的歌”：写在哪张卡里，一般人不用知道，要看去“更多 → 卡带库”
import SwiftUI

struct AlbumsView: View {
    @EnvironmentObject var store: Store
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.dynamicTypeSize) private var type
    @State private var filter = ""
    @State private var recent: [AlbumBrief] = []
    @State private var showAway = false
    @Environment(\.navPath) private var path
    @State private var shotAlbum: Int64? = {
        let v = UserDefaults.standard.integer(forKey: "shotAlbum")   // 截图自检用：-shotAlbum 12
        return v > 0 ? Int64(v) : nil
    }()

    private var shown: [AlbumBrief] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return store.albums }
        return store.albums.filter { ($0.title ?? "").localizedCaseInsensitiveContains(q) || ($0.artist ?? "").localizedCaseInsensitiveContains(q) }
    }

    /// “最近播放”那一排封面：手机 120，iPad 这类宽屏 160。字调得很大时放宽，不然名字一行只剩四个字母
    private var strip: CGFloat {
        let big = type.isAccessibilitySize
        return hSize == .regular ? (big ? 220 : 160) : (big ? 160 : 120)
    }

    /// 电脑不在的时候，电脑里对得上现在这几个字的专辑有几张（没在找就是 0）
    private var awayMatches: Int {
        let q = filter.trimmingCharacters(in: .whitespaces)
        guard store.joined, !q.isEmpty else { return 0 }
        return store.away.filter { ($0.title ?? "").localizedCaseInsensitiveContains(q) || ($0.artist ?? "").localizedCaseInsensitiveContains(q) }.count
    }

    var body: some View {
        ScrollView {
            // 电脑不在：墙上只有现在能放的，顶上说一声电脑里的那些去哪了
            if filter.isEmpty, store.joined, !store.away.isEmpty { awayNote }
            if filter.isEmpty, !recent.isEmpty {
                recentShelf
                if !store.albums.isEmpty {
                    Text("全部专辑").font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal).padding(.top, 8)
                }
            }

            if let e = store.albumsError, store.albums.isEmpty {
                NoteView(icon: "wifi.exclamationmark", text: e) { Task { await store.reloadAlbums() } }
            } else if store.albums.isEmpty, store.isPhone || store.joined, store.albumsRev >= 0 {
                // 电脑不在、墙顶已经说了电脑里的那些去哪了：这里只说一句短的
                NoteView(icon: "iphone", text: store.joined && !store.away.isEmpty ? L("手机里还没有歌。电脑开着的时候，可以把专辑下载到手机。")
                         : L("手机里还没有歌。连着电脑上的播放器时，在专辑页右上角的菜单里点“下载到手机”；也可以在 更多 → 手机里的歌 里添加手机上的文件夹。"))
            } else if store.albums.isEmpty {
                ProgressView().padding(60)
            } else {
                AlbumWall(albums: shown)
                    .padding(.horizontal)
                    .padding(.bottom, 20)
                    // 墙正被滑着：告诉那边一声，电脑不在了也等停下来再收墙
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY.rounded() } action: { _ in
                        if store.joined { PhoneShelf.shared.stir() }
                    }
            }
            if awayMatches > 0 {
                Text(verbatim: store.awayMore(awayMatches)).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal).padding(.bottom, 20)
            }
        }
        .navigationTitle("专辑")
        .sheet(isPresented: $showAway) { AwayAlbumsView().environmentObject(store) }
        .onAppear { if let a = shotAlbum { shotAlbum = nil; path.wrappedValue.append(AlbumRoute(id: a)) } }
        .searchable(text: $filter, prompt: "在专辑墙里找")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                PickMenu(title: "排序", items: [("title", "按专辑名"), ("artist", "按艺人"), ("year", "按年份"), ("added", "最近加入")],
                         current: store.sort, pick: { store.sort = $0 }) { _ in Image(systemName: "arrow.up.arrow.down") }
                    .equatable()
            }
        }
        .refreshable { await store.reloadAlbums(); await loadRecent() }
        // 换了一张专辑在放、资料改过、换了播放器，就重排一次；同一张里换歌顺序不变，不用问
        .task(id: "\(store.server)|\(store.albumsRev)|\(store.state?.track?.albumId ?? 0)") { await loadRecent() }
        .task { if store.albums.isEmpty { await store.reloadAlbums() } }
    }

    private var awayNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: store.awayLine).font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("看看") { showAway = true }.font(.footnote)
        }
        .padding(.horizontal).padding(.top, 8)
    }

    private var recentShelf: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近播放").font(.headline).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(recent) { a in
                        NavigationLink(value: AlbumRoute(id: a.id)) { AlbumCell(album: a, sameHeight: true).frame(width: strip) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
            .clearOfSideBar()
        }
        .padding(.vertical, 8)
    }

    /// 放过的专辑，最后放的在最前，一张只出现一次。播放器一次最多给最近 500 首
    private func loadRecent() async {
        guard let api = store.api else { return }
        let known = Dictionary(store.albums.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // 走一面墙时这一排只摆墙上现在有的：电脑不在，它的专辑这会儿放不了，不在墙上，也不留在这一排里
        let wallOnly = store.joined
        guard let plays: [HistoryItem] = try? await api.get("/v1/history", ["n": "500"]) else {
            if wallOnly, !Task.isCancelled {
                let l = recent.filter { known[$0.id] != nil }
                if l != recent { recent = l }
            }
            return
        }
        var seen = Set<Int64>()
        let list: [AlbumBrief] = plays.compactMap { p in
            guard let id = p.track.albumId, seen.insert(id).inserted else { return nil }
            if wallOnly { return known[id] }
            return known[id] ?? AlbumBrief(id: id, title: p.track.album, artist: p.track.artist, cover: p.track.cover)
        }
        if !Task.isCancelled, list != recent { recent = list }
    }
}

/// 电脑不在的时候，电脑里有、墙上暂时没有的专辑：灰着列出来，只是看看，点了说一句为什么放不了。电脑回来了这一页自己收起来
struct AwayAlbumsView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var said: String?
    @State private var hide: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.away) { a in
                        Button { say(store.awayTap) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.name).lineLimit(2)
                                let sub = [a.artist, a.year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                                if !sub.isEmpty { Text(sub).font(.caption).lineLimit(1) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        // 灰的：这些现在放不了。按钮在列表里默认染成主题色，这里不要
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.secondary)
                    }
                } header: {
                    Text(verbatim: store.awayLine).textCase(nil)
                }
            }
            .navigationTitle("电脑里的专辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            // 这一页盖在主界面上面，主界面的轻提示露不出来：自己摆一个
            .overlay(alignment: .bottom) { if let t = said { ToastView(text: t).padding(.bottom, 24) } }     // 放在底下，不挡顶上那句话
            .animation(.easeOut(duration: 0.2), value: said)
        }
        .onChange(of: store.away.isEmpty) { if $0 { dismiss() } }
    }

    private func say(_ text: String) {
        said = text
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled { said = nil }
        }
    }
}

/// 一面专辑墙：能放几列放几列，再窄也至少两列。
/// iPhone 的“显示缩放”调成大字版时，整个屏幕只当 320 点宽来用，按原来的格子宽度只放得下一列，封面就占满一屏
struct AlbumWall: View {
    let albums: [AlbumBrief]
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var width: CGFloat = 0

    /// 宽屏上封面大一些，不至于一排挤十几张小图
    private var columns: [GridItem] {
        let (low, high, gap): (CGFloat, CGFloat, CGFloat) = hSize == .regular ? (180, 260, 20) : (150, 240, 16)
        if width > 0, width < low * 2 + gap {
            return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2)
        }
        return [GridItem(.adaptive(minimum: low, maximum: high), spacing: gap, alignment: .top)]
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 20) {
            ForEach(albums) { a in
                NavigationLink(value: AlbumRoute(id: a.id)) { AlbumCell(album: a) }.buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        // 别用 GeometryReader + onChange：iPhone Duo 半折着合上时宽度连变几次，最后一次会漏掉，就卡成一列
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

struct AlbumCell: View {
    let album: AlbumBrief
    /// 横着一排时用：字少的也留够行数，整排一样高，拉动时不会忽高忽低
    var sameHeight = false
    @Environment(\.dynamicTypeSize) private var type
    /// 字调得很大时一行放不下几个字，多给一行
    private var lines: Int { type.isAccessibilitySize ? 2 : 1 }
    /// 连着电脑时，这张专辑要是已经下载到手机里了，名字前面有个小记号
    @ObservedObject private var phone = PhoneLibrary.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CoverView(album: album.id, rev: album.cover, size: 400)
            Text(album.name).font(.subheadline.weight(.medium)).lineLimit(lines, reservesSpace: sameHeight)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if phone.inPhone(album.id) {
                    Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(Theme.accentText)
                        .accessibilityLabel("在手机里")
                }
                Text([album.artist, album.year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(lines, reservesSpace: sameHeight)
            }
        }
        .contentShape(Rectangle())
    }
}
