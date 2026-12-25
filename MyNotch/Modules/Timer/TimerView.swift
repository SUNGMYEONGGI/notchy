import SwiftUI

struct TimerView: View {
    let module: TimerModule
    @State private var minutesText = ""

    var body: some View {
        VStack(spacing: 12) {
            if let session = module.session {
                running(session)
            } else {
                setup
            }
            if let caption {
                Text(verbatim: caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var caption: String? {
        module.storageProblem
            ?? (module.notificationsUnavailable ? "시스템 알림이 꺼져 있어 노치와 소리로만 알립니다" : nil)
    }

    @ViewBuilder
    private var setup: some View {
        if let finish = module.lastFinish {
            Text(verbatim: "\(finish.phase.title) 끝 · \(TimerModule.format(finish.at, now: Date()))")
                .font(.headline)
                .lineLimit(1)
        }
        HStack(spacing: 8) {
            ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                Button("\(minutes)분") { module.startCountdown(minutes: minutes) }
                    .accessibilityLabel("\(minutes)분 타이머 시작")
            }
        }
        HStack(spacing: 8) {
            TextField("직접", text: $minutesText)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
                .accessibilityLabel("직접 입력할 시간(분)")
                .onSubmit(startCustom)
            Text("분").foregroundStyle(.secondary)
            Button("시작", action: startCustom).disabled(customMinutes == nil)
        }
        if !minutesText.isEmpty, customMinutes == nil {
            Text(verbatim: "1에서 1440 사이의 숫자를 입력해 주세요").font(.caption).foregroundStyle(.secondary)
        }
        Divider().frame(width: 280)
        HStack(spacing: 8) {
            Button("뽀모도로 시작", action: module.startPomodoro)
            Text(verbatim: "집중 \(module.pomodoro.focusMinutes)분 · 휴식 \(module.pomodoro.shortBreakMinutes)분 · \(module.pomodoro.cycles)회")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var customMinutes: Int? {
        Int(minutesText.trimmingCharacters(in: .whitespaces)).flatMap { TimerModule.minuteRange.contains($0) ? $0 : nil }
    }

    private func startCustom() {
        if let customMinutes { module.startCountdown(minutes: customMinutes) }
    }

    @ViewBuilder
    private func running(_ session: TimerSession) -> some View {
        let isPomodoro = session.phase != .countdown
        let isWaiting = session.progress == .paused(remaining: session.duration)
        VStack(spacing: 2) {
            Text(verbatim: session.phase.title + (isPomodoro ? " \(session.cycle)/\(max(session.cycle, module.pomodoro.cycles))" : ""))
                .font(.headline)
            Text(verbatim: TimerModule.format(module.remaining))
                .font(.system(size: 52, weight: .light))
                .monospacedDigit()
                .accessibilityLabel("남은 시간 \(TimerModule.format(module.remaining))")
            Text(verbatim: detail(session, isWaiting: isWaiting)).font(.subheadline).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        HStack(spacing: 16) {
            button("정지", "stop.fill", module.cancel)
            if module.isRunning {
                button("일시정지", "pause.fill", module.pause)
            } else {
                button(isWaiting ? "시작" : "계속", "play.fill", module.resume)
            }
            if isPomodoro { button("다음 단계로 건너뛰기", "forward.end.fill", module.skip) }
        }
    }

    private func detail(_ session: TimerSession, isWaiting: Bool) -> String {
        if case .running(let endsAt) = session.progress { return "\(TimerModule.format(endsAt, now: Date()))에 끝남" }
        guard isWaiting, let finish = module.lastFinish else { return "일시정지됨" }
        return "\(finish.phase.title) 끝 · \(TimerModule.format(finish.at, now: Date())) · 시작을 기다리는 중"
    }

    private func button(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2)
                .frame(width: 44, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct TimerSettingsView: View {
    @Bindable var module: TimerModule

    var body: some View {
        Form {
            Section("뽀모도로") {
                Stepper("집중 \(module.pomodoro.focusMinutes)분", value: $module.pomodoro.focusMinutes, in: 1...180)
                Stepper("짧은 휴식 \(module.pomodoro.shortBreakMinutes)분", value: $module.pomodoro.shortBreakMinutes, in: 1...60)
                Stepper("긴 휴식 \(module.pomodoro.longBreakMinutes)분", value: $module.pomodoro.longBreakMinutes, in: 1...120)
                Stepper("긴 휴식 전까지 집중 \(module.pomodoro.cycles)회", value: $module.pomodoro.cycles, in: 1...12)
                Text("바꾼 값은 다음 단계부터 적용됩니다").font(.caption).foregroundStyle(.secondary)
                if let problem = module.storageProblem {
                    Text(verbatim: problem).font(.caption).foregroundStyle(.red)
                }
            }
            Section("알림") {
                Button("시스템 알림 설정 열기") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }
            }
        }
        .formStyle(.grouped)
    }
}
