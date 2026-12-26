import SwiftUI

struct BluetoothView: View {
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Bluetooth")!

    let bluetooth: BluetoothModel

    var body: some View {
        TitledCard(title: "Bluetooth", symbol: "wave.3.right") {
            Button(L10n.tr("새로고침"), systemImage: "arrow.clockwise", action: bluetooth.refresh)
                .labelStyle(.iconOnly)
                .buttonStyle(IconButtonStyle(size: 22, quiet: true))
                .opacity(bluetooth.isReading ? 0.35 : 1)
                .help(L10n.tr("새로고침"))
        } content: {
            VStack(spacing: 6) {
                DeviceList(placeholder: placeholder) {
                    ForEach(bluetooth.report?.devices ?? []) { device in
                        DeviceRow(
                            symbol: device.symbol, isActive: device.isConnected, title: device.name, detail: device.detail,
                            problem: bluetooth.problems[device.id]?.text
                        ) {
                            if bluetooth.access == .allowedAlways { toggle(device) }
                        }
                    }
                }
                permission
            }
        }
    }

    private var placeholder: String? {
        guard let report = bluetooth.report else {
            return bluetooth.isUnreadable ? L10n.tr("기기를 읽지 못함", en: "Couldn’t read devices") : L10n.tr("읽는 중", en: "Loading")
        }
        if !report.isOn { return L10n.tr("Bluetooth가 꺼져 있음", en: "Bluetooth is off") }
        return report.devices.isEmpty ? L10n.tr("페어링된 기기 없음", en: "No paired devices") : nil
    }

    private func toggle(_ device: BluetoothDevice) -> some View {
        let isBusy = bluetooth.isBusy(device)
        let title = device.isConnected ? L10n.tr("연결 끊기", en: "Disconnect") : L10n.tr("연결", en: "Connect")
        return Button("\(title), \(device.name)", systemImage: device.isConnected ? "xmark" : "link") {
            bluetooth.setConnected(!device.isConnected, device)
        }
        .disabled(isBusy)
        .opacity(isBusy ? 0 : 1)
        .overlay { if isBusy { ProgressView().controlSize(.small) } }
        .help(title)
    }

    /// 배터리는 권한 없이 보이고, 연결을 바꾸거나 알림을 받을 때만 권한이 필요하다.
    @ViewBuilder
    private var permission: some View {
        switch bluetooth.access {
        case .allowedAlways: EmptyView()
        case .notDetermined:
            Button(action: bluetooth.requestAccess) {
                Text(L10n.tr("연결과 알림 허용", en: "Allow connections & alerts")).frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle())
            .help(L10n.tr("기기를 연결하거나 끊고, 연결 알림을 받으려면 Bluetooth 권한이 필요합니다", en: "Bluetooth access is needed to connect or disconnect devices and show alerts"))
        case .denied:
            Button { NSWorkspace.shared.open(Self.settingsURL) } label: {
                Text(L10n.tr("시스템 설정에서 허용", en: "Allow in System Settings")).frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle())
            .help(L10n.tr("Bluetooth 권한이 꺼져 있어 연결을 바꿀 수 없습니다", en: "Bluetooth access is off, so connections can’t be changed"))
        default:
            Text(L10n.tr("이 Mac에서 Bluetooth 권한이 제한됨", en: "Bluetooth access is restricted")).font(.notchLabel).foregroundStyle(Theme.secondary)
        }
    }
}

extension BluetoothDevice {
    var symbol: String {
        let name = name.lowercased(), type = type?.lowercased() ?? ""
        if name.contains("airpods max") { return "airpods.max" }
        if name.contains("airpods pro") { return "airpods.pro" }
        if name.contains("airpods") || isAirPods { return "airpods" }
        // 앞에 있는 것을 먼저 고른다.
        let symbols = [
            ("headphone", "headphones"), ("headset", "headphones"), ("keyboard", "keyboard.fill"), ("trackpad", "rectangle.and.hand.point.up.left.fill"),
            ("mouse", "computermouse.fill"), ("speaker", "hifispeaker.fill"), ("game", "gamecontroller.fill"), ("joystick", "gamecontroller.fill"),
            ("phone", "iphone"), ("watch", "applewatch"), ("tablet", "ipad"),
        ]
        return symbols.first { type.contains($0.0) }?.1 ?? "wave.3.right"
    }

    /// 배터리 값이 있으면 그 값만, 없으면 연결 상태.
    var detail: String {
        guard isConnected else { return L10n.tr("연결 안 됨", en: "Not connected") }
        let parts = [
            left.map { L10n.tr("좌 %lld", en: "L %lld", $0) }, right.map { L10n.tr("우 %lld", en: "R %lld", $0) },
            charger.map { L10n.tr("케이스 %lld", en: "Case %lld", $0) },
        ].compactMap(\.self)
        if !parts.isEmpty { return parts.joined(separator: " ") }
        return main.map { "\($0)%" } ?? L10n.tr("연결됨", en: "Connected")
    }
}

extension BluetoothModel.Problem {
    var text: String {
        switch self {
        case .timedOut: L10n.tr("시간 초과. 기기가 켜져 있는지 확인하세요", en: "Timed out. Check that it’s on")
        case .failed(true, let status): L10n.tr("연결하지 못함 (%lld)", en: "Couldn’t connect (%lld)", Int(status))
        case .failed(false, let status): L10n.tr("연결을 끊지 못함 (%lld)", en: "Couldn’t disconnect (%lld)", Int(status))
        }
    }
}
