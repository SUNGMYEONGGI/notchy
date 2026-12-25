import SwiftUI

final class SystemModule: NotchModule {
    let id = "system"
    let title = "시스템"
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
            return CompactContent(symbol: "cup.and.saucer.fill", text: end.map { "\($0.clock)까지" } ?? "켜짐")
        }
        return nil
    }

    var expandedView: AnyView {
        AnyView(VStack(spacing: 10) {
            BatteryView(battery: battery)
            Divider()
            ResourceView(resources: resources)
            Divider()
            KeepAwakeView(keepAwake: keepAwake)
        })
    }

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

    func didOpen() {
        battery.refresh()
        if keepAwake.state == .failed { keepAwake.turnOff() }
    }
}
