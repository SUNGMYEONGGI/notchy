import AppKit

/// 연동하는 음악 앱. Apple Events 구조가 거의 같아 다른 값만 여기에 둔다.
/// 코드는 `Spotify.sdef`(1.3.13)와 `com.apple.Music.sdef`(macOS 27)에서 확인했다.
nonisolated enum MusicApp: String, CaseIterable {
    case spotify, appleMusic

    var name: String { self == .spotify ? "Spotify" : "Apple Music" }
    /// 자동화 설정 목록에 보이는 이름. 음악 앱은 시스템 언어를 따른다.
    var settingsName: String { self == .spotify ? name : L10n.tr("음악", en: "Music") }
    var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }
    /// 재생, 이전, 다음 명령의 suite. 명령 코드(`PlPs`, `Prev`, `Next`)는 두 앱이 같다.
    var suite: String { self == .spotify ? "spfy" : "hook" }
    /// 커버를 가리키는 속성. Spotify는 이미지 주소, Apple Music은 곡의 `persistent ID`다.
    var artworkProperty: String { self == .spotify ? "aUrl" : "pPIS" }
    /// 1초에 해당하는 곡 길이. Spotify는 사전에 초라고 적혀 있지만 실제로는 밀리초를 돌려준다.
    var durationUnit: Double { self == .spotify ? 1000 : 1 }
    var shuffleProperty: String { self == .spotify ? "pShu" : "pShE" }
    /// Spotify는 켜짐과 꺼짐, Apple Music은 `MusicPlayer.RepeatMode`의 세 값이다.
    var repeatProperty: String { self == .spotify ? "pRep" : "pRpt" }
    var repeatModes: [MusicPlayer.RepeatMode] { self == .spotify ? [.off, .all] : [.off, .all, .one] }
    /// 두 앱 모두 문서화하지 않은 알림이라 내용은 쓰지 않고 다시 읽는 신호로만 쓴다.
    var changeNotification: Notification.Name {
        .init(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
    }

    /// Apple Music 커버에는 주소가 없어 `apple-music:<persistent ID>`로 구분한다.
    static let artworkScheme = "apple-music"
}

/// 음악 앱과 주고받는 부분. 테스트에서 실제 앱을 건드리지 않도록 클로저로 받는다.
nonisolated struct MusicTransport: Sendable {
    /// 실행 중이 아니면 `nil`.
    let processID: @MainActor (MusicApp) -> pid_t?
    /// 두 번째 값이 `true`면 권한을 물을 수 있고, 사용자가 답할 때까지 반환하지 않는다.
    let permission: @Sendable (pid_t, Bool) -> OSStatus
    let send: @Sendable (NSAppleEventDescriptor) throws -> NSAppleEventDescriptor

    static let live = MusicTransport(
        processID: { app in
            NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
                .first { !$0.isTerminated }?.processIdentifier
        },
        permission: { pid, askUser in
            let target = NSAppleEventDescriptor(processIdentifier: pid)
            return withExtendedLifetime(target) {
                AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, askUser)
            }
        },
        send: { event in
            // 권한은 permission에서만 묻는다. 확인 직후 권한이 바뀌어도 여기서는 창이 뜨지 않는다.
            let neverAsk = NSAppleEventDescriptor.SendOptions(rawValue: UInt(kAEDoNotPromptForUserConsent))
            return try event.sendEvent(options: [.waitForReply, .neverInteract, neverAsk], timeout: 2)
        })
}

