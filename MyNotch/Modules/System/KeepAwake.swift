import Foundation
import IOKit.pwr_mgt

/// 시스템 절전 방지 요청. 테스트에서는 가짜를 넣는다.
struct PowerAssertions {
    /// `keepsDisplayOn`, 안전장치로 쓸 제한 시간(0이면 없음). 실패하면 `nil`.
    let create: (Bool, TimeInterval) -> IOPMAssertionID?
    let release: (IOPMAssertionID) -> Void

    static let live = PowerAssertions(
        create: { keepsDisplayOn, timeout in
            var id = IOPMAssertionID(0)
            let type = keepsDisplayOn ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep
            let result = IOPMAssertionCreateWithDescription(
                type as CFString, L10n.tr("MyNotch 잠자기 방지") as CFString, nil, nil, nil,
                timeout, kIOPMAssertionTimeoutActionRelease as CFString, &id)
            return result == kIOReturnSuccess ? id : nil
        },
        release: { IOPMAssertionRelease($0) })
}

/// 정한 시간 동안 자동 잠자기를 막는다. 켜 둔 상태는 저장하지 않으므로 앱을 다시 실행하면 항상 꺼져 있다.
@Observable
final class KeepAwake {
    enum State: Equatable {
        case off
        /// `nil`이면 끌 때까지.
        case on(until: Date?)
        case failed
    }

    private(set) var state = State.off
    /// 화면까지 켜 둘지. 켜져 있는 동안 바꾸면 바로 적용한다.
    var keepsDisplayOn: Bool {
        didSet {
            defaults.set(keepsDisplayOn, forKey: Self.displayKey)
            if case .on(let end) = state { activate(until: end) }
        }
    }

    private static let displayKey = "system.keepsDisplayOn"
    @ObservationIgnored private let assertions: PowerAssertions
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var assertion: IOPMAssertionID?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    init(assertions: PowerAssertions, defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.assertions = assertions
        self.defaults = defaults
        self.now = now
        keepsDisplayOn = defaults.bool(forKey: Self.displayKey)
    }

    /// `duration`이 `nil`이면 끌 때까지 유지한다.
    func turnOn(for duration: TimeInterval?) {
        activate(until: duration.map { now().addingTimeInterval($0) })
    }

    func turnOff() {
        releaseAssertion()
        state = .off
    }

    private func activate(until end: Date?) {
        releaseAssertion()
        let remaining = end?.timeIntervalSince(now())
        if let remaining, remaining <= 0 {
            state = .off
            return
        }
        // 앱이 멈춰 직접 끄지 못해도 시스템이 풀도록 조금 긴 제한 시간을 함께 건다.
        guard let id = assertions.create(keepsDisplayOn, remaining.map { $0 + 5 } ?? 0) else {
            state = .failed
            return
        }
        assertion = id
        state = .on(until: end)
        guard let remaining else { return }
        // 이 시계는 절전 중에도 흐르므로, 중간에 잠들었다 깨어나도 제시간에 꺼진다.
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining), tolerance: .seconds(1), clock: .continuous)
            if !Task.isCancelled { self?.turnOff() }
        }
    }

    private func releaseAssertion() {
        expiry?.cancel()
        expiry = nil
        if let assertion { assertions.release(assertion) }
        assertion = nil
    }
}
