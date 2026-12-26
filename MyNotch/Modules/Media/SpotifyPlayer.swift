import AppKit

/// Spotify와 주고받는 부분. 테스트에서 실제 Spotify를 건드리지 않도록 클로저로 받는다.
nonisolated struct SpotifyTransport: Sendable {
    /// 실행 중이 아니면 `nil`.
    let processID: @MainActor () -> pid_t?
    /// 두 번째 값이 `true`면 권한을 물을 수 있고, 사용자가 답할 때까지 반환하지 않는다.
    let permission: @Sendable (pid_t, Bool) -> OSStatus
    let send: @Sendable (NSAppleEventDescriptor) throws -> NSAppleEventDescriptor

    static let live = SpotifyTransport(
        processID: {
            NSRunningApplication.runningApplications(withBundleIdentifier: SpotifyPlayer.bundleID)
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

@Observable
final class SpotifyPlayer: NSObject {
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
        /// `position`을 읽은 시각.
        var readAt = Date.distantPast

        /// 다시 묻지 않고, 읽은 뒤로 흐른 시간을 더해 지금 위치를 구한다.
        func elapsed(at date: Date, isPlaying: Bool) -> TimeInterval? {
            guard let position, let duration else { return nil }
            return min(max(position + (isPlaying ? date.timeIntervalSince(readAt) : 0), 0), duration)
        }
    }

    nonisolated static let bundleID = "com.spotify.client"

    private(set) var status = Status.unknown
    /// 곡이 있을 때만 있다. 읽을 때마다 바뀌므로, 접힌 노치가 다시 그려지지 않게 `status`와 나눠 둔다.
    private(set) var details: Details?

    @ObservationIgnored private let transport: SpotifyTransport
    /// 권한 창이 떠 있으면 오래 막히므로 전용 큐를 쓴다. 직렬이라 버튼을 누른 순서도 지켜진다.
    @ObservationIgnored private let queue = DispatchQueue(label: "MyNotch.Spotify", qos: .userInitiated)
    @ObservationIgnored private var latestRequest = 0

    init(transport: SpotifyTransport) {
        self.transport = transport
    }

    func startObserving() {
        // 비공개 알림이라 내용은 쓰지 않고 다시 읽는 신호로만 쓴다.
        // 앱이 비활성이면 기본 설정으로는 알림이 보류되므로 즉시 받도록 지정한다.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(spotifyChanged), name: .init("com.spotify.client.PlaybackStateChanged"),
            object: nil, suspensionBehavior: .deliverImmediately)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(spotifyChanged), name: name, object: nil)
        }
    }

    func stopObserving() {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        // 이미 보낸 요청의 응답이 늦게 와도 반영하지 않는다.
        latestRequest += 1
        status = .unknown
        details = nil
    }

    @objc func spotifyChanged(_ notification: Notification) {
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.bundleIdentifier != Self.bundleID { return }
        refresh(askUser: false)
    }

    /// `askUser`는 사용자가 직접 한 동작일 때만 `true`로 한다.
    func refresh(askUser: Bool) { request(askUser: askUser) }

    func playPause() { request(askUser: true, command: "PlPs") }
    func next() { request(askUser: true, command: "Next") }
    func previous() { request(askUser: true, command: "Prev") }

    func seek(to seconds: TimeInterval) {
        guard case .track = status, seconds.isFinite else { return }
        let clamped = min(max(seconds, 0), details?.duration ?? max(seconds, 0))
        if details != nil {
            details?.position = clamped
            details?.readAt = .now
        }
        request(askUser: true, seekTo: clamped)
    }

    func openSpotify() {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
            .first { !$0.isTerminated }?.activate()
    }

    private func request(askUser: Bool, command: String? = nil, seekTo: TimeInterval? = nil) {
        latestRequest += 1
        let request = latestRequest
        guard let pid = transport.processID() else {
            status = .notRunning
            details = nil
            return
        }
        queue.async { [transport] in
            let (status, details) = Self.perform(command, seekTo: seekTo, pid: pid, askUser: askUser, transport: transport)
            Task { @MainActor in
                guard request == self.latestRequest else { return }
                if self.status != status { self.status = status }
                if self.details != details { self.details = details }
            }
        }
    }

    private nonisolated static func perform(
        _ command: String?, seekTo: TimeInterval? = nil, pid: pid_t, askUser: Bool, transport: SpotifyTransport
    ) -> (Status, Details?) {
        let permission = transport.permission(pid, askUser)
        guard permission == noErr else { return (Status(errorCode: Int(permission)), nil) }

        let target = NSAppleEventDescriptor(processIdentifier: pid)
        func send(
            _ eventClass: AEEventClass, _ eventID: AEEventID,
            _ object: NSAppleEventDescriptor? = nil, data: NSAppleEventDescriptor? = nil
        ) throws -> NSAppleEventDescriptor {
            let event = NSAppleEventDescriptor(
                eventClass: eventClass, eventID: eventID, targetDescriptor: target,
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            if let object { event.setParam(object, forKeyword: keyDirectObject) }
            if let data { event.setParam(data, forKeyword: keyAEData) }
            let reply = try transport.send(event)
            if let code = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value, code != 0 {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(code))
            }
            return reply
        }
        func get(_ property: String, of container: NSAppleEventDescriptor = .null()) throws -> NSAppleEventDescriptor {
            let reply = try send(kAECoreSuite, kAEGetData, propertySpecifier(property, of: container))
            guard let value = reply.paramDescriptor(forKeyword: keyDirectObject) else {
                throw NSError(domain: NSOSStatusErrorDomain, code: errAEDescNotFound)
            }
            return value
        }

        do {
            if let command { _ = try send(fourCharCode("spfy"), fourCharCode(command)) }
            if let seekTo {
                _ = try send(kAECoreSuite, kAESetData, propertySpecifier("pPos", of: .null()), data: .init(double: seekTo))
            }

            let state = try get("pPlS").enumCodeValue
            if state == fourCharCode("kPSS") { return (.stopped, nil) }
            guard state == fourCharCode("kPSP") || state == fourCharCode("kPSp") else {
                return (.failed(code: errAECoercionFail), nil)
            }
            let track = propertySpecifier("pTrk", of: .null())
            let status = Status.track(
                title: try get("pnam", of: track).stringValue ?? "",
                artist: try get("pArt", of: track).stringValue ?? "",
                isPlaying: state == fourCharCode("kPSP"))

            /// 말이 안 되는 값(음수, NaN, 100시간 이상)은 없는 것으로 본다.
            func seconds(_ value: NSAppleEventDescriptor?, dividedBy scale: Double) -> TimeInterval? {
                value?.coerce(toDescriptorType: typeIEEE64BitFloatingPoint).map { $0.doubleValue / scale }
                    .flatMap { (0..<360_000).contains($0) ? $0 : nil }
            }
            var details = Details()
            details.album = (try? get("pAlb", of: track).stringValue) ?? ""
            details.artworkURL = (try? get("aUrl", of: track).stringValue).flatMap(URL.init(string:))
            // 사전에는 초라고 적혀 있지만 실제로는 밀리초를 돌려준다.
            details.duration = seconds(try? get("pDur", of: track), dividedBy: 1000).flatMap { $0 > 0 ? $0 : nil }
            details.position = seconds(try? get("pPos"), dividedBy: 1)
            details.readAt = .now
            return (status, details)
        } catch {
            return (Status(errorCode: (error as NSError).code), nil)
        }
    }

    /// AppleScript의 `property of container`에 해당한다. `.null()`은 앱 자신을 뜻한다.
    private nonisolated static func propertySpecifier(
        _ property: String, of container: NSAppleEventDescriptor
    ) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(.init(typeCode: cProperty), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        record.setDescriptor(.init(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(.init(typeCode: fourCharCode(property)), forKeyword: AEKeyword(keyAEKeyData))
        return record.coerce(toDescriptorType: typeObjectSpecifier)!
    }
}

nonisolated func fourCharCode(_ string: String) -> FourCharCode {
    string.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
}
