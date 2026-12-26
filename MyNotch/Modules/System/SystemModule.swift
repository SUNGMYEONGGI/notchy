import SwiftUI

final class SystemModule: NotchModule {
    let id = "system"
    var title: String { L10n.tr("시스템") }
    let symbol = "gauge.with.dots.needle.50percent"
    let battery: BatteryMonitor
    let resources: ResourceMonitor
    let keepAwake: KeepAwake

    init(
        notices: NoticeCenter, defaults: UserDefaults = .standard, power: PowerSource = .live,
        readResources: @escaping () -> ResourceSnapshot = ResourceSnapshot.live, assertions: PowerAssertions = .live
    ) {
        battery = BatteryMonitor(source: power, notices: notices, defaults: defaults)
        resources = ResourceMonitor(defaults: defaults, read: readResources)
        keepAwake = KeepAwake(assertions: assertions, defaults: defaults)
    }

    var compact: CompactContent? {
        if battery.isLow, let state = battery.state {
            return CompactContent(symbol: state.symbol, text: "\(state.level)%")
        }
        if case .on(let end) = keepAwake.state {
            return CompactContent(symbol: "cup.and.saucer.fill", text: end.map { L10n.tr("%@까지", $0.clock) } ?? L10n.tr("켜짐"))
        }
        return nil
    }

    var expandedView: AnyView {
        AnyView(HStack(spacing: 10) {
            // 배터리가 가장 먼저 읽히도록 세로로 길게 둔다.
            BatteryView(battery: battery).frame(width: 172)
            VStack(spacing: 10) {
                ResourceView(resources: resources)
                KeepAwakeView(keepAwake: keepAwake)
            }
        })
    }

    var homeCard: AnyView? { AnyView(SystemHomeCard(battery: battery, resources: resources)) }

    var settingsView: AnyView? {
        AnyView(Form {
            BatterySettings(battery: battery)
            ResourceSettings(resources: resources)
        }.formStyle(.grouped))
    }

    func start() { battery.start() }

    func stop() {
        battery.stop()
        resources.stop()
        keepAwake.turnOff()
    }

    func willShowHomeCard() { battery.refresh() }

    func didOpen() {
        battery.refresh()
        if keepAwake.state == .failed { keepAwake.turnOff() }
    }
}
