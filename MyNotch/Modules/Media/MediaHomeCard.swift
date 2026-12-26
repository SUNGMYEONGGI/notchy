import SwiftUI

/// 홈 화면의 카드 안쪽. 제목과 카드 바탕은 홈이 그린다. 높이에 따라 세 가지 모양을 쓴다.
struct MediaHomeCard: View {
    let player: SpotifyPlayer
    let artwork: ArtworkStore

    var body: some View {
        switch player.status {
        case .track(let title, let artist, let isPlaying):
            GeometryReader { geometry in
                Group {
                    if geometry.size.height >= 140 {
                        tall(title, artist, isPlaying)
                    } else {
                        short(title, artist, isPlaying, height: geometry.size.height)
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            }
        case .unknown: message(L10n.tr("연결되지 않음"), L10n.tr("음악 탭을 열어 Spotify를 연결하세요"))
        case .notRunning: message(L10n.tr("Spotify 꺼짐"), L10n.tr("Spotify를 열면 바로 나타납니다"))
        case .permissionDenied: message(L10n.tr("제어 권한 꺼짐"), L10n.tr("음악 탭에서 권한을 켜 주세요"))
        case .stopped: message(L10n.tr("재생 중인 곡 없음"), L10n.tr("Spotify에서 곡을 골라 주세요"))
        case .failed(let code): message(L10n.tr("상태를 읽지 못함"), L10n.tr("오류 코드 %@", String(code)))
        }
    }

    private func short(_ title: String, _ artist: String, _ isPlaying: Bool, height: CGFloat) -> some View {
        let isCompact = height < 76
        let palette = artwork.palette(for: player.details?.artworkURL)
        return HStack(spacing: 10) {
            AlbumCover(url: player.details?.artworkURL, artwork: artwork, radius: 10)
                .frame(maxHeight: isCompact ? 48 : 64)
                .shadow(color: palette.glow.opacity(0.24), radius: 8, y: 3)
            VStack(alignment: .leading, spacing: 6) {
                names(title, artist)
                if !isCompact { PlaybackControls(player: player, isPlaying: isPlaying, size: 22, spacing: 8) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isCompact { PlayButton(player: player, isPlaying: isPlaying, size: 28) }
        }
        .frame(maxHeight: .infinity)
    }

    private func tall(_ title: String, _ artist: String, _ isPlaying: Bool) -> some View {
        let palette = artwork.palette(for: player.details?.artworkURL)
        return VStack(alignment: .leading, spacing: 10) {
            AlbumCover(url: player.details?.artworkURL, artwork: artwork, radius: 12)
                .frame(maxWidth: .infinity)
                .shadow(color: palette.glow.opacity(0.26), radius: 10, y: 4)
            names(title, artist)
            if let details = player.details, details.position != nil, details.duration != nil {
                PlaybackProgress(details: details, isPlaying: isPlaying, height: 4, showsTime: false)
            }
            PlaybackControls(player: player, isPlaying: isPlaying, size: 24, spacing: 14).frame(maxWidth: .infinity)
        }
    }

    private func names(_ title: String, _ artist: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).font(.system(size: 13, weight: .semibold))
            Text(verbatim: artist).font(.notchLabel).foregroundStyle(Theme.secondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Text(verbatim: detail).font(.notchLabel).foregroundStyle(Theme.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}
