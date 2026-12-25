import SwiftUI

final class SystemModule: NotchModule {
    let id = "system"
    let title = "시스템"
    let symbol = "gauge.with.dots.needle.50percent"
    let battery: BatteryMonitor

    init(notices: NoticeCenter, defaults: UserDefaults = .standard, power: PowerSource = .live) {
        battery = BatteryMonitor(source: power, notices: notices, defaults: defaults)
    }

    var compact: CompactContent? {
        guard battery.isLow, let state = battery.state else { return nil }
        return CompactContent(symbol: state.symbol, text: "\(state.level)%")
    }

    var expandedView: AnyView { AnyView(BatteryView(battery: battery)) }
    var settingsView: AnyView? {
        AnyView(Form { BatterySettings(battery: battery) }.formStyle(.grouped))
    }

    func start() { battery.start() }
    func stop() { battery.stop() }
    func didOpen() { battery.refresh() }
}
