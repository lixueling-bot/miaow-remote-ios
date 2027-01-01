// 手机自己放歌的时候（转盘接在手机上，或者用手机自己的声音），锁屏和控制中心上显示正在放的歌，
// 可以在那里暂停、接着放、上一首、下一首、拖进度。当遥控器用的时候没有这些：歌是电脑在放。
import MediaPlayer
import UIKit

@MainActor
final class PhoneNowPlaying {
    static let shared = PhoneNowPlaying()

    private weak var store: Store?
    private var wired = false
    private var shown = false
    private var last: (track: Int64, playing: Bool, duration: Double, position: Double, at: Date, art: Bool)?
    private var art: (album: Int64, rev: String?, image: UIImage)?
    private var asking: Int64?

    /// 播放器每报一次状态叫一次。歌、放没放、封面变了才重写；位置由系统自己按时间往前走，差出两秒（拖过进度）才改
    func update(_ store: Store) {
        self.store = store
        guard store.isPhone, let s = store.state, let t = s.track ?? s.pending else { clear(); return }
        wire()
        let playing = s.playing && s.preparing != true
        let duration = s.durationS ?? t.durationS ?? 0
        let position = store.position(at: Date())
        let cover = t.albumId.flatMap { id in art.flatMap { $0.album == id && $0.rev == t.cover ? $0.image : nil } }
        if let l = last, l.track == t.id, l.playing == playing, l.duration == duration, l.art == (cover != nil),
           abs(l.position + (playing ? Date().timeIntervalSince(l.at) : 0) - position) < 2 {
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title ?? "",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if let a = t.artist, !a.isEmpty { info[MPMediaItemPropertyArtist] = a }
        if let a = t.album, !a.isEmpty { info[MPMediaItemPropertyAlbumTitle] = a }
        if let c = cover { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: c.size) { _ in c } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        last = (t.id, playing, duration, position, Date(), cover != nil)
        shown = true
        if cover == nil, let id = t.albumId, t.cover != nil { loadArt(id, t.cover) }
    }

    private func clear() {
        guard shown else { return }
        shown = false
        last = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func loadArt(_ album: Int64, _ rev: String?) {
        guard asking != album, let api = store?.api else { return }
        asking = album
        Task {
            defer { if asking == album { asking = nil } }
            guard let d = try? await api.data(api.coverURL(album: album, size: 600, rev: rev)), let img = UIImage(data: d) else { return }
            art = (album, rev, img)
            if let s = store { update(s) }
        }
    }

    private func wire() {
        guard !wired else { return }
        wired = true
        let c = MPRemoteCommandCenter.shared()
        // 系统在哪条线上叫这些不一定：里面什么都不碰，只把事情交回主线上做
        func run(_ what: @escaping @MainActor @Sendable (Store) async -> Void) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
            { @Sendable _ in
                Task { @MainActor in
                    guard let s = PhoneNowPlaying.shared.store, s.isPhone else { return }
                    await what(s)
                    await s.refreshState(cable: false)
                }
                return .success
            }
        }
        c.playCommand.addTarget(handler: run { s in if s.state?.showsPause != true { await s.toggle() } })
        c.pauseCommand.addTarget(handler: run { s in if s.state?.showsPause == true { await s.toggle() } })
        c.togglePlayPauseCommand.addTarget(handler: run { s in await s.toggle() })
        c.nextTrackCommand.addTarget(handler: run { s in await s.next() })
        c.previousTrackCommand.addTarget(handler: run { s in await s.prev() })
        c.changePlaybackPositionCommand.addTarget { @Sendable e in
            guard let to = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in
                guard let s = PhoneNowPlaying.shared.store, s.isPhone else { return }
                await s.seek(to)
                await s.refreshState(cable: false)
            }
            return .success
        }
    }

    #if DEBUG
    /// 自检用：现在写在锁屏上的歌名
    var debugTitle: String? { MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String }
    #endif
}
