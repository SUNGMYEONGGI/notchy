import SwiftUI

final class MediaModule: NotchModule {
    let id = "media"
    var title: String { L10n.tr("음악") }
    let symbol = "music.note"
    let player: SpotifyPlayer
    let artwork: ArtworkStore
    let lyrics: LyricsStore

    init(
        transport: SpotifyTransport = .live,
        defaults: UserDefaults = .standard,
        fetchLyrics: @escaping @Sendable (LyricsQuery) async throws -> TrackLyrics = { try await LyricsDownload.fetch($0) },
        fetchArtwork: @escaping @Sendable (URL) async throws -> CGImage = { try await ArtworkDownload.image(from: $0) }
    ) {
        player = SpotifyPlayer(transport: transport)
        artwork = ArtworkStore(defaults: defaults, fetch: fetchArtwork)
        lyrics = LyricsStore(defaults: defaults, fetch: fetchLyrics)
    }

    var compact: CompactContent? {
        guard case .track(let title, _, isPlaying: true) = player.status else { return nil }
        return CompactContent(symbol: symbol, text: title)
    }

    var expandedView: AnyView { AnyView(MediaView(player: player, artwork: artwork, lyrics: lyrics)) }
    var homeCard: AnyView? { AnyView(MediaHomeCard(player: player, artwork: artwork)) }
    var settingsView: AnyView? { AnyView(MediaSettings(artwork: artwork, lyrics: lyrics)) }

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
