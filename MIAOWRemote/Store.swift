// 整个 App 共用的状态：连的是哪台播放器、正在播放什么、专辑墙。
// 前台时每秒问一次 /v1/state；状态里的 rev 变了（扫描、识别、改资料、换封面）就重拉专辑墙。
import Foundation
import SwiftUI

@MainActor
final class Store: ObservableObject {
    @Published var server: String = UserDefaults.standard.string(forKey: "server") ?? "" {
        // 换了播放器：上一台的归类字段不能留着，专辑号对不上
        didSet { if server != oldValue, tags != nil { tags = nil; tagsStamp += 1 } }
    }
    @Published private(set) var api: API?
    @Published var info: ServerInfo? {
        didSet { PhoneLibrary.shared.setComputer(api?.isLocal == false ? info?.lib : nil) }
    }
    /// 除了播放位置都在这里。每秒问一次，没变就不发通知：每发一次，开着的页面都要重画，
    /// 正打开的菜单会跟着重做，刚好点在那一下就没反应
    @Published private(set) var state: PlayerState?
    private var positionS: Double?          // 播放位置单独放，进度条自己每半秒来取
    private var stateTime = Date()
    @Published var linkError: String?         // 连不上时播放栏上显示
    @Published var albums: [AlbumBrief] = []
    @Published var albumsRev = -1
    @Published var albumsError: String?
    @Published private(set) var albumsStamp = 0     // 专辑墙每换一份加一（“分类”那一栏凭它知道该重排了）
    /// 每张专辑归类用的字段（“分类”那一栏）。nil = 这台播放器不给（1.8.0 和更早的电脑版），那一栏只有“最爱听”和“艺人”
    @Published private(set) var tags: [Int64: AlbumTags]?
    @Published private(set) var tagsStamp = 0
    @Published var sort: String = UserDefaults.standard.string(forKey: "sort") ?? "title" {
        didSet { UserDefaults.standard.set(sort, forKey: "sort"); Task { await reloadAlbums() } }
    }
    @Published var toast: String?
    /// “手机里的歌”里点了一张专辑、当时手机还不是自己在放：等换成手机放歌，主界面就打开这一张（MainView 盯着它）
    @Published var albumToOpen: Int64?

    /// 这台播放器的其他地址（/v1/info 报的全部地址 + 电脑名.local），连不上时挨个试
    private var alternates: [String] = UserDefaults.standard.stringArray(forKey: "alternates") ?? []
    private var serverHost: String? = UserDefaults.standard.string(forKey: "serverHost")
    private var fails = 0
    private var relocating = false
    private var lastRelocate = Date.distantPast
    private var lostNote: String?           // 找过一次没找到时，播放栏上一直显示这句

    // 线在谁手上谁放：连着电脑时把转盘接到手机上，自动换成手机直连；拔掉了再回到电脑
    private var switching = false
    private var linking = 0                 // 正在连一台播放器的有几处
    private var sawCable = false            // 这次手机直连期间见过转盘接着
    private var unplugged = 0               // 连着几秒没见到转盘了
    private(set) var stayRemote = false     // 线插着，但自己点了退出手机直连（或者这块转盘手机驱动不了、被送了回来）：拔掉之前不再自己切过去
    private var cameByCable = false         // 这次手机直连是插线时自动切过来的（不是自己点的）
    private var localByHand = false         // 没插转盘时自己点进来的（要手机自己出声），或者插着也选了手机自己的声音：不自动回电脑
    private var cableSeen = false           // 上一秒转盘是不是接着（只为了记一笔）
    private var hushed = false              // 这次手机直连里，电脑那边问到过了（没在放，或者请它暂停成了）：不再问
    private var hushing = false             // 正在问
    private var hushAPI: API?               // 问它用的（留着，不每点一次新开一个）
    var followsCable = true                 // 自检时先关掉，免得测到一半自己切过去

