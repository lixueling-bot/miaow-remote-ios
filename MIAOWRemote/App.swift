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
            // 当遥控器用：在后台不问，回到前台马上问一次。手机自己放歌（手机直连）：到了后台也接着问，
            // 歌换了锁屏上要跟着换，线拔了也要知道（没在放歌的话系统自己会把 App 停下，问不问都一样）
            if p == .active { store.start(); Task { await store.refreshState() } } else if !store.isPhone { store.stop() }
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
        // 上次没扫完的手机文件夹（扫到一半 App 被系统关了），接着扫
        if PhoneLibrary.enabled { Task { await PhoneLibrary.shared.resume(); PhoneLibrary.shared.findCovers(); PhoneLibrary.shared.readCredits() } }
        #if DEBUG
        PhoneSelfTest.runIfAsked(store)      // -phoneSelfTest http://电脑:端口（PhoneSelfTest.swift），只在调试版里
        if d.bool(forKey: "debugFolders") { Task { await PhoneLibrary.shared.debugFolders() } }     // 用线装在真机上查文件夹扫描
        #endif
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
    static let ok = hex(0x3FB27F)          // 就绪 / 成功
    static let warn = hex(0xE0B43A)        // 注意 / 待处理 / 连不上
    static let error = hex(0xD9534F)       // 出错
    static let busy = accent               // 进行中（写卡等）
    static let ready = ok
    static let card = Color(white: 0.11)
}

/// 四个大板块。卡带库不在这里：卡里存了什么，一般人不用知道，放在“更多”里
enum AppSection: Int, CaseIterable, Identifiable {
    case albums, artists, search, more
    var id: Int { rawValue }
    var title: String { [L("专辑"), L("分类"), L("搜索"), L("更多")][rawValue] }
    var icon: String { ["square.grid.2x2", "square.stack", "magnifyingglass", "ellipsis.circle"][rawValue] }

    @ViewBuilder var page: some View {
        switch self {
        case .albums: AlbumsView()
        case .artists: GroupsView()
        case .search: SearchView()
        case .more: MoreView()
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Group {
            if store.api == nil { ConnectView() } else { MainView().task { store.start() } }
        }
        .overlay(alignment: .top) {
            if let t = store.toast { ToastView(text: t).padding(.top, 8) }
        }
        .animation(.easeOut(duration: 0.2), value: store.toast)
    }
}

/// 连上以后的主界面。从最小的 iPhone 到 iPad 都是同一个标签栏，摆在哪由系统定：
/// 一般手机在底下，iPhone Duo 在侧边，iPad 在顶上、也能变成左边一栏目录。
/// 每个标签走到哪一页记在 paths 里，展开合上、转屏、拖窗口都还在原来那页。
struct MainView: View {
    @EnvironmentObject var store: Store
    @State private var tab = UserDefaults.standard.integer(forKey: "shotTab")   // 截图自检用：-shotTab 2
    @State private var paths = Array(repeating: NavigationPath(), count: AppSection.allCases.count)
    @State private var showNowPlaying = UserDefaults.standard.bool(forKey: "shotNowPlaying")
    @State private var width: CGFloat = 0
    @State private var height: CGFloat = 800

    /// 很宽的 iPad 横屏：右边常驻一栏“正在播放”，就不用播放栏了
    private var panel: Bool { width >= 1150 }

