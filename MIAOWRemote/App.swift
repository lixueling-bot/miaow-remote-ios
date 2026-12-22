// MIAOW 遥控：iPhone / iPad 上管家里那台 MIAOW 播放器（Windows 电脑上的 MIAOW播放器.exe）。
// 只走家里 Wi-Fi，不配对；播放器那边要在 设置 → 手机 / 平板遥控 里打开。
import SwiftUI

@main
struct MIAOWRemoteApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { store.open(url: $0) }   // 系统相机扫到 miaow:// 二维码
                .task { ShotHooks.run(store) }
        }
        .onChange(of: phase) { p in
            // 在后台不问，回到前台马上问一次
            if p == .active { store.start(); Task { await store.refreshState() } } else { store.stop() }
        }
    }
}

/// 截图自检用的启动参数（tools/screenshots.sh），平时不起作用：
///   -shotQR miaow://…    当作扫到这个二维码（走的是和系统相机一样的路，但不会弹“在 MIAOW 中打开？”）
///   -shotLandscape YES   转成横屏（iPad 上看左边目录、右边常驻“正在播放”）
enum ShotHooks {
    @MainActor static func run(_ store: Store) {
        let d = UserDefaults.standard
        if d.bool(forKey: "shotLandscape"),
           let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
        }
        if let q = d.string(forKey: "shotQR"), let u = URL(string: q) { store.open(url: u) }
    }
}

/// MIAOW 统一色板（2026-12-04 定，和 Windows / Mac 播放器同一套）。
/// 唯一来源：miaow_player 仓库 brand/colors.json；这里只抄值，别另写近似色。
enum Theme {
    static func hex(_ v: UInt32) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: 1)
    }
    static let accent = hex(0x7C6CF0)      // 喵紫：logo 底色，按钮、进度条、选中
    static let accentText = hex(0x988BF3)  // 深底上的紫色文字（同色相提亮，读得清）
    static let ok = hex(0x3FB27F)          // 就绪 / 成功 / 在卡里
    static let warn = hex(0xE0B43A)        // 注意 / 待处理 / 连不上
    static let error = hex(0xD9534F)       // 出错
    static let busy = accent               // 进行中（写卡等）
    static let ready = ok
    static let card = Color(white: 0.11)
}

/// 五个大板块：手机上是底部标签栏，iPad / 折叠屏展开时是左边一栏目录
enum AppSection: Int, CaseIterable, Identifiable {
    case albums, artists, search, cards, more
    var id: Int { rawValue }
    var title: String { [L("专辑"), L("艺人"), L("搜索"), L("卡带库"), L("更多")][rawValue] }
    var icon: String { ["square.grid.2x2", "music.mic", "magnifyingglass", "sdcard", "ellipsis.circle"][rawValue] }

    @ViewBuilder var page: some View {
        switch self {
        case .albums: AlbumsView()
        case .artists: ArtistsView()
        case .search: SearchView()
        case .cards: CardsView()
        case .more: MoreView()
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var tab = UserDefaults.standard.integer(forKey: "shotTab")   // 截图自检用：-shotTab 2

    var body: some View {
        Group {
            if store.api == nil {
                ConnectView()
            } else if hSize == .regular {
                // 宽屏（iPad 全屏或分屏的大半边、折叠屏展开）：左边目录、右边内容
                WideRootView(tab: $tab).task { store.start() }
            } else {
                TabView(selection: $tab) {
                    ForEach(AppSection.allCases) { sec in
                        NavigationStack { sec.page.routes() }.withPlayerBar()
                            .tabItem { Label(sec.title, systemImage: sec.icon) }.tag(sec.rawValue)
                    }
                }
                .task { store.start() }
            }
        }
        .overlay(alignment: .top) {
            if let t = store.toast { ToastView(text: t).padding(.top, 8) }
        }
        .animation(.easeOut(duration: 0.2), value: store.toast)
    }
}

/// iPad 的排法：左边一栏目录，中间是内容；屏幕够宽（横屏 iPad、大尺寸 iPad）右边再常驻一栏“正在播放”，
/// 不够宽就和手机一样，底下一条播放栏，点开是全屏“正在播放”。
struct WideRootView: View {
    @EnvironmentObject var store: Store
    @Binding var tab: Int
    @State private var columns = NavigationSplitViewVisibility.automatic

    var body: some View {
        GeometryReader { geo in
            // 够宽（≥1150 点：iPad 横屏、iPad Pro 13 横屏、折叠屏展开横放）右边常驻“正在播放”
            let panel = geo.size.width >= 1150
            HStack(spacing: 0) {
                NavigationSplitView(columnVisibility: $columns) {
                    List(selection: Binding<Int?>(get: { tab }, set: { if let v = $0 { tab = v } })) {
                        ForEach(AppSection.allCases) { sec in
                            Label(sec.title, systemImage: sec.icon).tag(sec.rawValue)
                        }
                    }
                    .navigationTitle("MIAOW")
                    .toolbar {
                        ToolbarItem(placement: .principal) { MiaowLogo(width: 60).foregroundStyle(Theme.accent) }
                    }
                    .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
                } detail: {
                    let sec = AppSection(rawValue: tab) ?? .albums
                    NavigationStack { sec.page.routes() }.id(tab)
                }
                .navigationSplitViewStyle(.balanced)
                // 宽度 ≥1000 点时左边目录一直显示；窄一些（iPad 竖屏、分屏）收起来，点左上角按钮拉出
                .onAppear { columns = geo.size.width >= 1000 ? .all : .automatic }
                .onChange(of: geo.size.width) { w in columns = w >= 1000 ? .all : .automatic }
                if panel {
                    Divider().ignoresSafeArea()
                    NowPlayingPanel().frame(width: min(400, max(320, geo.size.width * 0.28)))
                }
            }
            // 没有右边那一栏时，播放栏横贯整个底部（挂在分栏外面；挂在右边内容上，iPad mini 上会不显示）
            .modifier(OptionalPlayerBar(on: !panel))
        }
    }
}

struct OptionalPlayerBar: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.withPlayerBar() } else { content }
    }
}

