// 手机里的一首歌 → 转盘要的声音：44.1 kHz / 16 位 / 立体声的 PCM。
// 第一次用到时把整首解出来放进缓存文件，之后要哪一段就从文件里读哪一段：写卡时要一段一段地取，位置得一帧不差。
//   下载的（电脑处理好的 FLAC）：解出来和电脑写进卡里的那份逐字节相同，解完用电脑给的 SHA 核对
//   手机文件夹里的：44.1 kHz / 16 位的原样；别的采样率、位数用我们自己的转换（和电脑版写卡用的是同一套算法，
//   同一首歌转出来逐个采样相同）。系统只管把文件读成数，不让它转：2026-12-27 真手机上系统的转换器把 24 位的歌转成了噪音
import AVFoundation
import CryptoKit
import Foundation
#if canImport(MiaowDirect)
import MiaowDirect
#endif

final class PhonePCM {
    static let shared = PhonePCM()

    struct Source {
        var url: URL
        var frames: Int         // 应该有多少帧
        var sha: String?        // 有就核对
        var bits: Int?          // 原文件每个采样多少位（知道的话）
        /// 只要文件里的一段（一整张专辑存成一个文件、照 CUE 切出来的一首）：从哪里到哪里，单位 1/75 秒；end 没有 = 到结尾
        var cut: (start: Int, end: Int?)? = nil
        var prepare: (() throws -> Void)? = nil     // 真要解的时候先做的事（文件还在云上的话先取下来）
    }

    /// 管 handles、gates、腾地方、从解好的文件里读一段：都是一下就完的事
    private let lock = NSLock()
    /// 每首歌一把锁：同一首只解一次。一首正在解（高采样率的长歌可能十几秒）只占着它自己的这把，
    /// 别的已经解好的歌照常读：手机自己出声时，下一首在解，正在放的这首不能因此断
    private var gates: [String: NSLock] = [:]
    /// 每首歌这会儿有几处在等它（正在解它的那一处也算）。拿着 lock 动
    private var waiting: [String: Int] = [:]
    /// 没人要了、解到一半该停下的那几首（见 drop）。拿着 lock 动
    private var unwanted = Set<String>()
    #if DEBUG
    /// 自检用：让解歌慢下来，一秒的声音要解这么多秒（真手机上高采样率的长歌要解好几秒，模拟器里一下就完）
    static var debugSlow = 0.0
    /// 自检用：解到一半因为没人要而停下的一共几回
    private var stopped = 0
    var debugStopped: Int { lock.lock(); defer { lock.unlock() }; return stopped }
    #endif
    private let dir: URL
    private var handles: [String: FileHandle] = [:]
    /// 缓存最多占这么多，超了先删最久没用的
    private let limit: Int64 = 3 << 30

    init() {
        // “pcm2”：1.1.0 (155) 以前的版本在真手机上把 24 位的歌解成了噪音，那些都存在 “pcm” 里，整个删掉，全部重新解
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("pcm", isDirectory: true))
        dir = caches.appendingPathComponent("pcm2", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 上次解到一半就被关掉留下的半截文件：这会儿不可能有谁正在解，都删掉
        for u in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "part" {
            try? FileManager.default.removeItem(at: u)
        }
    }

    private func name(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".pcm"
    }

