// 播放栏和“正在播放”
// 用卡带库放时：点歌要先写卡（preparing，界面上只说“正在准备”），只能从头放，不能拖
import SwiftUI

struct MiniPlayer: View {
    @EnvironmentObject var store: Store
    var open: () -> Void
    @State private var width: CGFloat = 400

    /// 地方窄（iPhone Duo 合着竖拿时）：只留播放键，把位置让给歌名
    private var narrow: Bool { width < 330 }

    var body: some View {
        let s = store.state
        let t = s?.track ?? s?.pending
        HStack(spacing: 12) {
            CoverView(album: t?.albumId, rev: t?.cover, size: 120, corner: 5).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(t?.name ?? L("没有在放")).font(.subheadline.weight(.medium)).lineLimit(1)
                let sub = store.linkError ?? subtitle(s)
                if !sub.isEmpty {      // 没有第二行时不留空行，第一行才在正中
                    Text(sub).font(.caption).foregroundStyle(store.linkError == nil ? Color.secondary : Theme.warn).lineLimit(1)
                        // 等云上的歌的那一句要整句看得到：字号调大一档放不下时，缩一点，不截断
                        .minimumScaleFactor(s?.cloudS != nil || s?.notice == PhoneMode.cloudFailed ? 0.8 : 1)
                }
            }
            Spacer(minLength: 4)
            if s?.preparing == true { ProgressView() }
            Button { Task { await store.toggle() } } label: {
                Image(systemName: s?.showsPause == true ? "pause.fill" : "play.fill").font(.title3).frame(width: 36, height: 36)
            }
            .accessibilityLabel(s?.showsPause == true ? "暂停" : "播放")
            if !narrow {
                Button { Task { await store.next() } } label: {
                    Image(systemName: "forward.fill").font(.body).frame(width: 36, height: 36)
                }
                .accessibilityLabel("下一首")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, narrow ? 10 : 14)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)   // 播放栏高度是系统定死的，字再大就被切掉、按钮叠在一起
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }

    private func subtitle(_ s: PlayerState?) -> String {
        guard let s = s else { return L("正在连接…") }
        // 等云上的歌：这一行放不下整句，说短的（等的是哪首，上一行写着）
        if store.isPhone, s.preparing == true, let n = s.cloudS { return PhoneMode.cloudWaitShort(percent: s.cloudPct, seconds: n) }
        if s.preparing == true, let w = s.waitText, !w.isEmpty { return w }     // 电脑在等硬盘转起来
        if s.preparing == true, let p = s.pending { return L("正在准备：\(p.name)") }
        if store.isDemo && !UserDefaults.standard.bool(forKey: "shotNoBanner") { return L("演示模式 · 不会出声") }
        if store.isPhone, s.notice == PhoneMode.cloudFailed { return PhoneMode.cloudFailedShort }
        if store.isPhone, let n = s.notice { return n }       // 转盘没接上、转盘出错
        if let n = s.nextName { return L("下一首：\(n)") }
        return [s.track?.artist, s.track?.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// 全屏“正在播放”：竖着上下排；横着、展开时封面在左、按钮在右；
/// 像笔记本那样半折放桌上时，封面在上半屏、按钮在下半屏，都让开折痕
struct NowPlayingView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false

    var body: some View {
        let t = store.state?.track ?? store.state?.pending
        NavigationStack {
            GeometryReader { geo in
                let p = Self.panes(geo)
                p.layout {
                    CoverView(album: t?.albumId, rev: t?.cover, size: 1000, corner: 12)
                        .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
                        .frame(maxWidth: 560, maxHeight: 560)
                        .padding(.horizontal, 24).padding(.vertical, 12)
                        .firstPane(p)
                    GeometryReader { half in
                        ScrollView {
                            NowPlayingControls()
                                .frame(maxWidth: 480)
                                .padding(.horizontal, 24).padding(.vertical, 12)
                                .frame(maxWidth: .infinity, minHeight: half.size.height)
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("收起", systemImage: "chevron.down") }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showQueue = true } label: { Label("队列", systemImage: "list.bullet") }
                }
            }
            .sheet(isPresented: $showQueue) { NavigationStack { QueueView() }.environmentObject(store) }
        }
    }

    /// 不分左右时也是上下两块：封面最多占一半高，按钮不用滚就看得到
    private static func panes(_ geo: GeometryProxy) -> Panes {
        var p = Panes(geo, share: 0.48, stackOnFold: true)
        if p.axis == nil { p.axis = .vertical; p.first = min(geo.size.width, geo.size.height * 0.5, max(180, geo.size.height - 420)) }
        return p
    }
}

/// 很宽的 iPad 横屏：右边常驻一栏“正在播放”，不用再点开全屏页
struct NowPlayingPanel: View {
    @EnvironmentObject var store: Store
    @State private var showQueue = false

    var body: some View {
        let t = store.state?.track ?? store.state?.pending
        VStack(spacing: 0) {
            HStack {
                Text("正在播放").font(.headline)
                Spacer()
                Button { showQueue = true } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel("队列")
            }
            .padding(.horizontal, 20).frame(height: 52)
            Divider()
            ScrollView {
                VStack(spacing: 22) {
                    CoverView(album: t?.albumId, rev: t?.cover, size: 1000, corner: 10)
                        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
                    NowPlayingControls()
                }
                .padding(24)
            }
        }
        .background(Color(white: 0.07))
        .sheet(isPresented: $showQueue) { NavigationStack { QueueView() }.environmentObject(store) }
    }
}

/// “正在播放”的歌名、进度、按钮和“下一首”这些信息。全屏页和 iPad 右边常驻那一栏共用
struct NowPlayingControls: View {
    @EnvironmentObject var store: Store
    @State private var dragging: Double?

    var body: some View {
        let s = store.state
        // 等云上的歌、这会儿没有声音：大标题就是它的歌名，下面说下载到哪了；别的“正在准备”照旧
        let coming = store.isPhone && s?.awaitingCloud == true && s?.playing != true ? s?.pending : nil
        let t = s?.track ?? coming
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text(t?.name ?? (s?.pending != nil ? L("正在准备…") : L("没有在放"))).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                Text(t?.artist ?? "").font(.body).foregroundStyle(Theme.accentText).multilineTextAlignment(.center)
                Text(t?.album ?? "").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if coming != nil {
                    Text(PhoneMode.cloudWaitShort(percent: s?.cloudPct, seconds: s?.cloudS)).font(.subheadline).multilineTextAlignment(.center).padding(.top, 2)
                    if let f = s?.cloudPct { ProgressView(value: Double(f) / 100).tint(Theme.accent).frame(maxWidth: 260) }
                }
                if coming == nil, let f = t?.formatText, !f.isEmpty { Text(f).font(.caption.monospaced()).foregroundStyle(.secondary).padding(.top, 2) }
            }

            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                let d = s?.durationS ?? 0
                let pos = dragging ?? store.position(at: ctx.date)
                VStack(spacing: 4) {
                    if s?.canSeek == true && d > 0 {
                        Slider(value: Binding(get: { pos }, set: { dragging = $0 }), in: 0...d, onEditingChanged: { editing in
                            if !editing, let v = dragging { Task { await store.seek(v); dragging = nil } }
                        })
                    } else {
                        ProgressView(value: d > 0 ? min(pos / d, 1) : 0).tint(Theme.accent)
                    }
                    HStack {
                        Text(timeText(pos)); Spacer(); Text(timeText(d))
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 44) {
                Button { Task { await store.prev() } } label: { Image(systemName: "backward.fill").font(.title) }
                Button { Task { await store.toggle() } } label: {
                    Image(systemName: s?.showsPause == true ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 64))
                }
                Button { Task { await store.next() } } label: { Image(systemName: "forward.fill").font(.title) }
            }
            .foregroundStyle(.primary)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)    // 再大，这一排就比 320 点的屏幕宽，整页的字都被撑出右边

            HStack {
                PickMenu(title: "循环", items: [("off", "不循环"), ("album", "整张循环"), ("track", "单曲循环")],
                         current: s?.repeat ?? "off", pick: { m in Task { await store.setRepeat(m) } }) { m in
                    Label(repeatText(m), systemImage: m == "track" ? "repeat.1" : "repeat")
                        .foregroundStyle(m == "off" ? Color.secondary : Theme.accent)
                }
                .equatable()
                Spacer()
                if s?.output == "cart_offline" {
                    Label("转盘没连上", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warn)
                } else if store.isPhone, s?.output == "local" {
                    // 手机直连时没接转盘：说一声声音是从手机自己出的
                    Label("手机自己的声音", systemImage: "iphone").foregroundStyle(.secondary)
                } else if store.isPhone, s?.output == "cart" {
                    // 转盘接在手机上：说一声声音是从它出的（不是电脑那边）
                    Label("从手机上的转盘出声", systemImage: "cable.connector").foregroundStyle(.secondary)
                } else if !store.isDemo, s?.output == "cart", s?.playing == true || s?.preparing == true {
                    // 遥控电脑时：声音是从接在电脑上的转盘出的
                    Label("正在由转盘放", systemImage: "cable.connector").foregroundStyle(.secondary)
                }
            }
            .font(.footnote)

            VStack(alignment: .leading, spacing: 10) {
                if coming == nil, s?.preparing == true, let p = s?.pending {
                    row("square.and.arrow.down", "正在准备", p.name)
                    if s?.awaitingCloud == true, let f = s?.cloudPct { ProgressView(value: Double(f) / 100).tint(Theme.accent) }
                }
                if s?.preparing == true, let w = s?.waitText, !w.isEmpty {
                    row("externaldrive", "电脑", w)
                }
                if let n = s?.nextPick {
                    row("text.line.first.and.arrowtriangle.forward", "下一首", n.name + (n.artist.map { $0.isEmpty ? "" : " · " + $0 } ?? ""))
                } else if let n = s?.nextName {
                    row("text.line.first.and.arrowtriangle.forward", "下一首", n)
                }
                if let q = s?.queuedAlbum {
                    row("rectangle.stack", "接着放这张", q.name)
                }
                if coming == nil, let st = s?.notice {
                    row("info.circle", "播放器", st)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ icon: String, _ label: LocalizedStringKey, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(text).font(.subheadline)
            }
        }
    }

    private func repeatText(_ m: String?) -> String {
        switch m ?? "" { case "album": return L("整张循环"); case "track": return L("单曲循环"); default: return L("不循环") }
    }
}

