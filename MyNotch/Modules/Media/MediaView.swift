// Step 0 Design Rationale
// 1. THE QUESTION: What song is playing right now, what line is being sung, and how do I control or jump within it?
// 2. THE METAPHOR: Now Playing desk stage — album sleeve casting color onto dark studio glass, paired with a bold synced lyric sheet and crisp physical circular play puck.
// 3. THE TEMPERATURE: Warm, immersive, late-night studio dark.
// 4. THE STAGE: Yes — the current track creates an album-tinted atmosphere filling the notch surface, with the cover and lyric sheet floating on top.

import SwiftUI

extension MusicApp {
    /// 재생 화면의 강조색. 화면 맨 위에서 `.tint`로 넣고 안쪽은 `.tint`만 쓴다.
    var accent: Color {
        self == .spotify ? Color(red: 0.118, green: 0.843, blue: 0.376) : Color(red: 1.0, green: 0.42, blue: 0.51)
    }
}

extension MusicPlayer {
    var notRunningTitle: String {
        guard let preferred else { return L10n.tr("음악 앱이 꺼져 있습니다", en: "No music app is running") }
        return L10n.tr("%@ 앱이 꺼져 있습니다", en: "%@ isn't running", preferred.name)
    }
    var notRunningDetail: String {
        guard let preferred else { return L10n.tr("Spotify나 Apple Music을 열면 바로 나타납니다", en: "Open Spotify or Apple Music to see it here") }
        return L10n.tr("%@ 앱을 열면 바로 나타납니다", en: "Open %@ to see it here", preferred.name)
    }
}

struct MediaView: View {
    let player: MusicPlayer
    let artwork: ArtworkStore
    let lyrics: LyricsStore

