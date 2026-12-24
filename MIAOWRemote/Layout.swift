// 排版只看“这一块地方有多大、折痕在哪”，不看是什么机型、横着还是竖着：
// iPhone Duo 合上 / 展开 / 半折、分屏、iPad 拖窗口，走的都是同一套规则。
import SwiftUI

/// 一块地方怎么分成两半。axis = nil 是不分
struct Panes {
    var axis: Axis?
    var first: CGFloat = 0      // 前一半（左 / 上）多大
    var gap: CGFloat = 0        // 中间空多少：半折时让开折痕

    /// share：左边占几成。stackOnFold：像笔记本那样半折（折痕横着）时要不要上下分开
    /// between：没有折痕时两半之间空多少（两边都是圆角卡片时要留缝）
    init(_ geo: GeometryProxy, share: CGFloat = 0.42, between: CGFloat = 0, stackOnFold: Bool = false) {
        let size = geo.size
        if let f = Panes.fold(geo) {
            if f.height > f.width, f.minX > 200, size.width - f.maxX > 200 {
                axis = .horizontal; first = f.minX; gap = f.width; return
            }
            if stackOnFold, f.width > f.height, f.minY > 160, size.height - f.maxY > 160 {
                axis = .vertical; first = f.minY; gap = f.height; return
            }
        }
        // 键盘弹出来会把高度吃掉一大截，要加回去，不然 iPad 竖着一打字就被当成横着、变成两栏
        let keyboard = geo.safeAreaInsets.bottom > 200 ? geo.safeAreaInsets.bottom : 0
        if size.width >= 560, size.width > size.height + keyboard {
            axis = .horizontal; first = ((size.width - between) * share).rounded(); gap = between
        }
    }

    /// 横排和竖排之间换的时候，里面的页面还是原来那个（滚到哪、打了什么字都在）
    var layout: AnyLayout {
        axis == .horizontal ? AnyLayout(HStackLayout(spacing: gap)) : AnyLayout(VStackLayout(spacing: gap))
    }

    /// 半折时屏幕中间那道弯。摊平、合上、别的机型都没有
    private static func fold(_ geo: GeometryProxy) -> CGRect? {
        if #available(iOS 27.1, *) { return geo.reservedRegions(kind: .division).first?.frame }
        return nil
    }
}

/// 整个窗口有多高（连顶上底下的栏都算）。
/// 页面自己量到的高度，在推进来的头一刻还没扣掉导航栏和播放栏，扣掉以后会突然变矮；
/// 凡是跟着高度定大小的东西（专辑封面）都用这个，进页面时才不会跳一下。
private struct WindowHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 800 }
extension EnvironmentValues {
    var windowHeight: CGFloat {
        get { self[WindowHeightKey.self] }
        set { self[WindowHeightKey.self] = newValue }
    }
}

/// iPhone Duo 合上、展开横放时，系统把标签栏和按钮竖着摆在侧边。横着滚的一排到它跟前就淡出，别钻到底下去
struct ClearOfSideBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) { Clip(content: content) } else { content }
    }
    @available(iOS 27.1, *)
    private struct Clip<C: View>: View {
        @Environment(\.toolbarVerticalEdge) private var edge
        let content: C
        var body: some View {
            content.mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 30)
                }
                .padding(.horizontal, edge == nil ? -2000 : 0)
            }
        }
    }
}

/// 分两栏时，两栏都写明顶上要淡出。不写的话：竖着打开再转成横的，系统不给右边那栏做淡出，
/// 字会从标题底下穿过去；只滚一栏时，标题栏的底色也只有半截、带硬边
struct SoftTopEdge: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.scrollEdgeEffectStyle(on ? .soft : nil, for: .top) } else { content }
    }
}

/// 滚上去的内容到标题栏（和搜索框）跟前就淡掉，不钻到底下去。只管上边，左右和下边照旧伸出去
struct CutTop: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [on ? .clear : .black, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                Color.black
            }
            .padding(.top, on ? -8 : -2000).padding(.bottom, -2000).padding(.horizontal, -2000)
        }
    }
}

extension View {
    func clearOfSideBar() -> some View { modifier(ClearOfSideBar()) }
    func cutTop(_ on: Bool) -> some View { modifier(CutTop(on: on)) }
    func softTopEdge(_ on: Bool) -> some View { modifier(SoftTopEdge(on: on)) }

    /// 放在 Panes 前一半里
    func firstPane(_ p: Panes) -> some View {
        frame(width: p.axis == .horizontal ? p.first : nil, height: p.axis == .vertical ? p.first : nil)
            .frame(maxWidth: p.axis == .horizontal ? nil : .infinity)
    }
}

/// 几选一的菜单。播放状态每秒刷新，页面跟着重画；菜单正开着时要是也被重建，点菜单项就会落空。
/// 所以单独成一个视图，选中的那项变了才重画（用的时候接上 .equatable()）
struct PickMenu<Face: View>: View, Equatable {
    let title: LocalizedStringKey
    let items: [(tag: String, name: LocalizedStringKey)]
    let current: String
    let pick: (String) -> Void
    @ViewBuilder let face: (String) -> Face

    static func == (a: Self, b: Self) -> Bool { a.current == b.current }

    var body: some View {
        Menu {
            Picker(title, selection: Binding(get: { current }, set: { pick($0) })) {
                ForEach(items, id: \.tag) { Text($0.name).tag($0.tag) }
            }
        } label: { face(current) }
    }
}
