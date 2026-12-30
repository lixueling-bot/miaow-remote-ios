// “分类”这一栏：顶上一排选项（最爱听、艺人、作曲家、指挥家、演奏者、出版社、流派、乐器），
// 下面是这一类的名单，点进去是这一位（这一家、这一类）的专辑。“最爱听”直接是专辑墙。
// 归类在手机上做（Groups.swift）；1.8.0 和更早的电脑版不给归类用的字段，那时只有“最爱听”和“艺人”，名单问电脑要
import SwiftUI

struct GroupRoute: Hashable {
    let kind: GroupKind
    let key: String
    let name: String
    var fromList = false
}

struct GroupsView: View {
    @EnvironmentObject var store: Store
    @AppStorage("groupKind") private var kindRaw = ""
    @AppStorage("groupSort") private var sortRaw = GroupSort.name.rawValue
    @State private var kinds: [GroupKind] = [.loved, .artist]
    @State private var groups: [GroupItem] = []
    @State private var loved: [AlbumBrief] = []
    @State private var ready = false                    // 头一遍排好了没有：没排好之前顶上那排先照上次挑的摆
    @State private var oldArtists: [ArtistItem] = []    // 老版本电脑：名单是问它要来的
    @State private var oldLoved: [AlbumBrief] = []
    @State private var selected: String?
    /// 名单正被专辑页盖着，或者刚露出来、返回动画还没走完
    @State private var covered = false
    @State private var error: String?
    @State private var filter = ""
    @Environment(\.navPath) private var path
    @Environment(\.windowHeight) private var windowHeight

    /// 现在摆的是哪一类。上次挑的那类这台播放器没有（老版本电脑没有指挥家）、或者还没挑过：
    /// 听过歌就先摆“最爱听”，没有就摆艺人
    private var kind: GroupKind {
        if let k = GroupKind(rawValue: kindRaw), kinds.contains(k) || !ready { return k }
        return loved.isEmpty ? .artist : .loved
    }

    private var sort: GroupSort {
        let s = GroupSort(rawValue: sortRaw) ?? .name
        return s == .loved && store.tags == nil ? .name : s
    }

    /// 老版本的电脑不说每张专辑听过几次，就没有“最爱听的在前”这种排法
    private var sortItems: [(tag: String, name: LocalizedStringKey)] {
        var l: [(tag: String, name: LocalizedStringKey)] = [("name", "按名字")]
        if store.tags != nil { l.append(("loved", "最爱听的在前")) }
        l.append(("albums", "专辑多的在前"))
        return l
    }

    private var shown: [GroupItem] { filter.isEmpty ? groups : groups.filter { $0.name.localizedCaseInsensitiveContains(filter) } }
    private var shownLoved: [AlbumBrief] {
        filter.isEmpty ? loved : loved.filter { $0.name.localizedCaseInsensitiveContains(filter) || ($0.artist ?? "").localizedCaseInsensitiveContains(filter) }
    }
    /// 右边那栏该显示谁：选中的那位不在筛出来的里面，就显示第一位
    private var current: GroupItem? { let l = shown; return l.first { $0.key == selected } ?? l.first }

    /// 该重排的时候这一串会变：换了类、换了排法、专辑墙或者归类的字段换了一份
    private var token: String {
        "\(kindRaw)|\(sortRaw)|\(store.server)|\(store.tagsStamp)|\(store.albumsStamp)|\(store.albums.count)|\(oldArtists.count)|\(oldLoved.count)"
    }

