import SwiftUI

@Observable
final class SystemModule: NotchModule {
    enum Part { case status, devices }

    let id = "system"
    var title: String { L10n.tr("시스템") }
    let symbol = "gauge.with.dots.needle.50percent"
    let battery: BatteryMonitor
    let resources: ResourceMonitor
    let keepAwake: KeepAwake
    let devices: DevicesModel
    let bluetooth: BluetoothModel
    var part = Part.status

    init(
        notices: NoticeCenter, defaults: UserDefaults = .standard, power: PowerSource = .live,
        readResources: @escaping () -> ResourceSnapshot = ResourceSnapshot.live,
        sampleSleep: @escaping (Duration) async throws -> Void = ResourceMonitor.pause, assertions: PowerAssertions = .live,
        devices: DevicesSystem = .live, bluetooth: BluetoothSystem = .live
    ) {
        battery = BatteryMonitor(source: power, notices: notices, defaults: defaults)
        resources = ResourceMonitor(defaults: defaults, read: readResources, sleep: sampleSleep)
        keepAwake = KeepAwake(assertions: assertions, defaults: defaults)
        self.devices = DevicesModel(system: devices)
        self.bluetooth = BluetoothModel(system: bluetooth, notices: notices)
    }

    var compact: CompactContent? {
        if case .on(let end) = keepAwake.state {
            return CompactContent(symbol: "cup.and.saucer.fill", text: end.map { L10n.tr("%@까지", $0.clock) } ?? L10n.tr("켜짐"))
        }
        return nil
    }

    var expandedView: AnyView { AnyView(SystemView(module: self)) }

    var homeCard: AnyView? { AnyView(SystemHomeCard(battery: battery, resources: resources)) }

    var settingsView: AnyView? {
        AnyView(Form {
            BatterySettings(battery: battery)
            ResourceSettings(resources: resources)
        }.formStyle(.grouped))
    }

    func start() {
        battery.start()
        bluetooth.start()
    }

    func stop() {
        battery.stop()
        resources.stop()
        keepAwake.turnOff()
        devices.stop()
        bluetooth.stop()
    }

    func willShowHomeCard() { battery.refresh() }

    func didOpen() {
        battery.refresh()
        if keepAwake.state == .failed { keepAwake.turnOff() }
    }
}

struct SystemView: View {
    @Bindable var module: SystemModule

    var body: some View {
        HStack(spacing: 10) {
            // 오른쪽 카드의 높이를 줄이지 않도록 화면 선택은 왼쪽 칸에만 둔다.
            VStack(spacing: 8) {
                Segments(
                    label: L10n.tr("시스템 화면", en: "System view"),
                    options: [(.status, L10n.tr("상태", en: "Status")), (.devices, L10n.tr("기기", en: "Devices"))],
                    selection: $module.part)
                switch module.part {
                // 배터리가 가장 먼저 읽히도록 세로로 길게 둔다.
                case .status: BatteryView(battery: module.battery)
                case .devices: DisplaysView(displays: module.devices.displays)
                }
            }
            .frame(width: 172)
            switch module.part {
            case .status:
                VStack(spacing: 10) {
                    ResourceView(resources: module.resources)
                    KeepAwakeView(keepAwake: module.keepAwake)
                }
            case .devices:
                HStack(spacing: 10) {
                    BluetoothView(bluetooth: module.bluetooth)
                    VolumesView(devices: module.devices)
                }
                .onAppear {
                    module.devices.open()
                    module.bluetooth.open()
                }
                .onDisappear {
                    module.devices.close()
                    module.bluetooth.close()
                }
            }
        }
    }
}