    /// 这首解好的那份在不在（在的话，原文件就算被系统收回云上了也照样能放）
    func has(_ key: String, frames: Int) -> Bool {
        let file = dir.appendingPathComponent(name(key))
        return Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1) == Int64(frames) * 4
    }

    /// 从第 frame 帧起的 count 帧（每帧 4 字节：左右各 16 位，低字节在前）。
    /// 第一次读一首歌要把整首解出来，这段时间只占着这首歌自己的锁（见 gates）
    func read(key: String, source: () throws -> Source, from frame: Int, count: Int) throws -> [UInt8] {
        lock.lock()
        waiting[key, default: 0] += 1
        unwanted.remove(key)                // 又有人要这首了：正在解的那一处接着解完
        lock.unlock()
        defer {
            lock.lock()
            if let n = waiting[key] { waiting[key] = n > 1 ? n - 1 : nil }
            lock.unlock()
        }
        let gate = self.gate(key)
        gate.lock()
        defer { gate.unlock() }
        try ready(key, source)
        lock.lock()
        defer { lock.unlock() }
        let h = try handle(key)
        try h.seek(toOffset: UInt64(max(0, frame)) * 4)
        var out = [UInt8](try h.read(upToCount: count * 4) ?? Data())
        if out.count < count * 4 { out.append(contentsOf: [UInt8](repeating: 0, count: count * 4 - out.count)) }
        return out
    }

    /// 这首不要了（人改点了别的歌）：它要是正在解、又只有那一处在等它，解到下一块就停下，半截的不留。
    /// 手机只有两个快的核，不要的那首接着解，现在要的这首就解得慢。别处也在等它（比如它正好是提前读的下一首）就不停；
    /// 停下以后再有人要它，从头重新解
    func drop(_ key: String) {
        lock.lock()
        defer { lock.unlock() }
        if waiting[key] == 1 { unwanted.insert(key) }
    }

    private func gate(_ key: String) -> NSLock {
        lock.lock()
        defer { lock.unlock() }
        if let g = gates[key] { return g }
        let g = NSLock()
        gates[key] = g
        return g
    }

    /// 这首解好的那份要是不在，现在解出来。拿着这首歌自己的锁叫，不拿 lock：解一首可能要十几秒
    private func ready(_ key: String, _ source: () throws -> Source) throws {
        lock.lock()
        let opened = handles[key] != nil
        lock.unlock()
        if opened { return }
        let file = dir.appendingPathComponent(name(key))
        let s = try source()
        let have = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1)
        if have != Int64(s.frames) * 4 {
            lock.lock()
            trim(keeping: Int64(s.frames) * 4)
            lock.unlock()
            let started = Date()
            try s.prepare?()
            let fetched = Date()
            do {
                try PhonePCM.decode(s, to: file) { [self] in
                    lock.lock()
                    defer { lock.unlock() }
                    return unwanted.contains(key)
                }
            } catch PhonePCMError.dropped {
                DirectLog.add(String(format: "song dropped %.1f s into getting it ready: another one was chosen", Date().timeIntervalSince(started)))
                #if DEBUG
                lock.lock()
                stopped += 1
                lock.unlock()
                #endif
                throw PhonePCMError.dropped
            }
            // 记下解这首花了多久：真手机上转换要几秒，只有从这里看得到
            DirectLog.add(String(format: "song ready: %.0f s of sound took %.1f s (%.1f s of them waiting for the file)",
                                 Double(s.frames) / 44100, Date().timeIntervalSince(started), fetched.timeIntervalSince(started)))
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    /// 打开解好的那份。拿着 lock 叫
    private func handle(_ key: String) throws -> FileHandle {
        if let h = handles[key] { return h }
        let h = try FileHandle(forReadingFrom: dir.appendingPathComponent(name(key)))
        if handles.count > 8 {            // 开着的文件别攒太多
            for (_, old) in handles { try? old.close() }
            handles = [:]
        }
        handles[key] = h
        return h
    }

    #if DEBUG
    /// 自检用：把这首解好的那份丢掉，下次读就得重新解（文件要是被收回云上了，就得先取回来）
    func forget(_ key: String) {
        let gate = self.gate(key)
        gate.lock()
        defer { gate.unlock() }
        lock.lock()
        defer { lock.unlock() }
        try? handles[key]?.close()
        handles[key] = nil
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(name(key)))
    }
    #endif

    /// 腾地方：缓存加上新的这首超过上限时，从最久没用的删起。拿着 lock 叫
    private func trim(keeping need: Int64) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        var files = list.map { u -> (URL, Int64, Date) in
            let v = try? u.resourceValues(forKeys: Set(keys))
            return (u, Int64(v?.fileSize ?? 0), v?.contentModificationDate ?? .distantPast)
        }
        var total = files.reduce(0) { $0 + $1.1 } + need
        files.sort { $0.2 < $1.2 }
        // 别的歌这会儿正在解的那份（.part）算进占的地方，但不删
        for f in files where total > limit && f.0.pathExtension != "part" {
            for (_, h) in handles { try? h.close() }
            handles = [:]
            try? FileManager.default.removeItem(at: f.0)
            total -= f.1
        }
    }

    #if DEBUG
    /// 调试用：解好的那份（read 给出来的 16 位立体声）和原文件再对一遍，说出结果。
    /// 原文件是 44.1 kHz 的逐个采样比（前两分钟），别的采样率比响度和波形的轮廓
    static func audit(_ url: URL, frames: Int, read: (_ from: Int, _ count: Int) throws -> [UInt8]) -> String {
        guard let f = try? AVAudioFile(forReading: url), let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 32768) else { return "cannot open the file again" }
        let rate = f.processingFormat.sampleRate, ch = Int(f.processingFormat.channelCount)
        var before = Outline(rate: rate), after = Outline(rate: 44100)
        var worst = 0.0, at = -1, pos = 0
        let limit = Int(rate * 120)
        while f.framePosition < f.length, pos < limit, (try? f.read(into: buf)) != nil, buf.frameLength > 0, let p = buf.floatChannelData {
            let n = Int(buf.frameLength)
            before.add(p[0], p[ch == 1 ? 0 : 1], n)
            if rate == 44100, let d = try? read(pos, n), d.count == n * 4 {
                for i in 0..<n {
                    let l = Double(Int16(bitPattern: UInt16(d[4 * i]) | UInt16(d[4 * i + 1]) << 8)), r = Double(Int16(bitPattern: UInt16(d[4 * i + 2]) | UInt16(d[4 * i + 3]) << 8))
                    let e = max(abs(l - Double(p[0][i]) * 32768), abs(r - Double(p[ch == 1 ? 0 : 1][i]) * 32768))
                    if e > worst { worst = e; at = pos + i }
                }
            }
            pos += n
        }
        let got = min(frames, Int(Double(pos) * 44100 / rate))
        var done = 0
        while done < got {
            let n = min(32768, got - done)
            guard let d = try? read(done, n), d.count == n * 4 else { return "cannot read the decoded audio back" }
            var l = [Float](repeating: 0, count: n), r = [Float](repeating: 0, count: n)
            for i in 0..<n {
                l[i] = Float(Int16(bitPattern: UInt16(d[4 * i]) | UInt16(d[4 * i + 1]) << 8)) / 32768
                r[i] = Float(Int16(bitPattern: UInt16(d[4 * i + 2]) | UInt16(d[4 * i + 3]) << 8)) / 32768
            }
            l.withUnsafeBufferPointer { a in r.withUnsafeBufferPointer { b in after.add(a.baseAddress!, b.baseAddress!, n) } }
            done += n
        }
        let m = Outline.compare(before, after)
        var out = String(format: "%@ level %+.2f dB, match %.3f / %.3f", m.ok ? "SAME SOUND" : "NOT THE SAME SOUND", m.level, m.left, m.right)
        if rate == 44100 { out += String(format: ", largest difference %.2f of a 16-bit step (frame %d)%@", worst, at, worst <= 1.5 ? "" : " TOO LARGE") }
        return out
    }
    #endif

    /// 原文件是多少位的整数（无损的）。浮点的、有损压缩的、看不出来的是 0
    private static func integerBits(_ f: AVAudioFile) -> Int {
        let d = f.fileFormat.streamDescription.pointee
        switch d.mFormatID {
        case kAudioFormatLinearPCM:
            return d.mFormatFlags & kAudioFormatFlagIsFloat != 0 ? 0 : Int(d.mBitsPerChannel)
        case kAudioFormatAppleLossless, kAudioFormatFLAC:
            return [1: 16, 2: 20, 3: 24, 4: 32][d.mFormatFlags] ?? 0       // 这两种把原来的位数记在标志里
        default:
            return 0
        }
    }

    /// 整首解成 PCM 写到 file。帧数对不上、SHA 对不上都算失败，不留半截文件。
    /// stop：每写一块之前问一次，答“是”（这首没人要了）就停下，报 dropped
    private static func decode(_ s: Source, to file: URL, stop: @escaping () -> Bool) throws {
        let tmp = file.appendingPathExtension("part")
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let out = try FileHandle(forWritingTo: tmp)
        var hash = SHA256()
        var written = 0
        var ok = false
        defer {
            try? out.close()
            if !ok { try? FileManager.default.removeItem(at: tmp) }
        }
        func put(_ d: Data) throws {
            if stop() { throw PhonePCMError.dropped }
            let room = (s.frames - written) * 4
            let part = d.count > room ? d.prefix(room) : d
            if part.isEmpty { return }
            #if DEBUG
            if PhonePCM.debugSlow > 0 { Thread.sleep(forTimeInterval: Double(part.count / 4) / 44100 * PhonePCM.debugSlow) }
            #endif
            hash.update(data: part)
            try out.write(contentsOf: part)
            written += part.count / 4
        }

        #if canImport(MiaowDirect)
        /// 别的位数、采样率的声音：一块一块的浮点数送进来（give），换采样率、抖动、取整、限幅全用我们自己的转换，
        /// 和电脑版写卡的算法一样、结果逐个采样相同。转完还要和原来的声音对一遍（响度、波形的轮廓），对不上就不放
        /// 只转文件里的一段时（part：照 CUE 切出来的一首）：送进来的比这一段前后各多一点（换采样率的滤波器要用），
        /// 转出来的开头 part.skip 帧不是这一段的，丢掉；对声音时也只拿这一段自己的那部分去对
        func convert(rate: Double, bits: Int, sixteen: Bool, part: (lead: Int, body: Int, skip: Int)? = nil,
                     _ pull: ((UnsafePointer<Float>, UnsafePointer<Float>, Int) throws -> Void) throws -> Void) throws {
            let conv = Convert441(rate: Int(rate), sixteen: sixteen)
            var before = Outline(rate: rate), after = Outline(rate: 44100)
            var drop = part?.skip ?? 0
            var fed = 0
            func take(_ pcm: [Int16]) throws {
                let d = min(drop, pcm.count / 2)
                drop -= d
                let n = min(pcm.count / 2 - d, s.frames - written)
                if n <= 0 { return }
                try pcm.withUnsafeBufferPointer { p in
                    let mine = UnsafeBufferPointer(rebasing: p[(d * 2)..<((d + n) * 2)])
                    after.add(interleaved: mine.baseAddress!, n)
                    try put(Data(buffer: mine))
                }
            }
            try pull { l, r, n in
                if let p = part {
                    let a = max(0, p.lead - fed), b = min(n, p.lead + p.body - fed)
                    if b > a { before.add(l + a, r + a, b - a) }
                } else {
                    before.add(l, r, n)
                }
                fed += n
                try take(conv.feed(left: l, right: r, count: n))
            }
            try take(conv.finish())
            let m = Outline.compare(before, after)
            DirectLog.add(String(format: "%@ %.0f Hz / %d bit to 44100 / 16: level %+.2f dB, match %.3f / %.3f",
                                 m.ok ? "converted" : "! conversion went wrong:", rate, bits, m.level, m.left, m.right))
            guard m.ok else { throw PhonePCMError.garbled }
            // 记下的长度可能和转出来的差一点（旧版本记的、结尾读不出来的）：不到十分之一秒的补静音
            if written < s.frames, s.frames - written <= 4410 { try put(Data(count: (s.frames - written) * 4)) }
        }
        #endif

        #if canImport(MiaowDirect)
        /// 只要文件里的一段时：这一段在文件里从第几个采样到第几个（from ..< to），要读哪一截（start ..< end，
        /// 换采样率时前后各多读一点），里面这一段自己的从 lead 起有 body 个，转出来开头要丢掉 skip 帧
        func piece(rate: Int, total: Int) throws -> (from: Int, to: Int, start: Int, end: Int, lead: Int, body: Int, skip: Int)? {
            guard let c = s.cut else { return nil }
            guard let span = CueSheet.span(start: c.start, end: c.end, rate: rate, frames: total) else { throw PhonePCMError.length }
            let p = Convert441.stretch(rate: rate, from: span.from, to: span.to, total: total)
            guard p.count == s.frames else { throw PhonePCMError.length }
            return (span.from, span.to, p.start, p.end, span.from - p.start, span.to - span.from, p.skip)
        }
        let own = PhoneLibrary.ownTypes.contains(s.url.pathExtension.lowercased())
        if own {
            // 系统读不了、我们自己读的无损格式（APE、WavPack、TTA、DSD）：读出来的数和文件里的一位不差。
            // 44.1 kHz / 16 位的照样一位不改地出去（转换那一步对它什么都不做），别的走同一套转换
            let r = try Lossless.open(s.url)
            guard r.sampleRate >= 8000, r.channels >= 1 else { throw PhonePCMError.unreadable }
            let p = try piece(rate: r.sampleRate, total: r.frames)
            if let p = p { try r.seek(to: p.start) }
            try convert(rate: Double(r.sampleRate), bits: r.bits, sixteen: r.sixteen, part: p.map { (lead: $0.lead, body: $0.body, skip: $0.skip) }) { give in
                var at = p?.start ?? 0
                let end = p?.end ?? Int.max
                while at < end {
                    let (left, right) = try r.nextStereo()
                    if left.isEmpty { break }
                    let n = min(left.count, end - at)
                    try left.withUnsafeBufferPointer { a in try right.withUnsafeBufferPointer { b in try give(a.baseAddress!, b.baseAddress!, n) } }
                    at += n
                }
            }
        }
        #else
        let own = false
        if s.cut != nil { throw PhonePCMError.unreadable }
        #endif
        if !own {
            let probe = try AVAudioFile(forReading: s.url)
            let rate = probe.fileFormat.sampleRate
            let fileBits = integerBits(probe)
            let bits = fileBits > 0 ? fileBits : (s.bits ?? 0)
            if rate == 44100 && bits == 16 {
                // 原样：系统直接给 16 位整数，一位都不改
                let f = try AVAudioFile(forReading: s.url, commonFormat: .pcmFormatInt16, interleaved: true)
                let ch = Int(f.processingFormat.channelCount)
                guard ch >= 1, let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 65536) else { throw PhonePCMError.unreadable }
                // 只要其中一段：从那里读起、读到那里为止，一位都不改
                #if canImport(MiaowDirect)
                let p = try piece(rate: 44100, total: Int(f.length))
                let end = p.map { AVAudioFramePosition($0.to) } ?? f.length
                if let p = p { f.framePosition = AVAudioFramePosition(p.from) }
                #else
                let end = f.length
                #endif
                while f.framePosition < end {
                    try f.read(into: buf, frameCount: AVAudioFrameCount(min(65536, end - f.framePosition)))
                    let n = Int(buf.frameLength)
                    guard n > 0, let p = buf.int16ChannelData?[0] else { break }
                    if ch == 2 {
                        try put(Data(bytes: p, count: n * 4))
                    } else {
                        // 单声道两边放一样的；多声道只取前两个
                        var stereo = [Int16](repeating: 0, count: n * 2)
                        for i in 0..<n {
                            stereo[2 * i] = p[i * ch]
                            stereo[2 * i + 1] = p[i * ch + (ch == 1 ? 0 : 1)]
                        }
                        try put(stereo.withUnsafeBufferPointer { Data(buffer: $0) })
                    }
                }
            } else {
                // 别的位数、采样率（还有有损压缩的）：系统只把文件读成浮点数（真手机上核对过，读出来的数是对的），
                // 转换用我们自己的（见上面的 convert）。
                // 2026-12-27：原来交给系统的转换器出 16 位，在真手机上它把浮点数原样塞进了 16 位的缓冲区，
                // 24 位的歌整首成了满音量的噪音（Mac 上、模拟器里同样的代码是对的）
                #if canImport(MiaowDirect)
                let inFmt = probe.processingFormat
                let ch = Int(inFmt.channelCount)
                guard inFmt.commonFormat == .pcmFormatFloat32, !inFmt.isInterleaved, ch >= 1,
                      rate >= 8000, rate <= 768_000, rate == rate.rounded(),
                      let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: 32768) else { throw PhonePCMError.unreadable }
                let p = try piece(rate: Int(rate), total: Int(probe.length))
                if let p = p { probe.framePosition = AVAudioFramePosition(p.start) }
                try convert(rate: rate, bits: bits, sixteen: bits == 16, part: p.map { (lead: $0.lead, body: $0.body, skip: $0.skip) }) { give in
                    let length = p?.end ?? Int(probe.length)
                    var pos = p?.start ?? 0
                    while pos < length {
                        do { try probe.read(into: inBuf, frameCount: AVAudioFrameCount(min(32768, length - pos))) } catch {
                            // 有的文件结尾坏了一点点，系统读到那里报错：缺的不到十分之一秒就当它到头了（后面补静音），缺得多的照样算读不出来
                            guard Double(length - pos) <= rate / 10 else { throw error }
                            DirectLog.add("the end of the file cannot be read (\(length - pos) frames): filled with silence")
                            break
                        }
                        let n = Int(inBuf.frameLength)
                        guard n > 0, let p = inBuf.floatChannelData else { break }
                        try give(p[0], p[ch == 1 ? 0 : 1], n)           // 单声道两边放一样的；多声道只取前两个
                        pos += n
                    }
                }
                #else
                throw PhonePCMError.unreadable
                #endif
            }
        }
        guard written == s.frames else { throw PhonePCMError.length }
        if let want = s.sha {
            let got = hash.finalize().map { String(format: "%02x", $0) }.joined()
            guard got.hasPrefix(want.lowercased()) else { throw PhonePCMError.changed }
        }
        try out.close()
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: tmp, to: file)
        ok = true
    }
}

