import Foundation
import IOKit.ps

nonisolated struct BatteryState: Equatable {
    enum Power { case charging, pluggedIn, full, onBattery }

    var level: Int
    var power: Power
    /// 충전 중이면 완충까지, 배터리 사용 중이면 방전까지 남은 분. 시스템이 아직 계산 중이면 `nil`.
    var minutes: Int?

    init(level: Int, power: Power, minutes: Int? = nil) {
        self.level = level
        self.power = power
        self.minutes = minutes
    }

    /// IOKit 전원 정보에서 만든다. 내장 배터리가 아니면(UPS 등) `nil`.
    init?(_ source: [String: Any]) {
        guard source[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              source[kIOPSIsPresentKey] as? Bool != false,
              let current = source[kIOPSCurrentCapacityKey] as? Int,
              let max = source[kIOPSMaxCapacityKey] as? Int, max > 0 else { return nil }
        level = min(100, Int((Double(current) / Double(max) * 100).rounded()))
        if source[kIOPSPowerSourceStateKey] as? String != kIOPSACPowerValue {
            power = .onBattery
        } else if source[kIOPSIsChargingKey] as? Bool == true {
            power = .charging
        } else {
            power = source[kIOPSIsChargedKey] as? Bool == true || level == 100 ? .full : .pluggedIn
        }
        let key: String? = switch power {
        case .charging: kIOPSTimeToFullChargeKey
        case .onBattery: kIOPSTimeToEmptyKey
        case .pluggedIn, .full: nil
        }
        minutes = key.flatMap { source[$0] as? Int }.flatMap { $0 > 0 ? $0 : nil }
    }
}

/// 전원 정보를 읽는 부분. 테스트에서는 가짜를 넣는다.
struct PowerSource {
    /// 배터리가 없으면 `nil`.
    let read: () -> BatteryState?
    /// 전원 상태가 바뀔 때마다 메인 스레드에서 부른다. 반환값을 부르면 관찰을 멈춘다.
    let observe: (@escaping () -> Void) -> () -> Void

    static let live = PowerSource(
        read: { readBattery(from: IOPSCopyPowerSourcesInfo()) },
        observe: { changed in
            @MainActor final class Handler {
                let changed: () -> Void
                init(_ changed: @escaping () -> Void) { self.changed = changed }
            }
            let context = Unmanaged.passRetained(Handler(changed))
            guard let source = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                let handler = Unmanaged<Handler>.fromOpaque(context).takeUnretainedValue()
                // 메인 런루프에 붙였으므로 항상 메인 스레드다.
                MainActor.assumeIsolated { handler.changed() }
            }, context.toOpaque())?.takeRetainedValue() else {
                context.release()
                NSLog("%@", L10n.tr("MyNotch: 전원 상태 알림을 등록하지 못함"))
                return {}
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            return {
                CFRunLoopSourceInvalidate(source)
                context.release()
            }
        })

    /// IOKit은 오류가 나면 NULL을 돌려주는데, Swift에는 항상 값이 있는 것처럼 보인다.
    static func readBattery(from info: Unmanaged<CFTypeRef>?) -> BatteryState? {
        guard let info = info?.takeRetainedValue(),
              let list: Unmanaged<CFArray> = IOPSCopyPowerSourcesList(info) else { return nil }
        return (list.takeRetainedValue() as [CFTypeRef]).lazy.compactMap {
            (IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]).flatMap(BatteryState.init)
        }.first
    }
}

@Observable
final class BatteryMonitor {
    static let thresholds = [10, 20, 30]

    private(set) var state: BatteryState?
    /// 이 잔량(%) 이하에서 배터리를 쓰고 있으면 부족으로 본다.
    var threshold: Int {
        didSet {
            defaults.set(threshold, forKey: Self.thresholdKey)
            // 설정을 바꾼 것만으로 알림이 뜨지 않게 한다.
            warned = isLow
        }
    }

    var isLow: Bool {
        guard let state else { return false }
        return state.power == .onBattery && state.level <= threshold
    }

    private static let thresholdKey = "system.lowBatteryThreshold"
    @ObservationIgnored private let source: PowerSource
    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var cancel: (() -> Void)?
    /// 기준 근처에서 1%씩 오르내릴 때 되풀이하지 않도록, 기준보다 5% 높아질 때까지 다시 알리지 않는다.
    @ObservationIgnored private var warned = false

    init(source: PowerSource, notices: NoticeCenter, defaults: UserDefaults) {
        self.source = source
        self.notices = notices
        self.defaults = defaults
        let saved = defaults.integer(forKey: Self.thresholdKey)
        threshold = Self.thresholds.contains(saved) ? saved : 20
    }

    func start() {
        guard cancel == nil else { return }
        state = source.read()
        warned = isLow
        cancel = source.observe { [weak self] in self?.refresh() }
    }

    func stop() {
        cancel?()
        cancel = nil
        state = nil
        notices.cancel(id: "battery.power")
        notices.cancel(id: "battery.low")
    }

    func refresh() {
        guard cancel != nil else { return }
        let old = state
        let new = source.read()
        guard new != old else { return }
        state = new
        guard let old, let new else { return }

        let isPluggedIn = new.power != .onBattery
        if isPluggedIn != (old.power != .onBattery) {
            notices.post(Notice(
                id: "battery.power", symbol: new.symbol,
                text: isPluggedIn ? L10n.tr("전원 연결됨 %lld%%", new.level) : L10n.tr("배터리 사용 %lld%%", new.level)))
        }
        if new.level >= threshold + 5 { warned = false }
        if isPluggedIn { notices.cancel(id: "battery.low") }
        if isLow, !warned {
            warned = true
            notices.post(Notice(
                id: "battery.low", symbol: new.symbol, text: L10n.tr("배터리 부족 %lld%%", new.level), priority: .alert, duration: 8))
        }
    }
}
