// 第一次打开（还没连上播放器）：中间一张转着的唱片，底下只做一件事，就是连上播放器。
// 自己在 Wi-Fi 里找，找到了点一下；找不到就扫电脑上的二维码。手填地址、怎么连接收进弹出的小页。
// “演示”只留最底下一行小字：主要给 App Store 审核员用，位置写在 fastlane/review_notes.txt 里。
import SwiftUI

struct ConnectView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var phase
    @State private var text = ""
    @State private var busy = false
    @State private var error: String?
    @State private var found: [FoundPlayer] = []
    @State private var scanning = false
    @State private var scanned = false
    @State private var sheet: Sheet? = UserDefaults.standard.bool(forKey: "shotSongsSheet") ? .songs : nil    // 截图自检用
    @State private var cable = false                  // 转盘用 USB-C 线接在这台手机上，可是不会自己进手机直连（见 cableRow）

    private enum Sheet: Identifiable {
        case camera, address, help, songs
        var id: Self { self }
    }

    var body: some View {
        GeometryReader { geo in
            // 横着、展开时分两半：左边唱片，右边连接；像笔记本那样半折时上下分开，让开折痕
            let p = Panes(geo, share: 0.5, stackOnFold: true)
            let side = p.axis == .horizontal
            let room = CGSize(width: side ? p.first : geo.size.width, height: p.axis == .vertical ? p.first : side ? geo.size.height : geo.size.height * 0.55)
            ScrollView {
                p.layout {
                    hero(min(190, max(84, min(room.width, room.height) * 0.34)))
                        .frame(maxHeight: .infinity)
                        .firstPane(p)
                    actions
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 24)
                        .padding(.bottom, side ? 0 : geo.size.height > 1000 ? 48 : 4)
                        .frame(maxWidth: .infinity, maxHeight: p.axis == .vertical ? .infinity : nil)
                }
                .frame(minHeight: geo.size.height)
            }
            .modifier(StillWhenFits())
        }
        .background(Color.black.ignoresSafeArea())
        .sheet(item: $sheet, onDismiss: scanIfNone) { s in
            switch s {
            case .camera: QRScanSheet { code in handleScan(code) }
            case .address: AddressSheet(text: $text, go: go)
            case .help: ConnectHelp()
            case .songs: PhoneSongsSheet().environmentObject(store)
            }
        }
        #if DEBUG
        // 自检截图用："open songs" = 在首页上打开“手机里的歌”
        .onReceive(NotificationCenter.default.publisher(for: PhoneSelfTest.show)) { n in
            if (n.object as? String) == "open songs" { sheet = .songs }
        }
        #endif
        .onAppear {
            if text.isEmpty { text = store.server }
            if !scanned && !scanning { scan() }
        }
        // 去电脑上打开播放器，回来就接着找
        .onChange(of: phase) { p in if p == .active { scanIfNone() } }
        .task {
            guard PhoneMode.available else { return }
            while !Task.isCancelled {
                let c = PhoneMode.plugged && store.stayRemote
                if c != cable { withAnimation { cable = c } }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    // ---------- 上半：唱片和名字 ----------

    private func hero(_ label: CGFloat) -> some View {
        VStack(spacing: 0) {
            RecordDisc(label: label)
            Text(verbatim: "MIAOW")
                .font(.largeTitle.weight(.semibold)).tracking(5).padding(.leading, 5)   // 字距也加在最后一个字后面，左边补上才居中
                .padding(.top, label * 0.42)
            Text("遥控家里的 MIAOW 播放器").foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.top, 8)
        }
        .padding(.vertical, 24).padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }

    // ---------- 下半：连接 ----------

    private var actions: some View {
        VStack(spacing: 14) {
            if let e = error, !busy {
                Text(e).font(.footnote).foregroundStyle(Theme.error).multilineTextAlignment(.center)
            }
            if cable {
                Button { store.startPhone() } label: { cableRow }.buttonStyle(.plain)
                    .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .disabled(busy)
            }
            status
            Button { error = nil; sheet = .camera } label: {
                Label("扫码连接", systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(BigButton(filled: found.isEmpty))
            .disabled(busy)
            // 一行放得下就一行；放不下（英文）就把“手机里的歌”折到第二行，再不行才一行一个
            ViewThatFits(in: .horizontal) {
                HStack(spacing: PhoneLibrary.enabled ? 30 : 40) { links; songsLink }
                VStack(spacing: 0) { HStack(spacing: 40) { links }; songsLink }
                VStack(spacing: 0) { links; songsLink }
            }
            .font(.subheadline)
            .tint(Theme.accentText)
            .disabled(busy)
            HStack(spacing: 28) {
                Button { store.startDemo() } label: {
                    Text("演示").font(.caption2).foregroundStyle(.white.opacity(0.45))
                        .frame(minWidth: 64, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .dynamicTypeSize(...DynamicTypeSize.large)
                .accessibilityHint("用编好的曲库试一遍全部页面，不联网，也不出声")
                // 编进了直连模块才有（DirectTest.swift）；没有时这一行还是只有“演示”
                DirectTestEntry()
            }
            .disabled(busy)
        }
    }

    /// 没连电脑、也没接转盘的时候，也能先进“手机里的歌”把文件夹加好（编进了直连模块才有）
    @ViewBuilder private var songsLink: some View {
        if PhoneLibrary.enabled {
            Button { error = nil; sheet = .songs } label: { Text("手机里的歌").frame(minHeight: 44) }
        }
    }

    @ViewBuilder private var links: some View {
        Button { error = nil; sheet = .address } label: { Text("输入地址").frame(minHeight: 44) }
        Button { sheet = .help } label: { Text("怎么连接？").frame(minHeight: 44) }
    }

    /// 找到的播放器，或者一句话说现在怎么样。几种情况一样高，按钮不会忽上忽下
    @ViewBuilder private var status: some View {
        Group {
            if busy {
                HStack(spacing: 10) { ProgressView(); Text("正在连接…") }
            } else if !found.isEmpty {
                VStack(spacing: 0) {
                    ForEach(found) { f in
                        if f.id != found.first?.id { Divider().padding(.leading, 58) }
                        Button { text = f.url.absoluteString; go() } label: { row(f) }.buttonStyle(.plain)
                    }
                }
                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            } else if scanning || !scanned {
                HStack(spacing: 10) { ProgressView(); Text("正在 Wi-Fi 里找播放器…") }
            } else {
                HStack(spacing: 12) {
                    Text("没找到播放器")
                    Button { scan() } label: { Text("再找一次").fontWeight(.medium).foregroundStyle(Theme.accentText).frame(minHeight: 44) }
                }
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 66)
    }

    private func row(_ f: FoundPlayer) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "desktopcomputer").font(.title3).foregroundStyle(Theme.accentText).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(f.host.isEmpty ? f.name : f.host).font(.body.weight(.medium)).foregroundStyle(.white)
                Text("点一下就连上").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 66)
        .contentShape(Rectangle())
    }

    /// 转盘接在手机上，平时不用点：App 自己就进手机直连（Store.watchCable）。
    /// 只有自己点过退出手机直连、或者这块转盘手机驱动不了被送回来时，才多出这一行：点一下再进去
    private var cableRow: some View {
        HStack(spacing: 14) {
            Image(systemName: "cable.connector").font(.title3).foregroundStyle(Theme.accentText).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("转盘接在这台手机上").font(.body.weight(.medium)).foregroundStyle(.white)
                Text("点一下，用手机直接放").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 66)
        .contentShape(Rectangle())
    }

    private func scanIfNone() {
        if store.api == nil, scanned, !scanning, !busy, found.isEmpty { scan() }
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

/// 唱片：正中是紫色圆标和喵的标志（和图标一样），外面一圈圈纹路，反光慢慢转
private struct RecordDisc: View {
    let label: CGFloat      // 正中圆标的直径，别的都按它算
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Theme.hex(0x8F81F5), Theme.accent, Theme.hex(0x6353D8)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: Theme.accent.opacity(0.45), radius: label * 0.2, y: label * 0.06)
            MiaowLogo(width: label * 0.62, line: 0.08).foregroundStyle(.white)
        }
        .frame(width: label, height: label)
        // 纹路和光比圆标大得多，放在背景里，不占排版的地方
        .background {
            ZStack {
                RadialGradient(colors: [Theme.accent.opacity(0.30), Theme.accent.opacity(0.09), .clear], center: .center, startRadius: label * 0.3, endRadius: label * 1.75)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { t in
                    AngularGradient(stops: Self.shine, center: .center)
                        .rotationEffect(.degrees(still ? 0 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 24) * 15))
                }
                .mask { RadialGradient(stops: [.init(color: .black, location: 0.3), .init(color: .clear, location: 1)], center: .center, startRadius: 0, endRadius: label * 1.6) }
                Canvas { c, size in
                    let mid = CGPoint(x: size.width / 2, y: size.height / 2), from = label / 2, to = size.width / 2
                    for r in stride(from: from + label * 0.1, to: to, by: label * 0.068) {
                        let far = (r - from) / (to - from)
                        c.stroke(Path(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.13 * (1 - far))), lineWidth: 1)
                    }
                }
            }
            .frame(width: label * 3.5, height: label * 3.5)
            .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }

    private static let shine: [Gradient.Stop] = {
        let light = Theme.accentText
        return [(0.00, 0), (0.08, 0), (0.15, 0.30), (0.22, 0), (0.56, 0), (0.64, 0.22), (0.74, 0), (1.00, 0)]
            .map { .init(color: light.opacity($0.1), location: $0.0) }
    }()
}

