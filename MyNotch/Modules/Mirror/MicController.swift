import CoreAudio
import Foundation
import Synchronization

/// 기본 마이크를 끄고 켠다. 화면에는 요청한 값이 아니라 장치에서 다시 읽은 값만 보여 준다.
///
/// 끈 동안 기본 마이크가 바뀌면 새 마이크도 끈다. 앞의 마이크도 꺼 둔 채 둔다. 회의 앱이 그 장치를 직접 골라 쓰고 있을 수 있다.
/// 사용자가 켜거나 앱이 끝날 때만 끈 장치를 모두 되돌린다.
@Observable
final class MicController {
    /// 기본 입력 장치. 없거나 아직 읽지 않았으면 `nil`.
    private(set) var device: MicDevice?
    private(set) var isLoaded = false
    /// 지금 마이크를 이 앱이 껐는지.
    private(set) var isMutedByApp = false

    /// 끄기 전의 값. `values`가 비어 있으면 원래 꺼져 있던 장치라 되돌릴 것이 없다.
    private nonisolated struct Original: Codable {
        var control: MicDevice.Control
        var values: [UInt32: Float]
    }

    /// 큐에서만 바꾼다.
    private nonisolated struct Ledger {
        /// 사용자가 이 앱으로 마이크를 껐고 아직 켜지 않았다.
        var wantsMuted = false
        /// 이 앱이 끈 장치.
        var muted: [String: Original] = [:]
        /// 켜야 하지만 연결이 끊겨 아직 되돌리지 못한 장치.
        var owed: [String: Original] = [:]
        var system: AudioSystem.Remove?
        var listening: (uid: String, remove: AudioSystem.Remove)?
    }

    private nonisolated enum Event { case failed, notFollowed, turnedOnElsewhere }

    @ObservationIgnored private let system: MicSystem
    /// `UserDefaults`는 여러 스레드에서 써도 안전하다고 문서에 적혀 있지만 `Sendable`로 표시되어 있지 않다.
    @ObservationIgnored private nonisolated(unsafe) let defaults: UserDefaults
    @ObservationIgnored private let notices: NoticeCenter
    /// HAL 호출은 막힐 수 있으므로 메인 스레드 밖에서 한다. 직렬이라 누른 순서가 지켜진다.
    @ObservationIgnored private let queue = DispatchQueue(label: "MyNotch.Microphone", qos: .userInitiated)
    @ObservationIgnored private let ledger = Mutex(Ledger())
    /// 마지막으로 누른 번호. 빠르게 여러 번 누르면 마지막 것만 실행한다.
    @ObservationIgnored private let latest = Mutex(0)
    /// 아직 끝나지 않은 마지막 요청.
    @ObservationIgnored private var target: Bool?
    /// `stop()` 뒤에 도착한 결과를 버리기 위한 번호. `nil`이면 멈춘 상태다.
    @ObservationIgnored private var session: UUID?

    private nonisolated static let key = "mirror.mic.originals"

    init(system: MicSystem, defaults: UserDefaults, notices: NoticeCenter) {
        self.system = system
        self.defaults = defaults
        self.notices = notices
    }

    func start() {
        guard session == nil else { return }
        session = UUID()
        // 지난번에 되돌리지 못하고 끝났으면 저장해 둔 값으로 되돌린다.
        queue.async {
            guard let data = self.defaults.object(forKey: Self.key) as? Data,
                  let saved = try? JSONDecoder().decode([String: Original].self, from: data) else { return }
            self.ledger.withLock { $0.owed.merge(saved) { current, _ in current } }
        }
        run()
    }

