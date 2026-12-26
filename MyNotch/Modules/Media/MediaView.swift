import SwiftUI

struct MediaView: View {
    let player: SpotifyPlayer
    let artwork: ArtworkStore

    var body: some View {
        switch player.status {
        case .unknown:
            ModuleMessage(symbol: "music.note", title: L10n.tr("Spotify 확인 중"), detail: L10n.tr("권한을 묻는 창이 나타나면 허용해 주세요"))
        case .notRunning:
            ModuleMessage(symbol: "music.note", title: L10n.tr("Spotify가 실행 중이 아닙니다"), detail: L10n.tr("Spotify를 열면 여기에 바로 나타납니다"))
        case .permissionDenied:
            ModuleMessage(
                symbol: "lock.fill", title: L10n.tr("Spotify 제어 권한이 꺼져 있습니다"),
                detail: L10n.tr("자동화 설정에서 MyNotch의 Spotify 항목을 켜 주세요")
            ) {
                Button(L10n.tr("자동화 설정 열기")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation")!)
                }
            }
        case .stopped:
            ModuleMessage(symbol: "music.note", title: L10n.tr("재생 중인 곡이 없습니다")) { PlaybackControls(player: player, isPlaying: false) }
        case .track(let title, let artist, let isPlaying):
            track(title, artist, isPlaying)
        case .failed(let code):
            ModuleMessage(
                symbol: "exclamationmark.triangle.fill", title: L10n.tr("Spotify 상태를 읽지 못했습니다"),
                detail: L10n.tr("오류 코드 %@", String(code))
            ) {
                Button(L10n.tr("다시 시도")) { player.refresh(askUser: true) }
            }
        }
    }

    private func track(_ title: String, _ artist: String, _ isPlaying: Bool) -> some View {
        HStack(spacing: 24) {
            AlbumCover(url: player.details?.artworkURL, artwork: artwork, radius: 20)
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: title)
                        .font(.system(size: 24, weight: .bold))
                        .lineLimit(2)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: artist).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    if let album = player.details?.album, !album.isEmpty {
                        Text(verbatim: album).font(.notchBody).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                }
                // 좁을 때는 여백부터 줄여 제목 두 줄을 지킨다.
                .layoutPriority(1)
                Spacer(minLength: 8).frame(maxHeight: 28)
                if let details = player.details, details.position != nil, details.duration != nil {
                    PlaybackProgress(details: details, isPlaying: isPlaying)
                    Spacer(minLength: 8).frame(maxHeight: 20)
                }
                PlaybackControls(player: player, isPlaying: isPlaying).frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            .padding(.trailing, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 받아 둔 커버, 없으면 레코드판. 화면에 있는 동안에만 커버를 받는다.
struct AlbumCover: View {
    let url: URL?
    let artwork: ArtworkStore
    let radius: CGFloat

    var body: some View {
        Color(white: 0.2)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = artwork.image(for: url) {
                    Image(decorative: image, scale: 2).resizable().scaledToFill()
                } else {
                    Record()
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline) }
            .accessibilityHidden(true)
            // 곡이나 설정이 바뀌면 다시 돈다.
            .task(id: artwork.isEnabled ? url : nil) { await artwork.load(url) }
    }
}

struct PlaybackControls: View {
    let player: SpotifyPlayer
    let isPlaying: Bool
    /// 이전, 다음 버튼의 크기. 재생 버튼은 이보다 크다.
    var size: CGFloat = 40
    var spacing: CGFloat = 16

    var body: some View {
        HStack(spacing: spacing) {
            skip(L10n.tr("이전 곡"), "backward.fill", player.previous)
            PlayButton(player: player, isPlaying: isPlaying, size: (size * 1.35).rounded())
            skip(L10n.tr("다음 곡"), "forward.fill", player.next)
        }
    }