/// 底下的大按钮：一行主要的事。filled = 紫底白字；不是的话淡紫底（上面已经列出找到的播放器了）
private struct BigButton: ButtonStyle {
    let filled: Bool
    @Environment(\.isEnabled) private var on
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(filled ? .white : Theme.hex(0xB4AAF8))
            .padding(.vertical, 8).padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Theme.accent.opacity(filled ? 1 : 0.22), in: Capsule())
            .opacity(on ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}

/// 一屏放得下就别让它上下弹；唱片的光可以伸到边上去，不在安全区那条线上切断
private struct StillWhenFits: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) { content.scrollBounceBehavior(.basedOnSize).scrollClipDisabled() } else { content }
    }
}

/// 手填地址
private struct AddressSheet: View {
    @Binding var text: String
    let go: () -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Bool
    private var empty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("例如 192.168.1.124:47880", text: $text)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($typing)
                        .onSubmit(send)
                } footer: {
                    Text("地址在电脑上 设置 → 手机遥控 里")
                }
            }
            .navigationTitle("输入地址")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("连接", action: send).disabled(empty) }
            }
            .onAppear { typing = true }
        }
        .presentationDetents([.medium, .large])
    }

    /// 先收起来，连接页上看得到“正在连接…”，连不上的原因也写在那里
    private func send() {
        guard !empty else { return }
        dismiss()
        go()
    }
}