enum PhonePCMError: LocalizedError, Equatable {
    case unreadable, length, changed, garbled, cloud, computer
    /// 解到一半，人改点了别的歌，这首没人要了就停下了（PhonePCM.drop）。不是这首歌有毛病，不报给人
    case dropped
    /// 电脑答了话，但给不出这首歌（源文件不在了、它转不了这种格式）：带着电脑说的原因。
    /// skip：电脑说这个文件它读不出来（再问也一样），接着放的时候跳过这首；不是的话（它一直没备好）停在这首
    case source(String, skip: Bool)

    /// 要原话告诉人的（别的只说“读不出来”）
    var told: Bool {
        switch self {
        case .garbled, .cloud, .computer, .source: return true
        default: return false
        }
    }
    /// 是电脑里的歌取不过来（不是云上的歌）
    var far: Bool {
        switch self {
        case .computer, .source: return true
        default: return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .unreadable, .dropped: return L("手机读不了这个文件")
        case .length: return L("这首歌的长度和记下的不一样，请重新扫描文件夹或重新下载")
        case .changed: return L("这首歌解出来和电脑上的不一样，请重新下载")
        case .garbled: return L("这首歌转出来的声音和原来的对不上，没有放。请把直连记录发给我们")
        case .cloud: return L("这首歌还在云上，现在取不下来。请看看手机的网络")
        case .computer: return L("这首歌在电脑上，现在取不过来。请确认电脑上的 MIAOW 开着，和手机在同一个 Wi-Fi")
        case .source(let why, _): return L("电脑没能把这首歌备好：\(why)")
        }
    }
}