    /// 宽的时候左边名单、右边这位的专辑；窄的时候点进去。“最爱听”不分栏，整面都是专辑墙
    var body: some View {
        GeometryReader { geo in
            let p = Panes(geo, share: 0.38), wide = p.axis == .horizontal, low = wide && windowHeight < 520
            let split = wide && kind != .loved
            p.layout {
                page(wide: split).softTopEdge(wide).cutTop(low)
                    .frame(width: split ? p.first : nil).frame(maxWidth: split ? nil : .infinity)
                if split {
                    Group { if let g = current { GroupAlbumsGrid(kind: kind, key: g.key).id("\(kind.rawValue)|\(g.key)") } else { Color.clear } }
                        .softTopEdge(true).cutTop(low)
                        .overlay(alignment: .leading) { if p.gap == 0 { Rectangle().fill(Color(uiColor: .separator)).frame(width: 0.5).ignoresSafeArea(edges: .bottom) } }
                }
            }
            .onChange(of: split) { two in
                // 盖着时合上的，要等返回露出来才量到变窄；那时再补一页会和返回动画打架，路径里多出一页，所以停在名单就好
                if !two, kind != .loved, !covered, let g = groups.first(where: { $0.key == selected }), path.wrappedValue.isEmpty {
                    path.wrappedValue.append(GroupRoute(kind: kind, key: g.key, name: g.name, fromList: true))
                }
            }
        }
        .onDisappear { covered = true }
        .task(id: path.wrappedValue.isEmpty) {
            guard path.wrappedValue.isEmpty else { covered = true; return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { covered = false }
        }
        .navigationTitle("分类")
        .searchable(text: $filter, prompt: Text(L("在“\(kind.title)”里找")))
        .toolbar {
            if kind != .loved {
                ToolbarItem(placement: .primaryAction) {
                    PickMenu(title: "排序", items: sortItems, current: sort.rawValue, pick: { sortRaw = $0 }) { _ in Image(systemName: "arrow.up.arrow.down") }
                        .equatable()
                        .id(store.tags == nil)
                }
            }
        }
        // 放歌不会让曲库的版本号变，所以听过几次要每次进这一栏时重取；换了一张专辑在放也重取
        .task(id: "\(store.server)|\(store.albumsRev)|\(store.info?.tags ?? 0)|\(store.state?.track?.albumId ?? 0)") { await load() }
        .task(id: token) { await rebuild() }
    }

    /// 顶上那一排。往上滚时钉在标题底下
    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(kinds) { k in
                        let on = k == kind
                        Button { kindRaw = k.rawValue; selected = nil } label: {
                            Text(k.title).font(.subheadline.weight(on ? .semibold : .regular))
                                .padding(.horizontal, 16).padding(.vertical, 7)
                                .foregroundStyle(on ? Color.white : Color.primary)
                                .background(Capsule().fill(on ? Theme.accent : Color(uiColor: .secondarySystemFill)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .id(k)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .onAppear { proxy.scrollTo(kind, anchor: .center) }
            .onChange(of: kind) { k in withAnimation { proxy.scrollTo(k, anchor: .center) } }
        }
        .background(Color(uiColor: .systemBackground))
    }

    private func page(wide: Bool) -> some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    if kind == .loved { lovedWall } else { names(wide: wide) }
                } header: { if kinds.count > 1 { chips } }
            }
        }
        .refreshable { await load() }
    }

    @ViewBuilder private var lovedWall: some View {
        let l = shownLoved
        if l.isEmpty {
            if let e = error, loved.isEmpty { NoteView(icon: "wifi.exclamationmark", text: e) { Task { await load() } } }
            else if loved.isEmpty, ready { NoteView(icon: "heart", text: L("还没有放过歌。放过的专辑会按听的次数排在这里。")) }
        } else {
            AlbumWall(albums: l).padding(.horizontal).padding(.top, 8).padding(.bottom, 20)
        }
    }

    @ViewBuilder private func names(wide: Bool) -> some View {
        let now = current?.key, l = shown
        if groups.isEmpty, let e = error {
            NoteView(icon: "wifi.exclamationmark", text: e) { Task { await load() } }
        }
        ForEach(l) { g in
            let on = wide && g.key == now
            Button {
                selected = g.key
                if !wide { path.wrappedValue.append(GroupRoute(kind: kind, key: g.key, name: g.name, fromList: true)) }
            } label: {
                HStack(spacing: 12) {
                    // 头像：它第一张有封面的专辑的封面（g.cover 总有一个号；那张专辑没有封面，就是它的专辑都没有封面）
                    if let rev = g.cover.flatMap({ store.album($0)?.cover }), !rev.isEmpty {
                        CoverView(album: g.cover, rev: rev, size: 120, corner: kind.isPeople ? 22 : 6).frame(width: 44, height: 44)
                    } else {
                        // 它的专辑都没有封面：空着一块不好看，放名字的头一个字
                        RoundedRectangle(cornerRadius: kind.isPeople ? 22 : 6, style: .continuous).fill(Color(white: 0.16))
                            .overlay {
                                Text(verbatim: g.name.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "")
                                    .font(.system(size: 19, weight: .semibold, design: .rounded)).foregroundStyle(Color(white: 0.6))
                            }
                            .frame(width: 44, height: 44)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(g.name).lineLimit(1)
                        Group {
                            if sort == .loved, g.plays > 0 { Text("\(g.count) 张专辑 · 听过 \(g.plays) 次") }
                            else { Text("\(g.count) 张专辑 · \(g.tracks) 首") }
                        }
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if !wide { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
                }
                .padding(.vertical, 8).padding(.leading, 16).padding(.trailing, wide ? 12 : 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background { if on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent.opacity(0.28)).padding(.horizontal, 6) } }
            if !wide, g.key != l.last?.key { Divider().padding(.leading, 72) }
        }
    }

    private func load() async {
        await store.loadTags()
        guard store.tags == nil, let api = store.api, store.info != nil else {
            if store.tags != nil { oldArtists = []; oldLoved = []; error = nil }
            return
        }
        // 老版本的电脑：艺人名单问它要；“最爱听”用它专辑墙的“最常播放”排法，取前 60 张
        do { let p: ArtistsPage = try await api.get("/v1/artists"); oldArtists = p.artists; error = nil }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        if let p: AlbumsPage = try? await api.get("/v1/albums", ["sort": "plays", "limit": "60"]), p.sort == "plays" { oldLoved = p.albums }
        else if !Task.isCancelled { oldLoved = [] }
    }

    private func rebuild() async {
        if let t = store.tags {
            let albums = store.albums
            kinds = Groups.kinds(albums: albums, tags: t)
            loved = Groups.loved(albums: albums, tags: t)
            ready = true
            let k = kind, s = sort
            // 几千个中文名头一回排要换成拼音，不在主线程上做
            var l: [GroupItem] = []
            if k != .loved { l = await Task.detached { Groups.sorted(Groups.make(k, albums: albums, tags: t), k, by: s) }.value }
            if !Task.isCancelled { groups = l }
        } else {
            kinds = oldLoved.isEmpty ? [.artist] : [.loved, .artist]
            loved = oldLoved
            ready = store.info != nil
            let l = oldArtists.map { GroupItem(key: $0.name, name: $0.name, count: $0.albums ?? 0, tracks: $0.tracks ?? 0, plays: 0, last: 0, cover: $0.coverAlbum) }
            groups = kind == .loved ? [] : sort == .albums ? Groups.sorted(l, .artist, by: .albums) : l     // 按名字：电脑已经排好了
        }
    }
}

struct GroupDetailView: View {
    @Environment(\.navPath) private var path
    let route: GroupRoute

    var body: some View {
        GroupAlbumsGrid(kind: route.kind, key: route.key).navigationTitle(route.name)
            .background {
                // 从名单点进来的：展开变宽时退回去，名单和专辑两栏都摆出来。
                // 名单这时在底下，不会重新排版，所以由这一页自己看够不够宽
                if route.fromList {
                    GeometryReader { g in
                        let wide = Panes(g).axis == .horizontal
                        Color.clear.onAppear { if wide { backToPanes() } }.onChange(of: wide) { if $0 { backToPanes() } }
                    }
                }
            }
    }

    private func backToPanes() {
        Task { @MainActor in
            guard path.wrappedValue.count == 1 else { return }    // 上面还盖着专辑页就别动
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { path.wrappedValue.removeLast() }
        }
    }
}

/// 一位艺人（一家出版社、一个流派……）的专辑墙，顺序和“专辑”那一栏现在的排法一样
struct GroupAlbumsGrid: View {
    @EnvironmentObject var store: Store
    let kind: GroupKind
    let key: String
    @State private var asked: [AlbumBrief] = []     // 问播放器要来的
    @State private var error: String?

    var body: some View {
        let local = store.tags.map { Groups.albums(kind, key: key, albums: store.albums, tags: $0) } ?? []
        let albums = local.isEmpty ? asked : local
        // 电脑不在：这一位（这一家、这一类）在电脑里的专辑不在墙上，最后说一句还有几张
        let more = store.joined ? (store.tags.map { Groups.albums(kind, key: key, albums: store.away, tags: $0).count } ?? 0) : 0
        ScrollView {
            if let e = error, albums.isEmpty { NoteView(icon: "exclamationmark.triangle", text: e) }
            AlbumWall(albums: albums).padding()
            if more > 0 {
                Text(verbatim: store.awayMore(more)).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal).padding(.bottom, 20)
            }
        }
        // 手机上归不出来的艺人（归类的字段还没取、老版本的电脑、专辑页上写的名字和名单里归并后的不一样）问播放器要。
        // 换了边（电脑、手机直连）专辑号就不一样了：按现在这一边重新取，旧的不留
        .task(id: "\(store.server)|\(local.isEmpty)") {
            guard local.isEmpty, kind == .artist, let api = store.api else { asked = []; return }
            if !asked.isEmpty { asked = [] }
            do { let p: ArtistAlbums = try await api.get("/v1/artist", ["name": key]); asked = p.albums; error = nil }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