/// 怎么连接：三步，和两种常见的连不上
/// 连接页上打开的“手机里的歌”：还没连任何播放器，也能先添加文件夹、看看下载了什么
private struct PhoneSongsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationStack {
            PhoneSongsView().routes()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        // 在这一页点了专辑（或者“用手机自己的声音放”）：手机开始自己放，主界面出来，这一页自己收起
        .onChange(of: store.api == nil) { none in if !none { dismiss() } }
    }
}

private struct ConnectHelp: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    step("wifi", "连同一个 Wi-Fi", "手机和电脑要在同一个 Wi-Fi 里。iPhone 问“查找本地网络上的设备”时点“好”。")
                    step("desktopcomputer", "在电脑上打开 MIAOW", "点“连接手机”，电脑上会出现一个二维码。")
                    step("qrcode.viewfinder", "扫一下", "回到这里点“扫码连接”，对准那个二维码。")
                }
                Section("还是连不上") {
                    step("lock.shield", "防火墙", "电脑弹出防火墙提示时点“允许”。已经错过了，就在播放器的 设置 → 手机遥控 里点“修复连接”。")
                    step("building.2", "酒店、机场的 Wi-Fi", "这种网络常常把设备互相隔开。可以用 USB 线把手机接到电脑，再打开个人热点。")
                }
                Section {
                    Link(destination: Links.player) { Label("下载电脑上的 MIAOW 播放器", systemImage: "arrow.down.circle") }
                    Link(destination: Links.help) { Label("使用帮助", systemImage: "questionmark.circle") }
                }
            }
            .navigationTitle("怎么连接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func step(_ icon: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(Theme.accentText).frame(width: 30).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
