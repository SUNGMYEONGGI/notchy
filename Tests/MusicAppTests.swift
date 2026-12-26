import AppKit
import Synchronization
import Testing
@testable import MyNotch

/// 두 음악 앱을 함께 쓸 때와 Apple Music에만 있는 동작.
struct MusicAppTests {
    let spotify = FakeSpotify()
    let music = FakeSpotify(.appleMusic)
    let defaults = MemoryDefaults()
    let player: MusicPlayer

    init() { player = MusicPlayer(transport: FakeSpotify.transport(spotify, music), defaults: defaults) }

    private func isShowing(_ app: MusicApp, playing: Bool) -> Bool {
        if player.app == app, case .track(_, _, playing) = player.status { true } else { false }
    }

    @Test func appleMusicUsesItsOwnCodesAndSeconds() async throws {
        spotify.state.withLock { $0.pid = nil }
        player.refresh(askUser: true)
        try await waitUntil { player.status == .track(title: "사과", artist: "밴드", isPlaying: true) }
        #expect(player.app == .appleMusic)
        #expect(player.details?.duration == 200, "초 단위")
        #expect(player.details?.artworkURL == URL(string: "apple-music:A1B2"))
        #expect(music.count("aUrl") == 0)

        player.next()
        try await waitUntil { music.count("Next") == 1 }
        player.playPause()
        try await waitUntil { music.count("PlPs") == 1 }
        #expect(music.state.withLock { $0.suites } == ["hook"])

        music.state.withLock { $0.playerState = "kPSF" }
        player.refresh(askUser: false)
        try await waitUntil { music.count("pPlS") == 4 && isShowing(.appleMusic, playing: true) }
        #expect(spotify.asked.isEmpty)
    }

    @Test func spotifyKeepsItsSuite() async throws {
        player.playPause()
        try await waitUntil { spotify.count("PlPs") == 1 }
        #expect(spotify.state.withLock { $0.suites } == ["spfy"])
    }

    @Test func automaticFollowsThePlayingAppAndPrefersSpotify() async throws {
        player.refresh(askUser: true)
        try await waitUntil { isShowing(.spotify, playing: true) }
        #expect(music.asked.isEmpty, "Spotify가 재생 중이면 Apple Music에는 묻지 않음")

        spotify.state.withLock { $0.playerState = "kPSp" }
        player.refresh(askUser: true)
        try await waitUntil { isShowing(.appleMusic, playing: true) }
        #expect(music.asked == [false], "Spotify가 켜져 있으면 Apple Music 권한 창을 띄우지 않음")

        // 멈춘 곡을 다시 재생할 수 있도록 보던 앱에 머문다.
        music.state.withLock { $0.playerState = "kPSp" }
        player.playPause()
        try await waitUntil { isShowing(.appleMusic, playing: false) }
        #expect(music.count("PlPs") == 1)
        #expect(spotify.count("PlPs") == 0)

        music.state.withLock { $0.playerState = "kPSS" }
        player.refresh(askUser: false)
        try await waitUntil { isShowing(.spotify, playing: false) }
    }

    @Test func unapprovedAppleMusicNeverHidesSpotify() async throws {
        spotify.state.withLock { $0.playerState = "kPSp" }
        music.state.withLock { $0.permission = -1744 }
        player.refresh(askUser: true)
        try await waitUntil { isShowing(.spotify, playing: false) }
        #expect(music.asked == [false])
        #expect(music.events.isEmpty)
    }

    @Test func appleMusicIsAskedOnlyWhenOpenedWithSpotifyOff() async throws {
        spotify.state.withLock { $0.pid = nil }
        let module = MediaModule(transport: FakeSpotify.transport(spotify, music), defaults: defaults, fetchLyrics: { _ in .unavailable })
        defer { module.stop() }
        module.start()
        module.willShowHomeCard()
        // 다른 테스트가 보낸 앱 실행 알림에도 다시 읽으므로 횟수는 보지 않는다.
        try await waitUntil { music.asked.count >= 2 }
        #expect(!music.asked.contains(true))
        module.didOpen()
        try await waitUntil { music.asked.contains(true) }
        #expect(spotify.asked.isEmpty)
    }

    @Test func choiceIsSavedAndOnlyThatAppIsUsed() async throws {
        player.preferred = .appleMusic
        #expect(player.app == .appleMusic)
        player.refresh(askUser: true)
        try await waitUntil { isShowing(.appleMusic, playing: true) }
        #expect(music.asked == [true])
        #expect(spotify.asked.isEmpty)
        #expect(MusicPlayer(transport: music.transport, defaults: defaults).preferred == .appleMusic)

        music.state.withLock { $0.pid = nil }
        player.refresh(askUser: false)
        #expect(player.status == .notRunning)
        #expect(spotify.asked.isEmpty, "고른 앱이 꺼져 있어도 다른 앱으로 넘어가지 않음")
        player.preferred = nil
        #expect(MusicPlayer(transport: music.transport, defaults: defaults).preferred == nil)
    }

