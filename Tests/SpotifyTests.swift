import AppKit
import Synchronization
import Testing
@testable import MyNotch

/// 실제 음악 앱 대신 응답하고, 받은 이벤트를 기록한다. 기본은 Spotify다.
nonisolated final class FakeSpotify: Sendable {
    struct State {
        var pid: pid_t? = 1
        var permission: OSStatus = noErr
        var playerState = "kPSP"
        /// 이벤트 이름(명령은 이벤트 ID, 읽기는 속성 코드)별로 응답에 넣을 오류 번호.
        var replyErrors: [String: Int32] = [:]
        var thrownError: Int?
        /// 속성 코드별 값.
        var texts = ["pnam": "곡", "pArt": "가수", "pAlb": "앨범", "aUrl": "https://i.scdn.co/image/a"]
        var numbers = ["pDur": 200_000.0, "pPos": 10, "pVol": 60]
        var artwork: Data?
        /// 켜고 끄는 값과 열거형 값. Apple Music의 셔플은 `pShE`, 반복은 `pRpt`다.
        var bools = ["pShu": false, "pRep": false]
        var enums: [String: String] = [:]
        var volumes: [Int] = []
        var asked: [Bool] = []
        var events: [String] = []
        /// 앱 고유 명령의 suite.
        var suites: Set<String> = []
        var ranOnMainThread = false
    }

    let app: MusicApp
    let state: Mutex<State>

    init(_ app: MusicApp = .spotify) {
        self.app = app
        var state = State()
        if app == .appleMusic {
            state.pid = 2
            state.texts = ["pnam": "사과", "pArt": "밴드", "pAlb": "나무", "pPIS": "A1B2"]
            state.numbers = ["pDur": 200, "pPos": 10, "pVol": 60]
            state.bools = ["pShE": false]
            state.enums = ["pRpt": "kRpO"]
        }
        self.state = Mutex(state)
    }

    /// 값을 넣으면 권한 확인이 `signal()`까지 멈춘다. 권한 창이 떠 있는 상황에 해당한다.
    let gate = Mutex<DispatchSemaphore?>(nil)

    var asked: [Bool] { state.withLock { $0.asked } }
    var events: [String] { state.withLock { $0.events } }
    func count(_ event: String) -> Int { events.count { $0 == event } }

    var transport: MusicTransport { Self.transport(self) }

    /// 여러 앱이 함께 있는 상황. 이벤트는 받는 pid의 앱에만 간다.
    static func transport(_ apps: FakeSpotify...) -> MusicTransport {
        let find: @Sendable (pid_t) -> FakeSpotify? = { pid in apps.first { $0.app == (pid == 2 ? .appleMusic : .spotify) } }
        return MusicTransport(
            processID: { app in apps.first { $0.app == app }?.state.withLock { $0.pid } },
            permission: { find($0)?.permission(askUser: $1) ?? OSStatus(procNotFound) },
            send: { event in
                let pid = event.attributeDescriptor(forKeyword: AEKeyword(keyAddressAttr))!.data.withUnsafeBytes { $0.loadUnaligned(as: pid_t.self) }
                return try find(pid)!.reply(to: event)
            })
    }

    private func permission(askUser: Bool) -> OSStatus {
        state.withLock {
            $0.asked.append(askUser)
            if Thread.isMainThread { $0.ranOnMainThread = true }
        }
        gate.withLock { $0 }?.wait()
        return state.withLock { $0.permission }
    }

    private func reply(to event: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let object = event.paramDescriptor(forKeyword: keyDirectObject)
        func string(_ code: FourCharCode) -> String { String(decoding: withUnsafeBytes(of: code.bigEndian, Array.init), as: UTF8.self) }
        let code = object?.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue ?? event.eventID
        let name = string(code)
        if object == nil { state.withLock { _ = $0.suites.insert(string(event.eventClass)) } }
        let (error, thrown, playerState, text, number) = state.withLock {
            $0.events.append(name)
            if Thread.isMainThread { $0.ranOnMainThread = true }
            return ($0.replyErrors[name], $0.thrownError, $0.playerState, $0.texts[name], $0.numbers[name])
        }
        if let thrown { throw NSError(domain: NSOSStatusErrorDomain, code: thrown) }

        let reply = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEAnswer), targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let error {
            reply.setParam(.init(int32: error), forKeyword: keyErrorNumber)
            return reply
        }
        // 곡 정보는 반드시 `current track`을 거쳐, 재생 위치 같은 앱의 속성은 앱에서 바로 읽어야 한다.
        let parent = object?.forKeyword(AEKeyword(keyAEContainer))
        let container = parent?.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue
        if event.eventID == kAESetData, let value = event.paramDescriptor(forKeyword: keyAEData) {
            state.withLock {
                if $0.bools[name] != nil { $0.bools[name] = value.booleanValue }
                if $0.enums[name] != nil { $0.enums[name] = string(value.enumCodeValue) }
                if $0.numbers[name] != nil { $0.numbers[name] = value.doubleValue }
                if name == "pVol" { $0.volumes.append(Int(value.int32Value)) }
            }
            return reply
        }
        switch name {
        case "pPlS": reply.setParam(.init(enumCode: fourCharCode(playerState)), forKeyword: keyDirectObject)
        case "pRaw":
            // `artwork 1 of current track`
            guard parent?.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == fourCharCode("cArt"),
                  parent?.forKeyword(AEKeyword(keyAEKeyData))?.int32Value == 1,
                  parent?.forKeyword(AEKeyword(keyAEContainer))?.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == fourCharCode("pTrk")
            else { break }
            if let data = state.withLock({ $0.artwork }) {
                reply.setParam(NSAppleEventDescriptor(descriptorType: fourCharCode("tdta"), data: data)!, forKeyword: keyDirectObject)
            }
        case _ where ["pPos", "pStT", "pShu", "pRep", "pShE", "pRpt", "pVol"].contains(name) == (container == fourCharCode("pTrk")): break
        default:
            if let text { reply.setParam(.init(string: text), forKeyword: keyDirectObject) }
            let (bool, code) = state.withLock { ($0.bools[name], $0.enums[name]) }
            if let bool { reply.setParam(.init(boolean: bool), forKeyword: keyDirectObject) }
            if let code { reply.setParam(.init(enumCode: fourCharCode(code)), forKeyword: keyDirectObject) }
            if let number { reply.setParam(.init(double: number), forKeyword: keyDirectObject) }
        }
        return reply
    }
}

func waitUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<1000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(condition(), "10초 안에 조건이 충족되지 않음", sourceLocation: sourceLocation)
}

struct SpotifyTests {
    let spotify = FakeSpotify()
    let player: MusicPlayer
    let playing = MusicPlayer.Status.track(title: "곡", artist: "가수", isPlaying: true)

    init() { player = MusicPlayer(transport: spotify.transport, defaults: MemoryDefaults()) }

    @Test(arguments: [
        ("kPSP", MusicPlayer.Status.track(title: "곡", artist: "가수", isPlaying: true)),
        ("kPSp", .track(title: "곡", artist: "가수", isPlaying: false)),
        ("kPSS", .stopped),
        ("????", .failed(code: -1700)),
    ])
    func playerStateMapping(code: String, expected: MusicPlayer.Status) async throws {
        spotify.state.withLock { $0.playerState = code }
        player.refresh(askUser: true)
        try await waitUntil { player.status == expected }
        #expect(!spotify.state.withLock { $0.ranOnMainThread })
    }

    @Test(arguments: [
        (-1743, MusicPlayer.Status.permissionDenied),
        (-600, .notRunning),
        (-1712, .failed(code: -1712)),
    ])
    func errorMapping(code: Int, expected: MusicPlayer.Status) async throws {
        // 권한 확인, 응답 안의 오류 번호, 전송 실패가 모두 같은 상태로 이어져야 한다.
        for setUp: (inout FakeSpotify.State) -> Void in [
            { $0.permission = OSStatus(code) },
            { $0.replyErrors = ["pnam": Int32(code)] },
            { $0.thrownError = code },
        ] {
            let spotify = FakeSpotify()
            spotify.state.withLock { setUp(&$0) }
            let player = MusicPlayer(transport: spotify.transport, defaults: MemoryDefaults())
            player.refresh(askUser: true)
            try await waitUntil { player.status == expected }
        }
    }

    @Test func withoutPermissionNothingIsSent() async throws {
        spotify.state.withLock { $0.permission = -1743 }
        player.playPause()
        try await waitUntil { player.status == .permissionDenied }
        #expect(spotify.events.isEmpty)
    }

    @Test func notAskedYetIsNotDenied() async throws {
        player.refresh(askUser: true)
        try await waitUntil { player.status == playing }
        spotify.state.withLock { $0.permission = -1744 }
        player.refresh(askUser: false)
        try await waitUntil { player.status == .unknown }
    }

