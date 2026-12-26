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

    var summary: String {
        switch power {
        case .charging: L10n.tr("충전 중")
        case .pluggedIn, .full: L10n.tr("전원 연결됨")
        case .onBattery: L10n.tr("배터리 사용 중")
        }
    }

    var remaining: String {
        switch power {
        case .charging: minutes.map { L10n.tr("완충까지 %@", Self.format($0)) } ?? L10n.tr("남은 시간 계산 중")
        case .pluggedIn: L10n.tr("충전하지 않음")
        case .full: L10n.tr("완충")
        case .onBattery: minutes.map { L10n.tr("%@ 남음", Self.format($0)) } ?? L10n.tr("남은 시간 계산 중")
        }
    }

    var detail: String { "\(summary) · \(remaining)" }

    private static func format(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.hours, .minutes], width: .wide).locale(L10n.locale))
    }
}

struct BatteryView: View {
    static let lowTint = Color(red: 1, green: 0.42, blue: 0.40)

    let battery: BatteryMonitor

    var body: some View {
        let state = battery.state
        VStack(spacing: 14) {
            Ring(progress: Double(state?.level ?? 0) / 100, lineWidth: 9)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 132)
                .overlay {
                    if let state {
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text(verbatim: "\(state.level)").font(.hero(34))
                            Text(verbatim: "%").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.secondary)
                        }
                        .overlay(alignment: .top) {
                            if state.power != .onBattery {
                                Image(systemName: state.power == .charging ? "bolt.fill" : "powerplug.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.tint)
                                    .offset(y: -12)
                            }
                        }
                    } else {
                        Image(systemName: "powerplug.fill").font(.system(size: 26)).foregroundStyle(Theme.secondary)
                    }
                }
            VStack(spacing: 3) {
                Text(verbatim: state.map { battery.isLow ? L10n.tr("배터리 부족") : $0.summary } ?? L10n.tr("배터리 정보 없음"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(battery.isLow ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                Text(verbatim: state?.remaining ?? L10n.tr("배터리가 없거나 읽지 못함"))
                    .font(.notchLabel)
                    .foregroundStyle(Theme.secondary)
            }
            .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .tinted(Self.lowTint, when: battery.isLow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("배터리"))
        .accessibilityValue(state.map {
            battery.isLow
                ? L10n.tr("%lld%%, 배터리 부족, %@", $0.level, $0.detail)
                : "\($0.level)%, \($0.detail)"
        } ?? L10n.tr("배터리가 없거나 정보를 읽지 못했습니다"))
    }
}

extension View {
    /// `tint(nil)`은 바깥에서 정한 색이 아니라 시스템 색으로 돌아가므로, 바꿀 때만 붙인다.
    @ViewBuilder func tinted(_ color: Color, when condition: Bool) -> some View {
        if condition { tint(color) } else { self }
    }
}

struct BatterySettings: View {
    @Bindable var battery: BatteryMonitor

    var body: some View {
        Picker(L10n.tr("배터리 부족 알림"), selection: $battery.threshold) {
            ForEach(BatteryMonitor.thresholds, id: \.self) { Text(L10n.tr("%lld%% 이하", $0)).tag($0) }
        }
    }
}
