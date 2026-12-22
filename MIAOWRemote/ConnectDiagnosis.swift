// 连不上播放器时，查清楚到底卡在哪一步，再给一句对得上号的提示。
// 以前扫码失败一律说“找到电脑了，但连不上”，其实只是从二维码里读到了地址，手机根本没碰到电脑，
// 而且不管什么原因都先怪防火墙。现在按顺序查：
//   1. 手机自己有没有局域网地址（没连 Wi-Fi、只用蜂窝网络）
//   2. 手机和电脑是不是同一个网段（连了不同的 Wi-Fi、访客网络）
//   3. 同一个网段：问一下播放器端口，看是被拒绝（电脑在，播放器没开）、
//      被系统挡住（iPhone 没给“本地网络”权限），还是石沉大海（防火墙、酒店 Wi-Fi 隔离）
import Foundation

enum ConnectDiagnosis {
    enum Reach {
        case player(FoundPlayer)
        case refused        // 电脑回了“端口没开”：机器在，播放器没开或遥控没开
        case prohibited     // iOS 直接不让发（多半是没给本地网络权限）
        case silent         // 没有任何回应：防火墙丢包、Wi-Fi 隔离、地址已经不在了
        case notPlayer      // 有回应，但不是 MIAOW 播放器
    }

    /// 问一个地址，带上失败原因
    static func reach(_ base: URL) async -> Reach {
        var req = URLRequest(url: base.appendingPathComponent("v1/info"))
        req.timeoutInterval = 3
        do {
            let (data, resp) = try await Discovery.quick.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let info = try? API.decoder.decode(ServerInfo.self, from: data), info.api != nil
            else { return .notPlayer }
            return .player(FoundPlayer(url: base, name: info.name ?? "MIAOW", host: info.host ?? base.host ?? ""))
        } catch let e as URLError {
            switch e.code {
            case .cannotConnectToHost: return .refused
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: return .prohibited
            default: return .silent
            }
        } catch { return .silent }
    }

    static func ip(_ s: String?) -> UInt32? {
        guard let s = s else { return nil }
        let p = s.split(separator: ".").compactMap { UInt32($0) }
        guard p.count == 4, p.allSatisfy({ $0 < 256 }) else { return nil }
        return p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]
    }

    /// 地址都试过、一个都没连上之后调用。shown = 提示里怎么称呼这些地址
    static func explain(_ candidates: [URL], scanned: Bool) async -> String {
        let hosts = candidates.compactMap { $0.host }
        let list = hosts.joined(separator: ", ")
        let what = scanned ? L("二维码里电脑的地址是 \(list)，但手机连不上它。") : L("手机连不上 \(list)。")

        // 1. 手机自己在不在局域网里
        guard let (mine, mask) = Discovery.localNet() else {
            return what + L("手机现在没有连 Wi-Fi（可能在用蜂窝网络）。请把手机连到和电脑同一个 Wi-Fi，或者让电脑连这台手机的热点，再扫一次。")
        }
        let myIP = Discovery.ipString(mine)

        // 2. 同一个网段吗（只看 IPv4 地址；电脑名.local 这类没法比，当作可能同网段）
        let ips = hosts.compactMap { ip($0) }
        let sameNet = candidates.filter { u in
            guard let a = ip(u.host) else { return true }
            return a & mask == mine & mask
        }
        if !ips.isEmpty && sameNet.isEmpty {
            return what + L("手机（\(myIP)）和电脑（\(list)）不在同一个网络里，常见于连了不同的 Wi-Fi，或者一个连主网络、一个连访客网络。请让两边连同一个 Wi-Fi；也可以让电脑连这台手机的热点。")
        }

        // 3. 同一个网段：看是怎么失败的
        var results: [Reach] = []
        await withTaskGroup(of: Reach.self) { g in
            for u in sameNet { g.addTask { await reach(u) } }
            for await r in g { results.append(r) }
        }
        if results.contains(where: { if case .prohibited = $0 { return true }; return false }) {
            return what + L("iPhone 没让 MIAOW 访问局域网。请到 iPhone 的 设置 → 隐私与安全性 → 本地网络，把 MIAOW 打开，再回来重试。")
        }
        if results.contains(where: { if case .refused = $0 { return true }; return false }) {
            return what + L("电脑在网络上，但播放器没有在听：请确认电脑上的 MIAOW 播放器开着，并且 设置 → 手机遥控 是打开的。")
        }
        if results.contains(where: { if case .notPlayer = $0 { return true }; return false }) {
            return what + L("这个地址上回话的不是 MIAOW 播放器，可能电脑换了地址。请在电脑上 设置 → 手机遥控 重新扫一次二维码。")
        }
        return what + L("手机（\(myIP)）和电脑在同一个网络里，但电脑一点回应都没有。最常见的两种原因：电脑的防火墙挡住了（在电脑上 MIAOW → 设置 → 手机遥控 点“修复连接”）；或者这是酒店、机场这类把设备互相隔开的 Wi-Fi（让电脑连这台手机的热点）。")
    }
}
