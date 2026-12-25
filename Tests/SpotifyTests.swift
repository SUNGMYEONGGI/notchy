import AppKit
import Synchronization
import Testing
@testable import MyNotch

/// 실제 Spotify 대신 응답하고, 받은 이벤트를 기록한다.
nonisolated final class FakeSpotify: Sendable {
    struct State {
        var pid: pid_t? = 1
        var permission: OSStatus = noErr
        var playerState = "kPSP"
        /// 이벤트 이름(명령은 이벤트 ID, 읽기는 속성 코드)별로 응답에 넣을 오류 번호.
        var replyErrors: [String: Int32] = [:]
        var thrownError: Int?
        var asked: [Bool] = []
        var events: [String] = []
        var ranOnMainThread = false
    }

    let state = Mutex(State())
    /// 값을 넣으면 권한 확인이 `signal()`까지 멈춘다. 권한 창이 떠 있는 상황에 해당한다.
    let gate = Mutex<DispatchSemaphore?>(nil)

    var asked: [Bool] { state.withLock { $0.asked } }
    var events: [String] { state.withLock { $0.events } }
    func count(_ event: String) -> Int { events.count { $0 == event } }

    var transport: SpotifyTransport {
        SpotifyTransport(
            processID: { self.state.withLock { $0.pid } },
            permission: { _, askUser in
                self.state.withLock {
                    $0.asked.append(askUser)
                    if Thread.isMainThread { $0.ranOnMainThread = true }
                }
                self.gate.withLock { $0 }?.wait()
                return self.state.withLock { $0.permission }
            },
            send: { try self.reply(to: $0) })
    }

    private func reply(to event: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let object = event.paramDescriptor(forKeyword: keyDirectObject)
        let code = object?.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue ?? event.eventID
        let name = String(decoding: withUnsafeBytes(of: code.bigEndian, Array.init), as: UTF8.self)
        let (error, thrown, playerState) = state.withLock {
            $0.events.append(name)
            if Thread.isMainThread { $0.ranOnMainThread = true }
            return ($0.replyErrors[name], $0.thrownError, $0.playerState)
        }
        if let thrown { throw NSError(domain: NSOSStatusErrorDomain, code: thrown) }

        let reply = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEAnswer), targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let error {
            reply.setParam(.init(int32: error), forKeyword: keyErrorNumber)
            return reply
        }
        // 곡 정보는 반드시 `current track`을 거쳐 읽어야 한다.
        let container = object?.forKeyword(AEKeyword(keyAEContainer))?.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue
        switch name {
        case "pPlS": reply.setParam(.init(enumCode: fourCharCode(playerState)), forKeyword: keyDirectObject)
        case "pnam" where container == fourCharCode("pTrk"): reply.setParam(.init(string: "곡"), forKeyword: keyDirectObject)
        case "pArt" where container == fourCharCode("pTrk"): reply.setParam(.init(string: "가수"), forKeyword: keyDirectObject)
        default: break
        }
        return reply
    }
}

func waitUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(condition(), "2초 안에 조건이 충족되지 않음", sourceLocation: sourceLocation)
}

struct SpotifyTests {
    let spotify = FakeSpotify()
    let player: SpotifyPlayer
    let playing = SpotifyPlayer.Status.track(title: "곡", artist: "가수", isPlaying: true)

    init() { player = SpotifyPlayer(transport: spotify.transport) }

    @Test(arguments: [
        ("kPSP", SpotifyPlayer.Status.track(title: "곡", artist: "가수", isPlaying: true)),
        ("kPSp", .track(title: "곡", artist: "가수", isPlaying: false)),
        ("kPSS", .stopped),
        ("????", .failed(code: -1700)),
    ])
    func playerStateMapping(code: String, expected: SpotifyPlayer.Status) async throws {
        spotify.state.withLock { $0.playerState = code }
        player.refresh(askUser: true)
        try await waitUntil { player.status == expected }
        #expect(!spotify.state.withLock { $0.ranOnMainThread })
    }

    @Test(arguments: [
        (-1743, SpotifyPlayer.Status.permissionDenied),
        (-600, .notRunning),
        (-1712, .failed(code: -1712)),
    ])
    func errorMapping(code: Int, expected: SpotifyPlayer.Status) async throws {
        // 권한 확인, 응답 안의 오류 번호, 전송 실패가 모두 같은 상태로 이어져야 한다.
        for setUp: (inout FakeSpotify.State) -> Void in [
            { $0.permission = OSStatus(code) },
            { $0.replyErrors = ["pnam": Int32(code)] },
            { $0.thrownError = code },
        ] {
            let spotify = FakeSpotify()
            spotify.state.withLock { setUp(&$0) }
            let player = SpotifyPlayer(transport: spotify.transport)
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
        player.spotifyChanged(Notification(name: .init("com.spotify.client.PlaybackStateChanged")))
        try await waitUntil { player.status == playing }
        #expect(spotify.asked == [false])

        // 다른 앱의 실행과 종료는 무시한다.
        player.spotifyChanged(Notification(
            name: NSWorkspace.didLaunchApplicationNotification,
            userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current]))
        try await Task.sleep(for: .milliseconds(50))
        #expect(spotify.asked == [false])
    }

    @Test func commandsAreSentThenStateIsRead() async throws {
        for (command, code) in [(player.playPause, "PlPs"), (player.next, "Next"), (player.previous, "Prev")] {
            spotify.state.withLock { $0.events = [] }
            command()
            try await waitUntil { spotify.events.count == 4 }
            #expect(spotify.events == [code, "pPlS", "pnam", "pArt"])
        }
        try await waitUntil { player.status == playing }
        #expect(spotify.asked == [true, true, true])
    }

    @Test func moduleAsksOnlyWhenOpenedAndStopsCompletely() async throws {
        let module = MediaModule(transport: spotify.transport)
        defer { module.stop() }
        #expect(spotify.asked.isEmpty)
        module.start()
        try await waitUntil { module.player.status == playing }
        #expect(spotify.asked == [false], "시작할 때는 권한을 묻지 않음")
        #expect(module.compact == CompactContent(symbol: "music.note", text: "곡"))

        spotify.state.withLock { $0.playerState = "kPSp" }
        module.didOpen()
        try await waitUntil { module.compact == nil }
        #expect(spotify.asked == [false, true])

        // stop() 뒤에는 관찰이 끊기고, 늦게 온 응답도 반영하지 않는다.
        let launch = Notification(name: NSWorkspace.didLaunchApplicationNotification)
        NSWorkspace.shared.notificationCenter.post(launch)
        try await waitUntil { spotify.asked.count == 3 }
        let gate = DispatchSemaphore(value: 0)
        spotify.gate.withLock { $0 = gate }
        module.didOpen()
        try await waitUntil { spotify.asked.count == 4 }
        module.stop()
        gate.signal()
        NSWorkspace.shared.notificationCenter.post(launch)
        try await Task.sleep(for: .milliseconds(100))
        #expect(spotify.asked.count == 4)
        #expect(module.player.status == .unknown)
    }

    /// AppDelegate는 이 변수로 테스트 호스트를 구분해 실제 Spotify 연결을 건너뛴다.
    @Test func testHostSetsXCTestEnvironment() {
        #expect(ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil)
    }
}
