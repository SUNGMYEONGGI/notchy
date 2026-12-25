import SwiftUI

struct MediaView: View {
    let player: SpotifyPlayer

    var body: some View {
        VStack(spacing: 8) { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var content: some View {
        switch player.status {
        case .unknown:
            message("Spotify 확인 중", detail: "권한을 묻는 창이 나타나면 허용해 주세요")
        case .notRunning:
            message("Spotify가 실행 중이 아닙니다")
        case .permissionDenied:
            message("Spotify 제어 권한이 꺼져 있습니다", detail: "자동화 설정에서 MyNotch의 Spotify 항목을 켜 주세요")
            Button("자동화 설정 열기") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation")!)
            }
            .controlSize(.small)
        case .stopped:
            message("재생 중인 곡이 없습니다")
            controls(isPlaying: false)
        case .track(let title, let artist, let isPlaying):
            message(title, detail: artist)
            controls(isPlaying: isPlaying)
        case .failed(let code):
            message("Spotify 상태를 읽지 못했습니다", detail: "오류 코드 \(String(code))")
        }
    }

    @ViewBuilder
    private func message(_ title: String, detail: String? = nil) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: title).font(.headline)
            if let detail {
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
    }

    private func controls(isPlaying: Bool) -> some View {
        HStack(spacing: 16) {
            button("이전 곡", "backward.fill", player.previous)
            button(isPlaying ? "일시정지" : "재생", isPlaying ? "pause.fill" : "play.fill", player.playPause)
            button("다음 곡", "forward.fill", player.next)
        }
    }

    private func button(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2)
                .frame(width: 44, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
