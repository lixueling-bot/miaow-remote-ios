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
        didSet { PhoneLibrary.shared.setComputer(isDemo || (api?.isPhone == true && !joined) ? nil : info?.lib, front: joined) }
    }
    /// 除了播放位置都在这里。每秒问一次，没变就不发通知：每发一次，开着的页面都要重画，
    /// 正打开的菜单会跟着重做，刚好点在那一下就没反应
    @Published private(set) var state: PlayerState?
    private var positionS: Double?          // 播放位置单独放，进度条自己每半秒来取
    private var stateTime = Date()
    @Published var linkError: String?         // 连不上时播放栏上显示
    @Published var albums: [AlbumBrief] = [] {
        didSet { if albums.isEmpty, !away.isEmpty { away = [] } }     // 墙清空的时候（换播放器、不连了）这一份跟着清
    }
    /// 走一面墙、电脑不在的时候：电脑里有、墙上现在没有的专辑（号是墙上的写法）。电脑在就是空的
    @Published private(set) var away: [AlbumBrief] = []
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
    private var hushing = false             // 正在问（或者没问到，等着隔几秒再问）
    private var hushTap = Date.distantPast  // 最近一次在手机上点放是什么时候：没问到的话，照它算隔多久再问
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
        if let u = API.normalize(server) {
            if u.host != API.demoURL.host, Store.oneWall, PhoneMode.available, UserDefaults.standard.bool(forKey: "joined") {
                // 上次连着的那台电脑走的是一面墙：照旧。它现在开没开，前台自己去看
                computer = server
                joined = true
                PhoneMode.set(joined: true)
                PhoneShelf.shared.set(gentle: true)
                PhoneShelf.shared.set(computer: server, others: alternates)
                api = API(base: PhoneMode.url)
            } else {
                if UserDefaults.standard.bool(forKey: "joined") { UserDefaults.standard.set(false, forKey: "joined") }
                api = API(base: u)
            }
        }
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
    /// 手机自己在放：转盘接在手机上，或者手动选了手机自己的声音
    var isPhone: Bool { api?.isPhone == true && phoneOn }

    // ---------- 一面墙 ----------
    // 直连模块在、电脑上的播放器够新（会给手机备歌，1.8.0 起）时，连上电脑以后 App 始终只问手机这边的“前台”（PhonePlayer）：
    // 专辑墙是手机里的加电脑里的，专辑号始终是同一套（电脑的是负号）；电脑出声时，前台把播放这些事原样转给电脑。
    // 换出声的地方（插上、拔掉转盘）只是 phoneOn 变一下：不换 api，墙不清，开着的专辑页、搜的字都还在。
    // 老版本的电脑、没有直连模块的包照旧直接连电脑，手机直连时再换到手机那边（下面带“老办法”字样的几处）

    /// 手机自己在放（见 isPhone）。走一面墙时只有它在变；老办法里和 api 一起变
    @Published private(set) var phoneOn = false
    /// 连着一台电脑，走的是一面墙
    @Published private(set) var joined = false
    /// “一面墙”的总开关。自检要测老办法时关掉（-oneWall NO，或者 oneWallForced）
    static var oneWall: Bool { oneWallForced ?? (UserDefaults.standard.object(forKey: "oneWall") as? Bool ?? true) }
    static var oneWallForced: Bool?
    /// 连着一台电脑（直接连着，或者走一面墙）：“更多”里写它的名字和版本
    var hasComputer: Bool { joined || (api != nil && api?.isLocal == false) }
    /// 找那台电脑说话用的（下载到手机、存到电脑这些不经过前台）。走一面墙时它在不在都给，说不通再报错
    var computerAPI: API? { joined ? PhoneShelf.shared.target : (api?.isLocal == false ? api : nil) }
    private var farOn = false               // 走一面墙时：上一秒电脑在不在（它回来了要重新问它是谁）

    /// 电脑不在的时候怎么说。手机和它在同一个网里、它不答话：电脑关了，或者电脑开着、MIAOW 没开，说“电脑上的 MIAOW 没开”
    /// （两种都对）；手机没连 Wi-Fi、和它不在一个网里，就只说连不上
    var awayUnsure: Bool {
        guard let (mine, mask) = Discovery.localNet() else { return true }
        let host = (PhoneShelf.shared.address.flatMap { URL(string: $0) } ?? API.normalize(server))?.host
        guard let ip = ConnectDiagnosis.ip(host), ip >> 24 != 127 else { return false }      // 写的是电脑名：比不了，当作在一个网里
        return ip & mask != mine & mask
    }
    /// 墙顶那一行
    var awayLine: String {
        awayUnsure ? L("连不上电脑，电脑里的 \(away.count) 张暂时不在墙上。") : L("电脑上的 MIAOW 没开，电脑里的 \(away.count) 张暂时不在墙上。")
    }
    /// 点了灰着的专辑说的那一句
    var awayTap: String { awayUnsure ? L("连不上电脑，连上了就能放") : L("电脑上的 MIAOW 没开，开了就能放") }
    /// 搜索、分类最后那一行：电脑里对得上的还有 n 张
    func awayMore(_ n: Int) -> String { awayUnsure ? L("电脑里还有 \(n) 张，连不上电脑") : L("电脑里还有 \(n) 张，电脑上的 MIAOW 没开") }

    /// 界面上开着的专辑页（开着的时候，电脑不在了也先不收墙）。每一页凭自己的号来说开了、关了，说重了也不会数错
    private var pages = Set<UUID>()
    func albumPage(_ key: UUID, open: Bool) {
        if open { pages.insert(key) } else { pages.remove(key) }
        PhoneShelf.shared.hold(!pages.isEmpty)
    }

    // ---------- 一面墙：换边的时候，刚才那首留着 ----------
    // 转盘挪到另一边（或者手动换了边），不自己响；可是刚才那首和放到的位置留着，播放栏上照样是它（停着），
    // 在新的一边点一下播放，就从那里接着放；按下一首、上一首，就接着它往下、往上放。
    // 点了别的歌、按了停止、新的一边自己放起来了，留着的就不算了

    /// 某一边正放着（或者暂停着）的那一首
    struct Heard {
        var track: Track
        var position: Double
        var duration: Double?
        var onPhone: Bool           // 是手机放的，还是电脑放的
        var live: Bool              // 现在还放着 / 暂停着；false = 已经停了（at 是停下的时候）
        var at: Date
        var home: Track? = nil      // 留到另一边以后：它在原来那一边的写法（换回去还用得上）
    }
    private var heard: Heard?               // 现在出声的这一边最近放的
    private(set) var carry: Heard?          // 换边时留下来的，等着在新的一边接着放
    private var picks = 0                   // 每点一次歌、按一次停止加一：等着跳到原来位置的那条线凭它知道该不该作罢

    /// 每次拿到真的状态记一笔
    private func note(_ s: PlayerState) {
        if let t = s.track, s.state == "playing" || s.state == "paused" {
            heard = Heard(track: t, position: s.positionS ?? 0, duration: s.durationS ?? t.durationS, onPhone: isPhone, live: true, at: Date())
        } else if heard?.live == true {
            heard?.live = false
            heard?.at = Date()
        }
    }

    /// 一首歌停下以后多久之内换边还留着它，秒。十分钟：拔了线、走到另一间屋子再插上，不止一分钟
    static var keeps: TimeInterval = 600

    /// 要换到另一边了（fromPhone：现在是手机在出声）：有没有一首该留到那一边去。
    /// 这一边刚才放的那首：还放着、暂停着，或者停下不到十分钟（转盘一拔它就停了）才留；快放完的（剩不到 5 秒）不留
    private func leftover(fromPhone: Bool) -> Heard? {
        if var c = carry {
            // 上一次留下来的还没接着放（播放栏上一直摆着它），又换边了
            if c.onPhone, !fromPhone {              // 回到手机：还是它，用手机这边的号
                if let t = c.home { c.track = t }
                return c
            }
            if !c.onPhone, fromPhone { return nil } // 回到电脑：电脑自己的状态作数
        }
        guard let h = heard, h.onPhone == fromPhone, h.live || Date().timeIntervalSince(h.at) < Store.keeps else { return nil }
        if let d = h.duration, d > 0, h.position > d - 5 { return nil }
        return h
    }

    /// 留着的那首摆到播放栏上：新的一边没在放，就显示它停在原来的位置
    private func shown(_ s: PlayerState) -> PlayerState {
        guard let c = carry else { return s }
        if s.playing || s.preparing == true { carry = nil; return s }      // 新的一边自己放起来了
        // 能不能从原来的位置接：手机这边都能；电脑用转盘放的时候只能从头放、不能拖（电脑版现在这样），用声卡放才能。
        // 接不了的就照实摆在 0:00，不摆一个点了以后做不到的位置
        let from = isPhone || s.output == "local"
        var x = s
        x.track = c.track
        x.state = "paused"
        x.positionS = from ? c.position : 0
        x.durationS = c.duration
        x.canSeek = from
        x.pending = nil
        x.nextPick = nil
        x.nextText = nil
        x.queuedAlbum = nil
        x.queueIndex = nil
        x.queueCount = nil
        return x
    }

    /// 手机 → 电脑：手机里的那首在电脑上是哪一首，问前台；电脑里没有（只在手机里的专辑）就不留
    private func carryToComputer(_ h: Heard) async {
        let mine = picks
        guard let api = api, let r: AcrossResult = try? await api.get("/v1/across", ["track": String(h.track.id)], timeout: 6),
              mine == picks, joined, !isPhone else { return }
        var c = h
        c.home = h.home ?? h.track
        c.track = r.track
        carry = c
        DirectLog.add("the transport left the phone: keeping the song at \(Int(h.position)) s for the computer")
        await refreshState(cable: false)
    }

    private var resuming = false            // 正在请新的一边接着放（等它回话的这一会儿，播放栏上还摆着留着的那首）

    /// 留着的那一首，现在该照哪一首、哪个位置接。电脑那边要是一直没停（转盘拔走以后它改用声卡接着放）：照它现在放到的地方
    private func carried(_ c: Heard) async -> (track: Int64, album: Int64?, position: Double) {
        if isPhone, !c.onPhone, let far = computerAPI, let s: PlayerState = try? await far.get("/v1/state", timeout: 3), let t = s.track,
           s.state == "playing" || s.state == "paused" {
            return (-t.id, t.albumId.map { -$0 }, s.positionS ?? c.position)
        }
        return (c.track.id, c.track.albumId, c.position)
    }

    /// 在新的一边点了播放：从原来的位置接着放留下来的那一首。
    /// step：按的是下一首（1）、上一首（-1），那就接着它往下、往上放，不去动新的一边原来排着的那些
    private func resumeCarry(step: Int = 0) async {
        guard let c = carry, let api = api, !resuming else { return }
        resuming = true
        defer { resuming = false }
        picks += 1
        let mine = picks
        let here = isPhone
        let now = await carried(c)
        guard mine == picks, joined, here == isPhone, carry != nil else { return }      // 等的时候点了别的、又换了边
        // 上一首：留着的那首已经放过开头了，就是它自己从头来
        let by = step < 0 && now.position > 3 ? 0 : step
        let position = step == 0 ? now.position : 0
        var body: [String: Any] = ["track": now.track]
        if let a = now.album { body["album"] = a }      // 手机那边凭专辑号找到这张（这首歌它可能从没见过）
        if by != 0 { body["step"] = by }
        // 手机这边：从哪一秒起放跟着这一下一起说，转盘只写一次卡、从那里写起（先放再跳的话，开头那几秒会先响出来）。
        // 才开头几秒的，从头放就是了
        if here, position > 5 { body["position_s"] = position }
        if here, by <= 0 { hushComputer() }      // 同一时间只从一个地方出声
        DirectLog.add(step == 0 ? "picking up the song kept from the other side at \(Int(position)) s" : "a song was kept from the other side: going on \(step > 0 ? "after" : "before") it")
        do {
            let r: ControlResult = try await api.post("/v1/play", body)
            guard mine == picks else { return }
            if r.result == "none" { return }        // 它是这张的最后一首，后面没有可放的：照旧摆着它
            carry = nil
            if here, by > 0 { hushComputer() }
            if let s = r.state { apply(s) }
        } catch {
            say(error.localizedDescription)         // 没接成：留着的那首还摆着，可以再点
            return
        }
        // 电脑那边：它的 /v1/play 不带位置，等它响了再跳过去（它说不能拖的时候，就是从头放）
        guard position > 5, !here else { return }
        for _ in 0..<360 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard mine == picks, joined else { return }      // 其间点了别的
            if let s = state, s.playing, s.preparing != true {
                guard s.canSeek != false else { return }
                do { let r: ControlResult = try await api.post("/v1/seek", ["position_s": position]); if let s = r.state { apply(s) } } catch {}
                return
            }
        }
    }
    private var awayRev = -1                // 走一面墙、状态问不到的时候：上次照哪一版重取的墙

    private static func joinable(_ i: ServerInfo) -> Bool {
        oneWall && PhoneMode.available && i.offline == 1 && i.lib?.isEmpty == false
    }

    private func setJoined(_ on: Bool) {
        if joined != on { joined = on }
        UserDefaults.standard.set(on, forKey: "joined")
        PhoneMode.set(joined: on)
        PhoneShelf.shared.set(gentle: on)
    }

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
        if joined {
            // 一面墙：墙和 api 都不动，只是从现在起手机自己放
            cameByCable = byCable
            hushed = false
            localByHand = !byCable && !PhoneMode.plugged
            sawCable = false
            unplugged = 0
            let keep = leftover(fromPhone: false)       // 电脑刚才放的那首：留着，点一下播放就在手机这边接着放
            PhoneMode.enter()
            phoneOn = true
            heard = nil
            carry = keep
            if let k = keep { DirectLog.add("the phone takes over: keeping the computer's song at \(Int(k.position)) s") }
            Task { await refreshState(cable: false) }
            return
        }
        // 老办法：换到手机那边
        if let a = api, !a.isLocal { computer = server }
        PhoneShelf.shared.set(computer: computer, others: alternates)       // 那台电脑还在 Wi-Fi 上的话，它的专辑也上手机的专辑墙
        cameByCable = byCable
        hushed = false
        localByHand = !byCable && !PhoneMode.plugged
        switching = true
        sawCable = false
        unplugged = 0
        Task {
            PhoneMode.enter()
            phoneOn = true
            try? await connect(PhoneMode.url.absoluteString)
            switching = false
            if api?.isPhone != true { phoneOn = false; PhoneMode.leave() }
            if !isPhone { albumToOpen = nil }       // 没换成：别留着，免得下回插线时凭空打开一张专辑
        }
    }

    /// “手机里的歌”里点了一张专辑：手机还在当遥控器（或者哪儿都没连）的话，先让手机自己放，再打开这一张。
    /// 点专辑算手动选的，所以没接转盘也留在手机这边；下次打开 App 仍然先当遥控器
    func openOnPhone(_ album: Int64) {
        guard PhoneMode.available else { return }
        albumToOpen = album
        startPhone()
    }

    /// 退出手机直连：放开转盘，回到原来那台电脑（没有就回连接页）。
    /// byHand：自己点的。线还插着的话，拔掉之前不再自动切回手机直连（比如想回电脑那边再下载几张）
    /// keep：手机刚才放的那首要不要留给电脑接着放（点了电脑里的另一张专辑才换回去的，不留）
    func leavePhone(byHand: Bool = true, keep wanted: Bool = true) {
        guard isPhone else { return }
        DirectLog.add("leaving phone mode: " + (byHand ? "asked on a page, or the transport cannot be driven" : "no transport")
                      + (PhoneMode.plugged ? ", transport plugged in" : ", no transport plugged in"))
        if joined {
            // 一面墙：墙和 api 都不动，只是手机不再自己放，回到电脑出声
            albumToOpen = nil
            localByHand = false
            stayRemote = byHand && PhoneMode.plugged
            let keep = wanted ? leftover(fromPhone: true) : nil     // 手机刚才放的那首：电脑里也有的话留着，点一下播放就在电脑那边接着放
            PhoneMode.leave()
            phoneOn = false
            heard = nil
            carry = nil
            Task {
                if let k = keep { await carryToComputer(k) }
                await refreshState(cable: false)
            }
            return
        }
        // 老办法：换回电脑那边
        PhoneShelf.shared.set(computer: nil)
        albumToOpen = nil
        localByHand = false
        stayRemote = byHand && PhoneMode.plugged
        let back = computer
        stop()
        PhoneMode.leave()
        phoneOn = false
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
        if !a.isLocal, Store.joinable(i) {
            // 一面墙：记下这台电脑，App 从此问手机这边的前台。手机要是正在自己放（转盘插着），照放不误
            let same = joined && computer == u.absoluteString
            server = u.absoluteString
            UserDefaults.standard.set(server, forKey: "server")
            computer = server
            remember(i, base: u)
            setJoined(true)
            PhoneShelf.shared.set(computer: server, others: alternates)
            if api?.isPhone != true { api = API(base: PhoneMode.url) }
            var mine = i
            mine.tags = 1           // 归类用的字段前台自己拼，总是有
            info = mine
            if !same { albums = []; albumsRev = -1 }
            linkError = nil
            lostNote = nil
            fails = 0
            start()
            return
        }
        // 老办法（老版本的电脑、没有直连模块的包），还有演示、手机自己放
        if joined {
            setJoined(false)
            if !a.isPhone {
                PhoneShelf.shared.set(computer: nil)
                if phoneOn { PhoneMode.leave(); phoneOn = false }
            }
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
        PhoneShelf.shared.set(computer: nil)
        PhoneShelf.dropSaved()
        heard = nil
        carry = nil
        if phoneOn { PhoneMode.leave(); phoneOn = false }
        setJoined(false)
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
            say(L("转盘接到手机上了，现在由手机直接放"))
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
            var again = false
            if joined {
                // 走一面墙：那台电脑刚回来（或者头一回见到它），它是谁重新问一遍（中间可能升级过）
                let on = PhoneShelf.shared.computer != nil
                if on != farOn { farOn = on; again = on }
            }
            if info == nil || again {
                let from = server
                let i: ServerInfo = try await api.get("/v1/info", timeout: 5)
                // 等回答的时候换了播放器（换到另一台电脑、手机直连、演示）：这是上一台的回答，不能记到新的这台头上
                guard self.api === api, from == server else { return }
                info = i
                if !joined {
                    remember(i, base: api.base)
                    // 电脑上的播放器升级过了，会给手机备歌了：改走一面墙
                    if !api.isLocal, Store.joinable(i) { Task { try? await connect(server) }; return }
                } else if i.lib != nil, let u = API.normalize(server) {
                    // 前台转回来的是电脑自己的回答才记（它没答上时前台只给个名字，不能拿去冲掉记下的地址）
                    remember(i, base: u)
                    // 电脑换成了老版本（不会给手机备歌了）：一面墙走不成，退回老办法直接连它
                    if !Store.joinable(i) { Task { try? await connect(server) }; return }
                }
            }
            let side = phoneOn
            let s: PlayerState = try await api.get("/v1/state", timeout: 5)
            guard self.api === api else { return }
            guard side == phoneOn else { return }       // 问的时候还是那一边出声，答回来已经换了边：这一份不算
            apply(s)
            if linkError != nil { linkError = nil }
            lostNote = nil
            fails = 0
        } catch {
            guard self.api === api else { return }      // 上一台没答上，和现在这台无关
            let note = lostNote ?? error.localizedDescription
            if joined, PhoneShelf.shared.away {
                // 走一面墙、电脑不在已经过了一分钟：墙顶那一行说过了。播放栏不再用黄字重复一遍（两句话还对不上），
                // 也不留着电脑上一回的状态；有换边留下来的那首就还摆着它
                if linkError != nil { linkError = nil }
                var idle = PlayerState()
                idle.state = "stopped"
                apply(idle)
            } else if !relocating, linkError != note { linkError = note }
            // 墙变了没有是凭状态里的版本号知道的。电脑不在，状态就问不到了，可墙还会变（电脑的专辑过一会儿要收起来，
            // 手机里的也可能添了、删了）：这时直接看版本
            if joined {
                let r = PhoneLibrary.shared.revision + PhoneShelf.shared.revision
                if r != awayRev { awayRev = r; Task { await reloadAlbums() } }
            }
            fails += 1
            // 连着 3 次（约 3 秒）连不上：多半是电脑换了 IP，去找它。找不到的话 30 秒后再找
            if fails >= 3, !relocating, Date().timeIntervalSince(lastRelocate) > 30 {
                Task { await relocate() }
            }
        }
    }

    /// 记下这台播放器的全部地址和电脑名
    private func remember(_ i: ServerInfo, base: URL) {
        if base.host == API.demoURL.host || base.host == PhoneMode.url.host { return }     // 演示、手机直连的“电脑名”别拿去找真播放器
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
        guard !relocating, !isDemo, let cur = joined ? API.normalize(server) : (api?.isLocal == true ? nil : api?.base) else { return }
        relocating = true
        lastRelocate = Date()
        defer { relocating = false }
        let quiet = joined && PhoneShelf.shared.away        // 墙顶已经说了电脑不在：悄悄找，播放栏上不说
        if !quiet { linkError = L("连不上 \(cur.host ?? "MIAOW")，正在 Wi-Fi 里找它…") }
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
            if !(joined && PhoneShelf.shared.away) { linkError = lostNote }
        }
    }

    private func switchTo(_ f: FoundPlayer) async {
        let a = API(base: f.url)
        guard let i: ServerInfo = try? await a.get("/v1/info", timeout: 5) else { return }
        if joined {
            // 一面墙：api 不动，告诉前台电脑换了地址
            server = f.url.absoluteString
            UserDefaults.standard.set(server, forKey: "server")
            computer = server
            remember(i, base: f.url)
            PhoneShelf.shared.set(computer: server, others: alternates)
            var mine = i
            mine.tags = 1
            info = mine
        } else {
            api = a
            info = i
            server = f.url.absoluteString
            UserDefaults.standard.set(server, forKey: "server")
            remember(i, base: f.url)
        }
        fails = 0
        linkError = nil
        lostNote = nil
        say(L("播放器换了地址，已连到 \(f.url.host ?? "")"))
        await refreshState()
    }

    private func apply(_ real: PlayerState) {
        var s = real
        if joined {
            note(real)
            s = shown(real)
        }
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
                if away != page.away ?? [] { away = page.away ?? [] }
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
        if joined, carry != nil {
            // 播放栏上摆着换边时留下来的那一首（停着）
            switch path {
            case "/v1/toggle", "/v1/resume":
                await resumeCarry()
                return
            case "/v1/next", "/v1/prev":
                // 接着留下来的那首往下、往上放（不是去动这一边原来排着的：那可能是很久以前放的东西）
                await resumeCarry(step: path == "/v1/next" ? 1 : -1)
                return
            case "/v1/pause":
                return
            case "/v1/seek":
                // 拖了进度条：还没放，只是改了从哪里接
                if !resuming, let p = (body["position_s"] as? NSNumber)?.doubleValue { carry?.position = p; positionS = p; stateTime = Date() }
                return
            case "/v1/play", "/v1/stop":
                carry = nil         // 点了别的：留着的不算了
            default:
                break
            }
        }
        if joined, path == "/v1/play" || path == "/v1/stop" || path == "/v1/next" || path == "/v1/prev" { picks += 1 }
        if joined, path == "/v1/stop" { heard = nil }
        if joined, path == "/v1/play", !route(body) { return }
        if isPhone, path == "/v1/play" || path == "/v1/resume" || (path == "/v1/toggle" && state?.playing != true) { hushComputer() }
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

    // ---------- 一面墙：点了放，由哪边出声 ----------
    // 转盘接在手机上：手机放，点哪张都是（电脑里的边取边放）。没接在手机上：电脑放；手机自己的声音只在手动选了以后才用。
    // 所以要拿主意的只有两种情形：电脑在出声时点了只在手机里的专辑；手动选了手机自己出声以后又点了电脑里的专辑

    /// 电脑在出声时点了只在手机里的专辑：等着问一句
    struct PhoneOnlyPick: Identifiable {
        let id = UUID()
        let album: Int64
        let title: String
        let index: Int              // 从第几首放起（从 0 起）
        let body: [String: Any]     // 点的那一下原来要说的话
        let canSend: Bool           // 这张能存到电脑（手机文件夹里的，电脑也肯收）
    }
    @Published var phoneOnly: PhoneOnlyPick?

    /// 回 false = 这一下先不放（问了一句，等回答）
    private func route(_ body: [String: Any]) -> Bool {
        let album = (body["album"] as? Int64) ?? 0, track = (body["track"] as? Int64) ?? 0
        let id = album != 0 ? album : track
        if id > 0, !isPhone {
            // 只在手机里的专辑，转盘又没接在手机上：电脑放不了它。
            // 电脑不在：只有手机能放，不用问。电脑在：问一句，用手机自己的声音放，还是存到电脑、由电脑放
            guard PhoneShelf.shared.computer != nil else { startPhone(); return true }
            let a = album != 0 ? album : track / 1000
            let p = PhoneLibrary.shared.album(a)
            phoneOnly = PhoneOnlyPick(album: a, title: p?.title ?? "", index: album != 0 ? (body["index"] as? Int ?? 0) : Int(track % 1000),
                                      body: body, canSend: p?.kind == .folder && info?.import == 1)
            return false
        }
        if id < 0, isPhone, localByHand, !PhoneMode.plugged, PhoneShelf.shared.computer != nil {
            // 手动选了手机自己出声，现在点的是电脑里的专辑：回到电脑出声（转盘没接在手机上，手机的声音只管手动选的那几张）
            leavePhone(keep: false)
        }
        return true
    }

    /// 那一问答了“用手机放”：手机自己的声音，算手动选的
    func playOnPhone(_ p: PhoneOnlyPick) {
        startPhone()
        guard isPhone else { return }
        Task { await control("/v1/play", p.body) }
    }

    /// 那一问答了“存到电脑再放”：原文件传给电脑，它收进曲库以后由它放。App 要留在前台
    func sendThenPlay(_ p: PhoneOnlyPick) {
        guard let to = computerAPI else { return }
        say(L("正在存到电脑，存好就放。请让 MIAOW 留在前台"))
        let lib = info?.lib
        Task {
            guard let there = await PhoneLibrary.shared.send(album: p.album, api: to, lib: lib) else {
                // 出了错的，原因留在“手机里的歌”那张专辑的一行上，这里也说一遍；没出错只是电脑两分钟还没收好的，请人过一会儿自己点
                let why = PhoneLibrary.shared.jobs[PhoneLibrary.sendKey(p.album)]?.error
                say(why ?? L("已经传给电脑，它还在收。过一会儿在专辑墙上点这张"))
                return
            }
            // 电脑的专辑清单马上重取一份，墙上就有这张了
            await PhoneShelf.shared.refreshNow()
            await reloadAlbums()
            guard joined, !isPhone else { say(L("已存到电脑")); return }
            await playAlbum(-there, from: p.index)
        }
    }

    /// 同一时间只从一个地方出声：转盘接在手机上、在手机上点了放，电脑那边要是还在放，请它暂停。
    /// 问到了回答（在放、没在放都算）、暂停也请成了，这次手机直连就不再问：之后有人在电脑上又点了播放，那是他要听。
    /// 头一次没问到（刚插上线网络正在换、电脑正忙）：点放以后约 3 秒、10 秒各再问一次，只在手机还在放、还在准备这一次点的歌时问，
    /// 问到就停；三次都没问到只记日志，不提示，下一次点放再来。暂停没请动：不记，下一次点放再来。另起一条线做，不耽误手机这边放
    private func hushComputer() {
        // 走一面墙时，手动选了手机自己的声音（没插转盘）也一样：同一时间只从一个地方出声
        guard !hushed, joined ? !PhoneMode.localOnly || !PhoneMode.plugged : PhoneMode.plugged && !PhoneMode.localOnly,
              let c = computer, let u = API.normalize(c) else { return }
        hushTap = Date()
        guard !hushing else { return }          // 正在问、正等着再问：那条线会照这一次点的重新算
        hushing = true
        if hushAPI?.base != u { hushAPI = API(base: u) }
        guard let a = hushAPI else { hushing = false; return }
        Task { [weak self] in
            defer { self?.hushing = false }
            var tap = Date.distantPast, tries = 0
            while let latest = self?.hushTap {
                if latest != tap { tap = latest; tries = 0 }        // 其间又点了一次放：从这一次重新算
                if tries >= 3 { return }
                if tries > 0 {
                    // 等到点放以后的第 3 秒、第 10 秒。等的时候又点了一次放：不等了，马上照那一次问
                    let until = tap.addingTimeInterval(tries == 1 ? Store.hushAgain.0 : Store.hushAgain.1)
                    while Date() < until, self?.hushTap == tap { try? await Task.sleep(nanoseconds: 200_000_000) }
                    guard let me = self, !me.hushed else { return }
                    if me.hushTap != tap { continue }
                    guard me.isPhone, me.state?.playing == true || me.state?.preparing == true else { return }
                }
                tries += 1
                guard let s: PlayerState = try? await a.get("/v1/state", timeout: 3) else {
                    DirectLog.add(tries == 1 ? "the computer did not answer when asked whether it is playing"
                                             : "the computer did not answer when asked again (try \(tries) of 3)")
                    continue
                }
                if tries > 1 { DirectLog.add("the computer answered when asked again (try \(tries) of 3)") }
                guard s.playing else { self?.hushed = true; return }
                do {
                    let _: ControlResult = try await a.post("/v1/pause", timeout: 5)
                    self?.hushed = true
                    DirectLog.add("the computer was playing: asked it to pause")
                    self?.say(L("电脑那边已暂停"))
                } catch {
                    DirectLog.add("the computer was playing and could not be paused")
                    self?.say(L("电脑那边还在放"))
                }
                return
            }
        }
    }

    /// 头一次没问到电脑在不在放：点放以后隔多久再问，秒（第二次、第三次）
    static var hushAgain: (TimeInterval, TimeInterval) = (3, 10)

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
