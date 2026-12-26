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
        let module = MediaModule(transport: FakeSpotify.transport(spotify, music), defaults: defaults)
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
}
