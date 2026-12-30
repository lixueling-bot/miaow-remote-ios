// 搜索、更多（识别中心、手机里的歌、换播放器、帮助）。“分类”那一栏在 GroupsView.swift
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
                List { tools; if two.axis == nil { player; links } }.softTopEdge(two.axis == .horizontal).firstPane(two)
                if two.axis == .horizontal { List { player; links }.softTopEdge(true) }
            }
        }
        .navigationTitle("更多")
        .confirmationDialog("不连这台了？", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("换一台", role: .destructive) { store.forget() }
        }
    }

    /// 别处已经有的不再放一份：最近播放在专辑页最上面，播放队列在正在播放页
    private var tools: some View {
        Section {
            if !store.isPhone {      // 识别在电脑上做；手机直连时没有
                NavigationLink { IdentifyCenterView() } label: { Label("识别中心", systemImage: "wand.and.stars") }
            }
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
                LabeledContent("电脑", value: store.info?.host ?? store.server)      // 版本、地址在“关于 MIAOW”里
            }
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
            NavigationLink(value: AboutRoute()) { Label("关于 MIAOW", systemImage: "info.circle") }
        }
    }
}

struct AboutRoute: Hashable {}

/// 平时用不着、要查的时候才看的：版本、电脑的地址、隐私政策、开源许可
struct AboutView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        List {
            Section {
                VStack(spacing: 6) {
                    MiaowLogo(width: 70).foregroundStyle(.secondary)
                    Text("Minimal Interference, Absolute Original Wave").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            Section {
                LabeledContent("App 版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                if store.api?.isLocal == false {
                    if let b = store.info?.build { LabeledContent("播放器版本", value: b) }
                    LabeledContent("地址", value: store.server)
                }
            }
            Section {
                Link(destination: Links.privacy) { Label("隐私政策", systemImage: "hand.raised") }
                #if canImport(MiaowDirect)
                NavigationLink { LicensesView() } label: { Label("开源许可", systemImage: "doc.plaintext") }
                #endif
            }
        }
        .navigationTitle("关于 MIAOW")
        .navigationBarTitleDisplayMode(.inline)
    }
}
