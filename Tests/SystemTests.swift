import Foundation
import IOKit.ps
import Testing
@testable import MyNotch

/// 실제 전원 대신 쓰는 값. `change`가 IOKit 알림 하나에 해당한다.
final class FakePower {
    var state: BatteryState?
    var handler: (() -> Void)?

    init(_ state: BatteryState?) { self.state = state }

    var source: PowerSource {
        PowerSource(read: { self.state }, observe: { handler in
            self.handler = handler
            return { self.handler = nil }
        })
    }

    func change(_ level: Int, _ power: BatteryState.Power) {
        state = BatteryState(level: level, power: power)
        handler?()
    }
}

/// 실제 설정을 건드리지 않는 UserDefaults. 해제될 때 지워진다.
final class SystemTestDefaults {
    let name = "MyNotchTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    init() { defaults = UserDefaults(suiteName: name)! }
    deinit { UserDefaults().removePersistentDomain(forName: name) }
}

struct BatteryTests {
    let suite = SystemTestDefaults()
    let notices = NoticeCenter()
    let power = FakePower(BatteryState(level: 50, power: .onBattery))
    let battery: BatteryMonitor

    init() {
        battery = BatteryMonitor(source: power.source, notices: notices, defaults: suite.defaults)
        battery.start()
    }

    func description(_ values: [String: Any]) -> [String: Any] {
        [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSCurrentCapacityKey: 73, kIOPSMaxCapacityKey: 100,
         kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSIsChargingKey: false].merging(values) { $1 }
    }

    @Test func mapsPowerSourceDescriptions() {
        #expect(BatteryState(description([kIOPSIsChargingKey: true, kIOPSTimeToFullChargeKey: 55, kIOPSTimeToEmptyKey: 0]))
            == BatteryState(level: 73, power: .charging, minutes: 55))
        #expect(BatteryState(description([kIOPSIsChargingKey: true, kIOPSTimeToFullChargeKey: -1]))
            == BatteryState(level: 73, power: .charging))
        #expect(BatteryState(description([:])) == BatteryState(level: 73, power: .pluggedIn))
        #expect(BatteryState(description([kIOPSCurrentCapacityKey: 100])) == BatteryState(level: 100, power: .full))
        #expect(BatteryState(description([kIOPSIsChargedKey: true, kIOPSCurrentCapacityKey: 98]))?.power == .full)
        #expect(BatteryState(description([kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue, kIOPSTimeToEmptyKey: 80]))
            == BatteryState(level: 73, power: .onBattery, minutes: 80))
        // 최대값이 100이 아닌 mAh 단위로 와도 비율로 계산한다.
        #expect(BatteryState(description([kIOPSCurrentCapacityKey: 2500, kIOPSMaxCapacityKey: 5000]))?.level == 50)
        #expect(BatteryState(description([kIOPSTypeKey: kIOPSUPSType])) == nil)
        #expect(BatteryState(description([kIOPSMaxCapacityKey: 0])) == nil)
    }

    @Test func detailShowsRemainingTimeOnlyWhenKnown() {
        #expect(BatteryState(level: 1, power: .charging, minutes: 80).detail == "충전 중 · 완충까지 1시간 20분")
        #expect(BatteryState(level: 1, power: .onBattery).detail == "배터리 사용 중 · 남은 시간 계산 중")
    }

    @Test func connectingPowerPostsOneNoticePerChange() {
        #expect(notices.current == nil)
        power.change(50, .pluggedIn)
        #expect(notices.current?.id == "battery.power")
        #expect(notices.current?.priority == .status)
        notices.cancel(id: "battery.power")
        // 연결 직후 충전이 시작돼도 다시 알리지 않는다.
        power.change(50, .charging)
        #expect(notices.current == nil)
        #expect(battery.state?.power == .charging)
        power.change(50, .onBattery)
        #expect(notices.current?.text == "배터리 사용 50%")
    }

    @Test func lowBatteryWarnsOnceUntilRecovered() {
        power.change(21, .onBattery)
        #expect(notices.current == nil)
        power.change(20, .onBattery)
        #expect(notices.current?.id == "battery.low")
        #expect(notices.current?.priority == .alert)

        notices.cancel(id: "battery.low")
        power.change(19, .onBattery)
        #expect(notices.current == nil)
        // 기준 아래에서 잠깐 충전했다 빼는 것은 회복이 아니다.
        power.change(20, .charging)
        power.change(20, .onBattery)
        #expect(notices.current?.id == "battery.power")

        power.change(60, .charging)
        power.change(60, .onBattery)
        power.change(18, .onBattery)
        #expect(notices.current?.id == "battery.low")
        // 전원을 연결하면 부족 알림은 바로 사라진다.
        power.change(18, .charging)
        #expect(notices.current?.id == "battery.power")
    }

    @Test func startingOrChangingThresholdBelowLevelDoesNotWarn() {
        power.change(25, .onBattery)
        battery.threshold = 30
        power.change(24, .onBattery)
        #expect(battery.isLow)
        #expect(notices.current == nil)
        battery.stop()
        battery.start()
        power.change(23, .onBattery)
        #expect(notices.current == nil)
        #expect(BatteryMonitor(source: power.source, notices: notices, defaults: suite.defaults).threshold == 30)
    }

    @Test func compactAppearsOnlyWhileLowAndStopRemovesObserver() {
        let power = FakePower(BatteryState(level: 15, power: .charging))
        let module = SystemModule(notices: notices, defaults: suite.defaults, power: power.source)
        #expect(power.handler == nil)
        module.start()
        #expect(module.compact == nil)
        power.change(15, .onBattery)
        #expect(module.compact?.text == "15%")
        module.stop()
        #expect(module.compact == nil)
        #expect(notices.current == nil)
        #expect(power.handler == nil)
    }

    /// 배터리가 있는 Mac이든 없는 Mac이든 실제 값이 말이 되는지만 본다.
    @Test func liveSourceReturnsSaneValue() {
        if let state = PowerSource.live.read() {
            #expect((0...100).contains(state.level))
            #expect(state.minutes ?? 1 < 48 * 60)
        }
        PowerSource.live.observe {}()
    }
}