    @State private var showsFullLyrics = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        // Spotify 안내는 사용자가 고른 강조색을 그대로 쓴다.
        if player.app == .appleMusic { content.tint(player.app.accent) } else { content }
    }

    @ViewBuilder
    private var content: some View {
        let app = player.app
        switch player.status {
        case .unknown:
            ModuleMessage(symbol: "music.note", title: L10n.tr("%@ 확인 중", en: "Checking %@", app.name), detail: L10n.tr("권한을 묻는 창이 나타나면 허용해 주세요"))
        case .notRunning:
            ModuleMessage(symbol: "music.note", title: player.notRunningTitle, detail: player.notRunningDetail)
        case .permissionDenied:
            ModuleMessage(
                symbol: "lock.fill", title: L10n.tr("%@ 제어 권한이 꺼져 있습니다", en: "%@ control is disabled", app.name),
                detail: L10n.tr("자동화 설정에서 MyNotch의 %@ 항목을 켜 주세요", en: "Enable %@ under MyNotch in Automation settings", app.settingsName)
            ) {
                Button(L10n.tr("자동화 설정 열기")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation")!)
                }
            }
        case .stopped:
            ModuleMessage(symbol: "music.note", title: L10n.tr("재생 중인 곡이 없습니다")) { PlaybackControls(player: player, isPlaying: false) }
        case .track(_, let artist, let isPlaying):
            trackStage(title: player.title, artist: artist, isPlaying: isPlaying).tint(app.accent)
        case .failed(let code):
            ModuleMessage(
                symbol: "exclamationmark.triangle.fill", title: L10n.tr("%@ 상태를 읽지 못했습니다", en: "Couldn't read %@ status", app.name),
                detail: L10n.tr("오류 코드 %@", String(code))
            ) {
                Button(L10n.tr("다시 시도")) { player.refresh(askUser: true) }
            }
        }
    }

    private var openTitle: String { L10n.tr("%@ 열기", en: "Open %@", player.app.name) }

    private func trackStage(title: String, artist: String, isPlaying: Bool) -> some View {
        let details = player.details
        let album = details?.album ?? ""
        let artworkURL = details?.artworkURL
        let palette = artwork.palette(for: artworkURL, app: player.app)
        let query = LyricsQuery(title: title, artist: artist, album: album, duration: details?.duration)
        let trackLyrics = lyrics.isEnabled ? lyrics.lyrics(for: query) : nil
        let isLoadingLyrics = lyrics.isEnabled && (lyrics.isLoading(query) || (trackLyrics == nil && !query.title.isEmpty))
        let hasSyncedLyrics: Bool = {
            if case .synced(let lines) = trackLyrics, !lines.isEmpty { return true }
            return false
        }()
        let taskKey = lyrics.isEnabled ? query : nil
        let stageRadius: CGFloat = 18

        return ZStack {
            StageBackground(palette: palette, radius: stageRadius)

            Group {
                if let details, details.position != nil, details.duration != nil, isPlaying {
                    TimelineView(.periodic(from: details.readAt, by: hasSyncedLyrics ? 0.25 : 1.0)) { context in
                        let elapsed = details.elapsed(at: context.date, isPlaying: true) ?? 0
                        trackContent(
                            title: title, artist: artist, album: album, isPlaying: true,
                            details: details, elapsed: elapsed, palette: palette,
                            trackLyrics: trackLyrics, isLoadingLyrics: isLoadingLyrics
                        )
                    }
                } else {
                    let elapsed = details?.elapsed(at: details?.readAt ?? .now, isPlaying: false) ?? 0
                    trackContent(
                        title: title, artist: artist, album: album, isPlaying: isPlaying,
                        details: details, elapsed: elapsed, palette: palette,
                        trackLyrics: trackLyrics, isLoadingLyrics: isLoadingLyrics
                    )
                }
            }
            .padding(14)
        }
        .clipShape(.rect(cornerRadius: stageRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: stageRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.08))
                .allowsHitTesting(false)
        }
        .animation(reducesMotion ? nil : .easeInOut(duration: 0.45), value: palette)
        .animation(reducesMotion ? nil : .spring(duration: 0.32), value: showsFullLyrics)
        .onChange(of: lyrics.isEnabled) { _, enabled in
            if !enabled { showsFullLyrics = false }
        }
        .task(id: taskKey) {
            guard let query = taskKey else { return }
            await lyrics.load(query)
        }
    }

    @ViewBuilder
    private func trackContent(
        title: String, artist: String, album: String, isPlaying: Bool,
        details: MusicPlayer.Details?, elapsed: TimeInterval, palette: AlbumPalette,
        trackLyrics: TrackLyrics?, isLoadingLyrics: Bool
    ) -> some View {
        let activeIndex = trackLyrics?.activeIndex(at: elapsed)
        GeometryReader { geometry in
            let isCompact = geometry.size.height < 205
            if showsFullLyrics && lyrics.isEnabled {
                focusedLyricsLayout(
                    title: title, artist: artist, isPlaying: isPlaying,
                    details: details, elapsed: elapsed, palette: palette,
                    trackLyrics: trackLyrics, isLoadingLyrics: isLoadingLyrics,
                    activeIndex: activeIndex, isCompact: isCompact
                )
            } else {
                defaultLayout(
                    title: title, artist: artist, album: album, isPlaying: isPlaying,
                    details: details, elapsed: elapsed, palette: palette,
                    trackLyrics: trackLyrics, isLoadingLyrics: isLoadingLyrics,
                    activeIndex: activeIndex, isCompact: isCompact
                )
            }
        }
    }

    private func defaultLayout(
        title: String, artist: String, album: String, isPlaying: Bool,
        details: MusicPlayer.Details?, elapsed: TimeInterval, palette: AlbumPalette,
        trackLyrics: TrackLyrics?, isLoadingLyrics: Bool, activeIndex: Int?, isCompact: Bool
    ) -> some View {
        let showsPreviewCard = lyrics.isEnabled && (isLoadingLyrics || shouldShowPreview(for: trackLyrics))
        return HStack(spacing: isCompact ? 14 : 18) {
            coverButton(url: details?.artworkURL, isPlaying: isPlaying, palette: palette, radius: 14)

            VStack(alignment: .leading, spacing: isCompact ? 7 : 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.system(size: showsPreviewCard ? (isCompact ? 17 : 19) : 22, weight: .bold))
                        .lineLimit(showsPreviewCard ? 1 : 2)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 4) {
                        Text(verbatim: artist)
                            .font(.system(size: isCompact ? 12 : 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                        if !album.isEmpty {
                            Text(verbatim: "·")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.42))
                            Text(verbatim: album)
                                .font(.system(size: isCompact ? 11.5 : 12.5))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                    .lineLimit(1)
                }
                .layoutPriority(1)

                if showsPreviewCard {
                    LyricsPreviewCard(
                        lyrics: trackLyrics,
                        isLoading: isLoadingLyrics,
                        activeIndex: activeIndex,
                        palette: palette,
                        isCompact: isCompact
                    ) {
                        showsFullLyrics = true
                    }
                } else {
                    Spacer(minLength: 0)
                }

                VStack(spacing: isCompact ? 6 : 8) {
                    if let details, let duration = details.duration, details.position != nil {
                        PlaybackScrubber(
                            elapsed: elapsed, duration: duration,
                            isCompact: isCompact, showsTime: true
                        ) { target in
                            player.seek(to: target)
                        }
                    }
                    transportBar(isPlaying: isPlaying, compact: false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func focusedLyricsLayout(
        title: String, artist: String, isPlaying: Bool,
        details: MusicPlayer.Details?, elapsed: TimeInterval, palette: AlbumPalette,
        trackLyrics: TrackLyrics?, isLoadingLyrics: Bool, activeIndex: Int?, isCompact: Bool
    ) -> some View {
        let coverSide: CGFloat = isCompact ? 94 : 112
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: isCompact ? 6 : 8) {
                coverButton(url: details?.artworkURL, isPlaying: isPlaying, palette: palette, radius: 12)
                    .frame(width: coverSide, height: coverSide)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.system(size: 13.5, weight: .bold))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: artist)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let details, let duration = details.duration, details.position != nil {
                    PlaybackScrubber(
                        elapsed: elapsed, duration: duration,
                        isCompact: true, showsTime: true
                    ) { target in
                        player.seek(to: target)
                    }
                }
                transportBar(isPlaying: isPlaying, compact: true)
            }
            .frame(width: 174, alignment: .leading)
            .frame(maxHeight: .infinity)

            FullLyricsPane(
                lyrics: trackLyrics,
                isLoading: isLoadingLyrics,
                activeIndex: activeIndex,
                palette: palette
            ) { lineTime in
                player.seek(to: lineTime)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func coverButton(url: URL?, isPlaying: Bool, palette: AlbumPalette, radius: CGFloat) -> some View {
        Button { player.openApp() } label: {
            AlbumCover(url: url, artwork: artwork, radius: radius)
                .shadow(color: palette.glow.opacity(0.32), radius: 16, y: 6)
                .overlay(alignment: .bottomTrailing) {
                    if isPlaying {
                        Equalizer(isPlaying: true)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.62), in: .capsule)
                            .overlay { Capsule().strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
                            .padding(8)
                    }
                }
        }
        .buttonStyle(HoverBrightnessButtonStyle())
        .help(openTitle)
        .accessibilityLabel(openTitle)
    }

    private func transportBar(isPlaying: Bool, compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 0) {
            if !compact {
                Button { player.openApp() } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                        .frame(width: 30, height: 30)
                        .contentShape(.circle)
                }
                .buttonStyle(HoverBrightnessButtonStyle())
                .help(openTitle)
                .accessibilityLabel(openTitle)
                Spacer(minLength: 8)
            }

            PlaybackControls(
                player: player, isPlaying: isPlaying,
                size: compact ? 24 : 28,
                spacing: compact ? 10 : 18
            )

            if !compact {
                Spacer(minLength: 8)
            }

            if lyrics.isEnabled {
                lyricsToggleButton
            } else if !compact {
                Color.clear.frame(width: 30, height: 30).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var lyricsToggleButton: some View {
        let label = showsFullLyrics ? L10n.tr("가사 닫기") : L10n.tr("가사 펼치기")
        return Button { showsFullLyrics.toggle() } label: {
            VStack(spacing: 2) {
                Image(systemName: showsFullLyrics ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(showsFullLyrics ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(0.72)))
                Circle()
                    .fill(.tint)
                    .frame(width: 4, height: 4)
                    .opacity(showsFullLyrics ? 1 : 0)
            }
            .frame(width: 30, height: 30)
            .contentShape(.circle)
        }
        .buttonStyle(HoverBrightnessButtonStyle())
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(showsFullLyrics ? .isSelected : [])
    }

    private func shouldShowPreview(for lyrics: TrackLyrics?) -> Bool {
        switch lyrics {
        case .synced(let lines): !lines.isEmpty
        case .plain(let lines): !lines.isEmpty
        case .instrumental: true
        case .unavailable, nil: false
        }
    }
}

private struct StageBackground: View {
    let palette: AlbumPalette
    let radius: CGFloat

    var body: some View {
        ZStack {
            Color(red: 0.075, green: 0.078, blue: 0.088)
            RadialGradient(
                colors: [palette.glow.opacity(0.30), .clear],
                center: UnitPoint(x: 0.16, y: 0.25),
                startRadius: 12,
                endRadius: 340
            )
            RadialGradient(
                colors: [palette.cardFill.opacity(0.32), .clear],
                center: UnitPoint(x: 0.88, y: 0.86),
                startRadius: 10,
                endRadius: 280
            )
        }
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct LyricsPreviewCard: View {
    let lyrics: TrackLyrics?
    let isLoading: Bool
    let activeIndex: Int?
    let palette: AlbumPalette
    let isCompact: Bool
    let onExpand: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        Button(action: onExpand) {
            ZStack(alignment: .topTrailing) {
                VStack(alignment: .leading, spacing: isCompact ? 3 : 4) {
                    Spacer(minLength: 0)
                    content
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, isCompact ? 6 : 10)
                .padding(.trailing, 18)

                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(9)
                    .accessibilityHidden(true)
            }
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.cardFill)
                    .overlay {
                        LinearGradient(
                            colors: [.white.opacity(0.08), .clear],
                            startPoint: .top, endPoint: .bottom
                        )
                        .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.cardBorder)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(HoverBrightnessButtonStyle())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(L10n.tr("가사 펼치기"))
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(L10n.tr("가사 펼치기"))
        .animation(reducesMotion ? nil : .easeInOut(duration: 0.22), value: activeIndex)
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            HStack(spacing: 6) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .accessibilityHidden(true)
                Text(L10n.tr("가사 불러오는 중…"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
            }
        } else {
            switch lyrics {
            case .synced(let lines) where !lines.isEmpty:
                syncedPreview(lines)
            case .plain(let lines) where !lines.isEmpty:
                plainPreview(lines)
            case .instrumental:
                Label(L10n.tr("연주곡"), systemImage: "waveform")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func syncedPreview(_ lines: [LyricLine]) -> some View {
        if let active = activeIndex, lines.indices.contains(active) {
            if !isCompact && active > 0 {
                Text(verbatim: lines[active - 1].text)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
            }
            Text(verbatim: lines[active].text)
                .font(.system(size: isCompact ? 13.5 : 14.5, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(isCompact ? 1 : 2)
                .id(lines[active].id)
                .transition(reducesMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
            if active + 1 < lines.count {
                Text(verbatim: lines[active + 1].text)
                    .font(.system(size: isCompact ? 11.5 : 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.56))
                    .lineLimit(1)
            }
        } else {
            Text(verbatim: "♪ …")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(.white.opacity(0.88))
            if let first = lines.first {
                Text(verbatim: first.text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.56))
                    .lineLimit(1)
            }
        }
    }

    private func plainPreview(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(lines.prefix(isCompact ? 2 : 3).enumerated()), id: \.offset) { offset, line in
                Text(verbatim: line)
                    .font(.system(size: offset == 0 ? 13.5 : 12, weight: offset == 0 ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(offset == 0 ? 0.92 : 0.56))
                    .lineLimit(1)
            }
        }
    }

    private var accessibilityText: String {
        if isLoading { return L10n.tr("가사 불러오는 중…") }
        switch lyrics {
        case .synced(let lines):
            if let active = activeIndex, lines.indices.contains(active) { return lines[active].text }
            return lines.first?.text ?? L10n.tr("가사")
        case .plain(let lines):
            return lines.prefix(2).joined(separator: " ")
        case .instrumental:
            return L10n.tr("연주곡")
        case .unavailable, nil:
            return L10n.tr("가사 없음")
        }
    }
}

private struct FullLyricsPane: View {
    let lyrics: TrackLyrics?
    let isLoading: Bool
    let activeIndex: Int?
    let palette: AlbumPalette
    let onSeek: (TimeInterval) -> Void

    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        Group {
            if isLoading {
                VStack(spacing: 8) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .accessibilityHidden(true)
                    Text(L10n.tr("가사 불러오는 중…"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch lyrics {
                case .synced(let lines) where !lines.isEmpty:
                    syncedScroll(lines)
                case .plain(let lines) where !lines.isEmpty:
                    plainScroll(lines)
                case .instrumental:
                    Label(L10n.tr("연주곡"), systemImage: "waveform")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                default:
                    Label(L10n.tr("가사 없음"), systemImage: "music.note")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(palette.cardFill)
                .overlay {
                    LinearGradient(
                        colors: [.white.opacity(0.08), .clear],
                        startPoint: .top, endPoint: .bottom
                    )
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.cardBorder)
                .allowsHitTesting(false)
        }
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
    }

    private func syncedScroll(_ lines: [LyricLine]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    Color.clear.frame(height: 14)
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        let isActive = index == activeIndex
                        let isPast = activeIndex.map { index < $0 } ?? false
                        Button { onSeek(line.time) } label: {
                            Text(verbatim: line.text)
                                .font(.system(size: isActive ? 15.5 : 13.5, weight: isActive ? .bold : .medium))
                                .foregroundStyle(isActive ? .white : isPast ? .white.opacity(0.38) : .white.opacity(0.62))
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(HoverBrightnessButtonStyle())
                        .id(line.id)
                        .accessibilityHint(L10n.tr("가사 구간으로 이동"))
                        .accessibilityAddTraits(isActive ? .isSelected : [])
                    }
                    Color.clear.frame(height: 24)
                }
                .padding(.horizontal, 14)
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.12),
                        .init(color: .black, location: 0.86),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .onAppear {
                if let active = activeIndex, lines.indices.contains(active) {
                    proxy.scrollTo(lines[active].id, anchor: .center)
                }
            }
            .onChange(of: activeIndex) { _, next in
                guard let next, lines.indices.contains(next) else { return }
                if reducesMotion {
                    proxy.scrollTo(lines[next].id, anchor: .center)
                } else {
                    withAnimation(.spring(duration: 0.38)) {
                        proxy.scrollTo(lines[next].id, anchor: .center)
                    }
                }
            }
        }
    }

    private func plainScroll(_ lines: [String]) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 8) {
                Color.clear.frame(height: 10)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Color.clear.frame(height: 14)
            }
            .padding(.horizontal, 14)
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.08),
                    .init(color: .black, location: 0.88),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
    }
}

struct PlaybackScrubber: View {
    let elapsed: TimeInterval
    let duration: TimeInterval
    var isCompact = false
    var showsTime = true
    var onSeek: ((TimeInterval) -> Void)?

    @State private var isHovering = false
    @State private var dragProgress: Double?

    var body: some View {
        let baseProgress = duration > 0 ? min(max(elapsed / duration, 0), 1) : 0
        let displayedProgress = dragProgress ?? baseProgress
        let displayedTime = dragProgress.map { $0 * duration } ?? elapsed
        let isInteractive = onSeek != nil && duration > 0
        let isActive = isHovering || dragProgress != nil

        VStack(spacing: isCompact ? 4 : 5) {
            GeometryReader { geometry in
                let width = max(geometry.size.width, 1)
                let fillWidth = max(4, width * displayedProgress)
                let knobSize: CGFloat = isActive ? 10 : 0
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.18))
                        .frame(height: 4)
                    Capsule()
                        .fill(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                        .frame(width: fillWidth, height: 4)
                    if isInteractive && isActive {
                        Circle()
                            .fill(.white)
                            .frame(width: knobSize, height: knobSize)
                            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                            .offset(x: min(max(width * displayedProgress - knobSize / 2, 0), max(0, width - knobSize)))
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard isInteractive else { return }
                            dragProgress = min(max(value.location.x / width, 0), 1)
                        }
                        .onEnded { value in
                            guard isInteractive, let onSeek else { return }
                            let target = min(max(value.location.x / width, 0), 1) * duration
                            dragProgress = nil
                            onSeek(target)
                        }
                )
            }
            .frame(height: 12)
            .onHover { isHovering = $0 }

            if showsTime {
                HStack {
                    Text(verbatim: displayedTime.playbackTime)
                    Spacer()
                    Text(verbatim: duration.playbackTime)
                }
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.64))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("재생 위치"))
        .accessibilityValue(L10n.tr("%@ 중 %@", duration.playbackTime, displayedTime.playbackTime))
    }
}

struct Equalizer: View {
    let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        Group {
            if isPlaying && !reducesMotion {
                TimelineView(.animation(minimumInterval: 0.12)) { context in
                    bars(phase: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                bars(phase: 0)
            }
        }
        .frame(width: 11, height: 10, alignment: .bottom)
        .accessibilityHidden(true)
    }

    private func bars(phase: TimeInterval) -> some View {
        let heights: [CGFloat] = isPlaying && !reducesMotion
            ? [
                CGFloat(4.0 + 5.5 * abs(sin(phase * 4.2 + 0.1))),
                CGFloat(4.0 + 6.0 * abs(sin(phase * 5.1 + 1.4))),
                CGFloat(4.0 + 5.0 * abs(sin(phase * 3.8 + 2.6))),
            ]
            : [4, 7, 5]
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(.tint)
                    .frame(width: 2.3, height: heights[index])
            }
        }
    }
}

