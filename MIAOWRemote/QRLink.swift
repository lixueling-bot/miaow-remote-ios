// 扫码连接：电脑上 设置 → 手机 / 平板遥控 那一行有个二维码，扫一下就连上，不用手填地址。
// 二维码内容（播放器 QrCode.cs 生成）：miaow://connect?a=192.168.1.124:47880,10.0.0.5:47880&h=电脑名
//   a = 电脑的所有局域网地址:端口，h = 电脑名。电脑可能有好几张网卡（有线、Wi-Fi、虚拟网卡），
//   所以几个地址一起问，先回上来的那个就用它。
// 也认直接写地址的二维码（http://192.168.1.124:47880/ 或 192.168.1.124:47880）。
// iPhone 自带相机扫到 miaow:// 也会提示“在 MIAOW 中打开”，走的是同一条路（App.swift 的 onOpenURL）。
import Foundation

struct QRLink: Equatable {
    var candidates: [URL]
    var host: String?

    init?(_ raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("miaow:") {
            guard let c = URLComponents(string: s) else { return nil }
            let items = c.queryItems ?? []
            let addrs = items.filter { $0.name == "a" || $0.name == "u" }
                .flatMap { ($0.value ?? "").split(separator: ",").map(String.init) }
            candidates = Self.unique(addrs.compactMap { API.normalize($0) })
            let h = items.first { $0.name == "h" }?.value
            host = (h?.isEmpty ?? true) ? nil : h
        } else {
            guard let u = API.normalize(s), Self.looksLikeAddress(s) else { return nil }
            candidates = [u]
            host = nil
        }
        if candidates.isEmpty { return nil }
    }

    /// 普通网址二维码只认局域网地址的（别把扫到的商品码、公众号码当成播放器）
    private static func looksLikeAddress(_ s: String) -> Bool {
        guard let u = API.normalize(s), let h = u.host else { return false }
        let parts = h.split(separator: ".").compactMap { UInt32($0) }
        if parts.count == 4, parts.allSatisfy({ $0 < 256 }) {
            let a = parts[0] << 24 | parts[1] << 16 | parts[2] << 8 | parts[3]
            return Discovery.isPrivate(a) || parts[0] == 127
        }
        return h.hasSuffix(".local") || h.hasSuffix(".lan") || !h.contains(".")
    }

    private static func unique(_ l: [URL]) -> [URL] {
        var seen = Set<String>()
        return l.filter { seen.insert($0.absoluteString).inserted }
    }

    /// 几个地址同时问，先回上来的（电脑名对得上的优先）就是它
    func resolve() async -> FoundPlayer? {
        await withTaskGroup(of: FoundPlayer?.self) { g in
            for u in candidates { g.addTask { await Discovery.probe(u) } }
            var any: FoundPlayer?
            for await r in g {
                guard let f = r else { continue }
                if host == nil || f.host.caseInsensitiveCompare(host!) == .orderedSame {
                    g.cancelAll()
                    return f
                }
                if any == nil { any = f }
            }
            return any
        }
    }
}