    /// 앱이 끝나기 전에 마이크를 되돌려야 하므로, 되돌릴 것이 있을 때만 잠깐 기다린다.
    func stop() {
        guard session != nil else { return }
        session = nil
        latest.withLock { $0 += 1 }
        let mustWait = target != nil || ledger.withLock { !$0.muted.isEmpty }
        target = nil
        device = nil
        isLoaded = false
        isMutedByApp = false
        let done = DispatchSemaphore(value: 0)
        queue.async {
            var ledger = self.ledger.withLock { $0 }
            ledger.system?()
            ledger.listening?.remove()
            ledger.system = nil
            ledger.listening = nil
            self.release(&ledger)
            self.settle(&ledger)
            self.ledger.withLock { [ledger] in $0 = ledger }
            done.signal()
        }
        // 오디오 서버가 답하지 않으면 저장해 둔 값으로 다음 시작 때 되돌린다.
        if mustWait { _ = done.wait(timeout: .now() + 2) }
    }

    func toggle() {
        guard session != nil, isLoaded else { return }
        guard let device else { return notify("mic.slash", L10n.tr("마이크 없음", en: "No microphone")) }
        guard device.control != nil else { return notify("mic.fill", L10n.tr("끌 수 없는 마이크", en: "Can't mute this mic"), .alert) }
        target = !(target ?? device.isMuted)
        run(target)
    }

    // MARK: 큐와 메인

    /// `command`가 없으면 상태만 다시 맞춘다.
    private func run(_ command: Bool? = nil) {
        guard let session else { return }
        let number = latest.withLock { latest in
            if command != nil { latest += 1 }
            return latest
        }
        let changed: @Sendable () -> Void = { [weak self] in Task { @MainActor in self?.run() } }
        queue.async { [system, queue] in
            guard command == nil || self.latest.withLock({ $0 }) == number else { return }
            var ledger = self.ledger.withLock { $0 }
            // 읽는 사이의 변경을 놓치지 않도록 관찰부터 시작한다.
            if ledger.system == nil { ledger.system = system.listen(nil, queue, changed) }
            let uid = system.read(nil)?.uid
            if ledger.listening?.uid != uid {
                ledger.listening?.remove()
                ledger.listening = uid.map { ($0, system.listen($0, queue, changed)) }
            }
            let event = self.apply(command, &ledger)
            let device = system.read(nil)
            let isMutedByApp = device.map { $0.isMuted && ledger.muted[$0.uid] != nil } ?? false
            self.ledger.withLock { [ledger] in $0 = ledger }
            Task { @MainActor in
                guard self.session == session else { return }
                if self.device != device { self.device = device }
                self.isMutedByApp = isMutedByApp
                self.isLoaded = true
                let isLatest = self.latest.withLock { $0 } == number
                if command != nil, isLatest { self.target = nil }
                self.report(event, command: isLatest ? command : nil)
            }
        }
    }

    private func report(_ event: Event?, command: Bool?) {
        switch event {
        case .failed:
            notify(device?.isMuted == true ? "mic.slash.fill" : "mic.fill", L10n.tr("마이크를 바꾸지 못함", en: "Couldn't change mic"), .alert)
        case .notFollowed: notify("mic.fill", L10n.tr("새 마이크는 켜져 있음", en: "New mic is on"), .alert)
        case .turnedOnElsewhere: notify("mic.fill", L10n.tr("마이크가 켜졌습니다", en: "Mic was turned on"), .alert)
        case nil:
            guard command != nil, let device else { return }
            notify(
                device.isMuted ? "mic.slash.fill" : "mic.fill",
                device.isMuted ? L10n.tr("마이크 꺼짐", en: "Mic off") : L10n.tr("마이크 켜짐", en: "Mic on"))
        }
    }

    private func notify(_ symbol: String, _ text: String, _ priority: Notice.Priority = .status) {
        notices.post(Notice(id: "microphone", symbol: symbol, text: text, priority: priority, duration: priority == .alert ? 4 : 2))
    }

    // MARK: 큐에서만 부르는 부분

