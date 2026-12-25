import SwiftUI

extension Date {
    /// 24시간제 "14:30".
    var clock: String {
        formatted(Date.VerbatimFormatStyle(
            format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            timeZone: .current, calendar: .current))
    }
}

struct KeepAwakeView: View {
    @Bindable var keepAwake: KeepAwake

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("잠자기 방지").font(.subheadline)
                if case .on(let end) = keepAwake.state {
                    Text(end.map { "\($0.clock)까지 켜짐" } ?? "끌 때까지 켜짐")
                        .font(.headline)
                        .monospacedDigit()
                    Button("끄기", action: keepAwake.turnOff)
                } else {
                    button("30분", 30 * 60)
                    button("1시간", 60 * 60)
                    button("2시간", 2 * 60 * 60)
                    button("끌 때까지", nil)
                }
                Spacer()
                Toggle("화면도 켜 두기", isOn: $keepAwake.keepsDisplayOn)
                    .toggleStyle(.checkbox)
            }
            Text(keepAwake.state == .failed
                ? "잠자기 방지를 켜지 못했습니다. 다시 시도해 주세요"
                : "덮개를 닫거나 직접 잠자기를 선택하면 켜져 있어도 잠들 수 있습니다")
                .font(.caption2)
                .foregroundStyle(keepAwake.state == .failed ? .orange : .secondary)
        }
        .controlSize(.small)
        .lineLimit(1)
    }

    private func button(_ title: String, _ duration: TimeInterval?) -> some View {
        Button(title) { keepAwake.turnOn(for: duration) }
            .accessibilityLabel("잠자기 방지 \(title)")
    }
}