/// 每个页面底下都有播放栏，点一下打开“正在播放”
struct PlayerBarModifier: ViewModifier {
    @EnvironmentObject var store: Store
    @State private var showNowPlaying = UserDefaults.standard.bool(forKey: "shotNowPlaying")

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayer { showNowPlaying = true }
            }
            .fullScreenCover(isPresented: $showNowPlaying) {
                NowPlayingView().environmentObject(store)
            }
    }
}

extension View {
    func withPlayerBar() -> some View { modifier(PlayerBarModifier()) }

    /// 每个标签页的导航栈都认这两种跳转：专辑页、艺人页
    func routes() -> some View {
        navigationDestination(for: AlbumRoute.self) { AlbumDetailView(albumId: $0.id) }
            .navigationDestination(for: ArtistRoute.self) { ArtistDetailView(name: $0.name) }
    }
}

struct AlbumRoute: Hashable { let id: Int64 }
struct ArtistRoute: Hashable { let name: String }

/// M.I.A.O.W 标志：一根等粗的线，两个尖是小猫耳，中间圆滑的凹谷是模拟波形（机箱\标志\miaow_mark.svg）
struct MiaowMark: Shape {
    func path(in r: CGRect) -> Path {
        // 原图 viewBox 宽 100，线的 y 从 24 到 52
        let sx = r.width / 100, sy = r.height / 28
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * sx, y: r.minY + (y - 24) * sy) }
        var path = Path()
        path.move(to: p(0, 52))
        path.addLine(to: p(14, 52))
        path.addLine(to: p(30, 24))
        path.addLine(to: p(42, 38))
        path.addCurve(to: p(58, 38), control1: p(44.4, 40.8), control2: p(55.6, 40.8))
        path.addLine(to: p(70, 24))
        path.addLine(to: p(86, 52))
        path.addLine(to: p(100, 52))
        return path
    }
}

struct MiaowLogo: View {
    var width: CGFloat = 120
    var body: some View {
        MiaowMark()
            .stroke(style: StrokeStyle(lineWidth: width * 0.052, lineCap: .butt, lineJoin: .miter, miterLimit: 10))
            .frame(width: width, height: width * 0.28)
            .padding(.vertical, width * 0.04)
    }
}

/// 专辑封面：先给个底色占位，取到再换
struct CoverView: View {
    @EnvironmentObject var store: Store
    let album: Int64?
    let rev: String?
    var size: Int = 300
    var corner: CGFloat = 6
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner).fill(Color(white: 0.16))
            if let img = image {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                MiaowMark().stroke(Color(white: 0.3), lineWidth: 2).padding(18).aspectRatio(100.0 / 28.0, contentMode: .fit)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .task(id: key) { await load() }
    }

    private var key: String { "\(album ?? -1)|\(rev ?? "-")|\(size)" }

    private func load() async {
        guard let a = album, rev != nil, let api = store.api else { image = nil; return }
        let url = api.coverURL(album: a, size: size, rev: rev)
        if let c = CoverCache.shared.cached(url) { image = c; return }
        image = await CoverCache.shared.load(url, api: api)
    }
}

/// 识别候选的封面（本机有才有）
struct ReleaseCoverView: View {
    @EnvironmentObject var store: Store
    let release: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.16))
            if let img = image { Image(uiImage: img).resizable().scaledToFill() }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: release) {
            guard let api = store.api else { return }
            image = await CoverCache.shared.load(api.coverURL(release: release, size: 300), api: api)
        }
    }
}

/// 出错 / 空页面
struct NoteView: View {
    let icon: String
    let text: String
    var retry: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(.secondary)
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
            if let r = retry { Button("再试一次", action: r).buttonStyle(.bordered) }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}