    @Test func lateReplyFromTheOtherAppIsDropped() async throws {
        let gate = DispatchSemaphore(value: 0)
        spotify.gate.withLock { $0 = gate }
        player.refresh(askUser: true)
        try await waitUntil { spotify.asked.count == 1 }
        player.preferred = .appleMusic
        #expect(player.status == .unknown)
        player.refresh(askUser: false)
        gate.signal()
        try await waitUntil { isShowing(.appleMusic, playing: true) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(player.status == .track(title: "사과", artist: "밴드", isPlaying: true))
        #expect(player.details?.album == "나무")
    }

    @Test func streamsWithoutLengthStillShow() async throws {
        spotify.state.withLock { $0.pid = nil }
        music.state.withLock {
            $0.texts = ["pnam": "새벽 라디오", "pArt": "", "pStT": "가수 - 신곡"]
            $0.numbers = ["pPos": 3]
        }
        player.refresh(askUser: false)
        try await waitUntil { player.status == .track(title: "가수 - 신곡", artist: "새벽 라디오", isPlaying: true) }
        let details = try #require(player.details)
        #expect(details.elapsed(at: .now, isPlaying: true) == nil)
        #expect(details.artworkURL == nil)

        // 보관함에 없는 곡은 `current track` 자체를 읽지 못할 수 있다.
        music.state.withLock { $0.texts = [:]; $0.replyErrors = ["pnam": -1728] }
        player.refresh(askUser: false)
        try await waitUntil { player.status == .track(title: "", artist: "", isPlaying: true) }
        #expect(player.title == "Apple Music")
    }

    @Test func appleMusicCoverIsReadOncePerTrackAndLimited() async throws {
        spotify.state.withLock { $0.pid = nil }
        music.state.withLock { $0.artwork = FakeImageServer.png(side: 700) }
        let module = MediaModule(
            transport: FakeSpotify.transport(spotify, music), defaults: defaults, fetchArtwork: { _ in throw URLError(.unsupportedURL) })
        let url = URL(string: "apple-music:A1B2")!
        await module.artwork.load(url)
        await module.artwork.load(url)
        #expect(module.artwork.image(for: url)?.width == 640)
        #expect(music.count("pRaw") == 1)

        // 읽는 사이 곡이 바뀌었거나, 너무 크거나, 그림이 아니면 버린다.
        let next = URL(string: "apple-music:NEXT")!
        await module.artwork.load(next)
        #expect(module.artwork.image(for: next) == nil)
        for data in [Data(count: ArtworkDownload.maxRawBytes + 1), Data("text".utf8)] {
            music.state.withLock { $0.artwork = data; $0.texts["pPIS"] = "NEXT" }
            await module.artwork.load(next)
            #expect(module.artwork.image(for: next) == nil)
        }
    }

    // MARK: 셔플, 반복, 볼륨

    @Test func spotifyRepeatsOnlyOnAndOff() async throws {
        player.refresh(askUser: false)
        try await waitUntil { player.details?.repeatMode == .off }
        player.toggleShuffle()
        try await waitUntil { player.details?.isShuffled == true }
        player.cycleRepeat()
        try await waitUntil { player.details?.repeatMode == .all }
        #expect(spotify.state.withLock { $0.bools } == ["pShu": true, "pRep": true])
        player.cycleRepeat()
        try await waitUntil { player.details?.repeatMode == .off }
    }

    @Test func appleMusicRepeatsAllThenOne() async throws {
        player.preferred = .appleMusic
        player.refresh(askUser: false)
        try await waitUntil { player.details?.repeatMode == .off }
        for (mode, code) in [(MusicPlayer.RepeatMode.all, "kAll"), (.one, "kRp1"), (.off, "kRpO")] {
            player.cycleRepeat()
            try await waitUntil { player.details?.repeatMode == mode }
            #expect(music.state.withLock { $0.enums["pRpt"] } == code)
        }
        player.toggleShuffle()
        try await waitUntil { player.details?.isShuffled == true }
        #expect(music.state.withLock { $0.bools } == ["pShE": true])
    }

    @Test func unreadableOptionsAreHiddenAndDoNothing() async throws {
        spotify.state.withLock { $0.replyErrors = ["pShu": -1728, "pRep": -1728, "pVol": -1728] }
        player.refresh(askUser: false)
        try await waitUntil { player.details != nil }
        #expect(player.details?.isShuffled == nil && player.details?.repeatMode == nil && player.volume == nil)
        player.toggleShuffle()
        player.cycleRepeat()
        player.setVolume(10)
        try await Task.sleep(for: .milliseconds(50))
        #expect(spotify.count("pVol") == 1, "읽기만 함")
    }

    @Test func draggingVolumeSendsOnlyTheLastValue() async throws {
        player.refresh(askUser: false)
        try await waitUntil { player.volume == 60 }
        let gate = DispatchSemaphore(value: 0)
        spotify.gate.withLock { $0 = gate }
        for value in [50, 40, 30, 20] { player.setVolume(value) }
        #expect(player.volume == 20, "보내는 동안에도 고른 값을 보여 줌")
        spotify.gate.withLock { $0 = nil }
        gate.signal()
        try await waitUntil { spotify.state.withLock { $0.volumes } == [50, 20] }
        try await waitUntil { player.details?.volume == 20 }
        player.setVolume(500)
        try await waitUntil { player.details?.volume == 100 }
        #expect(spotify.asked == [false, false, false, false], "볼륨을 바꿀 때는 권한을 묻지 않음")
    }

    @Test func volumeForOneAppIsNotSentToTheOther() async throws {
        player.refresh(askUser: false)
        try await waitUntil { player.volume == 60 }
        let gate = DispatchSemaphore(value: 0)
        spotify.gate.withLock { $0 = gate }
        player.setVolume(50)
        player.setVolume(10)
        player.preferred = .appleMusic
        player.refresh(askUser: false)
        spotify.gate.withLock { $0 = nil }
        gate.signal()
        try await waitUntil { isShowing(.appleMusic, playing: true) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(music.state.withLock { $0.volumes }.isEmpty)
        #expect(player.volume == 60)
    }

    // MARK: 접힌 노치

    @Test func compactCoverIsFetchedOncePerTrackAndFollowsSettings() async throws {
        let fetched = Mutex<[String]>([])
        let module = MediaModule(transport: spotify.transport, defaults: defaults, fetchLyrics: { _ in .unavailable }, fetchArtwork: { url in
            fetched.withLock { $0.append(url.lastPathComponent) }
            return FakeImageServer.image(side: 8)
        })
        defer { module.stop() }
        module.start()
        try await waitUntil { module.compact?.image != nil }
        #expect(module.compact?.isPlaying == true)
        for _ in 0..<3 { module.willShowHomeCard() }
        await module.artwork.load(URL(string: "https://i.scdn.co/image/a"))
        #expect(fetched.withLock { $0 } == ["a"])

        spotify.state.withLock { $0.texts["aUrl"] = "https://i.scdn.co/image/b" }
        module.willShowHomeCard()
        try await waitUntil { fetched.withLock { $0 } == ["a", "b"] }

        // 표시를 끄거나 커버 설정을 끄면 곡이 바뀌어도 받지 않는다.
        module.artwork.showsInCompact = false
        #expect(module.compact == CompactContent(symbol: "music.note", text: "곡"))
        #expect(!ArtworkStore(defaults: defaults, fetch: { _ in throw URLError(.unknown) }).showsInCompact)
        for change in [{ }, { module.artwork.showsInCompact = true; module.artwork.isEnabled = false }] {
            change()
            spotify.state.withLock { $0.texts["aUrl"] = "https://i.scdn.co/image/c"; $0.texts["pAlb"] = UUID().uuidString }
            let album = spotify.state.withLock { $0.texts["pAlb"] }
            module.willShowHomeCard()
            try await waitUntil { module.player.details?.album == album }
        }
        #expect(fetched.withLock { $0 } == ["a", "b"])
        #expect(module.compact == CompactContent(symbol: "music.note", text: "곡", isPlaying: true), "커버가 없으면 기호")
    }

    @Test func hiddenCompactInfoDownloadsNothing() async throws {
        defaults.set(false, forKey: "showsCompact")
        let module = MediaModule(transport: spotify.transport, defaults: defaults, fetchLyrics: { _ in
            Issue.record("보이지 않는 가사를 받음")
            return .unavailable
        }, fetchArtwork: { _ in
            Issue.record("보이지 않는 커버를 받음")
            throw URLError(.unknown)
        })
        module.willShowHomeCard()
        try await waitUntil { module.player.details != nil }
        #expect(module.artwork.compactURL == nil)
    }

    @Test func wingMakesRoomForCoverAndEqualizer() {
        let plain = CompactContent(symbol: "music.note", text: "곡")
        let full = CompactContent(symbol: "music.note", text: "곡", image: FakeImageServer.image(side: 1), isPlaying: true)
        #expect(Wing(full, maxWidth: 200).width == Wing(plain, maxWidth: 200).width + 2 + Wing.spacing + Equalizer.size.width)
        let long = CompactContent(symbol: "music.note", text: String(repeating: "긴 제목 ", count: 20), isPlaying: true)
        #expect(Wing.choose(notice: nil, modules: [long]).first?.width == 125)
    }

    @Test func equalizerMovesOnlyWhenAllowed() {
        let window = NSWindow(contentRect: CGRect(x: -9000, y: -9000, width: 20, height: 20), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = EqualizerView()
        window.contentView = view
        #expect(!view.isAnimating)
        view.isMoving = true
        #expect(view.isAnimating)
        window.contentView = nil
        #expect(!view.isAnimating)
        window.contentView = view
        #expect(view.isAnimating)
        view.isMoving = false
        #expect(!view.isAnimating)
    }
}
