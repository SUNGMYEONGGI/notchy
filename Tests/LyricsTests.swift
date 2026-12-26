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
        #expect(lines[0] == LyricLine(id: 0, time: 10.5, text: "First line"))
        #expect(lines[1] == LyricLine(id: 1, time: 13.0, text: "Second line"))
        #expect(lines[2] == LyricLine(id: 2, time: 20.625, text: "Chorus line"))
        #expect(lines[3] == LyricLine(id: 3, time: 41.0, text: "Chorus line"))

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
}
