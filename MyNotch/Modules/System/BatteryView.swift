import SwiftUI

extension BatteryState {
    var symbol: String {
        if power == .charging { return "battery.100percent.bolt" }
        let step = switch level {
        case ..<13: 0
        case ..<38: 25
        case ..<63: 50
        case ..<88: 75
        default: 100
        }
        return "battery.\(step)percent"
    }

    var detail: String {
        switch power {
        case .charging: "충전 중 · " + (minutes.map { "완충까지 \(Self.format($0))" } ?? "남은 시간 계산 중")
        case .pluggedIn: "전원 연결됨 · 충전하지 않음"
        case .full: "전원 연결됨 · 완충"
        case .onBattery: "배터리 사용 중 · " + (minutes.map { "\(Self.format($0)) 남음" } ?? "남은 시간 계산 중")
        }
    }

    private static func format(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.hours, .minutes], width: .wide).locale(Locale(identifier: "ko_KR")))
    }
}

struct BatteryView: View {
    let battery: BatteryMonitor

    var body: some View {
        if let state = battery.state {
            HStack(spacing: 10) {
                Image(systemName: state.symbol)
                    .font(.title2)
                    .foregroundStyle(battery.isLow ? .red : .white)
                    .accessibilityHidden(true)
                Text("\(state.level)%").font(.headline).monospacedDigit()
                Text(state.detail).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("배터리")
            .accessibilityValue("\(state.level)%, \(state.detail)")
        } else {
            Text("이 Mac에는 배터리가 없습니다")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct BatterySettings: View {
    @Bindable var battery: BatteryMonitor

    var body: some View {
        Picker("배터리 부족 알림", selection: $battery.threshold) {
            ForEach(BatteryMonitor.thresholds, id: \.self) { Text("\($0)% 이하").tag($0) }
        }
    }
}