    var body: some View {
        HStack(spacing: 0) {
            tabs
            if panel {
                Divider().ignoresSafeArea()
                NowPlayingPanel().frame(width: min(400, max(320, width * 0.28)))
            }
        }
        .environment(\.windowHeight, height)
        // 量大小都用 onGeometryChange：GeometryReader + onChange 在 iPhone Duo 开合时会漏掉最后一次变化
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background {
            Color.clear.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showNowPlaying) { NowPlayingView().environmentObject(store) }
        // 电脑在出声时点了只在手机里的专辑：电脑放不了它，问一句
        // （用居中的提示框：宽屏上从下面升起来的那种会变成一个小气泡，没有“取消”，还挡着播放栏）
        .alert("这张专辑只在手机里", isPresented: Binding(get: { store.phoneOnly != nil }, set: { if !$0 { store.phoneOnly = nil } }),
               presenting: store.phoneOnly) { p in
            Button("用手机放") { store.playOnPhone(p) }
            if p.canSend { Button("存到电脑再放") { store.sendThenPlay(p) } }
            Button("取消", role: .cancel) {}
        } message: { p in
            Text(verbatim: p.canSend ? L("转盘没有接在手机上。可以用手机自己的声音放；也可以先存到电脑，存好由电脑放。")
                 : L("转盘没有接在手机上。可以用手机自己的声音放。"))
        }
        .onAppear { openWanted() }
        .onChange(of: store.albumToOpen) { _ in openWanted() }
        .onChange(of: store.isPhone) { _ in openWanted() }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PhoneSelfTest.show)) { n in show(n.object as? String ?? "") }
        #endif
    }

    /// “手机里的歌”里点的那张专辑（Store.openOnPhone）：手机已经换成自己放了，就在眼前这一栏里打开它。
    /// 从首页点的，主界面这时才刚出来，开在“专辑”那一栏
    private func openWanted() {
        guard store.isPhone, store.info != nil, let id = store.albumToOpen else { return }
        store.albumToOpen = nil
        showNowPlaying = false
        let at = tab
        #if DEBUG
        PhoneSelfTest.opened = "tab \(at) under \(paths[at].count)"       // 自检要知道开在了哪一栏、底下压着几页
        #endif
        DispatchQueue.main.async { paths[at].append(AlbumRoute(id: id)) }
    }

    #if DEBUG
    /// 自检截图用：让主界面走到某一页（"albums" / "album 12" / "groups" / "groups label" / "group composer 某某" / "songs" / "songs end" / "folder" / "folder 7" / "more" / "now"）
    private func show(_ what: String) {
        let p = what.split(separator: " ")
        showNowPlaying = false
        switch p.first.map(String.init) ?? "" {
        case "album":
            tab = AppSection.albums.rawValue
            // 先退到头再点进去：同一个号的页要是已经开着，系统会留着原来那页（连同它记着的东西），那就不是“新点开的一页”了
            paths[tab] = NavigationPath()
            if p.count > 1, let id = Int64(p[1]) {
                let at = tab
                DispatchQueue.main.async { paths[at].append(AlbumRoute(id: id)) }
            }
        case "songs", "folder":
            PhoneSelfTest.songsEnd = what == "songs end"
            tab = AppSection.more.rawValue
            var np = NavigationPath(); np.append(PhoneSongsRoute())
            if p[0] == "folder" {
                // "folder" = 第一个文件夹；"folder 7" = 编号 7 的那个
                let want = p.count > 1 ? Int64(p[1]) : PhoneLibrary.shared.folders.first?.id
                if let id = want { np.append(PhoneFolderRoute(id: id)) }
            }
            paths[tab] = np
        case "groups":
            // "groups" = 分类那一栏；"groups label" = 先换到出版社那一类
            if p.count > 1 { UserDefaults.standard.set(String(p[1]), forKey: "groupKind") }
            tab = AppSection.artists.rawValue; paths[tab] = NavigationPath()
        case "group":
            // "group composer 某某" = 点开作曲家里的某某
            tab = AppSection.artists.rawValue; paths[tab] = NavigationPath()
            if p.count > 2, let k = GroupKind(rawValue: String(p[1])) {
                let name = p[2...].joined(separator: " "), at = tab
                DispatchQueue.main.async { paths[at].append(GroupRoute(kind: k, key: name, name: name, fromList: false)) }
            }
        case "more":
            tab = AppSection.more.rawValue; paths[tab] = NavigationPath()
        case "now":
            showNowPlaying = true
        default:
            tab = AppSection.albums.rawValue; paths[tab] = NavigationPath()
        }
    }
    #endif

    @ViewBuilder private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $tab) {
                ForEach(AppSection.allCases.filter { $0 != .search }) { sec in
                    Tab(sec.title, systemImage: sec.icon, value: sec.rawValue) { stack(sec) }
                }
                Tab(AppSection.search.title, systemImage: AppSection.search.icon, value: AppSection.search.rawValue, role: .search) { stack(.search) }
            }
            .tabViewStyle(.sidebarAdaptable)
            .modifier(PlayerAccessory(on: !panel) { showNowPlaying = true })
        } else {
            TabView(selection: $tab) {
                ForEach(AppSection.allCases) { sec in
                    stack(sec).tabItem { Label(sec.title, systemImage: sec.icon) }.tag(sec.rawValue)
                }
            }
        }
    }

    private func stack(_ sec: AppSection) -> some View {
        NavigationStack(path: $paths[sec.rawValue]) { sec.page.routes() }
            .environment(\.navPath, $paths[sec.rawValue])
            .modifier(OldPlayerBar(on: !panel) { showNowPlaying = true })
    }
}

