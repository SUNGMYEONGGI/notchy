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
        TitledCard(title: "잠자기 방지", symbol: "cup.and.saucer.fill") {
            Toggle("화면도 켜 두기", isOn: $keepAwake.keepsDisplayOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.notchLabel)
                .foregroundStyle(Theme.secondary)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    if case .on(let end) = keepAwake.state {
                        Circle().fill(.tint).frame(width: 7, height: 7).accessibilityHidden(true)
                        Text(verbatim: end.map { "\($0.clock)까지 켜짐" } ?? "끌 때까지 켜짐")
                            .font(.system(size: 17, weight: .semibold))
                            .monospacedDigit()
                        Spacer()
                        Button("끄기", action: keepAwake.turnOff)
                            .buttonStyle(PillButtonStyle(prominent: true))
                            .accessibilityLabel("잠자기 방지 끄기")
                    } else {
                        choice("30분", 30 * 60)
                        choice("1시간", 60 * 60)
                        choice("2시간", 2 * 60 * 60)
                        choice("끌 때까지", nil)
                    }
                }
                .frame(maxHeight: .infinity)
                note.font(.notchLabel)
            }
        }
    }

    @ViewBuilder
    private var note: some View {
        if keepAwake.state == .failed {
            Label("켜지 못했습니다. 다시 시도해 주세요", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        } else {
            Text("덮개를 닫거나 직접 재우면 잠들 수 있습니다").foregroundStyle(Theme.secondary)
        }
    }

    private func choice(_ title: String, _ duration: TimeInterval?) -> some View {
        Button { keepAwake.turnOn(for: duration) } label: {
            Text(verbatim: title).frame(maxWidth: .infinity)
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityLabel("잠자기 방지 \(title)")
    }
}