    @Test func notRunningSendsNothing() async throws {
        spotify.state.withLock { $0.pid = nil }
        player.refresh(askUser: true)
        player.playPause()
        #expect(player.status == .notRunning)
        try await Task.sleep(for: .milliseconds(50))
        #expect(spotify.asked.isEmpty)
        #expect(spotify.events.isEmpty)
    }

    @Test func staleResultDoesNotOverwriteNewer() async throws {
        let gate = DispatchSemaphore(value: 0)
        spotify.gate.withLock { $0 = gate }
        player.refresh(askUser: true)
        try await waitUntil { spotify.asked.count == 1 }

        // 권한 창이 떠 있는 동안 Spotify가 종료된 경우.
        spotify.state.withLock { $0.pid = nil }
        player.refresh(askUser: false)
        #expect(player.status == .notRunning)

        gate.signal()
        try await waitUntil { spotify.count("pArt") == 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(player.status == .notRunning)
    }

    @Test func notificationDuringConsentPromptKeepsTheRequest() async throws {
        let gate = DispatchSemaphore(value: 0)
        spotify.gate.withLock { $0 = gate }
        player.refresh(askUser: true)
        try await waitUntil { spotify.asked.count == 1 }
        player.refresh(askUser: false)

        gate.signal()
        gate.signal()
        try await waitUntil { player.status == playing }
        #expect(spotify.asked == [true, false])
    }

    @Test func notificationsNeverAskForPermission() async throws {
        player.playerChanged(Notification(name: .init("com.spotify.client.PlaybackStateChanged")))
        try await waitUntil { player.status == playing }
        #expect(spotify.asked == [false])

        // 다른 앱의 실행과 종료는 무시한다.
        player.playerChanged(Notification(
            name: NSWorkspace.didLaunchApplicationNotification,
            userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current]))
        try await Task.sleep(for: .milliseconds(50))
        #expect(spotify.asked == [false])
    }

    @Test func commandsAreSentThenStateIsRead() async throws {
        for (command, code) in [(player.playPause, "PlPs"), (player.next, "Next"), (player.previous, "Prev")] {
            spotify.state.withLock { $0.events = [] }
            command()
            try await waitUntil { spotify.events.count == 11 }
            #expect(spotify.events == [code, "pPlS", "pnam", "pArt", "pAlb", "aUrl", "pDur", "pPos", "pShu", "pRep", "pVol"])
        }
        try await waitUntil { player.status == playing }
        #expect(spotify.asked == [true, true, true])
    }

    @Test func moduleAsksOnlyWhenOpenedAndStopsCompletely() async throws {
        let module = MediaModule(transport: spotify.transport, defaults: MemoryDefaults(), fetchLyrics: { _ in .unavailable })
        defer { module.stop() }
        #expect(spotify.asked.isEmpty)
        module.start()
        try await waitUntil { module.player.status == playing }
        #expect(spotify.asked == [false], "시작할 때는 권한을 묻지 않음")
        #expect(module.compact == CompactContent(symbol: "music.note", text: "곡", isPlaying: true))

        spotify.state.withLock { $0.playerState = "kPSp" }
        module.didOpen()
        try await waitUntil { module.compact == nil }
        #expect(spotify.asked == [false, true])

        // stop() 뒤에는 관찰이 끊기고, 늦게 온 응답도 반영하지 않는다.
        let launch = Notification(name: NSWorkspace.didLaunchApplicationNotification)
        NSWorkspace.shared.notificationCenter.post(launch)
        // 실행 중인 실제 음악 앱도 알림을 보내 더 읽을 수 있다.
        try await waitUntil { spotify.asked.count >= 3 }
        let gate = DispatchSemaphore(value: 0)
        spotify.gate.withLock { $0 = gate }
        var count = spotify.asked.count
        module.didOpen()
        try await waitUntil { spotify.asked.count > count }
        module.stop()
        count = spotify.asked.count
        gate.signal()
        NSWorkspace.shared.notificationCenter.post(launch)
        try await Task.sleep(for: .milliseconds(100))
        #expect(spotify.asked.count == count)
        #expect(module.player.status == .unknown)
        #expect(module.player.details == nil)
    }

    @Test func readsDetailsAndAdvancesThemWithoutAskingAgain() async throws {
        let asked = Date.now
        player.refresh(askUser: false)
        try await waitUntil { player.details != nil }
        let details = try #require(player.details)
        #expect(details.album == "앨범")
        #expect(details.artworkURL == URL(string: "https://i.scdn.co/image/a"))
        #expect(details.duration == 200)
        #expect(details.position == 10)
        #expect((asked...Date.now).contains(details.readAt))

        #expect(details.elapsed(at: details.readAt + 30, isPlaying: true) == 40)
        #expect(details.elapsed(at: details.readAt + 30, isPlaying: false) == 10)
        #expect(details.elapsed(at: details.readAt + 999, isPlaying: true) == 200)
        let count = spotify.events.count
        try await Task.sleep(for: .milliseconds(1200))
        #expect(spotify.events.count == count, "상태가 바뀌지 않으면 다시 묻지 않음")
    }