/// 받아 둔 커버, 없으면 레코드판. 화면에 있는 동안에만 커버를 받는다.
struct AlbumCover: View {
    let url: URL?
    let artwork: ArtworkStore
    let radius: CGFloat

    var body: some View {
        Color(white: 0.18)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = artwork.image(for: url) {
                    Image(decorative: image, scale: 2).resizable().scaledToFill()
                } else {
                    Record()
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.12)) }
            .accessibilityHidden(true)
            // 곡이나 설정이 바뀌면 다시 돈다.
            .task(id: artwork.isEnabled ? url : nil) { await artwork.load(url) }
    }
}

struct PlaybackControls: View {
    let player: MusicPlayer
    let isPlaying: Bool
    /// 이전, 다음 버튼의 크기. 재생 버튼은 이보다 크다.
    var size: CGFloat = 28
    var spacing: CGFloat = 18

    var body: some View {
        HStack(spacing: spacing) {
            skip(L10n.tr("이전 곡"), "backward.end.fill", player.previous)
            PlayButton(player: player, isPlaying: isPlaying, size: (size * 1.36).rounded())
            skip(L10n.tr("다음 곡"), "forward.end.fill", player.next)
        }
    }

    private func skip(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.56, weight: .semibold))
                .foregroundStyle(.white.opacity(0.84))
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(HoverBrightnessButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

struct PlayButton: View {
    let player: MusicPlayer
    let isPlaying: Bool
    let size: CGFloat

    var body: some View {
        let label = isPlaying ? L10n.tr("일시정지") : L10n.tr("재생")
        Button(action: player.playPause) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(.black)
                .offset(x: isPlaying ? 0 : size * 0.03)
                .frame(width: size, height: size)
                .background(.white, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(HoverBrightnessButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct HoverBrightnessButtonStyle: ButtonStyle {
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.10 : isHovering ? 0.08 : 0)
            .scaleEffect(configuration.isPressed && !reducesMotion ? 0.94 : 1)
            .animation(reducesMotion ? nil : .spring(duration: 0.18), value: configuration.isPressed)
            .onHover { isHovering = $0 }
    }
}

/// 읽은 위치에서부터 시간이 흐른 만큼 스스로 나아간다. 음악 앱에 다시 묻지 않는다.
struct PlaybackProgress: View {
    let details: MusicPlayer.Details
    let isPlaying: Bool
    var height: CGFloat = 4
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
            GeometryReader { geometry in
                let width = max(geometry.size.width, 1)
                let progress = duration > 0 ? min(max(elapsed / duration, 0), 1) : 0
                Capsule().fill(.white.opacity(0.18))
                Capsule().fill(.white).frame(width: max(height, width * progress))
            }
            .frame(height: height)
            .accessibilityHidden(true)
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
    @Bindable var player: MusicPlayer
    @Bindable var artwork: ArtworkStore
    @Bindable var lyrics: LyricsStore

    var body: some View {
        Form {
            Section {
                Picker(L10n.tr("플레이어", en: "Player"), selection: $player.preferred) {
                    Text(L10n.tr("자동", en: "Automatic")).tag(MusicApp?.none)
                    ForEach(MusicApp.allCases, id: \.self) { Text(verbatim: $0.name).tag(MusicApp?.some($0)) }
                }
            } footer: {
                Text(L10n.tr(
                    "자동은 재생 중인 앱을 보여 주고, 둘 다 켜져 있으면 Spotify를 먼저 봅니다. Apple Music 권한은 Spotify가 꺼져 있고 Apple Music이 켜져 있을 때 음악 탭을 열면 묻습니다.",
                    en: "Automatic shows whichever app is playing and checks Spotify first. Permission for Apple Music is requested only when you open Media while Apple Music is running and Spotify isn't."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(L10n.tr("앨범 커버 표시"), isOn: $artwork.isEnabled)
            } footer: {
                Text(L10n.tr(
                    "Spotify 커버는 공식 Spotify 이미지 서버에서 내려받고, Apple Music 커버는 앱에서 바로 읽습니다. 커버는 메모리에만 잠시 두고 디스크에 저장하지 않습니다. 꺼져 있거나 받지 못하면 레코드판 그림을 보여 줍니다.",
                    en: "Spotify covers are downloaded from official Spotify image servers. Apple Music covers are read directly from the app. Covers stay in memory only and aren't saved to disk. Shows a vinyl record when off or unavailable."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(L10n.tr("실시간 가사 표시"), isOn: $lyrics.isEnabled)
            } footer: {
                Text(L10n.tr("켜면 음악 화면을 볼 때 lrclib.net에서 현재 곡의 동기화 가사(LRC)를 내려받습니다. 가사는 메모리에만 잠시 두고, ~/Library/Application Support/MyNotch/lyrics 폴더의 .lrc 파일도 우선 읽습니다."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
