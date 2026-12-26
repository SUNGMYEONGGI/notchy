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

/// 실제 설정을 건드리지 않는 UserDefaults.
final class SystemTestDefaults {
    let defaults: UserDefaults = MemoryDefaults()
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

    /// 잔량이 기준 근처에서 1%씩 오르내려도 다시 알리지 않고, 기준보다 5% 높아진 뒤에만 다시 알린다.
    @Test func flickeringAroundThresholdWarnsOnce() {
        power.change(20, .onBattery)
        #expect(notices.current?.id == "battery.low")
        notices.cancel(id: "battery.low")
        for level in [21, 20, 24, 20] {
            power.change(level, .onBattery)
            #expect(notices.current == nil, "\(level)%")
        }
        power.change(25, .onBattery)
        power.change(20, .onBattery)
        #expect(notices.current?.id == "battery.low")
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

    @Test func lowBatteryDoesNotPinCompactWingAndStopRemovesObserver() {
        let power = FakePower(BatteryState(level: 15, power: .charging))
        let module = SystemModule(
            notices: notices, defaults: suite.defaults, power: power.source,
            readResources: { ResourceSnapshot(time: 0) }, assertions: FakeAssertions().assertions, bluetooth: FakeBluetooth().system)
        #expect(power.handler == nil)
        module.start()
        #expect(module.compact == nil)
        power.change(15, .onBattery)
        #expect(module.compact == nil)
        #expect(notices.current?.id == "battery.low")
        module.stop()
        #expect(module.compact == nil)
        #expect(notices.current == nil)
        #expect(power.handler == nil)
    }

    /// IOKit이 오류로 NULL을 돌려줘도 앱이 멈추지 않아야 한다.
    @Test func missingPowerSourceInfoIsNotACrash() {
        #expect(PowerSource.readBattery(from: nil) == nil)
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

struct ResourceTests {
    typealias CPU = ResourceSnapshot.CPU
    typealias Traffic = ResourceSnapshot.Traffic

    @Test func computesRatesPerSecond() {
        let old = ResourceSnapshot(time: 10, cpu: CPU(busy: 100, idle: 100), traffic: ["en0": Traffic(received: 1000, sent: 0)])
        let new = ResourceSnapshot(time: 12, cpu: CPU(busy: 150, idle: 250), traffic: ["en0": Traffic(received: 5000, sent: 100)])
        let rates = ResourceRates(from: old, to: new)
        #expect(rates.cpu == 0.25)
        #expect(rates.received == 2000)
        #expect(rates.sent == 50)
        // 같은 시각이면 0으로 나누지 않고 값이 없다고 본다.
        #expect(ResourceRates(from: old, to: old) == ResourceRates())
    }

    @Test func countersMayWrapAround() {
        let old = ResourceSnapshot(
            time: 0, cpu: CPU(busy: .max - 9, idle: .max - 29),
            traffic: ["en0": Traffic(received: UInt64(UInt32.max) - 99, sent: 5)])
        let new = ResourceSnapshot(
            time: 1, cpu: CPU(busy: 0, idle: 0), traffic: ["en0": Traffic(received: 400, sent: 5)])
        let rates = ResourceRates(from: old, to: new)
        #expect(rates.cpu == 0.25)
        #expect(rates.received == 500)
        #expect(rates.sent == 0)
    }

    @Test func interfaceChangesDoNotCauseSpikes() {
        let huge = Traffic(received: 3_000_000_000, sent: 3_000_000_000)
        let old = ResourceSnapshot(time: 0, traffic: [
            "en0": Traffic(received: 100, sent: 100), "en1": huge, "en2": Traffic(received: 1_000_000, sent: 1 << 40)])
        // en1은 사라지고, en2는 초기화되고, en3은 큰 누적값을 가진 채 나타났다.
        let new = ResourceSnapshot(time: 1, traffic: [
            "en0": Traffic(received: 150, sent: 110), "en2": Traffic(received: 0, sent: 0), "en3": huge])
        let rates = ResourceRates(from: old, to: new)
        #expect(rates.received == 50)
        #expect(rates.sent == 10)
        #expect(rates.cpu == nil)
    }

    /// 32비트 넘침은 늘어난 만큼 세고, 인터페이스 초기화는 0으로 센다.
    @Test func wrapAndResetAreToldApart() {
        func rate(_ old: Traffic, _ new: Traffic) -> ResourceRates {
            ResourceRates(from: ResourceSnapshot(time: 0, traffic: ["en0": old]), to: ResourceSnapshot(time: 1, traffic: ["en0": new]))
        }
        let limit = UInt64(UInt32.max) + 1
        // 넘친 값과 이전 값의 차이가 2GB보다 작을 때만 넘침이다.
        #expect(ResourceRates.delta(limit - 1, 0) == 1)
        #expect(ResourceRates.delta(limit / 2 + 1, 0) == Double(limit / 2 - 1))
        #expect(ResourceRates.delta(limit / 2, 0) == 0)
        // 32비트를 넘는 카운터는 4GB에서 돌아가지 않으므로 줄면 초기화다.
        #expect(ResourceRates.delta(limit, 0) == 0)
        #expect(ResourceRates.delta(limit - 1, limit + 1) == 2)

        // 3GB를 받은 뒤 초기화되면 차이만 봐서는 넘침과 같지만, 보낸 양도 함께 줄어든다.
        let reset = rate(Traffic(received: 3_000_000_000, sent: 40_000_000), Traffic(received: 2000, sent: 1000))
        #expect(reset.received == 0)
        #expect(reset.sent == 0)
        // 받은 양만 넘친 경우.
        let wrapped = rate(Traffic(received: limit - 100, sent: 40_000_000), Traffic(received: 400, sent: 40_000_010))
        #expect(wrapped.received == 500)
        #expect(wrapped.sent == 10)
    }

    /// 사라졌다 다시 나타난 인터페이스는 새로 생긴 것처럼 다음 측정부터 센다.
    @Test func returningInterfaceStartsFromItsNewBaseline() async throws {
        let samples: [[String: Traffic]] = [
            ["en5": Traffic(received: 3_000_000_000, sent: 1_000_000)], [:],
            ["en5": Traffic(received: 5000, sent: 500)], ["en5": Traffic(received: 5700, sent: 530)],
        ]
        var reads = 0
        var seen: [ResourceRates] = []
        var monitor: ResourceMonitor!
        monitor = ResourceMonitor(
            defaults: MemoryDefaults(),
            read: {
                defer { reads += 1 }
                return ResourceSnapshot(time: Double(reads), traffic: samples[min(reads, 3)])
            },
            sleep: { _ in
                if reads > 1 { seen.append(monitor.rates) }
                if reads == samples.count { throw CancellationError() }
            })
        await monitor.run()
        #expect(seen.map(\.received) == [0, 0, 700])
        #expect(seen.map(\.sent) == [0, 0, 30])
    }

    @Test func countsOnlyPhysicalInterfaces() {
        #expect(["en0", "en12"].allSatisfy(ResourceSnapshot.isPhysical))
        #expect(!["lo0", "utun3", "bridge0", "awdl0", "vmenet0", "ap1", "en", "enc0"].contains(where: ResourceSnapshot.isPhysical))
    }

    @Test func speedUsesShortNumbers() {
        #expect(SpeedRow.format(0) == ("0", "KB/s"))
        #expect(SpeedRow.format(340_400) == ("340", "KB/s"))
        #expect(SpeedRow.format(999_600) == ("1.0", "MB/s"))
        #expect(SpeedRow.format(12_340_000) == ("12.3", "MB/s"))
        #expect(SpeedRow.format(99_960_000) == ("100", "MB/s"))
        #expect(SpeedRow.format(2_500_000_000) == ("2.5", "GB/s"))
    }

    @Test func samplesOnlyWhileRunning() async throws {
        let suite = SystemTestDefaults()
        var reads = 0
        var waits: [Duration] = []
        let monitor = ResourceMonitor(
            defaults: suite.defaults,
            read: {
                reads += 1
                return ResourceSnapshot(time: Double(reads), usedMemory: 1, traffic: ["en0": Traffic(received: UInt64(reads * 10), sent: 0)])
            },
            sleep: {
                waits.append($0)
                try await Task.sleep(for: .milliseconds(5))
            })
        monitor.interval = 5
        #expect(reads == 0)

        // 화면이 사라진 경우
        let task = Task { await monitor.run() }
        try await waitUntil { reads >= 3 }
        #expect(monitor.rates.received == 10)
        #expect(waits.prefix(2) == [.seconds(1), .seconds(5)])
        task.cancel()
        await task.value
        let afterCancel = reads
        try await Task.sleep(for: .milliseconds(30))
        #expect(reads == afterCancel)

        // 모듈이 꺼진 경우
        let second = Task { await monitor.run() }
        try await waitUntil { reads > afterCancel + 1 }
        monitor.stop()
        await second.value
        #expect(ResourceMonitor(defaults: suite.defaults, read: { ResourceSnapshot(time: 0) }).interval == 5)
    }

    @Test func historyKeepsOnlyTheLatestSamplesOfThisOpening() async throws {
        var reads = 0
        let monitor = ResourceMonitor(
            defaults: SystemTestDefaults().defaults,
            read: {
                reads += 1
                return ResourceSnapshot(time: Double(reads), usedMemory: UInt64(reads))
            },
            sleep: { _ in
                if reads >= ResourceMonitor.historyLength + 5 { throw CancellationError() }
            })
        await monitor.run()
        #expect(monitor.history.count == ResourceMonitor.historyLength)
        #expect(monitor.history.last?.usedMemory == UInt64(reads))
        // 다시 열면 닫혀 있던 시간을 이어 그리지 않는다.
        await monitor.run()
        #expect(monitor.history.isEmpty)
    }

    @Test func sparklineEndsAtTheRightEdge() {
        let size = CGSize(width: 90, height: 10)
        #expect(Sparkline.points([0, 1, 2], capacity: 10, in: size) == [CGPoint(x: 70, y: 10), CGPoint(x: 80, y: 0), CGPoint(x: 90, y: 0)])
        #expect(Sparkline.points(Array(repeating: 0.5, count: 30), capacity: 10, in: size).first == CGPoint(x: 0, y: 5))
        #expect(Sparkline.points([], capacity: 10, in: size).isEmpty)
    }

    /// macOS가 같은 CPU 카운터를 다시 돌려줘도 읽지 못한 것으로 보이지 않는다.
    @Test func repeatedCPUCounterKeepsTheLastRate() async throws {
        var reads = 0
        let monitor = ResourceMonitor(
            defaults: SystemTestDefaults().defaults,
            read: {
                reads += 1
                let ticks = UInt32(min(reads, 2))
                return ResourceSnapshot(time: Double(reads), cpu: .init(busy: ticks * 25, idle: ticks * 75))
            },
            sleep: { _ in try await Task.sleep(for: .milliseconds(5)) })
        let task = Task { await monitor.run() }
        try await waitUntil { reads >= 4 }
        #expect(monitor.rates.cpu == 0.25)
        task.cancel()
        await task.value
    }

    /// 처음부터 같은 CPU 카운터가 이어지면 아직 측정 중이고, 카운터를 못 읽을 때만 오류다.
    @Test func repeatedFirstCPUCounterIsStillMeasuring() async throws {
        var reads = 0
        var cpu: CPU? = CPU(busy: 25, idle: 75)
        let monitor = ResourceMonitor(
            defaults: SystemTestDefaults().defaults,
            read: {
                reads += 1
                return ResourceSnapshot(time: Double(reads), cpu: cpu)
            },
            sleep: { _ in try await Task.sleep(for: .milliseconds(5)) })
        let task = Task { await monitor.run() }
        try await waitUntil { reads >= 3 }
        #expect(monitor.rates.cpu == nil)
        #expect(monitor.missing == "측정 중")
        cpu = CPU(busy: 50, idle: 150)
        try await waitUntil { monitor.rates.cpu != nil }
        #expect(monitor.rates.cpu == 0.25)
        #expect(monitor.hasRates)
        cpu = nil
        try await waitUntil { monitor.rates.cpu == nil }
        #expect(monitor.missing == "읽지 못함")
        task.cancel()
        await task.value
    }

    @Test func twoViewsShareOneSamplerAndHandOver() async throws {
        var reads = 0, ticks = 0
        let monitor = ResourceMonitor(
            defaults: SystemTestDefaults().defaults,
            read: {
                reads += 1
                return ResourceSnapshot(time: Double(reads), traffic: ["en0": Traffic(received: UInt64(reads * 10), sent: 0)])
            },
            sleep: { _ in
                ticks += 1
                try await Task.sleep(for: .milliseconds(5))
            })
        let first = Task { await monitor.run() }
        try await waitUntil { reads >= 1 }
        let second = Task { await monitor.run() }
        try await waitUntil { ticks >= 5 }
        let start = (reads, ticks)
        try await waitUntil { ticks >= start.1 + 40 }
        // 두 화면이 번갈아 기다리므로, 한쪽만 읽으면 기다린 횟수의 절반쯤만 읽는다.
        #expect(reads - start.0 <= (ticks - start.1) * 3 / 4, "화면이 둘이어도 한쪽만 읽음")

        first.cancel()
        await first.value
        let before = reads
        try await waitUntil { reads > before + 2 }
        #expect(monitor.rates.received == 10)
        second.cancel()
        await second.value
        let after = reads
        try await Task.sleep(for: .milliseconds(30))
        #expect(reads == after)
    }

    @Test func liveValuesAreSane() async throws {
        let old = ResourceSnapshot.live()
        var new = old
        // macOS는 짧은 간격으로 읽으면 같은 CPU 카운터를 다시 돌려줄 때가 있다.
        try await waitUntil {
            new = .live()
            return ResourceRates(from: old, to: new).cpu != nil
        }
        let rates = ResourceRates(from: old, to: new)
        let memory = try #require(new.usedMemory)
        #expect((500_000_000..<ProcessInfo.processInfo.physicalMemory).contains(memory))
        #expect((0...1).contains(try #require(rates.cpu)))
        #expect(new.traffic?["en0"] != nil)
        #expect(new.traffic?["lo0"] == nil)
        #expect(try #require(rates.received) < 2_000_000_000)
        print("LIVE", memory, rates, new.traffic ?? [:])
    }
}

/// 만들어진 채 풀리지 않은 절전 방지 요청을 기록한다.
final class FakeAssertions {
    var active: [IOPMAssertionID: (display: Bool, timeout: TimeInterval)] = [:]
    var fails = false
    private var nextID = IOPMAssertionID(1)

    var assertions: PowerAssertions {
        PowerAssertions(
            create: { display, timeout in
                guard !self.fails else { return nil }
                self.nextID += 1
                self.active[self.nextID] = (display, timeout)
                return self.nextID
            },
            release: { #expect(self.active.removeValue(forKey: $0) != nil, "두 번 풀거나 모르는 요청을 풀었음") })
    }
}

struct KeepAwakeTests {
    let suite = SystemTestDefaults()
    let fake = FakeAssertions()
    let clock = TestClock()

    func make() -> KeepAwake {
        KeepAwake(assertions: fake.assertions, defaults: suite.defaults, now: { [clock] in clock.now })
    }

    @Test func turningOffAndRestartingReleaseTheAssertion() {
        let awake = make()
        awake.turnOn(for: 60)
        #expect(awake.state == .on(until: clock.now + 60))
        #expect(fake.active.values.first?.timeout == 65)
        #expect(fake.active.values.first?.display == false)
        awake.turnOn(for: nil)
        #expect(awake.state == .on(until: nil))
        #expect(fake.active.count == 1)
        #expect(fake.active.values.first?.timeout == 0)
        awake.turnOff()
        awake.turnOff()
        #expect(awake.state == .off)
        #expect(fake.active.isEmpty)
    }

    @Test func expiresByItself() async throws {
        let awake = make()
        awake.turnOn(for: 0.05)
        #expect(fake.active.count == 1)
        try await waitUntil { awake.state == .off }
        #expect(fake.active.isEmpty)
    }

    @Test func changingDisplayOptionKeepsTheEndTime() {
        let awake = make()
        awake.turnOn(for: 60)
        clock.now += 20
        awake.keepsDisplayOn = true
        #expect(fake.active.count == 1)
        #expect(fake.active.values.first?.display == true)
        #expect(fake.active.values.first?.timeout == 45)
        #expect(awake.state == .on(until: Date(timeIntervalSince1970: 60)))
        awake.turnOff()
        awake.keepsDisplayOn = false
        #expect(fake.active.isEmpty)
    }

    @Test func failureIsReported() {
        let awake = make()
        fake.fails = true
        awake.turnOn(for: 60)
        #expect(awake.state == .failed)
        #expect(fake.active.isEmpty)
    }

    @Test func moduleShowsItAndStopReleasesItWithoutRestoring() {
        func module() -> SystemModule {
            SystemModule(
                notices: NoticeCenter(), defaults: suite.defaults, power: FakePower(nil).source,
                readResources: { ResourceSnapshot(time: 0) }, assertions: fake.assertions, bluetooth: FakeBluetooth().system)
        }
        let first = module()
        first.start()
        #expect(first.compact == nil)
        first.keepAwake.turnOn(for: nil)
        #expect(first.compact?.text == "켜짐")
        first.stop()
        #expect(fake.active.isEmpty)
        #expect(first.compact == nil)

        first.start()
        first.keepAwake.turnOn(for: nil)
        // 앱을 다시 실행해도 켜지지 않는다.
        let relaunched = module()
        relaunched.start()
        #expect(relaunched.keepAwake.state == .off)
        #expect(fake.active.count == 1)
    }

    @Test func keepAwakeShowsInCompactEvenWhenBatteryIsLow() {
        let module = SystemModule(
            notices: NoticeCenter(), defaults: suite.defaults,
            power: FakePower(BatteryState(level: 5, power: .onBattery)).source,
            readResources: { ResourceSnapshot(time: 0) }, assertions: fake.assertions, bluetooth: FakeBluetooth().system)
        module.start()
        #expect(module.compact == nil)
        module.keepAwake.turnOn(for: nil)
        #expect(module.compact == CompactContent(symbol: "cup.and.saucer.fill", text: "켜짐"))
        module.stop()
    }

    @Test func clockIsShortTwentyFourHour() {
        #expect(Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 0, minute: 5))?.clock == "00:05")
    }
}
