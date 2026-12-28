// 手机直连的经过，存成一个小文件：转盘接上、认出是什么板子、放了什么、哪里出了错。
// 出了问题可以在“手机里的歌”里拷出来发给我们；手机插到电脑上，也能从 App 的资料里直接读到。
// 只留最近的一段（两个文件，各 30 万字节以内）。

import Foundation

final class DirectLog: @unchecked Sendable {
    static let shared = DirectLog()

    private let queue = DispatchQueue(label: "miaow.direct.log")
    private let dir: URL
    private let limit = 300_000
    private var handle: FileHandle?
    private var size = 0
    private let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        return f
    }()

    private var file: URL { dir.appendingPathComponent("direct.log") }
    private var older: URL { dir.appendingPathComponent("direct.1.log") }

    private init() {
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("phone", isDirectory: true)
    }

    /// 记一行（哪个线程上叫都行）
    static func add(_ s: String) { shared.add(s) }

    /// 最近的经过，旧的在前。给“拷贝直连记录”用
    static func text() -> String { shared.text() }

    private func add(_ s: String) {
        let now = Date()
        queue.async {
            // 转盘的编号只留最后 4 位：记录是要拷出去发给别人的
            let line = s.replacingOccurrences(of: "uid=[0-9A-Fa-f]+([0-9A-Fa-f]{4})\\b", with: "uid=…$1", options: .regularExpression)
            guard let d = (self.stamp.string(from: now) + " " + line + "\n").data(using: .utf8) else { return }
            if self.handle == nil { self.open() }
            if self.size + d.count > self.limit { self.roll() }
            guard let h = self.handle else { return }
            do {
                try h.write(contentsOf: d)
                self.size += d.count
            } catch {
                try? h.close()
                self.handle = nil
            }
        }
    }

    private func text() -> String {
        queue.sync {
            try? handle?.synchronize()
            let a = (try? String(contentsOf: older, encoding: .utf8)) ?? ""
            let b = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            return a + b
        }
    }

    private func open() {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: file) else { return }
        size = Int((try? h.seekToEnd()) ?? 0)
        handle = h
    }

    private func roll() {
        try? handle?.close()
        handle = nil
        let fm = FileManager.default
        try? fm.removeItem(at: older)
        try? fm.moveItem(at: file, to: older)
        open()
    }
}
