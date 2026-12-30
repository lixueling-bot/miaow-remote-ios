// 搜索、更多（识别中心、最近播放、换播放器、卡带库）。“分类”那一栏在 GroupsView.swift
import SwiftUI

struct SearchView: View {
    @EnvironmentObject var store: Store
    @State private var q = ""
    @State private var page: SearchPage?
    @State private var searched = ""        // page 是在哪边搜到的（store.server）
    @State private var error: String?

    var body: some View {
        List {
            if let p = page {
                if p.artists.isEmpty && p.albums.isEmpty && p.tracks.isEmpty {
                    Text("没找到“\(p.q ?? q)”").foregroundStyle(.secondary)
                }
                if !p.artists.isEmpty {
                    Section("艺人") {
                        ForEach(p.artists) { a in
                            NavigationLink(value: GroupRoute(kind: .artist, key: a.name, name: a.name)) {
                                Text(a.name) + Text("  \(a.albums ?? 0) 张").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
                if !p.albums.isEmpty {
                    Section("专辑") {
                        ForEach(p.albums) { a in
                            NavigationLink(value: AlbumRoute(id: a.id)) {
                                HStack(spacing: 12) {
                                    CoverView(album: a.id, rev: a.cover, size: 120, corner: 3).frame(width: 44, height: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(a.name).lineLimit(1)
                                        Text([a.artist, a.year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if !p.tracks.isEmpty {
                    Section("曲目") {
                        ForEach(p.tracks) { t in
                            Button { Task { await store.playTrack(t.id) } } label: { TrackRow(track: t, showAlbum: true) }
                                .foregroundStyle(.primary)
                                .contextMenu {
                                    Button { Task { await store.playTrack(t.id, single: true) } } label: { Label("只播这一首", systemImage: "1.circle") }
                                }
                        }
                    }
                }
                // 电脑不在：它那边对得上的专辑不在墙上，最后说一句还有几张
                if let n = p.away, n > 0 { Text(verbatim: store.awayMore(n)).font(.footnote).foregroundStyle(.secondary) }
            } else if let e = error {
                NoteView(icon: "exclamationmark.triangle", text: e)
            } else {
                Text("搜艺人、专辑、曲目。中文名可以打拼音首字母，比如 zjl。").font(.callout).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("搜索")
        .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "艺人、专辑、曲目")
        // 换了边（电脑、手机直连）也重新搜：搜到的专辑号、曲目号是那一边的
        .task(id: [q, store.server]) {
            let s = q.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { page = nil; error = nil; return }
            if page != nil, searched != store.server { page = nil }       // 另一边搜到的：先收起来
            try? await Task.sleep(nanoseconds: 300_000_000)    // 打字停一下再搜
            if Task.isCancelled { return }
            guard let api = store.api else { return }
            do { page = try await api.get("/v1/search", ["q": s]); error = nil; searched = store.server }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

/// 卡带库 6 个卡位：谁在播放机上、正在写 / 擦、卡里是哪首
struct CardsView: View {
    @EnvironmentObject var store: Store
    @State private var page: CardsPage?
    @State private var error: String?

    /// 宽的时候左边卡位、右边卡里的歌；窄的时候一列到底
    var body: some View {
        GeometryReader { geo in
            let two = Panes(geo, share: geo.size.width < 640 ? 0.44 : 0.5, between: 16)
            two.layout {
                List {
                    if let p = page {
                        if !p.connected {
                            NoteView(icon: "sdcard", text: store.isPhone ? L("转盘没有接上。用 USB-C 线把转盘接到这台手机上。")
                                     : p.wanted == true ? L("卡带库没连上（播放器在等它）") : L("这台播放器现在没用卡带库"))
                        } else {
                            Section("卡位") { ForEach(p.slots) { s in SlotRow(slot: s) } }
                            if two.axis == nil { songs(p) }
                            Section {
                                if let w = p.writing, !w.isEmpty { LabeledContent("写卡", value: w) }
                                if let f = p.firmware { LabeledContent("固件", value: f) }
                            }
                        }
                    } else if let e = error {
                        NoteView(icon: "wifi.exclamationmark", text: e)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .softTopEdge(two.axis == .horizontal)
                .firstPane(two)
                if two.axis == .horizontal { List { if let p = page, p.connected { songs(p) } }.softTopEdge(true) }
            }
        }
        .navigationTitle("卡带库")
        .task {
            while !Task.isCancelled {
                if let api = store.api {
                    do { page = try await api.get("/v1/cards"); error = nil } catch { self.error = error.localizedDescription }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    @ViewBuilder private func songs(_ p: CardsPage) -> some View {
        if !p.ready.isEmpty {
            Section("卡里有的歌（点了马上播）") {
                ForEach(p.ready) { t in
                    Button { Task { await store.playTrack(t.id) } } label: { TrackRow(track: t, showAlbum: true) }.foregroundStyle(.primary)
                }
            }
        }
    }
}

struct SlotRow: View {
    let slot: Slot
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(slot.n)").font(.title3.monospacedDigit().weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)    // 圈是定死的 30 点
                .frame(width: 30, height: 30)
                .background(Circle().strokeBorder(slot.current == true ? Theme.accent : Color(white: 0.3), lineWidth: 1.5))
            VStack(alignment: .leading, spacing: 3) {
                Text(slot.track?.name ?? slot.title ?? L("卡位 \(slot.n)")).lineLimit(2).foregroundStyle(slot.track == nil && slot.title == nil ? Color.secondary : Color.primary)
                HStack(spacing: 8) {
                    Text(stateText).foregroundStyle(stateColor)
                    if let p = slot.routedTo, p == "A" || p == "B" { Text("接 \(p) 口") }
                    if slot.current == true { Text("正在放").foregroundStyle(Theme.accentText) }
                    if slot.protected == true { Image(systemName: "lock.fill") }
                }
                .font(.caption).foregroundStyle(.secondary)
                if let w = slot.writingPct { ProgressView(value: Double(w), total: 100).tint(Theme.accent) }
            }
        }
        .padding(.vertical, 2)
    }

    private var stateText: String {
        if let w = slot.writingPct { return L("写入 \(w)%") }
        if let e = slot.erasingS { return L("擦除中 \(Int(e)) 秒") }
        let s = slot.state ?? ""
        switch s.uppercased() {
        case "READY": return L("已写好")
        case "BLANK": return L("空卡")
        case "DIRTY": return L("待擦")
        case "ERASING": return L("擦除中")
        case "WRITING": return L("写入中")
        case "EMPTY": return L("没插卡")
        case "UNKNOWN": return L("状态不明")
        case "": return "—"
        default: return s
        }
    }

    private var stateColor: Color {
        if slot.writingPct != nil { return Theme.busy }      // 写卡中：紫（和电脑上卡位卡片一样）
        if slot.erasingS != nil { return Theme.warn }        // 擦卡中：黄
        return slot.state?.uppercased() == "READY" ? Theme.ok : .secondary
    }
}

enum Links {
    static let player = URL(string: "https://github.com/lixueling-bot/miaow-player/releases")!
    static let help = URL(string: "https://github.com/lixueling-bot/miaow-player/blob/main/docs/ios/support.md")!
    static let privacy = URL(string: "https://github.com/lixueling-bot/miaow-player/blob/main/docs/ios/privacy.md")!
}

struct MoreView: View {
    @EnvironmentObject var store: Store
    @State private var confirmForget = false

    /// 宽的时候左边是能点进去的，右边是这台播放器和帮助
    var body: some View {
        GeometryReader { geo in
            let two = Panes(geo, share: 0.5, between: 16)
            two.layout {
                List { tools; if two.axis == nil { player; links; logo } }.softTopEdge(two.axis == .horizontal).firstPane(two)
                if two.axis == .horizontal { List { links; player; logo }.softTopEdge(true) }
            }
        }
        .navigationTitle("更多")
        .confirmationDialog("不连这台了？", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("换一台", role: .destructive) { store.forget() }
        }
    }

    private var tools: some View {
        Section {
            if !store.isPhone || store.joined {      // 识别在电脑上做：老办法里手机直连时没有；走一面墙时哪边出声都有
                NavigationLink { IdentifyCenterView() } label: { Label("识别中心", systemImage: "wand.and.stars") }
            }
            NavigationLink { QueueView() } label: { Label("播放队列", systemImage: "list.number") }
            NavigationLink { HistoryView() } label: { Label("最近播放", systemImage: "clock") }
            if PhoneLibrary.enabled, !store.isDemo {
                NavigationLink(value: PhoneSongsRoute()) { Label("手机里的歌", systemImage: "iphone") }
            }
        }
    }

    private var player: some View {
        Section("播放器") {
            if store.isDemo {
                Text("演示模式：专辑都是编的，不会出声。装好 MIAOW 播放器后，从这里退出演示再连接。").font(.footnote).foregroundStyle(.secondary)
            } else if store.isPhone {
                Text(verbatim: PhoneMode.plugged ? L("转盘用 USB-C 线接在这台手机上，不用开电脑也能放。")
                     : L("手机自己放：没有接转盘，“手机里的歌”从手机自己出声。")).font(.footnote).foregroundStyle(.secondary)
            } else {
                LabeledContent("地址", value: store.server)
            }
            if let i = store.info, store.hasComputer {
                if let h = i.host { LabeledContent("电脑", value: h) }
                if let b = i.build { LabeledContent("播放器版本", value: b) }
            }
            NavigationLink("卡带库") { CardsView() }
            if store.isDemo {
                Button("退出演示，连接播放器") { store.forget() }
            } else if store.isPhone {
                // 线在谁手上谁放：转盘接在手机上（手机又驱动得了它）时没有“回电脑”这一项，想让电脑放就先把转盘从手机上拔下来
                if PhoneMode.plugged && !PhoneMode.refused {
                    // 插着转盘也选了“这次用手机自己的声音放”的，照实说
                    Text(verbatim: PhoneMode.localOnly ? L("现在用手机自己的声音放，在“手机里的歌”里可以改回转盘。")
                         : L("转盘接在手机上，歌就从转盘出声。想让电脑放，先把转盘从手机上拔下来。")).font(.footnote).foregroundStyle(.secondary)
                } else {
                    Button(store.computer != nil ? "回到电脑上的播放器" : "退出手机直连") { store.leavePhone() }
                }
            } else {
                Button("换一台播放器", role: .destructive) { confirmForget = true }
            }
        }
    }

    private var links: some View {
        Section {
            Link(destination: Links.help) { Label("使用帮助", systemImage: "questionmark.circle") }
            Link(destination: Links.privacy) { Label("隐私政策", systemImage: "hand.raised") }
            #if canImport(MiaowDirect)
            NavigationLink { LicensesView() } label: { Label("开源许可", systemImage: "doc.plaintext") }
            #endif
        }
    }

    private var logo: some View {
        Section {
            HStack {
                Spacer()
                VStack(spacing: 6) {
                    MiaowLogo(width: 70).foregroundStyle(.secondary)
                    Text("Minimal Interference, Absolute Original Wave").font(.caption2).foregroundStyle(.secondary)
                    Text("遥控 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .listRowBackground(Color.clear)
    }
}

struct HistoryView: View {
    @EnvironmentObject var store: Store
    @State private var items: [HistoryItem] = []
    @State private var error: String?

    var body: some View {
        List {
            if let e = error { NoteView(icon: "exclamationmark.triangle", text: e) }
            ForEach(items) { h in
                Button { Task { await store.playTrack(h.track.id) } } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        TrackRow(track: h.track, showAlbum: true)
                        Text(Date(timeIntervalSince1970: TimeInterval(h.playedAt)).formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2).foregroundStyle(.secondary).padding(.leading, 52)
                    }
                }
                .foregroundStyle(.primary)
            }
        }
        .navigationTitle("最近播放")
        .task(id: store.server) { await load() }      // 换了边（电脑、手机直连）重新取
        .refreshable { await load() }
    }

    private func load() async {
        guard let api = store.api else { return }
        do { items = try await api.get("/v1/history", ["n": "100"]); error = nil }
        catch { self.error = error.localizedDescription }
    }
}