struct QueueView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var page: QueuePage?
    @State private var error: String?

    var body: some View {
        List {
            if let p = page {
                if let n = p.nextPick {
                    Section("下一首") { TrackRow(track: n, showAlbum: true) }
                }
                Section(p.single == true ? "只播这一首" : "播放队列（\(p.count ?? p.tracks.count) 首）") {
                    ForEach(Array(p.tracks.enumerated()), id: \.offset) { i, t in
                        Button { Task { await store.playTrack(t.id) } } label: {
                            HStack {
                                Image(systemName: "speaker.wave.2.fill").opacity(i == p.index ? 1 : 0).foregroundStyle(Theme.accent).frame(width: 22)
                                TrackRow(track: t, showAlbum: true)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }
                if let q = p.queuedAlbum {
                    Section("放完接着放") { Text(q.name) }
                }
            } else if let e = error {
                NoteView(icon: "wifi.exclamationmark", text: e) { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("队列")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let api = store.api else { return }
        do { page = try await api.get("/v1/queue"); error = nil } catch { self.error = error.localizedDescription }
    }
}

/// 一行歌：标题、艺人 / 专辑、时长
struct TrackRow: View {
    let track: Track
    var showAlbum = false
    var body: some View {
        HStack(spacing: 12) {
            if showAlbum { CoverView(album: track.albumId, rev: track.cover, size: 120, corner: 3).frame(width: 40, height: 40) }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name).lineLimit(1)
                Text([track.artist, showAlbum ? track.album : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            TrackTime(track: track)
        }
    }
}