    private nonisolated func apply(_ command: Bool?, _ ledger: inout Ledger) -> Event? {
        let device = system.read(nil)
        var event: Event?
        switch command {
        case true?:
            ledger.wantsMuted = device.map { mute($0, &ledger) } ?? false
            if !ledger.wantsMuted { event = .failed }
        case false?:
            release(&ledger)
            if let device, device.isMuted, let control = device.control, ledger.owed[device.uid] == nil {
                // 다른 곳에서 꺼 둔 마이크라 원래 볼륨을 모른다. 절반으로 켠다.
                _ = system.write(device.uid, control, device.values.mapValues { _ in control == .mute ? 0 : 0.5 })
                _ = confirm(device.uid, muted: false)
            }
        case nil:
            guard ledger.wantsMuted, let device else { break }
            if ledger.muted[device.uid] == nil {
                ledger.wantsMuted = mute(device, &ledger)
                if !ledger.wantsMuted { event = .notFollowed }
            } else if !device.isMuted {
                // 이 앱이 끈 마이크를 다른 곳에서 켰다. 새 값을 그대로 두고 따른다.
                ledger.muted[device.uid] = nil
                ledger.wantsMuted = false
                save(ledger)
                event = .turnedOnElsewhere
            }
        }
        // 꺼 두는 동안에는 다시 연결된 장치도 켜지 않는다.
        if !ledger.wantsMuted { settle(&ledger) }
        if command == false, let device, system.read(device.uid)?.isMuted == true { event = .failed }
        return event
    }

    private nonisolated func mute(_ device: MicDevice, _ ledger: inout Ledger) -> Bool {
        guard let control = device.control else { return false }
        let owed = ledger.owed.removeValue(forKey: device.uid)
        if device.isMuted {
            ledger.muted[device.uid] = ledger.muted[device.uid] ?? owed ?? Original(control: control, values: [:])
            save(ledger)
            return true
        }
        ledger.muted[device.uid] = Original(control: control, values: device.values)
        // 바꾸기 전에 저장해야 중간에 죽어도 되돌릴 수 있다.
        save(ledger)
        let status = system.write(device.uid, control, device.values.mapValues { _ in control == .mute ? 1 : 0 })
        if confirm(device.uid, muted: true, tries: status == noErr ? 10 : 1) { return true }
        // 일부 채널만 꺼졌을 수 있다.
        _ = system.write(device.uid, control, device.values)
        ledger.muted[device.uid] = nil
        save(ledger)
        return false
    }

    private nonisolated func release(_ ledger: inout Ledger) {
        ledger.wantsMuted = false
        ledger.owed.merge(ledger.muted.filter { !$0.value.values.isEmpty }) { _, new in new }
        ledger.muted = [:]
    }

    /// 연결된 장치를 원래 값으로 되돌린다. 그사이 다른 곳에서 켠 장치는 건드리지 않는다.
    private nonisolated func settle(_ ledger: inout Ledger) {
        for (uid, original) in ledger.owed {
            guard let device = system.read(uid) else { continue }
            if device.isMuted, device.control == original.control {
                let status = system.write(uid, original.control, original.values)
                guard confirm(uid, muted: false, tries: status == noErr ? 10 : 1) else { continue }
            }
            ledger.owed[uid] = nil
        }
        save(ledger)
    }

    /// 바꾼 값이 늦게 반영되는 장치가 있어 잠깐 기다리며 확인한다.
    private nonisolated func confirm(_ uid: String, muted: Bool, tries: Int = 10) -> Bool {
        for attempt in 0..<tries {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.03) }
            if system.read(uid)?.isMuted == muted { return true }
        }
        return false
    }

    private nonisolated func save(_ ledger: Ledger) {
        let originals = ledger.owed.merging(ledger.muted) { _, new in new }.filter { !$0.value.values.isEmpty }
        let data = originals.isEmpty ? nil : try? JSONEncoder().encode(originals)
        guard data != defaults.object(forKey: Self.key) as? Data else { return }
        defaults.set(data, forKey: Self.key)
        // 바로 다음 순간 강제로 끝나도 남아 있어야 한다.
        defaults.synchronize()
    }
}