/// 실행 중인 앱 하나에 이벤트를 보낸다. 막힐 수 있으므로 메인 스레드 밖에서만 쓴다.
nonisolated private struct MusicConnection {
    let app: MusicApp
    let pid: pid_t
    let transport: MusicTransport

    /// `kAECoreSuite` 밖의 명령은 대상 없이 앱에 바로 보낸다.
    @discardableResult
    func send(
        _ eventClass: AEEventClass, _ eventID: AEEventID,
        _ object: NSAppleEventDescriptor? = nil, data: NSAppleEventDescriptor? = nil
    ) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: eventClass, eventID: eventID, targetDescriptor: .init(processIdentifier: pid),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let object { event.setParam(object, forKeyword: keyDirectObject) }
        if let data { event.setParam(data, forKeyword: keyAEData) }
        let reply = try transport.send(event)
        if let code = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value, code != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(code))
        }
        return reply
    }

    func command(_ code: String) throws { try send(fourCharCode(app.suite), fourCharCode(code)) }

    func set(_ property: String, _ value: NSAppleEventDescriptor) throws {
        try send(kAECoreSuite, kAESetData, .property(property), data: value)
    }

    func get(_ property: String, of container: NSAppleEventDescriptor = .null()) throws -> NSAppleEventDescriptor {
        let reply = try send(kAECoreSuite, kAEGetData, .property(property, of: container))
        guard let value = reply.paramDescriptor(forKeyword: keyDirectObject) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: errAEDescNotFound)
        }
        return value
    }

    /// 값이 없을 때 오는 `missing value`는 글자가 아니라 형식 코드다.
    func text(_ property: String, of container: NSAppleEventDescriptor = .null()) throws -> String {
        let value = try get(property, of: container)
        return value.descriptorType == typeType ? "" : value.stringValue ?? ""
    }

    /// 말이 안 되는 값(음수, NaN, 100시간 이상)은 없는 것으로 본다.
    func seconds(_ property: String, of container: NSAppleEventDescriptor = .null(), unit: Double = 1) -> TimeInterval? {
        (try? get(property, of: container))?.coerce(toDescriptorType: typeIEEE64BitFloatingPoint)
            .map { $0.doubleValue / unit }.flatMap { (0..<360_000).contains($0) ? $0 : nil }
    }

    private func bool(_ property: String) -> Bool? {
        (try? get(property))?.coerce(toDescriptorType: typeBoolean)?.booleanValue
    }

    private var repeatMode: MusicPlayer.RepeatMode? {
        if app == .spotify { return bool(app.repeatProperty).map { $0 ? .all : .off } }
        let code = (try? get(app.repeatProperty))?.enumCodeValue
        return app.repeatModes.first { fourCharCode($0.rawValue) == code }
    }

    func read() -> (MusicPlayer.Status, MusicPlayer.Details?) {
        do {
            let state = try get("pPlS").enumCodeValue
            if state == fourCharCode("kPSS") { return (.stopped, nil) }
            // Apple Music에는 빨리 감기와 되감기 상태가 더 있다.
            let isPlaying = ["kPSP", "kPSF", "kPSR"].contains { fourCharCode($0) == state }
            guard isPlaying || state == fourCharCode("kPSp") else { return (.failed(code: errAECoercionFail), nil) }

            let track = NSAppleEventDescriptor.property("pTrk")
            var title = "", artist = ""
            do {
                title = try text("pnam", of: track)
                artist = try text("pArt", of: track)
            } catch let error as NSError where app == .appleMusic && error.code == errAENoSuchObject {
                // 보관함에 없는 스트리밍은 재생 중이어도 `current track`이 없을 수 있다.
            }
            var details = MusicPlayer.Details()
            details.album = (try? text("pAlb", of: track)) ?? ""
            details.artworkURL = (try? text(app.artworkProperty, of: track)).flatMap {
                $0.isEmpty ? nil : URL(string: app == .spotify ? $0 : "\(MusicApp.artworkScheme):\($0)")
            }
            details.duration = seconds("pDur", of: track, unit: app.durationUnit).flatMap { $0 > 0 ? $0 : nil }
            details.position = seconds("pPos")
            details.readAt = .now
            details.isShuffled = bool(app.shuffleProperty)
            details.repeatMode = repeatMode
            details.volume = (try? get("pVol"))?.coerce(toDescriptorType: typeSInt32).map { Int($0.int32Value) }
                .flatMap { (0...100).contains($0) ? $0 : nil }
            // 라디오의 `current track`은 방송국이고, 지금 나오는 곡은 따로 읽는다.
            if app == .appleMusic, details.duration == nil, let stream = try? text("pStT"), !stream.isEmpty {
                if artist.isEmpty { artist = title }
                title = stream
            }
            return (.track(title: title, artist: artist, isPlaying: isPlaying), details)
        } catch {
            return (.init(errorCode: (error as NSError).code), nil)
        }
    }

    /// Apple Music의 `raw data of artwork 1 of current track`. 읽는 사이 곡이 바뀌었으면 버린다.
    func artworkData(for url: URL) throws -> Data {
        let track = NSAppleEventDescriptor.property("pTrk")
        let artwork = NSAppleEventDescriptor.specifier("cArt", form: formAbsolutePosition, key: .init(int32: 1), of: track)
        let data = try get("pRaw", of: artwork).data
        guard data.count <= ArtworkDownload.maxRawBytes else { throw URLError(.dataLengthExceedsMaximum) }
        guard try "\(MusicApp.artworkScheme):\(text(app.artworkProperty, of: track))" == url.absoluteString else { throw URLError(.cancelled) }
        return data
    }
}