    private var poll: Task<Void, Never>?
    private var cableWatch: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    init() {
        // 上次停在手机直连：打开 App 时不接着当播放机。认得一台电脑就回它那边当遥控器，一台也不认得的回找电脑的首页；
        // 转盘要是插在手机上，下一秒自己就切回手机直连（在首页也一样，见 watchCable）。
        // 手机当播放机只有两种情形：转盘插在手机上，或者自己手动选的
        if let u = API.normalize(server), u.host == PhoneMode.url.host {
            server = computer ?? ""
            UserDefaults.standard.set(server, forKey: "server")
        }
        if let u = API.normalize(server) { api = API(base: u) }
        // 以前的版本里，转盘接在手机上时点过电脑里的专辑，取过来的歌会留在手机上。现在播放机只放手机里的歌，那些用不上了：清掉
        if PhoneLibrary.enabled { DispatchQueue.global(qos: .utility).async { PhoneLibrary.shared.clearBorrowed() } }
        watchCable()
    }

    /// 停在找电脑的首页时（没连着任何播放器，也就没有每秒问状态的那一圈）也盯着线：转盘一插到手机上就进手机直连
    private func watchCable() {
        guard PhoneMode.available, cableWatch == nil else { return }
        cableWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let s = self else { return }
                if s.api == nil { s.followCable() }
            }
        }
    }

    var connected: Bool { api != nil && info != nil }
    var isDemo: Bool { api?.isDemo == true }
    /// 手机直连：转盘接在手机上，放的是“手机里的歌”
    var isPhone: Bool { api?.isPhone == true }

    /// 进手机直连之前连着的那台电脑：退出手机直连就回到它
    private(set) var computer: String? {
        get { UserDefaults.standard.string(forKey: "computer") }
        set { UserDefaults.standard.set(newValue, forKey: "computer") }
    }

    /// 演示模式：连到手机里自带的假播放器（DemoPlayer.swift）。“更多”页里退出
    func startDemo() { Task { try? await connect(API.demoURL.absoluteString) } }

    /// 手机直连：转盘用 USB-C 线接在这台手机上，手机自己放（PhonePlayer.swift）。电脑的地址留着，回头还用
    func startPhone(byCable: Bool = false) {
        guard PhoneMode.available, !isPhone, !switching else { return }
        if let a = api, !a.isLocal { computer = server }
        // 手机当播放机，放的只是手机里的歌（添加的文件夹、从电脑下载的专辑）：不去看电脑里有什么，也不从电脑取歌。
        // 电脑的地址只留着两个用处：拔了转盘回去当它的遥控器；刚开始放的时候请它暂停（hushComputer）
        cameByCable = byCable
        hushed = false
        localByHand = !byCable && !PhoneMode.plugged
        switching = true
        sawCable = false
        unplugged = 0
        Task {
            try? await connect(PhoneMode.url.absoluteString)
            switching = false
            if !isPhone { albumToOpen = nil }       // 没换成：别留着，免得下回插线时凭空打开一张专辑
        }
    }

    /// “手机里的歌”里点了一张专辑：手机还在当遥控器（或者哪儿都没连）的话，先让手机自己放，再打开这一张。
    /// 点专辑算手动选的，所以没接转盘也留在手机这边；下次打开 App 仍然先当遥控器
    func openOnPhone(_ album: Int64) {
        guard PhoneMode.available else { return }
        albumToOpen = album
        // 手机从遥控器变成了播放机：说明白，也说怎么回去（专辑页上另有一行常在的，带“回到电脑上的播放器”）
        if computer != nil || api?.isLocal == false, !PhoneMode.plugged { say(L("现在由手机自己放，不再遥控电脑")) }
        startPhone()
    }

    /// 手机自己放着、转盘没接、又认得一台电脑：专辑页上留一行“回到电脑上的播放器”
    var canGoBack: Bool { isPhone && computer != nil && !PhoneMode.plugged }

    /// 退出手机直连：放开转盘，回到原来那台电脑（没有就回连接页）。
    /// byHand：自己点的。线还插着的话，拔掉之前不再自动切回手机直连（比如想回电脑那边再下载几张）
    func leavePhone(byHand: Bool = true) {
        guard isPhone else { return }
        DirectLog.add("leaving phone mode: " + (byHand ? "asked on a page, or the transport cannot be driven" : "no transport")
                      + (PhoneMode.plugged ? ", transport plugged in" : ", no transport plugged in"))
        albumToOpen = nil
        localByHand = false
        stayRemote = byHand && PhoneMode.plugged
        let back = computer
        stop()
        PhoneMode.leave()
        api = nil
        info = nil
        state = nil
        albums = []
        albumsRev = -1
        linkError = nil
        server = back ?? ""
        UserDefaults.standard.set(server, forKey: "server")
        if let u = API.normalize(server) {
            api = API(base: u)
            start()
        }
    }

    /// 连接页：先问 /v1/info，通了才记下来
    func connect(_ text: String) async throws {
        guard let u = API.normalize(text) else { throw APIError(message: L("地址不对，例如 192.168.1.124:47880")) }
        linking += 1                // 正连着一台播放器（点了找到的电脑、扫了码、输了地址）：这一步完了再看线
        defer { linking -= 1 }
        let a = API(base: u)
        let i: ServerInfo
        do { i = try await a.get("/v1/info", timeout: 6) } catch let e as APIError where e.unreachable {
            throw APIError(message: await ConnectDiagnosis.explain([u], scanned: false), unreachable: true)
        }
        api = a
        info = i
        server = u.absoluteString
        UserDefaults.standard.set(server, forKey: "server")
        remember(i, base: u)
        albums = []
        albumsRev = -1
        linkError = nil
        start()
    }

    /// 扫码连接（连接页的相机，或者系统相机扫到 miaow:// 打开 App）
    func connect(link: QRLink) async throws {
        guard let f = await link.resolve() else {
            throw APIError(message: await ConnectDiagnosis.explain(link.candidates, scanned: true), unreachable: true)
        }
        try await connect(f.url.absoluteString)
    }

    /// 系统相机扫码 / 点 miaow:// 链接打开 App
    func open(url: URL) {
        guard let link = QRLink(url.absoluteString) else { return }
        Task {
            do {
                try await connect(link: link)
                say(L("已连到 \(info?.host ?? link.host ?? "MIAOW")"))
            } catch {
                say(error.localizedDescription)
            }
        }
    }

    func forget() {
        stop()
        if isPhone { PhoneMode.leave() }
        computer = nil
        api = nil
        info = nil
        state = nil
        albums = []
        albumsRev = -1
        server = ""
        alternates = []
        serverHost = nil
        for k in ["server", "alternates", "serverHost"] { UserDefaults.standard.removeObject(forKey: k) }
    }

    func start() {
        guard api != nil, poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshState()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stop() {
        poll?.cancel()
        poll = nil
    }

    private func followCable() {
        guard PhoneMode.available, followsCable, !switching, linking == 0, !isDemo else { return }
        let plugged = PhoneMode.plugged
        if plugged != cableSeen {
            cableSeen = plugged
            DirectLog.add(plugged ? "cable: the transport's network is there" : "cable: the transport's network is gone")
        }
        if !plugged { stayRemote = false }
        if isPhone {
            // 手机自己出声只算手动选的：没插转盘时自己点进来，或者插着转盘打开了“这次用手机自己的声音放”。
            // 转盘一插上（又没开那个开关）就归转盘放，手动选的那一次到此为止
            if PhoneMode.localOnly { localByHand = true } else if plugged { localByHand = false }
            if plugged {
                sawCable = true
                unplugged = 0
                // 自动切过来才发现这块转盘手机驱动不了：别把人晾在一个放不了歌的页面上，回电脑那边去（一台电脑也不认得的回首页）
                if cameByCable, PhoneMode.refused {
                    if computer != nil {
                        DirectLog.add("the transport cannot be driven, back to the computer")
                        say(PhoneMode.mismatched ? L("转盘里的固件和它的板子对不上，手机放不了，已回到电脑") : L("这块转盘手机还驱动不了，已回到电脑"))
                    } else {
                        DirectLog.add("the transport cannot be driven, back to the opening page")
                        say(PhoneMode.mismatched ? L("转盘里的固件和它的板子对不上，放不了歌。请给转盘换上对应的固件") : L("这种转盘手机还不能直接驱动"))
                    }
                    leavePhone()
                }
            } else {
                unplugged += 1
                // 没有转盘时手机默认是遥控器：不是手动选的手机自己出声，就回电脑那边（一台电脑也不认得的回找电脑的首页）。
                // 刚拔线的等 5 秒（线松了一下不算），本来就没插的等 3 秒
                if !localByHand, unplugged >= (sawCable ? 5 : 3) {
                    if sawCable { say(computer != nil ? L("转盘拔掉了，回到电脑上的播放器") : L("转盘拔掉了，已退出手机直连")) }
                    leavePhone(byHand: false)
                }
            }
        } else if plugged, !stayRemote {
            say(L("转盘接到手机上了，现在放手机里的歌"))
            startPhone(byCable: true)
        }
    }

    #if DEBUG
    /// 自检用：当作线拔过又插上了（自检里的假转盘一直“插着”）
    func forgetCableChoice() { stayRemote = false }
    #endif

    func refreshState(cable: Bool = true) async {
        if cable { followCable() }
        guard let api = api else { return }
        do {
            if info == nil {
                let i: ServerInfo = try await api.get("/v1/info", timeout: 5)
                // 等回答的时候换了播放器（换到另一台电脑、手机直连、演示）：这是上一台的回答，不能记到新的这台头上
                guard self.api === api else { return }
                info = i
                remember(i, base: api.base)
            }
            let s: PlayerState = try await api.get("/v1/state", timeout: 5)
            guard self.api === api else { return }
            apply(s)
            if linkError != nil { linkError = nil }
            lostNote = nil
            fails = 0
        } catch {
            guard self.api === api else { return }      // 上一台没答上，和现在这台无关
            let note = lostNote ?? error.localizedDescription
            if !relocating, linkError != note { linkError = note }
            fails += 1
            // 连着 3 次（约 3 秒）连不上：多半是电脑换了 IP，去找它。找不到的话 30 秒后再找
            if fails >= 3, !relocating, Date().timeIntervalSince(lastRelocate) > 30 {
                Task { await relocate() }
            }
        }
    }

    /// 记下这台播放器的全部地址和电脑名
    private func remember(_ i: ServerInfo, base: URL) {
        if api?.isLocal == true { return }     // 演示、手机直连的“电脑名”别拿去找真播放器
        let port = base.port ?? API.defaultPort
        var list = (i.urls ?? []).compactMap { API.normalize($0)?.absoluteString }
        if let h = i.host, !h.isEmpty, let u = API.normalize("\(h.lowercased()).local:\(port)") { list.append(u.absoluteString) }
        list.removeAll { $0 == base.absoluteString }
        var seen = Set<String>()
        alternates = list.filter { seen.insert($0).inserted }
        UserDefaults.standard.set(alternates, forKey: "alternates")
        if let h = i.host, !h.isEmpty {
            serverHost = h
            UserDefaults.standard.set(h, forKey: "serverHost")
        }
    }

    /// 原来的地址连不上：先试记下的其他地址，再扫一遍 Wi-Fi 网段，找到原来那台（电脑名相同）就换过去
    func relocate() async {
        guard let cur = api?.base, api?.isLocal != true, !relocating else { return }
        relocating = true
        lastRelocate = Date()
        defer { relocating = false }
        linkError = L("连不上 \(cur.host ?? "MIAOW")，正在 Wi-Fi 里找它…")
        // 原地址刚好又通了就不换
        if await Discovery.probe(cur) != nil { fails = 0; linkError = nil; return }
        for s in alternates {
            guard let u = URL(string: s), u != cur, let f = await Discovery.probe(u) else { continue }
            if serverHost == nil || f.host == serverHost { await switchTo(f); return }
        }
        // 先听广播（快，也不怕电脑换了网段），没听到再挨个问
        var found = await Discovery.browse(seconds: 3)
        if !found.contains(where: { serverHost != nil && $0.host == serverHost }) {
            found += await Discovery.scan(port: cur.port ?? API.defaultPort)
        }
        let same = found.first { serverHost != nil && $0.host == serverHost }
        if let f = same ?? (found.count == 1 && serverHost == nil ? found.first : nil) {
            await switchTo(f)
        } else {
            lostNote = found.isEmpty
                ? L("Wi-Fi 里没找到播放器：在电脑上打开 MIAOW → 连接手机，照提示点一下")
                : L("原来那台播放器没找到；更多 → 换一台播放器，可以从找到的里面选")
            linkError = lostNote
        }
    }

    private func switchTo(_ f: FoundPlayer) async {
        let a = API(base: f.url)
        guard let i: ServerInfo = try? await a.get("/v1/info", timeout: 5) else { return }
        api = a
        info = i
        server = f.url.absoluteString
        UserDefaults.standard.set(server, forKey: "server")
        remember(i, base: f.url)
        fails = 0
        linkError = nil
        lostNote = nil
        say(L("播放器换了地址，已连到 \(f.url.host ?? "")"))
        await refreshState()
    }

    private func apply(_ s: PlayerState) {
        positionS = s.positionS
        stateTime = Date()
        var rest = s
        rest.positionS = nil
        if rest != state { state = rest }
        if let r = s.rev, r != albumsRev { Task { await reloadAlbums() } }
        PhoneNowPlaying.shared.update(self)
    }

    /// 播放位置：两次轮询之间按时间往前走，进度条不会一秒跳一下
    func position(at now: Date) -> Double {
        guard let s = state, let p = positionS else { return 0 }
        guard s.playing, s.preparing != true else { return p }
        return min(p + now.timeIntervalSince(stateTime), s.durationS ?? .greatestFiniteMagnitude)
    }

    private var loadingAlbums = false
    private var reloadAgain = false
    /// 正在载的时候又有人要载（换了排序方式、下拉刷新、曲库变了）：不丢掉，这次完了接着再载一次，
    /// 要载的人也等到那一次载完才回去。原来是直接回去，列表可能停在旧的排序上
    func reloadAlbums() async {
        guard api != nil else { return }
        if loadingAlbums {
            reloadAgain = true
            // 等的人自己被取消了（页面离开）就不等了：被取消的任务里 sleep 立刻返回，接着等会空转
            while loadingAlbums {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return
        }
        loadingAlbums = true
        defer { loadingAlbums = false }
        repeat {
            reloadAgain = false
            guard let api = api else { return }
            do {
                let page: AlbumsPage = try await api.get("/v1/albums", ["sort": sort], timeout: 20)
                albums = page.albums
                albumsStamp += 1
                albumsRev = page.rev ?? 0
                albumsError = nil
            } catch {
                albumsError = error.localizedDescription
            }
        } while reloadAgain
    }

    /// 取每张专辑归类用的字段。放歌不会让曲库的版本号变，所以“分类”那一栏每次露出来都来取一次
    func loadTags() async {
        guard let api = api, info != nil else { return }
        guard info?.tags == 1 else {
            if tags != nil { tags = nil; tagsStamp += 1 }
            return
        }
        let from = server
        guard let p: AlbumTagsPage = try? await api.get("/v1/albums/tags", timeout: 20), from == server else { return }
        let t = Dictionary(p.albums.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if t != tags { tags = t; tagsStamp += 1 }
    }

    func album(_ id: Int64) -> AlbumBrief? { albums.first { $0.id == id } }

    func coverURL(album: Int64, size: Int, rev: String?) -> URL? {
        api?.coverURL(album: album, size: size, rev: rev ?? self.album(album)?.cover)
    }

    func say(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: text.count > 18 ? 4_500_000_000 : 2_600_000_000)     // 长的一句多留一会儿
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    // ---------- 控制 ----------
    func control(_ path: String, _ body: [String: Any] = [:]) async {
        guard let api = api else { return }
        if isPhone, path == "/v1/play" || path == "/v1/resume" || (path == "/v1/toggle" && state?.showsPause != true) { hushComputer() }
        do {
            let r: ControlResult = try await api.post(path, body)
            if let s = r.state { apply(s) }
            if r.result == "queued_next" { say(L("正放着别的歌：已排成下一首，放完接上")) }
            // 手机直连：转盘那头是另一条线在干活，回话的这一刻它多半还没动。隔一下再看两眼，暂停、继续的按钮才跟得上手
            if isPhone {
                Task { [weak self] in
                    for ns: UInt64 in [150_000_000, 450_000_000] {
                        try? await Task.sleep(nanoseconds: ns)
                        await self?.refreshState(cable: false)
                    }
                }
            }
        } catch {
            say(error.localizedDescription)
        }
    }

    /// 同一时间只从一个地方出声：转盘接在手机上、在手机上点了放，电脑那边要是还在放，请它暂停。
    /// 问到了回答（在放、没在放都算）、暂停也请成了，这次手机直连就不再问：之后有人在电脑上又点了播放，那是他要听。
    /// 没问到（刚插上线网络正在换、电脑没开）或者暂停没请动：手机还在放的话，隔 3 秒、10 秒、30 秒自己再问；
    /// 都没问到就算了，下一次点放再来。另起一条线做，不耽误手机这边放
    private func hushComputer() {
        guard !hushed, !hushing, PhoneMode.plugged, !PhoneMode.localOnly, let c = computer, let u = API.normalize(c) else { return }
        hushing = true
        if hushAPI?.base != u { hushAPI = API(base: u) }
        guard let a = hushAPI else { hushing = false; return }
        Task { [weak self] in
            defer { self?.hushing = false }
            for wait in [0.0, 3, 10, 30] {
                if wait > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    // 手机这边已经停了、回去当遥控器了、换了电脑：不用再问
                    guard let s = self, s.isPhone, s.computer == c, s.state?.showsPause == true || s.state?.preparing == true,
                          PhoneMode.plugged, !PhoneMode.localOnly else { return }
                }
                if await self?.hushOnce(a) != false { return }
            }
        }
    }

    /// 问电脑一次，在放就请它暂停。问到了、也办成了回 true；没答应、没请动回 false
    private func hushOnce(_ a: API) async -> Bool {
        guard let s: PlayerState = try? await a.get("/v1/state", timeout: 3) else {
            DirectLog.add("the computer did not answer when asked whether it is playing")
            return false
        }
        guard s.playing else {
            hushed = true
            DirectLog.add("the computer was asked: it is not playing")
            return true
        }
        do {
            let _: ControlResult = try await a.post("/v1/pause", timeout: 5)
            hushed = true
            DirectLog.add("the computer was playing: asked it to pause")
            say(L("电脑那边已暂停"))
            return true
        } catch {
            DirectLog.add("the computer was playing and could not be paused")
            say(L("电脑那边还在放"))
            return false
        }
    }

    func playAlbum(_ id: Int64, from index: Int = 0) async { await control("/v1/play", ["album": id, "index": index]) }
    func playTrack(_ id: Int64, single: Bool = false) async { await control("/v1/play", single ? ["track": id, "single": true] : ["track": id]) }
    func toggle() async { await control("/v1/toggle") }
    func next() async { await control("/v1/next") }
    func prev() async { await control("/v1/prev") }
    func stopPlay() async { await control("/v1/stop") }
    func seek(_ s: Double) async { await control("/v1/seek", ["position_s": s]) }
    func setRepeat(_ mode: String) async { await control("/v1/repeat", ["mode": mode]) }
    func queueAlbum(_ id: Int64, on: Bool) async {
        await control("/v1/queue_album", ["album": id, "on": on])
        say(on ? L("现在这首放完，接着放这张") : L("取消了接着放"))
    }

    /// 进专辑页时告诉播放器：没在放歌的话，它会先把头两首写进卡
    func openedAlbum(_ id: Int64) async {
        guard let api = api else { return }
        let _: ControlResult? = try? await api.post("/v1/open_album", ["album": id])
    }
}

/// 轻提示（排成下一首、出错）
struct ToastView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.callout)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .padding(.horizontal, 24)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}