/// 一段声音的“轮廓”：每毫秒左右声道各一个平均值，加上总的能量。用来对两段声音是不是同一段（转换之前和之后）
struct Outline {
    private let rate: Double
    private var l: [Float] = [], r: [Float] = []
    private var sumL = 0.0, sumR = 0.0, n = 0
    private var edge = 0                    // 这一毫秒到第几帧为止
    private var frames = 0
    private var energy = 0.0

    init(rate: Double) {
        self.rate = rate
        edge = Int(rate / 1000)
    }

    mutating func add(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ count: Int) {
        for i in 0..<count {
            let x = Double(a[i]), y = Double(b[i])
            sumL += x; sumR += y; n += 1
            energy += x * x + y * y
            frames += 1
            if frames >= edge {
                l.append(Float(sumL / Double(n))); r.append(Float(sumR / Double(n)))
                sumL = 0; sumR = 0; n = 0
                edge = Int(Double(l.count + 1) * rate / 1000)
            }
        }
    }

    /// 左右交替的 16 位
    mutating func add(interleaved p: UnsafePointer<Int16>, _ count: Int) {
        var l = [Float](repeating: 0, count: count), r = [Float](repeating: 0, count: count)
        for i in 0..<count {
            l[i] = Float(p[2 * i]) / 32768
            r[i] = Float(p[2 * i + 1]) / 32768
        }
        l.withUnsafeBufferPointer { a in r.withUnsafeBufferPointer { b in add(a.baseAddress!, b.baseAddress!, count) } }
    }