nonisolated private extension NSAppleEventDescriptor {
    /// AppleScript의 `property of container`에 해당한다. `.null()`은 앱 자신을 뜻한다.
    static func property(_ code: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
        specifier(cProperty, form: formPropertyID, key: .init(typeCode: fourCharCode(code)), of: container)
    }

    static func specifier(_ type: String, form: Int, key: NSAppleEventDescriptor, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        specifier(fourCharCode(type), form: form, key: key, of: container)
    }

    static func specifier(_ type: DescType, form: Int, key: NSAppleEventDescriptor, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(.init(typeCode: type), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        record.setDescriptor(.init(enumCode: OSType(form)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(key, forKeyword: AEKeyword(keyAEKeyData))
        return record.coerce(toDescriptorType: typeObjectSpecifier)!
    }
}

@Observable
final class MusicPlayer: NSObject {
    nonisolated enum Status: Equatable {
        /// 아직 확인하지 않았거나, 사용자에게 권한을 묻기 전.
        case unknown
        case notRunning
        case permissionDenied
        case stopped
        case track(title: String, artist: String, isPlaying: Bool)
        case failed(code: Int)

        init(errorCode: Int) {
            self = switch errorCode {
            case procNotFound: .notRunning
            case errAEEventNotPermitted: .permissionDenied
            case errAEEventWouldRequireUserConsent: .unknown
            default: .failed(code: errorCode)
            }
        }
    }

    /// 펼친 화면에서만 쓰는 값. 읽지 못한 것은 비워 두며, 곡 표시를 막지 않는다.
    nonisolated struct Details: Equatable {
        var album = ""
        var artworkURL: URL?
        /// 초.
        var position: TimeInterval?
        var duration: TimeInterval?
        var isShuffled: Bool?
        var repeatMode: RepeatMode?
        /// 음악 앱 자체의 볼륨. 0에서 100 사이.
        var volume: Int?
        /// `position`을 읽은 시각.
        var readAt = Date.distantPast

        /// 다시 묻지 않고, 읽은 뒤로 흐른 시간을 더해 지금 위치를 구한다.
        func elapsed(at date: Date, isPlaying: Bool) -> TimeInterval? {
            guard let position, let duration else { return nil }
            return min(max(position + (isPlaying ? date.timeIntervalSince(readAt) : 0), 0), duration)
        }
    }

    /// 값은 Apple Music의 `song repeat` 코드.
    nonisolated enum RepeatMode: String {
        case off = "kRpO", all = "kAll", one = "kRp1"
    }

    private nonisolated enum Action {
        case command(String)
        case seek(TimeInterval)
        case shuffle(Bool)
        case repeating(RepeatMode)
    }

    /// 사용자가 고른 앱. `nil`이면 자동.
    var preferred: MusicApp? {
        didSet {
            guard preferred != oldValue else { return }
            defaults.set(preferred?.rawValue, forKey: Self.preferredKey)
            reset()
            // 권한은 음악 탭을 열 때 묻는다.
            if isObserving { refresh(askUser: false) }
        }
    }

    /// `status`와 `details`를 읽은 앱. 버튼도 이 앱에 보낸다.
    private(set) var app = MusicApp.spotify
    private(set) var status = Status.unknown
    /// 곡이 있을 때만 있다. 읽을 때마다 바뀌므로, 접힌 노치가 다시 그려지지 않게 `status`와 나눠 둔다.
    private(set) var details: Details?

    /// 조절하는 동안에는 앱에서 읽은 값 대신 사용자가 고른 값을 보여 준다.
    var volume: Int? { details?.volume.map { requestedVolume ?? $0 } }
    private var requestedVolume: Int?
    @ObservationIgnored private var isSendingVolume = false
    /// 상태를 새로 반영할 때마다 불린다.
    @ObservationIgnored var onUpdate: (() -> Void)?

    /// 제목을 알 수 없는 스트리밍은 앱 이름으로 보여 준다.
    var title: String {
        guard case .track(let title, _, _) = status, !title.isEmpty else { return app.name }
        return title
    }

    private static let preferredKey = "media.player"
    @ObservationIgnored private let transport: MusicTransport
    @ObservationIgnored private let defaults: UserDefaults
    /// 권한 창이 떠 있으면 오래 막히므로 전용 큐를 쓴다. 직렬이라 버튼을 누른 순서도 지켜진다.
    @ObservationIgnored private let queue = DispatchQueue(label: "MyNotch.Music", qos: .userInitiated)
    @ObservationIgnored private var latestRequest = 0
    @ObservationIgnored private var isObserving = false

    init(transport: MusicTransport, defaults: UserDefaults) {
        self.transport = transport
        self.defaults = defaults
        preferred = defaults.string(forKey: Self.preferredKey).flatMap(MusicApp.init)
        super.init()
        app = preferred ?? .spotify
    }

    func startObserving() {
        isObserving = true
        // 앱이 비활성이면 기본 설정으로는 알림이 보류되므로 즉시 받도록 지정한다.
        for app in MusicApp.allCases {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(playerChanged), name: app.changeNotification,
                object: nil, suspensionBehavior: .deliverImmediately)
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(playerChanged), name: name, object: nil)
        }
    }

    func stopObserving() {
        isObserving = false
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        reset()
    }

    /// 이미 보낸 요청의 응답이 늦게 와도 반영하지 않는다.
    private func reset() {
        latestRequest += 1
        app = preferred ?? .spotify
        status = .unknown
        details = nil
        requestedVolume = nil
        onUpdate?()
    }

    @objc func playerChanged(_ notification: Notification) {
        if let running = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           !MusicApp.allCases.contains(where: { $0.bundleID == running.bundleIdentifier }) { return }
        refresh(askUser: false)
    }

    /// `askUser`는 사용자가 직접 한 동작일 때만 `true`로 한다.
    func refresh(askUser: Bool) { request(askUser: askUser) }

    /// 재생 위치를 맞추려고 주기적으로 읽는다. 음악 앱이 잠깐 답하지 못해도 보던 곡을 지우지 않는다.
    func reread() { request(askUser: false, keepsTrackOnTimeout: true) }

    func playPause() { request(askUser: true, .command("PlPs")) }
    func next() { request(askUser: true, .command("Next")) }
    func previous() { request(askUser: true, .command("Prev")) }

    func seek(to seconds: TimeInterval) {
        guard case .track = status, seconds.isFinite else { return }
        let clamped = min(max(seconds, 0), details?.duration ?? max(seconds, 0))
        if details != nil {
            details?.position = clamped
            details?.readAt = .now
        }
        request(askUser: true, .seek(clamped))
    }

    func toggleShuffle() {
        if let isShuffled = details?.isShuffled { request(askUser: true, .shuffle(!isShuffled)) }
    }

    func cycleRepeat() {
        guard let mode = details?.repeatMode, let index = app.repeatModes.firstIndex(of: mode) else { return }
        request(askUser: true, .repeating(app.repeatModes[(index + 1) % app.repeatModes.count]))
    }

    func setVolume(_ volume: Int) {
        guard details?.volume != nil else { return }
        requestedVolume = min(max(volume, 0), 100)
        if !isSendingVolume { sendVolume() }
    }

    /// 한 번에 하나만 보내고, 그동안 바뀐 값은 마지막 것만 이어서 보낸다.
    private func sendVolume() {
        guard let sent = requestedVolume, let pid = transport.processID(app) else { return requestedVolume = nil }
        isSendingVolume = true
        let connection = MusicConnection(app: app, pid: pid, transport: transport)
        queue.async {
            let isSent = connection.transport.permission(pid, false) == noErr
                && (try? connection.set("pVol", .init(int32: Int32(sent)))) != nil
            Task { @MainActor in
                self.isSendingVolume = false
                // 보내는 사이 앱이 바뀌었으면 지금 값은 새 앱에 대한 것이다.
                if let next = self.requestedVolume, next != sent || self.app != connection.app { return self.sendVolume() }
                self.requestedVolume = nil
                guard self.app == connection.app, self.details?.volume != nil else { return }
                if isSent { self.details?.volume = sent } else { self.refresh(askUser: false) }
            }
        }
    }

    func openApp() {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
            .first { !$0.isTerminated }?.activate()
    }

    /// Apple Music의 지금 곡 커버. 권한을 묻지 않는다.
    func artwork(for url: URL) async throws -> CGImage {
        guard let pid = transport.processID(.appleMusic) else { throw URLError(.resourceUnavailable) }
        let data = try await withCheckedThrowingContinuation { continuation in
            queue.async { [transport] in
                continuation.resume(with: Result {
                    try MusicConnection(app: .appleMusic, pid: pid, transport: transport).artworkData(for: url)
                })
            }
        }
        return try await ArtworkDownload.decodeAsync(data)
    }

    private func request(askUser: Bool, _ action: Action? = nil, keepsTrackOnTimeout: Bool = false) {
        latestRequest += 1
        let request = latestRequest
        let running = (preferred.map { [$0] } ?? MusicApp.allCases).compactMap { app in transport.processID(app).map { (app, $0) } }
        guard let first = running.first else {
            app = preferred ?? .spotify
            status = .notRunning
            details = nil
            requestedVolume = nil
            onUpdate?()
            return
        }
        let current = app
        // 버튼은 화면에 보이는 앱에 보낸다. 자동일 때 권한은 앞선 앱에만 물어, Spotify가 켜져 있으면 Apple Music은 묻지 않는다.
        let target = action.flatMap { _ in running.first { $0.0 == current } } ?? first
        let others = running.filter { $0.0 != target.0 }
        let asks = askUser && target.0 == first.0
        queue.async { [transport] in
            var found: [(app: MusicApp, status: Status, details: Details?)] = []
            for (app, pid) in [target] + others {
                let isTarget = app == target.0
                let (status, details) = Self.perform(
                    isTarget ? action : nil, askUser: isTarget && asks, MusicConnection(app: app, pid: pid, transport: transport))
                found.append((app, status, details))
                if case .track(_, _, isPlaying: true) = status { break }
            }
            let result = Self.choose(found, current: current)
            Task { @MainActor in
                guard request == self.latestRequest else { return }
                if keepsTrackOnTimeout, result.status == .failed(code: errAETimeout) { return }
                if self.app != result.app {
                    self.app = result.app
                    self.requestedVolume = nil
                }
                if self.status != result.status { self.status = result.status }
                if self.details != result.details { self.details = result.details }
                self.onUpdate?()
            }
        }
    }

    /// 재생 중인 앱, 멈췄지만 지금 보고 있는 곡, Spotify 순서.
    /// 보던 곡을 남겨 두지 않으면 Apple Music을 일시정지하자마자 재생 버튼이 Spotify로 넘어간다.
    private nonisolated static func choose(
        _ found: [(app: MusicApp, status: Status, details: Details?)], current: MusicApp
    ) -> (app: MusicApp, status: Status, details: Details?) {
        found.first { if case .track(_, _, isPlaying: true) = $0.status { true } else { false } }
            ?? found.first { if case .track = $0.status { $0.app == current } else { false } }
            ?? found.first { $0.app == .spotify } ?? found[0]
    }

    private nonisolated static func perform(_ action: Action?, askUser: Bool, _ connection: MusicConnection) -> (Status, Details?) {
        let permission = connection.transport.permission(connection.pid, askUser)
        guard permission == noErr else { return (Status(errorCode: Int(permission)), nil) }
        do {
            switch action {
            case .command(let code): try connection.command(code)
            case .seek(let seconds): try connection.set("pPos", .init(double: seconds))
            case .shuffle(let isOn): try connection.set(connection.app.shuffleProperty, .init(boolean: isOn))
            case .repeating(let mode):
                try connection.set(
                    connection.app.repeatProperty,
                    connection.app == .spotify ? .init(boolean: mode != .off) : .init(enumCode: fourCharCode(mode.rawValue)))
            case nil: break
            }
        } catch {
            return (Status(errorCode: (error as NSError).code), nil)
        }
        return connection.read()
    }
}

nonisolated func fourCharCode(_ string: String) -> FourCharCode {
    string.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
}
