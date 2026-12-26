import Foundation
import Synchronization
import Testing
@testable import MyNotch

nonisolated final class FakeLyricsServer: URLProtocol {
    static let requests = Mutex<[URLRequest]>([])
    static let handler = Mutex<(@Sendable (URL) -> (status: Int, body: Data, headers: [String: String]))?>(nil)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        Self.requests.withLock { $0.append(request) }
        if url.path == "/redirect" {
            let next = URLRequest(url: URL(string: "https://example.com/evil")!)
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": "https://example.com/evil"])!
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let responder = Self.handler.withLock { $0 }
        let result: (status: Int, body: Data, headers: [String: String]) = responder?(url) ?? (404, Data(), [:])
        let response = HTTPURLResponse(url: url, statusCode: result.status, httpVersion: nil, headerFields: result.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: result.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized)
struct LyricsTests {
    @Test func parsesLRCTimestampsOffsetAndInlineTags() {
        let raw = """
        [ti:Sample Song]
        [ar:Artist]
        [offset:500]
        [00:10.00] First line
        [00:20.125][00:40.5] <00:20.12>Chorus <00:21.00>line
        [00:05.00]
        [00:12.50] Second line
        """
        let lines = LRCParser.parse(raw)
        #expect(lines.count == 4)
        #expect(lines[0] == LyricLine(id: 0, time: 9.5, text: "First line"))
        #expect(lines[1] == LyricLine(id: 1, time: 12.0, text: "Second line"))
        #expect(lines[2] == LyricLine(id: 2, time: 19.625, text: "Chorus line"))
        #expect(lines[3] == LyricLine(id: 3, time: 40.0, text: "Chorus line"))

        let lyrics = TrackLyrics.synced(lines)
        #expect(lyrics.activeIndex(at: 5.0) == nil)
        #expect(lyrics.activeIndex(at: 10.4) == 0)
        #expect(lyrics.activeIndex(at: 15.0) == 1)
        #expect(lyrics.activeIndex(at: 99.0) == 3)
        #expect(TrackLyrics.plain(["a"]).activeIndex(at: 1) == nil)
        #expect(TrackLyrics.instrumental.activeIndex(at: 1) == nil)
        #expect(TrackLyrics.unavailable.activeIndex(at: 1) == nil)
    }

    @Test func allowlistRejectsNonLRCLibURLsAndRedirects() async throws {
        #expect(LyricsDownload.isAllowed(URL(string: "https://lrclib.net/api/get?track_name=a")!))
        for bad in [
            "http://lrclib.net/api/get",
            "https://example.com/api/get",
            "https://lrclib.net.example.com/api/get",
            "https://lrclib.net:8443/api/get",
            "https://user@lrclib.net/api/get",
            "file:///etc/passwd",
        ] {
            #expect(!LyricsDownload.isAllowed(URL(string: bad)!), "\(bad)")
        }

        let session = LyricsDownload.makeSession(protocolClasses: [FakeLyricsServer.self])
        defer { session.invalidateAndCancel() }
        FakeLyricsServer.requests.withLock { $0 = [] }
        let redirectURL = URL(string: "https://lrclib.net/redirect")!
        let (_, response) = try await session.data(from: redirectURL)
        #expect((response as? HTTPURLResponse)?.statusCode == 302)
        #expect(FakeLyricsServer.requests.withLock { $0.map(\.url?.host) } == ["lrclib.net"])
    }

    @Test func fetchesExactSearchFallbackInstrumentalPlainAndRespectsLimit() async throws {
        let session = LyricsDownload.makeSession(protocolClasses: [FakeLyricsServer.self])
        defer { session.invalidateAndCancel() }
        let query = LyricsQuery(title: "Rainy day (Feat. ASH ISLAND, Skinny Brown)", artist: "PATEKO", album: "Rainy day", duration: 219)

        // 1) /api/get exact synced hit
        FakeLyricsServer.handler.withLock {
            $0 = { url in
                guard url.path == "/api/get" else { return (404, Data(), [:]) }
                let json = #"{"syncedLyrics":"[00:10.00] Rain falls\n[00:20.00] Still waiting","plainLyrics":"Rain falls"}"#
                return (200, Data(json.utf8), ["Content-Type": "application/json"])
            }
        }
        let exact = try await LyricsDownload.fetch(query, session: session, localDirectory: nil)
        #expect(exact == .synced([LyricLine(id: 0, time: 10, text: "Rain falls"), LyricLine(id: 1, time: 20, text: "Still waiting")]))

        // 2) /api/get 404 -> /api/search with cleaned title + duration scoring
        FakeLyricsServer.handler.withLock {
            $0 = { url in
                if url.path == "/api/get" { return (404, Data(), [:]) }
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                #expect(items.first { $0.name == "track_name" }?.value == "Rainy day")
                #expect(items.first { $0.name == "artist_name" }?.value == "PATEKO")
                let json = """
                [
                  {"trackName":"Rainy day","artistName":"Other","duration":100,"syncedLyrics":"[00:01.00] Wrong"},
                  {"trackName":"Rainy day","artistName":"PATEKO","duration":220,"syncedLyrics":"[00:23.67] 비가 와"}
                ]
                """
                return (200, Data(json.utf8), ["Content-Type": "application/json"])
            }
        }
        let searched = try await LyricsDownload.fetch(query, session: session, localDirectory: nil)
        #expect(searched == .synced([LyricLine(id: 0, time: 23.67, text: "비가 와")]))

        // 길이가 다른 녹음의 시간은 맞지 않으므로 글만 쓴다.
        FakeLyricsServer.handler.withLock {
            $0 = { url in
                if url.path == "/api/get" { return (404, Data(), [:]) }
                return (200, Data(#"[{"trackName":"Rainy day","artistName":"PATEKO","duration":300,"syncedLyrics":"[00:01.00] 다른 녹음"}]"#.utf8), [:])
            }
        }
        #expect(try await LyricsDownload.fetch(query, session: session, localDirectory: nil) == .plain(["다른 녹음"]))

        // 3) Instrumental
        FakeLyricsServer.handler.withLock {
            $0 = { _ in (200, Data(#"{"instrumental":true}"#.utf8), [:]) }
        }
        #expect(try await LyricsDownload.fetch(query, session: session, localDirectory: nil) == .instrumental)

        // 4) Plain fallback
        FakeLyricsServer.handler.withLock {
            $0 = { url in
                if url.path == "/api/get" { return (200, Data(#"{"plainLyrics":"Line 1\nLine 2"}"#.utf8), [:]) }
                return (200, Data("[]".utf8), [:])
            }
        }
        #expect(try await LyricsDownload.fetch(query, session: session, localDirectory: nil) == .plain(["Line 1", "Line 2"]))

        // 5) Size limit
        FakeLyricsServer.handler.withLock {
            $0 = { _ in (200, Data(count: LyricsDownload.maxBytes + 1), [:]) }
        }
        await #expect(throws: URLError.self) {
            _ = try await LyricsDownload.fetch(query, session: session, localDirectory: nil)
        }
    }

    /// 음악 앱은 "김승민", 가사 서버는 "Kim Seungmin"으로 적어 가수 이름으로는 찾지 못하는 곡.
    @Test func artistWrittenInAnotherScriptIsMatchedByTitleAndLength() async throws {
        let session = LyricsDownload.makeSession(protocolClasses: [FakeLyricsServer.self])
        defer { session.invalidateAndCancel() }
        FakeLyricsServer.handler.withLock {
            $0 = { url in
                if url.path == "/api/get" { return (404, Data(), [:]) }
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let json = switch items.map(\.name) {
                case ["track_name"]: """
                    [
                      {"trackName":"Harbor","artistName":"이바다","duration":214,"syncedLyrics":"[00:01.00] 다른 한글 가수"},
                      {"trackName":"Harbor","artistName":"Someone","duration":230,"syncedLyrics":"[00:01.00] 다른 길이"},
                      {"trackName":"Harbor Lights","artistName":"Someone","duration":214,"syncedLyrics":"[00:01.00] 다른 제목"},
                      {"trackName":"Harbor","artistName":"Someone","duration":214,"syncedLyrics":"[00:01.00] English song"},
                      {"trackName":"Harbor (feat. B)","artistName":"Kim Seungmin/이바다","duration":215,"syncedLyrics":"[00:13.92] 맞는 곡"}
                    ]
                    """
                case ["track_name", "album_name"] where items[1].value == "Harbor EP":
                    #"[{"trackName":"Harbor","artistName":"Kim Seungmin","duration":214,"syncedLyrics":"[00:02.00] All English"}]"#
                // 가사가 없는 결과는 다음 검색을 막지 않는다.
                case ["track_name", "artist_name"]: #"[{"trackName":"Harbor","artistName":"김승민","duration":214}]"#
                default: "[]"
                }
                return (200, Data(json.utf8), [:])
            }
        }
        func fetch(_ artist: String, album: String = "", _ duration: TimeInterval?) async throws -> TrackLyrics {
            let query = LyricsQuery(title: "Harbor (feat. A)", artist: artist, album: album, duration: duration)
            return try await LyricsDownload.fetch(query, session: session, localDirectory: nil)
        }
        let match = TrackLyrics.synced([LyricLine(id: 0, time: 13.92, text: "맞는 곡")])
        #expect(try await fetch("김승민, A", 214) == match)
        #expect(try await fetch("김승민", album: "다른 표기", 214) == match)
        // 앨범까지 맞으면 영어로만 된 가사도 받는다.
        #expect(try await fetch("김승민", album: "Harbor EP", 214) == .synced([LyricLine(id: 0, time: 2, text: "All English")]))
        // 길이를 모르면 같은 곡인지 알 수 없고, 로마자로 적힌 가수는 표기 차이가 아니다.
        #expect(try await fetch("김승민", nil) == .unavailable)
        #expect(try await fetch("Røyksopp", 214) == .unavailable)
    }

    @Test func plainLyricsSurviveAFailedSearch() async throws {
        let session = LyricsDownload.makeSession(protocolClasses: [FakeLyricsServer.self])
        defer { session.invalidateAndCancel() }
        FakeLyricsServer.handler.withLock {
            $0 = { url in url.path == "/api/get" ? (200, Data(#"{"plainLyrics":"Line 1"}"#.utf8), [:]) : (500, Data(), [:]) }
        }
        let query = LyricsQuery(title: "Harbor", artist: "Someone", duration: 214)
        #expect(try await LyricsDownload.fetch(query, session: session, localDirectory: nil) == .plain(["Line 1"]))
    }

    @Test func instrumentalRecordDoesNotHideKnownLyrics() async throws {
        let session = LyricsDownload.makeSession(protocolClasses: [FakeLyricsServer.self])
        defer { session.invalidateAndCancel() }
        let query = LyricsQuery(title: "Harbor", artist: "Someone", duration: 200)

        // 길이가 다른 연주곡보다 길이가 다른 노래의 글이 낫다.
        FakeLyricsServer.handler.withLock {
            $0 = { url in
                if url.path == "/api/get" { return (404, Data(), [:]) }
                let json = """
                [
                  {"trackName":"Harbor","artistName":"Someone","duration":215,"syncedLyrics":"[00:01.00] Line 1"},
                  {"trackName":"Harbor","artistName":"Someone","duration":230,"instrumental":true}
                ]
                """
                return (200, Data(json.utf8), [:])
            }
        }
        #expect(try await LyricsDownload.fetch(query, session: session, localDirectory: nil) == .plain(["Line 1"]))

        // 길이가 같은 연주곡이 있어도 이미 받은 일반 가사를 쓴다.
        FakeLyricsServer.handler.withLock {
            $0 = { url in
                if url.path == "/api/get" { return (200, Data(#"{"plainLyrics":"Line 1"}"#.utf8), [:]) }
                return (200, Data(#"[{"trackName":"Harbor","artistName":"Someone","duration":200,"instrumental":true}]"#.utf8), [:])
            }
        }
        #expect(try await LyricsDownload.fetch(query, session: session, localDirectory: nil) == .plain(["Line 1"]))
    }

    @Test func loadsLocalLRCAndRejectsSymlinks() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "MyNotchLyrics-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let query = LyricsQuery(title: "Night Song", artist: "Mina", album: "Single", duration: 180)
        try "[00:05.00] Local line".write(to: dir.appending(path: "Mina - Night Song.lrc"), atomically: true, encoding: .utf8)
        #expect(LyricsDownload.localLyrics(for: query, in: dir) == .synced([LyricLine(id: 0, time: 5, text: "Local line")]))

        let outside = dir.appending(path: "outside.lrc")
        try "[00:01.00] Secret".write(to: outside, atomically: true, encoding: .utf8)
        let symQuery = LyricsQuery(title: "Link Song", artist: "Eve")
        try FileManager.default.createSymbolicLink(at: dir.appending(path: "Eve - Link Song.lrc"), withDestinationURL: outside)
        #expect(LyricsDownload.localLyrics(for: symQuery, in: dir) == nil)
    }

    @Test func storeDefaultsOnCachesLRUAndSkipsCancelledWrites() async throws {
        let defaults = MemoryDefaults()
        let count = Mutex(0)
        let store = LyricsStore(defaults: defaults) { query in
            count.withLock { $0 += 1 }
            return .synced([LyricLine(id: 0, time: 0, text: query.title)])
        }
        #expect(store.isEnabled)

        let q1 = LyricsQuery(title: "Song 1", artist: "A")
        await store.load(q1)
        await store.load(q1)
        #expect(count.withLock { $0 } == 1)
        #expect(store.lyrics(for: q1) == .synced([LyricLine(id: 0, time: 0, text: "Song 1")]))

        // Cache cap = 24
        for idx in 2...25 {
            await store.load(LyricsQuery(title: "Song \(idx)", artist: "A"))
        }
        #expect(store.lyrics(for: q1) == nil)
        #expect(store.lyrics(for: LyricsQuery(title: "Song 25", artist: "A")) != nil)

        // Turning off clears and disables fetching
        store.isEnabled = false
        #expect(store.lyrics(for: LyricsQuery(title: "Song 25", artist: "A")) == nil)
        let before = count.withLock { $0 }
        await store.load(q1)
        #expect(count.withLock { $0 } == before)
        #expect(!LyricsStore(defaults: defaults, fetch: { _ in .unavailable }).isEnabled)

        // Cancelled fetch must not cache .unavailable
        let gate = AsyncStream.makeStream(of: Void.self)
        let cancelStore = LyricsStore(defaults: MemoryDefaults()) { _ in
            for await _ in gate.stream { break }
            throw URLError(.cancelled)
        }
        let target = LyricsQuery(title: "Pending", artist: "B")
        let task = Task { await cancelStore.load(target) }
        try await waitUntil { cancelStore.isLoading(target) }
        task.cancel()
        gate.continuation.yield()
        await task.value
        #expect(cancelStore.lyrics(for: target) == nil)
    }

    // MARK: 접힌 노치

    private func track(lines: [LyricLine], count: @escaping @Sendable () -> Void = {}) -> (FakeSpotify, MediaModule) {
        let spotify = FakeSpotify()
        let module = MediaModule(
            transport: spotify.transport, defaults: MemoryDefaults(),
            fetchLyrics: { _ in count(); return lines.isEmpty ? .unavailable : .synced(lines) },
            fetchArtwork: { _ in FakeImageServer.image(side: 8) })
        return (spotify, module)
    }

    @Test func closedNotchFollowsTheLineBeingSung() async throws {
        let fetched = Mutex(0)
        // 가짜 플레이어의 재생 위치는 10초다.
        let (spotify, module) = track(lines: [
            LyricLine(id: 0, time: 9, text: "첫 줄"), LyricLine(id: 1, time: 11, text: "둘째 줄"), LyricLine(id: 2, time: 150, text: "셋째 줄"),
        ]) { fetched.withLock { $0 += 1 } }
        defer { module.stop() }
        module.start()
        try await waitUntil { module.compact?.text == "첫 줄" && module.compact?.image != nil }
        #expect(module.compact?.isPlaying == false, "가사가 있으면 이퀄라이저 자리까지 글자에 씀")
        #expect(module.compact?.maxWidth == 260)
        try await waitUntil { module.compact?.text == "둘째 줄" }

        // 음악 앱에서 앞뒤로 옮기면 따라간다. 첫 줄보다 앞이면 제목으로 돌아간다.
        for (position, text) in [(160.0, "셋째 줄"), (1, "곡")] {
            spotify.state.withLock { $0.numbers["pPos"] = position }
            module.willShowHomeCard()
            try await waitUntil { module.compact?.text == text }
        }
        #expect(module.compact?.isPlaying == true)
        #expect(fetched.withLock { $0 } == 1)

        spotify.state.withLock { $0.numbers["pPos"] = 160 }
        module.willShowHomeCard()
        try await waitUntil { module.compact?.text == "셋째 줄" }
        module.lyrics.showsInCompact = false
        #expect(module.compact?.text == "곡")
        module.lyrics.showsInCompact = true
        module.willShowHomeCard()
        try await waitUntil { module.compact?.text == "셋째 줄" }

        // 다음 곡에는 이전 곡의 가사가 남지 않고, 멈추면 아무것도 보이지 않는다.
        spotify.state.withLock { $0.playerState = "kPSp" }
        module.willShowHomeCard()
        try await waitUntil { module.compact == nil }
        #expect(module.lyrics.compactLine == nil)
    }

    @Test func nextTrackWithoutLyricsShowsItsTitle() async throws {
        let spotify = FakeSpotify()
        let module = MediaModule(
            transport: spotify.transport, defaults: MemoryDefaults(),
            fetchLyrics: { $0.title == "곡" ? .synced([LyricLine(id: 0, time: 0, text: "가사")]) : .plain(["시간 없는 가사"]) },
            fetchArtwork: { _ in throw URLError(.unknown) })
        defer { module.stop() }
        module.start()
        try await waitUntil { module.compact?.text == "가사" }
        spotify.state.withLock { $0.texts["pnam"] = "다음 곡" }
        module.willShowHomeCard()
        try await waitUntil { module.compact?.text == "다음 곡" }
        try await waitUntil { module.lyrics.lyrics(for: LyricsQuery(title: "다음 곡", artist: "가수", album: "앨범", duration: 200)) != nil }
        #expect(module.compact?.text == "다음 곡")
    }

    @Test func closedAndOpenViewsShareOneDownloadAndStalePositionIsReread() async throws {
        let fetched = Mutex(0), gate = AsyncStream.makeStream(of: Void.self)
        let store = LyricsStore(defaults: MemoryDefaults()) { _ in
            fetched.withLock { $0 += 1 }
            for await _ in gate.stream { break }
            return .synced([LyricLine(id: 0, time: 0, text: "가사")])
        }
        defer { store.clear() }
        let query = LyricsQuery(title: "곡", artist: "가수")
        var details = MusicPlayer.Details()
        details.position = 10
        details.duration = 200
        details.readAt = .now
        for _ in 0..<3 { store.follow(query, details: details) {} }
        let view = Task { await store.load(query) }
        try await waitUntil { fetched.withLock { $0 } == 1 }
        gate.continuation.yield()
        await view.value
        try await waitUntil { store.compactLine == "가사" }
        #expect(fetched.withLock { $0 } == 1)

        var rereads = 0
        details.readAt = .now - 60
        store.follow(query, details: details) { rereads += 1 }
        try await waitUntil { rereads == 1 }

        #expect(store.compactLine == "가사", "다시 읽지 못해도 하던 대로 따라감")

        // 길이를 모르는 라디오에서는 따라갈 위치가 없다.
        details.duration = nil
        store.follow(query, details: details) { rereads += 1 }
        #expect(store.compactLine == nil)
        #expect(rereads == 1)
    }

    @Test func failedDownloadIsRetriedButMissingLyricsAreNot() async {
        let count = Mutex(0)
        let store = LyricsStore(defaults: MemoryDefaults()) { _ in
            if count.withLock({ $0 += 1; return $0 }) == 1 { throw URLError(.notConnectedToInternet) }
            return .unavailable
        }
        let query = LyricsQuery(title: "곡", artist: "가수")
        for expected in [1, 2, 2] {
            await store.load(query)
            #expect(store.lyrics(for: query) == .unavailable)
            #expect(count.withLock { $0 } == expected)
        }
    }

    @Test func slowPlayerDoesNotEraseTheTrackWhileFollowing() async throws {
        let (spotify, module) = track(lines: [LyricLine(id: 0, time: 0, text: "가사")])
        defer { module.stop() }
        module.start()
        try await waitUntil { module.compact?.text == "가사" }
        spotify.state.withLock { $0.thrownError = errAETimeout }
        let count = spotify.asked.count
        module.player.reread()
        try await waitUntil { spotify.asked.count > count }
        try await Task.sleep(for: .milliseconds(50))
        #expect(module.compact?.text == "가사")

        // 앱이 꺼진 것은 바로 반영한다.
        spotify.state.withLock { $0.pid = nil }
        module.player.reread()
        #expect(module.compact == nil)
        #expect(module.lyrics.compactLine == nil)
    }
}