    @Test func homeCardNeverAsksForPermission() async throws {
        let module = MediaModule(transport: spotify.transport, defaults: MemoryDefaults(), fetchLyrics: { _ in .unavailable })
        module.willShowHomeCard()
        try await waitUntil { module.player.status == playing }
        #expect(spotify.asked == [false])
        #expect(module.homeCard != nil)
    }

    @Test func missingDetailsKeepTheTrack() async throws {
        spotify.state.withLock {
            $0.texts["pAlb"] = nil
            $0.replyErrors["aUrl"] = -1728
            $0.numbers = ["pDur": 0, "pPos": .nan]
        }
        player.refresh(askUser: false)
        try await waitUntil { player.details != nil }
        #expect(player.status == playing)
        let details = try #require(player.details)
        #expect(details.album.isEmpty)
        #expect(details.artworkURL == nil)
        #expect(details.elapsed(at: .now, isPlaying: true) == nil)

        spotify.state.withLock { $0.playerState = "kPSS" }
        player.refresh(askUser: false)
        try await waitUntil { player.status == .stopped }
        #expect(player.details == nil)
    }

    /// 화면은 초가 바뀌는 순간에 그리므로, 소수 오차로 1초 전 값이 보이면 안 된다.
    @Test func playbackTimeIsExactAtSecondBoundaries() {
        for step in 0..<1000 {
            let position = Double(step) * 0.0137
            let details = MusicPlayer.Details(
                position: position, duration: 200, readAt: Date(timeIntervalSinceReferenceDate: 820_000_000.123))
            let tick = (details.readAt - position).addingTimeInterval(65)
            #expect(details.elapsed(at: tick, isPlaying: true)?.playbackTime == "1:05", "\(position)")
        }
        #expect(TimeInterval(3599.9999999).playbackTime == "1:00:00")
    }

    @Test func playbackTimeFormat() {
        #expect(TimeInterval(0).playbackTime == "0:00")
        #expect(TimeInterval(185.9).playbackTime == "3:05")
        #expect(TimeInterval(3785).playbackTime == "1:03:05")
    }

    @Test func seekUpdatesPositionAndSendsSetData() async throws {
        player.refresh(askUser: false)
        try await waitUntil { player.details != nil }
        spotify.state.withLock { $0.events = [] }

        player.seek(to: 75.5)
        #expect(player.details?.position == 75.5)
        try await waitUntil { spotify.state.withLock { $0.numbers["pPos"] == 75.5 } }
        #expect(spotify.events.first == "pPos")
    }

    /// AppDelegate는 이 변수로 테스트 호스트를 구분해 실제 Spotify 연결을 건너뛴다.
    @Test func testHostSetsXCTestEnvironment() {
        #expect(ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil)
    }
}

/// 네트워크 대신 응답한다. 주소의 마지막 부분으로 응답을 고른다.
nonisolated final class FakeImageServer: URLProtocol {
    static let requests = Mutex<[URLRequest]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        Self.requests.withLock { $0.append(request) }
        func respond(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        }
        switch url.lastPathComponent {
        case "redirect":
            let next = URLRequest(url: URL(string: "https://example.com/ok")!)
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: respond(302, ["Location": "https://example.com/ok"]))
        case "missing": client?.urlProtocol(self, didReceive: respond(404), cacheStoragePolicy: .notAllowed)
        default: client?.urlProtocol(self, didReceive: respond(200, ["Set-Cookie": "a=b"]), cacheStoragePolicy: .notAllowed)
        }
        let body = switch url.lastPathComponent {
        case "large": Data(count: ArtworkDownload.maxBytes + 1)
        case "text": Data("그림이 아님".utf8)
        default: Self.png(side: 900)
        }
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    static func image(side: Int, color: NSColor? = nil) -> CGImage {
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if let color, let rgb = color.usingColorSpace(.sRGB) {
            context.setFillColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
        return context.makeImage()!
    }

    static func png(side: Int) -> Data {
        NSBitmapImageRep(cgImage: image(side: side)).representation(using: .png, properties: [:])!
    }
}

@Suite(.serialized)
struct ArtworkTests {
    let defaults = MemoryDefaults()
    let cover = URL(string: "https://i.scdn.co/image/a")!

