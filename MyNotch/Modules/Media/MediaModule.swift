import SwiftUI

final class MediaModule: NotchModule {
    let id = "media"
    let title = "음악"
    let symbol = "music.note"
    let player: SpotifyPlayer

    init(transport: SpotifyTransport = .live) { player = SpotifyPlayer(transport: transport) }

    var compact: CompactContent? {
        guard case .track(let title, _, isPlaying: true) = player.status else { return nil }
        return CompactContent(symbol: symbol, text: title)
    }

    var expandedView: AnyView { AnyView(MediaView(player: player)) }

    func start() {
        player.startObserving()
        // 이미 재생 중이면 접힌 노치에 바로 보이도록 읽는다. 권한은 묻지 않는다.
        player.refresh(askUser: false)
    }

    func stop() { player.stopObserving() }

    func didOpen() { player.refresh(askUser: true) }
}