/// iOS 26 起：播放栏交给系统，和“音乐”App 的一样，跟着标签栏走
struct PlayerAccessory: ViewModifier {
    let on: Bool
    let open: () -> Void
    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: on) { MiniPlayer(open: open) }
        } else if #available(iOS 26.0, *), on {
            content.tabViewBottomAccessory { MiniPlayer(open: open) }
        } else { content }
    }
}

/// iOS 25 以前没有上面那个，自己垫在每页底下
struct OldPlayerBar: ViewModifier {
    let on: Bool
    let open: () -> Void
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                if on { MiniPlayer(open: open).padding(.vertical, 8).background(.bar) }
            }
        }
    }
}

extension View {
    /// 每个标签页的导航栈都认这几种跳转：专辑页、“分类”里一位艺人（一家出版社……）的专辑，还有“手机里的歌”和它里面的文件夹（这两页会再点进专辑页）。
    /// 会再往下点进专辑的页面只能用这种（NavigationLink(value:) 或往 navPath 里加），别用 navigationDestination(isPresented:)
    /// 或带目的页的 NavigationLink：两种混着用时，后点开的专辑会被压到上一页底下，看着像没点动
    func routes() -> some View {
        navigationDestination(for: AlbumRoute.self) { AlbumDetailView(albumId: $0.id) }
            .navigationDestination(for: GroupRoute.self) { GroupDetailView(route: $0) }
            .navigationDestination(for: PhoneSongsRoute.self) { _ in PhoneSongsView() }
            .navigationDestination(for: PhoneFolderRoute.self) { PhoneFolderView(folderId: $0.id) }
    }
}

struct AlbumRoute: Hashable { let id: Int64 }
struct PhoneSongsRoute: Hashable {}
struct PhoneFolderRoute: Hashable { let id: Int64 }

/// 当前标签页走到哪了。代码里要推进、退回页面时用
private struct NavPathKey: EnvironmentKey { static let defaultValue: Binding<NavigationPath> = .constant(NavigationPath()) }
extension EnvironmentValues {
    var navPath: Binding<NavigationPath> {
        get { self[NavPathKey.self] }
        set { self[NavPathKey.self] = newValue }
    }
}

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
    var line: CGFloat = 0.052      // 线有多粗，按宽度算
    var body: some View {
        MiaowMark()
            .stroke(style: StrokeStyle(lineWidth: width * line, lineCap: .butt, lineJoin: .miter, miterLimit: 10))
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
                // 放在 overlay 里：不是正方形的封面只会被裁掉边，不会把外框撑大
                Color.clear.overlay { Image(uiImage: img).resizable().scaledToFill() }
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
