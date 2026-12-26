import SwiftUI

final class MediaModule: NotchModule {
    let id = "media"
    var title: String { L10n.tr("음악") }
    let symbol = "music.note"
    let player: MusicPlayer
    let artwork: ArtworkStore
    let lyrics: LyricsStore

    init(
        transport: MusicTransport = .live,
        defaults: UserDefaults = .standard,
        fetchLyrics: @escaping @Sendable (LyricsQuery) async throws -> TrackLyrics = { try await LyricsDownload.fetch($0) },
        fetchArtwork: @escaping @Sendable (URL) async throws -> CGImage = { try await ArtworkDownload.image(from: $0) }
    ) {
        let player = MusicPlayer(transport: transport, defaults: defaults)
        self.player = player
        artwork = ArtworkStore(defaults: defaults) {
            $0.scheme == MusicApp.artworkScheme ? try await player.artwork(for: $0) : try await fetchArtwork($0)
        }
        lyrics = LyricsStore(defaults: defaults, fetch: fetchLyrics)
        player.onUpdate = { [artwork, lyrics, weak player] in
            guard let player else { return }
            // 접힌 노치의 정보 표시를 껐으면(`AppSettings.showsCompact`) 보이지 않을 커버와 가사를 받지 않는다.
            guard defaults.object(forKey: "showsCompact") as? Bool ?? true, let details = player.details,
                  case .track(let title, let artist, isPlaying: true) = player.status else {
                artwork.showInCompact(nil)
                return lyrics.stopFollowing()
            }
            artwork.showInCompact(details.artworkURL)
            let query = LyricsQuery(title: title, artist: artist, album: details.album, duration: details.duration)
            lyrics.follow(query, details: details) { [weak player] in player?.reread() }
        }
    }

    var compact: CompactContent? {
        guard case .track(_, _, isPlaying: true) = player.status else { return nil }
        var content = CompactContent(symbol: symbol, text: player.title)
        if artwork.showsInCompact {
            content.image = artwork.image(for: artwork.compactURL)
            content.isPlaying = true
        }
        if let line = lyrics.compactLine {
            // 가사가 넘어가는 것으로 재생 중인 것을 알 수 있어, 이퀄라이저 자리까지 글자에 쓴다.
            content.text = line
            content.isPlaying = false
            content.maxWidth = 260
        }
        return content
    }

    var expandedView: AnyView { AnyView(MediaView(player: player, artwork: artwork, lyrics: lyrics)) }
    var homeCard: AnyView? { AnyView(MediaHomeCard(player: player, artwork: artwork)) }
    var settingsView: AnyView? { AnyView(MediaSettings(player: player, artwork: artwork, lyrics: lyrics)) }

    func start() {
        player.startObserving()
        // 이미 재생 중이면 접힌 노치에 바로 보이도록 읽는다. 권한은 묻지 않는다.
        player.refresh(askUser: false)
    }

    func stop() {
        player.stopObserving()
        artwork.clear()
        lyrics.clear()
    }

    func didOpen() { player.refresh(askUser: true) }

    /// 홈은 사용자가 음악을 고른 것이 아니므로 권한을 묻지 않는다.
    func willShowHomeCard() { player.refresh(askUser: false) }
}