    /// 平均每个采样的能量
    private var power: Double { frames > 0 ? energy / Double(2 * frames) : 0 }

    /// 两条线有多像：r 是相关系数（−1 到 1），gain 是 b 的起伏有 a 的多少倍；b 相对 a 错开 lag 毫秒
    private static func alike(_ a: [Float], _ b: [Float], lag: Int) -> (r: Double, gain: Double) {
        let lo = max(0, -lag), hi = min(a.count, b.count - lag)
        guard hi - lo > 20 else { return (0, 0) }
        var sa = 0.0, sb = 0.0
        for i in lo..<hi { sa += Double(a[i]); sb += Double(b[i + lag]) }
        let ma = sa / Double(hi - lo), mb = sb / Double(hi - lo)
        var ab = 0.0, aa = 0.0, bb = 0.0
        for i in lo..<hi {
            let x = Double(a[i]) - ma, y = Double(b[i + lag]) - mb
            ab += x * y; aa += x * x; bb += y * y
        }
        return aa > 0 && bb > 0 ? (ab / (aa * bb).squareRoot(), ab / aa) : (0, 0)
    }

    /// a 是原来的声音，b 是转出来的。level：b 比 a 响多少 dB；left / right：两个声道的波形有多像。
    /// 不算数（ok = false）的情况：转出来的比原来响；波形对不上；波形对得上但大小差了两成以上。
    /// 只是变轻不拦：高解析录音里听不见的超声波多的，去掉以后会轻不少，而放出来轻了也伤不到东西
    static func compare(_ a: Outline, _ b: Outline) -> (ok: Bool, level: Double, left: Double, right: Double) {
        let quiet = 1e-9                                    // −90 dB 以下当它是静音
        if a.power < quiet { return (b.power < quiet * 10, 0, 1, 1) }
        let level = 10 * log10(max(b.power, 1e-12) / a.power)
        func best(_ x: [Float], _ y: [Float]) -> Double {
            if x.count < 60 { return 1 }                    // 不到 60 毫秒的一小段：没法比波形，只看响度
            // 这个声道基本没有慢的起伏（每毫秒的平均值几乎不动，或者比起整段声音微不足道，比如一段纯高音）：
            // 那点起伏里多半是每毫秒切法不同带来的零头，没法比波形，只看响度
            let mean = x.reduce(0.0) { $0 + Double($1) } / Double(max(1, x.count))
            let spread = x.reduce(0.0) { $0 + (Double($1) - mean) * (Double($1) - mean) } / Double(max(1, x.count))
            if spread < max(1e-10, 0.01 * a.power) { return 1 }
            let m = (-2...2).map { alike(x, y, lag: $0) }.max { $0.r < $1.r } ?? (0, 0)
            return m.gain > 0.8 && m.gain < 1.25 ? m.r : 0
        }
        let left = best(a.l, b.l), right = best(a.r, b.r)
        return (level < 1.5 && left > 0.9 && right > 0.9, level, left, right)
    }
}
