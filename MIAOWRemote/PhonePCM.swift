// 手机里的一首歌 → 转盘要的声音：44.1 kHz / 16 位 / 立体声的 PCM。
// 第一次用到时把整首解出来放进缓存文件，之后要哪一段就从文件里读哪一段：写卡时要一段一段地取，位置得一帧不差。
//   下载的（电脑处理好的 FLAC）：解出来和电脑写进卡里的那份逐字节相同，解完用电脑给的 SHA 核对
//   手机文件夹里的：44.1 kHz / 16 位的原样；别的采样率、位数由系统的转换器转（最高质量），结果可能和电脑转的不完全一样
import AVFoundation
import CryptoKit
import Foundation

final class PhonePCM {
    static let shared = PhonePCM()

    struct Source {
        var url: URL
        var frames: Int         // 应该有多少帧
        var sha: String?        // 有就核对
        var bits: Int?          // 原文件每个采样多少位（知道的话）
    }

    private let lock = NSLock()
    private let dir: URL
    private var handles: [String: FileHandle] = [:]
    /// 缓存最多占这么多，超了先删最久没用的
    private let limit: Int64 = 3 << 30

    init() {
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pcm", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func name(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".pcm"
    }

    /// 从第 frame 帧起的 count 帧（每帧 4 字节：左右各 16 位，低字节在前）
    func read(key: String, source: () throws -> Source, from frame: Int, count: Int) throws -> [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        let h = try handle(key, source)
        try h.seek(toOffset: UInt64(max(0, frame)) * 4)
        var out = [UInt8](try h.read(upToCount: count * 4) ?? Data())
        if out.count < count * 4 { out.append(contentsOf: [UInt8](repeating: 0, count: count * 4 - out.count)) }
        return out
    }

    private func handle(_ key: String, _ source: () throws -> Source) throws -> FileHandle {
        if let h = handles[key] { return h }
        let file = dir.appendingPathComponent(name(key))
        let s = try source()
        let have = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1)
        if have != Int64(s.frames) * 4 {
            trim(keeping: Int64(s.frames) * 4)
            try PhonePCM.decode(s, to: file)
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        let h = try FileHandle(forReadingFrom: file)
        if handles.count > 8 {            // 开着的文件别攒太多
            for (_, old) in handles { try? old.close() }
            handles = [:]
        }
        handles[key] = h
        return h
    }

    /// 腾地方：缓存加上新的这首超过上限时，从最久没用的删起
    private func trim(keeping need: Int64) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        var files = list.map { u -> (URL, Int64, Date) in
            let v = try? u.resourceValues(forKeys: Set(keys))
            return (u, Int64(v?.fileSize ?? 0), v?.contentModificationDate ?? .distantPast)
        }
        var total = files.reduce(0) { $0 + $1.1 } + need
        files.sort { $0.2 < $1.2 }
        for f in files where total > limit {
            for (_, h) in handles { try? h.close() }
            handles = [:]
            try? FileManager.default.removeItem(at: f.0)
            total -= f.1
        }
    }

    /// 整首解成 PCM 写到 file。帧数对不上、SHA 对不上都算失败，不留半截文件
    private static func decode(_ s: Source, to file: URL) throws {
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
            let room = (s.frames - written) * 4
            let part = d.count > room ? d.prefix(room) : d
            if part.isEmpty { return }
            hash.update(data: part)
            try out.write(contentsOf: part)
            written += part.count / 4
        }

        let probe = try AVAudioFile(forReading: s.url)
        let rate = probe.fileFormat.sampleRate
        let bits = s.bits ?? (probe.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int) ?? 16
        if rate == 44100 && bits <= 16 {
            // 原样：系统直接给 16 位整数，一位都不改
            let f = try AVAudioFile(forReading: s.url, commonFormat: .pcmFormatInt16, interleaved: true)
            let ch = Int(f.processingFormat.channelCount)
            guard ch >= 1, let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 65536) else { throw PhonePCMError.unreadable }
            while f.framePosition < f.length {
                try f.read(into: buf)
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
            // 别的采样率、位数：系统的转换器，最高质量，降到 16 位时加抖动
            let inFmt = probe.processingFormat
            guard let outFmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 2, interleaved: true),
                  let conv = AVAudioConverter(from: inFmt, to: outFmt),
                  let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: 32768),
                  let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: 32768) else { throw PhonePCMError.unreadable }
            conv.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            conv.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            conv.dither = true
            if inFmt.channelCount == 1 { conv.channelMap = [0, 0] } else if inFmt.channelCount > 2 { conv.channelMap = [0, 1] }
            var ended = false
            while true {
                var failure: NSError?
                let status = conv.convert(to: outBuf, error: &failure) { _, state in
                    if !ended, probe.framePosition < probe.length, (try? probe.read(into: inBuf)) != nil, inBuf.frameLength > 0 {
                        state.pointee = .haveData
                        return inBuf
                    }
                    ended = true
                    state.pointee = .endOfStream
                    return nil
                }
                if status == .error { throw failure ?? PhonePCMError.unreadable }
                let n = Int(outBuf.frameLength)
                if n > 0, let p = outBuf.int16ChannelData?[0] { try put(Data(bytes: p, count: n * 4)) }
                if status == .endOfStream || (n == 0 && ended) { break }
            }
            // 转换器出来的长度可能差几帧：补静音到说好的长度（多出来的上面已经截掉）
            if written < s.frames, s.frames - written < 4410 { try put(Data(count: (s.frames - written) * 4)) }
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

enum PhonePCMError: LocalizedError {
    case unreadable, length, changed

    var errorDescription: String? {
        switch self {
        case .unreadable: return L("手机读不了这个文件")
        case .length: return L("这首歌的长度和记下的不一样，请重新扫描文件夹或重新下载")
        case .changed: return L("这首歌解出来和电脑上的不一样，请重新下载")
        }
    }
}
