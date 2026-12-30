// 在家里 Wi-Fi 里找播放器：不用播放器那边做 Bonjour，直接把手机所在网段（最多 254 个地址）
// 的 47880 端口挨个问一下 /v1/info，回得上来的就是 MIAOW 播放器。一般 3～6 秒扫完。
// 用在两处：连接页的“自动查找”；电脑换了 IP（路由器重新分配）后，App 连不上时自动找回来。
// 2026-11-30 起播放器还用 Bonjour 广播自己（_miaow._tcp，TXT a=IP:端口,…  h=电脑名，和二维码一样），
// browse() 先听广播，scan() 挨个问作补充（老版本播放器、广播被路由器挡掉时）。
import Foundation
import Darwin
import Network

struct FoundPlayer: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let host: String        // 电脑名（/v1/info 的 host），用来认“还是原来那台”
    var id: String { url.absoluteString }
}

enum Discovery {
    /// 问一下就放弃的短超时连接，扫描和试备用地址都用它
    static let quick: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 1.5
        c.timeoutIntervalForResource = 3
        c.waitsForConnectivity = false
        c.httpMaximumConnectionsPerHost = 2
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// 这个地址上是不是 MIAOW 播放器
    static func probe(_ base: URL) async -> FoundPlayer? {
        var req = URLRequest(url: base.appendingPathComponent("v1/info"))
        req.timeoutInterval = 1.5
        guard let (data, resp) = try? await quick.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let info = try? API.decoder.decode(ServerInfo.self, from: data),
              info.api != nil else { return nil }
        return FoundPlayer(url: base, name: info.name ?? "MIAOW", host: info.host ?? base.host ?? "")
    }

    /// 自检时关掉：不听广播、不扫网段，免得在真的 Wi-Fi 上碰到别的播放器。
    /// 调试版还认启动参数 -noSearch 1（自检前后照常打开 App 截连接页的图时用）
    static var searches: Bool = {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "noSearch") { return false }
        #endif
        return true
    }()

    /// 听局域网里的 Bonjour 广播（播放器自己报地址），听 seconds 秒。每找到一台就回调一次
    static func browse(seconds: Double = 4,
                       onFound: @escaping @MainActor (FoundPlayer) -> Void = { _ in }) async -> [FoundPlayer] {
        guard searches else { return [] }
        let ads = AsyncStream<String> { cont in
            let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_miaow._tcp", domain: nil), using: .tcp)
            b.browseResultsChangedHandler = { results, _ in
                for r in results {
                    guard case let .bonjour(txt) = r.metadata, let a = txt["a"], !a.isEmpty else { continue }
                    var c = URLComponents()
                    c.scheme = "miaow"; c.host = "connect"
                    c.queryItems = [URLQueryItem(name: "a", value: a), URLQueryItem(name: "h", value: txt["h"])]
                    if let s = c.string { cont.yield(s) }
                }
            }
            b.stateUpdateHandler = { st in
                switch st {
                case .failed, .cancelled: cont.finish()
                default: break
                }
            }
            cont.onTermination = { _ in b.cancel() }
            b.start(queue: .global(qos: .userInitiated))
        }
        return await withTaskGroup(of: [FoundPlayer].self) { g in
            g.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return []
            }
            g.addTask {
                var seen = Set<String>(), list: [FoundPlayer] = []
                for await s in ads {
                    guard seen.insert(s).inserted, let link = QRLink(s), let f = await link.resolve() else { continue }
                    if list.contains(where: { $0.url == f.url }) { continue }
                    list.append(f)
                    await onFound(f)
                }
                return list
            }
            var all: [FoundPlayer] = []
            if let first = await g.next() { all += first }
            g.cancelAll()
            for await l in g { all += l }
            return all
        }
    }

    /// 扫手机所在的网段。onFound 每找到一台就回调一次（连接页边扫边显示）
    static func scan(port: Int = API.defaultPort,
                     onFound: @escaping @MainActor (FoundPlayer) -> Void = { _ in }) async -> [FoundPlayer] {
        guard searches, let (addr, mask0) = localNet() else { return [] }
        // 网段太大（例如 /16）只扫自己所在的那 256 个地址
        let mask: UInt32 = (~mask0) > 1023 ? 0xFFFF_FF00 : mask0
        let net = addr & mask
        let bcast = net | ~mask
        guard bcast > net &+ 1 else { return [] }
        let hosts = (net &+ 1 ..< bcast).filter { $0 != addr }
        func url(_ h: UInt32) -> URL { URL(string: "http://\(ipString(h)):\(port)/")! }

        var found: [FoundPlayer] = []
        await withTaskGroup(of: FoundPlayer?.self) { g in
            var next = 0
            while next < min(48, hosts.count) {
                let u = url(hosts[next]); next += 1
                g.addTask { await probe(u) }
            }
            while let r = await g.next() {
                if let f = r {
                    found.append(f)
                    await onFound(f)
                }
                if next < hosts.count {
                    let u = url(hosts[next]); next += 1
                    g.addTask { await probe(u) }
                }
            }
        }
        return found
    }

    /// 手机自己的 IPv4 地址和子网掩码（主机字节序）。优先 Wi-Fi（en0）
    static func localNet() -> (UInt32, UInt32)? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var best: (UInt32, UInt32)?
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = p.pointee
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), let nm = ifa.ifa_netmask else { continue }
            let flags = Int32(truncatingIfNeeded: ifa.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let name = String(cString: ifa.ifa_name)
            // 蜂窝网络（pdp_ip*）运营商也常给 10.x 这类“私有”地址，那不是局域网，别当成 Wi-Fi
            if name.hasPrefix("pdp_ip") || name.hasPrefix("utun") || name.hasPrefix("ipsec") { continue }
            let a = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let m = nm.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            guard isPrivate(a), m != 0 else { continue }
            if name == "en0" { return (a, m) }
            if best == nil { best = (a, m) }
        }
        return best
    }

    static func isPrivate(_ a: UInt32) -> Bool {
        a >> 24 == 10 || a >> 20 == 0xAC1 || a >> 16 == 0xC0A8 || a >> 16 == 0xA9FE
    }

    static func ipString(_ a: UInt32) -> String {
        "\(a >> 24 & 255).\(a >> 16 & 255).\(a >> 8 & 255).\(a & 255)"
    }
}
