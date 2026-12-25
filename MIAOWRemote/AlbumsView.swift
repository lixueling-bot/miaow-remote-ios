// 专辑墙（和电脑上的首页一样）：第一排“卡里有的歌”，点了马上能放；第二排“最近播放”；下面是全部专辑
import SwiftUI

struct AlbumsView: View {
    @EnvironmentObject var store: Store
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var filter = ""
    @State private var ready: [Track] = []
    @State private var recent: [AlbumBrief] = []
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

    /// 上面两排的封面：手机 120，iPad 这类宽屏 160
    private var strip: CGFloat { hSize == .regular ? 160 : 120 }

    var body: some View {
        ScrollView {
            if filter.isEmpty {
                if !ready.isEmpty { cardShelf }
                if !recent.isEmpty { recentShelf }
                if !store.albums.isEmpty, !ready.isEmpty || !recent.isEmpty {
                    Text("全部专辑").font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal).padding(.top, 8)
                }
            }

            if let e = store.albumsError, store.albums.isEmpty {
                NoteView(icon: "wifi.exclamationmark", text: e) { Task { await store.reloadAlbums() } }
            } else if store.albums.isEmpty {
                ProgressView().padding(60)
            } else {
                AlbumWall(albums: shown)
                    .padding(.horizontal)
                    .padding(.bottom, 20)
            }
        }
        .navigationTitle("专辑")
        .onAppear { if let a = shotAlbum { shotAlbum = nil; path.wrappedValue.append(AlbumRoute(id: a)) } }
        .searchable(text: $filter, prompt: "在专辑墙里找")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                PickMenu(title: "排序", items: [("title", "按专辑名"), ("artist", "按艺人"), ("year", "按年份"), ("added", "最近加入")],
                         current: store.sort, pick: { store.sort = $0 }) { _ in Image(systemName: "arrow.up.arrow.down") }
                    .equatable()
            }
        }
        .refreshable { await store.reloadAlbums(); await loadReady(); await loadRecent() }
        // 换了一张专辑在放、资料改过、换了播放器，就重排一次；同一张里换歌顺序不变，不用问
        .task(id: "\(store.server)|\(store.albumsRev)|\(store.state?.track?.albumId ?? 0)") { await loadRecent() }
        .task {
            if store.albums.isEmpty { await store.reloadAlbums() }
            // 卡里的歌跟着写卡变，在这页时每 5 秒看一次
            while !Task.isCancelled {
                await loadReady()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private var cardShelf: some View {
        Shelf(title: "卡里有的歌", note: "已经写在卡带里，点了马上播") {
            ForEach(ready) { t in
                Button { Task { await store.playTrack(t.id) } } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        CoverView(album: t.albumId, rev: t.cover, size: 300).frame(width: strip, height: strip)
                        Text(t.name).font(.caption.weight(.medium)).lineLimit(1)
                        Text(t.artist ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(width: strip)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { Task { await store.playTrack(t.id, single: true) } } label: { Label("只播这一首", systemImage: "1.circle") }
                    if let a = t.albumId { Button { path.wrappedValue.append(AlbumRoute(id: a)) } label: { Label("打开专辑", systemImage: "square.stack") } }
                }
            }
        }
    }

    private var recentShelf: some View {
        Shelf(title: "最近播放") {
            ForEach(recent) { a in
                NavigationLink(value: AlbumRoute(id: a.id)) { AlbumCell(album: a, sameHeight: true).frame(width: strip) }
                    .buttonStyle(.plain)
            }
        }
    }

    /// 放过的专辑，最后放的在最前，一张只出现一次。播放器一次最多给最近 500 首
    private func loadRecent() async {
        guard let api = store.api, let plays: [HistoryItem] = try? await api.get("/v1/history", ["n": "500"]) else { return }
        let known = Dictionary(store.albums.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<Int64>()
        let list: [AlbumBrief] = plays.compactMap { p in
            guard let id = p.track.albumId, seen.insert(id).inserted else { return nil }
            return known[id] ?? AlbumBrief(id: id, title: p.track.album, artist: p.track.artist, cover: p.track.cover)
        }
        if !Task.isCancelled, list != recent { recent = list }
    }

    private func loadReady() async {
        guard let api = store.api, let c: CardsPage = try? await api.get("/v1/cards") else { return }
        ready = c.ready
    }
}

/// 一排横着拉的封面，上面是标题
private struct Shelf<Content: View>: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).padding(.horizontal)
            if let n = note { Text(n).font(.caption).foregroundStyle(.secondary).padding(.horizontal) }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) { content }.padding(.horizontal)
            }
            .clearOfSideBar()
        }
        .padding(.vertical, 8)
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
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CoverView(album: album.id, rev: album.cover, size: 400)
            Text(album.name).font(.subheadline.weight(.medium)).lineLimit(lines, reservesSpace: sameHeight)
            Text([album.artist, album.year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(lines, reservesSpace: sameHeight)
        }
        .contentShape(Rectangle())
    }
}