    private func skip(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(IconButtonStyle(size: size))
            .help(label)
            .accessibilityLabel(label)
    }
}

struct PlayButton: View {
    let player: SpotifyPlayer
    let isPlaying: Bool
    let size: CGFloat

    var body: some View {
        let label = isPlaying ? L10n.tr("일시정지") : L10n.tr("재생")
        Button(action: player.playPause) { Image(systemName: isPlaying ? "pause.fill" : "play.fill") }
            .buttonStyle(IconButtonStyle(size: size))
            .help(label)
            .accessibilityLabel(label)
    }
}

/// 읽은 위치에서부터 시간이 흐른 만큼 스스로 나아간다. Spotify에 다시 묻지 않는다.
struct PlaybackProgress: View {
    let details: SpotifyPlayer.Details
    let isPlaying: Bool
    var height: CGFloat = 6
    var showsTime = true

    var body: some View {
        if isPlaying {
            // 초가 바뀌는 순간에 맞춰 1초마다 그린다.
            TimelineView(.periodic(from: details.readAt - (details.position ?? 0), by: 1)) { bar(at: $0.date) }
        } else {
            bar(at: details.readAt)
        }
    }

    private func bar(at date: Date) -> some View {
        let duration = details.duration ?? 0
        let elapsed = details.elapsed(at: date, isPlaying: isPlaying) ?? 0
        return VStack(spacing: 6) {
            Meter(progress: elapsed / duration, height: height)
            if showsTime {
                HStack {
                    Text(verbatim: elapsed.playbackTime)
                    Spacer()
                    Text(verbatim: duration.playbackTime)
                }
                .font(.notchNumber)
                .foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("재생 위치"))
        .accessibilityValue(L10n.tr("%@ 중 %@", duration.playbackTime, elapsed.playbackTime))
    }
}

extension TimeInterval {
    /// "3:05", 한 시간이 넘으면 "1:03:05".
    var playbackTime: String {
        // 초가 바뀌는 순간의 값은 소수 오차로 조금 모자랄 수 있다(64.9999999).
        let seconds = Int(self + 0.001)
        return Duration.seconds(seconds).formatted(.time(pattern: seconds < 3600 ? .minuteSecond : .hourMinuteSecond))
    }
}

/// 커버를 받지 않을 때 보여 주는 레코드판.
private struct Record: View {
    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            ZStack {
                Group {
                    Circle().fill(Color(white: 0.07))
                    ForEach(0..<7) { index in
                        Circle()
                            .strokeBorder(.white.opacity(index.isMultiple(of: 3) ? 0.10 : 0.05), lineWidth: 1)
                            .padding(side * (0.02 + 0.037 * Double(index)))
                    }
                    // 판에 비친 빛.
                    Circle().fill(AngularGradient(
                        stops: [0.0, 0.5, 1.0].flatMap { center in
                            [(-0.09, 0.0), (0, 0.13), (0.09, 0.0)].map { .init(color: .white.opacity($0.1), location: center + $0.0) }
                        }.filter { (0...1).contains($0.location) },
                        center: .center, angle: .degrees(-52)))
                }
                .padding(side * 0.06)
                Circle().fill(.tint).frame(width: side * 0.31)
                Circle().strokeBorder(.black.opacity(0.18), lineWidth: 1).frame(width: side * 0.23)
                Circle().fill(Color(white: 0.07)).frame(width: side * 0.04)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct MediaSettings: View {
    @Bindable var artwork: ArtworkStore

    var body: some View {
        Form {
            Section {
                Toggle(L10n.tr("앨범 커버 표시"), isOn: $artwork.isEnabled)
            } footer: {
                Text(L10n.tr("켜면 음악 화면이나 홈 카드를 볼 때 Spotify의 이미지 서버(i.scdn.co)에서 지금 곡의 커버를 내려받습니다. 커버는 메모리에만 잠시 두고 디스크에 저장하지 않습니다. 꺼져 있거나 받지 못하면 레코드판 그림을 보여 줍니다."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
