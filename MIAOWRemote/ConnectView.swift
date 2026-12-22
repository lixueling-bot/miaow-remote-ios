// 第一次打开：扫电脑上的二维码（设置 → 手机 / 平板遥控 那一行），或者 Wi-Fi 里自动找，或者手填地址
import SwiftUI

struct ConnectView: View {
    @EnvironmentObject var store: Store
    @State private var text = ""
    @State private var busy = false
    @State private var error: String?
    @State private var found: [FoundPlayer] = []
    @State private var scanning = false
    @State private var scanned = false
    @State private var showScanner = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                MiaowLogo(width: 150).foregroundStyle(Theme.accent).padding(.top, 60)
                Text("M.I.A.O.W").font(.title2.weight(.light)).tracking(6)
                Text("遥控家里的 MIAOW 播放器").foregroundStyle(.secondary)

                Button { error = nil; showScanner = true } label: {
                    Label("扫码连接", systemImage: "qrcode.viewfinder")
                        .font(.headline)
                        .frame(maxWidth: 420).padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)

                VStack(alignment: .leading, spacing: 8) {
                    Text("或者手填播放器地址").font(.footnote).foregroundStyle(.secondary)
                    TextField("例如 192.168.1.124:47880", text: $text)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { go() }
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                    if let e = error { Text(e).font(.footnote).foregroundStyle(Theme.error) }
                }
                .frame(maxWidth: 420)

                Button(action: go) {
                    HStack { if busy { ProgressView() }; Text(busy ? "正在连接…" : "连接") }
                        .frame(maxWidth: 420).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Wi-Fi 里找到的播放器").font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        if scanning { ProgressView() } else {
                            Button(scanned ? "再找一次" : "自动查找") { scan() }.font(.footnote)
                        }
                    }
                    ForEach(found) { f in
                        Button { text = f.url.absoluteString; go() } label: {
                            HStack {
                                Image(systemName: "hifispeaker").foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.host.isEmpty ? f.name : f.host).foregroundStyle(.primary)
                                    Text(f.url.host ?? "").font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .disabled(busy)
                    }
                    if scanned && !scanning && found.isEmpty {
                        Text("没找到。在电脑上打开 MIAOW → 连接手机，照提示点一下，再扫它的二维码。在酒店、机场的 Wi-Fi 上设备之间常常互相隔开，可以用 USB 线把手机接到电脑、打开个人热点。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 420, alignment: .leading)

                VStack(spacing: 6) {
                    Button { store.startDemo() } label: { Label("没有播放器？先看看演示", systemImage: "play.rectangle") }
                        .buttonStyle(.bordered)
                    Text("用编好的曲库试一遍全部页面，不联网，也不出声").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: 420)

                VStack(alignment: .leading, spacing: 10) {
                    tip("1", "电脑上打开 MIAOW 播放器，点“连接手机”（设置 → 手机遥控 里也有）。它会自动检查、需要时让你点一下修复，然后显示二维码，点上面的“扫码连接”扫一下就行。")
                    tip("2", "第一次打开时电脑会弹出 Windows 防火墙，点“允许”。连不上的话，在电脑设置页那一段点“修复连接”。")
                    tip("3", "手机和电脑连同一个 Wi-Fi。iPhone 问“查找本地网络上的设备”时点“好”。")
                }
                .frame(maxWidth: 420, alignment: .leading)
                .padding(.top, 10)
            }
            .padding(24)
        }
        .sheet(isPresented: $showScanner) {
            QRScanSheet { code in handleScan(code) }
        }
        .onAppear {
            if text.isEmpty { text = store.server }
            if !scanned && !scanning { scan() }
        }
    }

    private func tip(_ n: String, _ s: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(n).font(.caption.bold()).frame(width: 20, height: 20).background(Circle().fill(Color(white: 0.2)))
            Text(s).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func scan() {
        scanning = true
        found = []
        let add: @MainActor (FoundPlayer) -> Void = { f in
            // 同一台电脑（电脑名一样）可能从广播和扫网段各找到一次、地址也可能不同，只列一次
            if !found.contains(where: { $0.url == f.url || (!f.host.isEmpty && $0.host == f.host) }) { found.append(f) }
        }
        Task {
            async let heard = Discovery.browse(seconds: 5, onFound: add)
            async let asked = Discovery.scan(onFound: add)
            _ = await (heard, asked)
            scanning = false
            scanned = true
        }
    }

    private func handleScan(_ code: String) {
        guard let link = QRLink(code) else {
            error = L("这个二维码不是 MIAOW 播放器的。请扫电脑上 设置 → 手机 / 平板遥控 那一行的二维码。")
            return
        }
        busy = true
        error = nil
        if let u = link.candidates.first { text = u.absoluteString }
        Task {
            do { try await store.connect(link: link) } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func go() {
        busy = true
        error = nil
        Task {
            do { try await store.connect(text) } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
