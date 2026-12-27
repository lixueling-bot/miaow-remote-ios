// “USB 直连测试”页：转盘用 USB-C 线直接插在手机上时，看手机认不认它的网卡、连不连得上、是哪种板子、数据走得多快。
// 测试本身在直连模块里。模块的源码不在这个仓库：只有传 TestFlight 的那次云端编译会取它（tools/fetch_direct.sh），
// 没有模块时这一页不编进来，连接页上也没有入口。
import SwiftUI

/// 连接页最底下的小入口。没有直连模块时什么都不占
struct DirectTestEntry: View {
    #if canImport(MiaowDirect)
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Text("USB 直连测试").font(.caption2).foregroundStyle(.white.opacity(0.45))
                .frame(minWidth: 64, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .sheet(isPresented: $open) { DirectTestView() }
    }
    #else
    var body: some View { EmptyView() }
    #endif
}

/// 从“手机里的歌”打开的连接测试。没有直连模块时是空的（那时也没有入口）
struct DirectTestSheet: View {
    var body: some View {
        #if canImport(MiaowDirect)
        DirectTestView()
        #else
        EmptyView()
        #endif
    }
}

#if canImport(MiaowDirect)
import Combine
import MiaowDirect
import UIKit

struct DirectTestView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var report: DirectProbe.Report?
    @State private var running = false
    @State private var plugged = false
    @State private var copied = false
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private enum Mark { case ok, note, bad, wait }
    private struct Line {
        var mark = Mark.wait
        var text = ""
    }

    var body: some View {
        let l = lines(report)
        NavigationStack {
            List {
                Section {
                    row("USB 网卡", l[0])
                    row("连上转盘", l[1])
                    row("固件", l[2])
                    row("板子", l[3])
                    row("速度", l[4])
                } footer: {
                    Text("转盘用 USB-C 线直接接在手机上时，看手机认不认它、连不连得上、数据走得多快。测完把记录拷贝出来发给我们。")
                }
                Section {
                    Button { run() } label: {
                        HStack {
                            Text(verbatim: running ? L("正在测…") : L("再测一次"))
                            if running { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(running)
                    if let r = report {
                        Button { copy(r) } label: { Text(verbatim: copied ? L("已拷贝") : L("拷贝记录")) }
                    }
                }
                if let r = report {
                    Section("记录") {
                        Text(verbatim: record(r)).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("USB 直连测试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .onAppear { run() }
        // 插上线、手机拿到地址（一两秒）就自己测一次
        .onReceive(tick) { _ in
            let now = DirectProbe.plugged()
            if now && !plugged && !running { run() }
            plugged = now
        }
    }

    private func row(_ title: LocalizedStringKey, _ l: Line) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                switch l.mark {
                case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
                case .note: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.warn)
                case .bad: Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.error)
                case .wait: Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 24)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if !l.text.isEmpty { Text(verbatim: l.text).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// 五步各自怎么样；哪一步停了，原因写在那一步，后面的不填
    private func lines(_ r: DirectProbe.Report?) -> [Line] {
        var out = [Line](repeating: Line(), count: 5)
        guard let r else { return out }
        let why = r.failure ?? ""
        guard let net = r.interface else {
            out[0] = Line(mark: .bad, text: L("没有找到。用 USB-C 线把转盘接到这台手机上，手机要解锁。"))
            return out
        }
        out[0] = Line(mark: .ok, text: net.name + " · " + net.address)
        guard let s = r.connectSeconds else {
            out[1] = Line(mark: .bad, text: L("连不上：\(why)"))
            return out
        }
        let ms = Int((s * 1000).rounded())
        out[1] = Line(mark: .ok, text: L("\(ms) 毫秒"))
        guard let fw = r.firmware else {
            out[2] = Line(mark: .bad, text: L("停在这里：\(why)"))
            return out
        }
        out[2] = Line(mark: .ok, text: [fw, r.hardware].compactMap { $0 }.joined(separator: " · "))
        if let b = r.board {
            out[3] = Line(mark: .ok, text: L("\(b.hardware)，可以直接驱动"))
        } else if r.safeMode {
            out[3] = Line(mark: .note, text: L("这块板子不是转盘：固件在安全模式，只能测试连接"))
        } else if let no = r.refusal {
            out[3] = Line(mark: .bad, text: L("不能驱动：\(no)"))
        }
        if let v = r.rxBytesPerSecond {
            let kb = Int((v / 1000).rounded())
            out[4] = r.rxChecksumOK == true
                ? Line(mark: .ok, text: L("每秒 \(kb) kB，数据核对无误"))
                : Line(mark: .bad, text: L("每秒 \(kb) kB，数据核对不上"))
        } else if r.failure != nil {
            out[4] = Line(mark: .bad, text: L("停在这里：\(why)"))
        }
        return out
    }

    /// 发给我们的记录：App 版本、机型、系统版本，加上模块给的那几行
    private func record(_ r: DirectProbe.Report) -> String {
        let info = Bundle.main.infoDictionary
        var sys = utsname()
        uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "MIAOW \(version) (\(build)), \(model), iOS \(UIDevice.current.systemVersion)\n" + r.record
    }

    private func copy(_ r: DirectProbe.Report) {
        UIPasteboard.general.string = record(r)
        copied = true
    }

    private func run() {
        guard !running else { return }
        running = true
        copied = false
        report = nil
        Task.detached(priority: .userInitiated) {
            let r = DirectProbe.run()
            await MainActor.run {
                report = r
                running = false
            }
        }
    }
}
#endif