    @Test func onlySpotifyImageServerOverHTTPSIsAllowed() {
        for host in ArtworkDownload.allowedHosts {
            #expect(ArtworkDownload.isAllowed(URL(string: "https://\(host)/image/a")!), "\(host)")
        }
        for address in [
            "http://i.scdn.co/image/a", "https://example.com/a", "https://i.scdn.co.example.com/a", "https://x.i.scdn.co/a",
            "https://i.scdn.co@example.com/a", "https://user@i.scdn.co/a", "https://i.scdn.co:8443/a", "file:///etc/hosts", "spotify:image:a",
        ] { #expect(!ArtworkDownload.isAllowed(URL(string: address)!), "\(address)") }
    }

    @Test func onByDefaultAndRespectsToggleOff() async {
        let fetched = Mutex(0)
        let store = ArtworkStore(defaults: defaults) { _ in
            fetched.withLock { $0 += 1 }
            return FakeImageServer.image(side: 8, color: .systemBlue)
        }
        #expect(store.isEnabled)
        await store.load(cover)
        await store.load(cover)
        await store.load(URL(string: "https://example.com/a"))
        await store.load(nil)
        #expect(fetched.withLock { $0 } == 1, "같은 커버는 다시 받지 않고, 다른 서버에는 요청하지 않음")
        #expect(store.image(for: cover) != nil)
        #expect(store.palette(for: cover) != .fallback)

        store.isEnabled = false
        #expect(store.image(for: cover) == nil)
        #expect(store.palette(for: cover) == .fallback)
        #expect(!ArtworkStore(defaults: defaults, fetch: { _ in throw URLError(.unknown) }).isEnabled)

        await store.load(cover)
        #expect(fetched.withLock { $0 } == 1, "끄면 내려받지 않음")
    }

    @Test func extractsReadableDarkPaletteFromCover() {
        let colored = AlbumPalette.extract(from: FakeImageServer.image(side: 16, color: NSColor(srgbRed: 0.9, green: 0.2, blue: 0.25, alpha: 1)))
        let gray = AlbumPalette.extract(from: FakeImageServer.image(side: 16, color: NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)))
        #expect(gray == .monochrome)
        #expect(colored != .monochrome)
        #expect(colored != .fallback)
    }

    @Test func keepsOnlyRecentCoversAndSurvivesFailure() async {
        let store = ArtworkStore(defaults: defaults) {
            guard $0.lastPathComponent != "bad" else { throw URLError(.timedOut) }
            return FakeImageServer.image(side: 1)
        }
        store.isEnabled = true
        let urls = (0..<9).map { cover.appending(path: "\($0)") }
        for url in urls { await store.load(url) }
        #expect(store.image(for: urls[0]) == nil)
        #expect(store.image(for: urls[8]) != nil)
        await store.load(cover.appending(path: "bad"))
        #expect(store.image(for: cover.appending(path: "bad")) == nil)
        #expect(store.image(for: urls[8]) != nil)
    }

    @Test func turningOffDuringDownloadDropsTheResult() async throws {
        let gate = AsyncStream.makeStream(of: Void.self)
        let store = ArtworkStore(defaults: defaults) { _ in
            for await _ in gate.stream { break }
            return FakeImageServer.image(side: 1)
        }
        store.isEnabled = true
        let task = Task { await store.load(cover) }
        try await Task.sleep(for: .milliseconds(30))
        store.isEnabled = false
        gate.continuation.yield()
        await task.value
        #expect(store.image(for: cover) == nil)
    }

    @Test func downloadIsLimited() async throws {
        let session = ArtworkDownload.makeSession(protocolClasses: [FakeImageServer.self])
        defer { session.invalidateAndCancel() }
        #expect(session.configuration.httpCookieStorage == nil)
        #expect(session.configuration.urlCache == nil)
        FakeImageServer.requests.withLock { $0 = [] }
        let image = try await ArtworkDownload.image(from: cover, session: session)
        #expect(image.width == 640, "화면에 필요한 크기로만 풂")
        for name in ["redirect", "missing", "large", "text"] {
            await #expect(throws: URLError.self, "\(name)") {
                try await ArtworkDownload.image(from: cover.appending(path: name), session: session)
            }
        }
        let requests = FakeImageServer.requests.withLock { $0 }
        #expect(requests.count == 5)
        #expect(requests.allSatisfy { $0.url?.host() == "i.scdn.co" && $0.value(forHTTPHeaderField: "Cookie") == nil })
    }
}
