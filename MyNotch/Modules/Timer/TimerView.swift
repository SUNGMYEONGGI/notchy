import SwiftUI

struct TimerView: View {
    @Bindable var module: TimerModule
    @State private var minutesText = "25"

    var body: some View {
        VStack(spacing: 10) {
            if let problem = module.storageProblem {
                PlanNotice(problem)
            } else if let problem = module.ambientProblem {
                PlanNotice(problem, symbol: "speaker.slash.fill")
            } else if module.notificationsUnavailable {
                PlanNotice(L10n.tr("시스템 알림이 꺼져 있어 노치와 소리로만 알립니다"), symbol: "bell.slash.fill")
            }
            Group {
                if let session = module.session { running(session) } else { setup }
            }
            // 타이머 상태가 바뀌어도 늘 같은 자리에 있다.
            .overlay(alignment: .topTrailing) { AmbientControl(module: module) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 시작 화면

    private var setup: some View {
        VStack(spacing: 10) {
            Segments(label: L10n.tr("타이머 종류"), options: [(false, L10n.tr("타이머")), (true, L10n.tr("뽀모도로"))], selection: $module.showsPomodoro)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) { lastFinish.padding(.leading, 4) }
            if module.showsPomodoro { pomodoroPlan } else { countdownPlan }
        }
    }

    @ViewBuilder
    private var lastFinish: some View {
        if let finish = module.lastFinish {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                Text(verbatim: L10n.tr("%@ 끝 · %@", finish.phase.title, TimerModule.format(finish.at, now: Date())))
            }
            .font(.notchLabel)
            .foregroundStyle(Theme.secondary)
            .lineLimit(1)
        }
    }

    private var countdownPlan: some View {
        HStack(spacing: 36) {
            TimerDial(seconds: customMinutes.map { $0 * 60 }, length: customMinutes ?? 0, set: { minutesText = "\($0)" }) { size, preview in
                // 끄는 동안에는 손을 떼면 정해질 값을 보여 준다.
                let text = preview.map { "\($0)" } ?? minutesText
                VStack(spacing: -2) {
                    TextField(L10n.tr("직접 입력"), text: preview == nil ? $minutesText : .constant(text), prompt: Text(verbatim: "0").foregroundStyle(Theme.tertiary))
                        .textFieldStyle(.plain)
                        // 네 자리까지 눈금 안에 들어가는 크기.
                        .font(.hero(size * (text.count > 3 ? 0.24 : 0.32)))
                        .multilineTextAlignment(.center)
                        .frame(width: size * 0.68)
                        .accessibilityLabel(L10n.tr("직접 입력할 시간(분)"))
                        .onSubmit(startCustom)
                    Text(L10n.tr("분")).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Button(action: startCustom) { Image(systemName: "play.fill") }
                    .buttonStyle(IconButtonStyle(size: 56, prominent: true))
                    .disabled(customMinutes == nil)
                    .help(L10n.tr("시작"))
                    .accessibilityLabel(L10n.tr("시작"))
                HStack(spacing: 6) {
                    ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                        Button { module.startCountdown(minutes: minutes) } label: {
                            VStack(spacing: -2) {
                                Text(verbatim: "\(minutes)").font(.hero(17))
                                Text(L10n.tr("분")).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.secondary)
                            }
                        }
                        .buttonStyle(TimerDialStyle(diameter: 46))
                        .accessibilityLabel(L10n.tr("%lld분 타이머 시작", minutes))
                    }
                }
                .padding(.top, 12)
                // 안내가 나타나도 위의 버튼이 움직이지 않도록 자리를 늘 남겨 둔다.
                Text(verbatim: isInvalid ? L10n.tr("1에서 1440 사이의 숫자를 입력해 주세요") : " ")
                    .font(.notchLabel)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(!isInvalid)
                    .padding(.top, 6)
            }
            .fixedSize()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var isInvalid: Bool { !minutesText.isEmpty && customMinutes == nil }

    private var customMinutes: Int? {
        Int(minutesText.trimmingCharacters(in: .whitespaces)).flatMap { TimerModule.minuteRange.contains($0) ? $0 : nil }
    }

    private func startCustom() {
        if let customMinutes { module.startCountdown(minutes: customMinutes) }
    }

    // MARK: 뽀모도로 계획

    private var pomodoroPlan: some View {
        let plan = module.pomodoro
        let total = plan.cycles * plan.focusMinutes + (plan.cycles - 1) * plan.shortBreakMinutes + plan.longBreakMinutes
        return HStack(spacing: 28) {
            ViewThatFits(in: .vertical) {
                planDetail(plan, main: 76, other: 38)
                planDetail(plan, main: 48, other: 28)
            }
            VStack(spacing: 2) {
                Button(action: module.startPomodoro) { Image(systemName: "play.fill") }
                    .buttonStyle(IconButtonStyle(size: 72, prominent: true))
                    .accessibilityLabel(L10n.tr("뽀모도로 시작"))
                    .padding(.bottom, 6)
                Text(L10n.tr("집중 시작")).font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
                Text(verbatim: L10n.tr("한 세트 %@", CalendarModule.span(TimeInterval(total * 60)))).font(.notchLabel).foregroundStyle(Theme.secondary)
            }
            .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private func planDetail(_ plan: PomodoroSettings, main: CGFloat, other: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                amount(L10n.tr("집중"), plan.focusMinutes, L10n.tr("분"), valueLabel: L10n.tr("%lld분", plan.focusMinutes), size: main)
                amount(L10n.tr("짧은 휴식"), plan.shortBreakMinutes, L10n.tr("분"), valueLabel: L10n.tr("%lld분", plan.shortBreakMinutes), size: other)
                amount(L10n.tr("긴 휴식"), plan.longBreakMinutes, L10n.tr("분"), valueLabel: L10n.tr("%lld분", plan.longBreakMinutes), size: other)
                amount(L10n.tr("집중 횟수"), plan.cycles, L10n.tr("회"), valueLabel: L10n.tr("%lld회", plan.cycles), size: other)
            }
            Spacer(minLength: 8).frame(maxHeight: 24)
            PlanBar(plan: plan).frame(minHeight: 12, idealHeight: 12, maxHeight: 20)
        }
        .frame(maxHeight: .infinity)
    }

    private func amount(_ title: String, _ value: Int, _ unit: String, valueLabel: String, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(verbatim: "\(value)").font(.hero(size))
                Text(verbatim: unit).font(.notchBody).foregroundStyle(Theme.secondary)
            }
            Text(verbatim: title).font(.notchLabel).foregroundStyle(Theme.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(valueLabel)")
    }

    // MARK: 진행 화면

    private func running(_ session: TimerSession) -> some View {
        let isPomodoro = session.phase != .countdown
        let isWaiting = session.progress == .paused(remaining: session.duration)
        return HStack(spacing: 36) {
            dial(session, isWaiting: isWaiting)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: session.phase.title).font(.system(size: 24, weight: .semibold))
                Text(verbatim: detail(session, isWaiting: isWaiting))
                    .font(.notchBody).foregroundStyle(Theme.secondary).padding(.top, 3)
                if isPomodoro { cycles(session).padding(.top, 14) }
                HStack(spacing: 12) {
                    control(L10n.tr("정지"), "stop.fill", module.cancel)
                    if module.isRunning {
                        control(L10n.tr("일시정지"), "pause.fill", isMain: true, module.pause)
                    } else {
                        control(isWaiting ? L10n.tr("시작") : L10n.tr("계속"), "play.fill", isMain: true, module.resume)
                    }
                    if isPomodoro { control(L10n.tr("다음 단계로 건너뛰기"), "forward.end.fill", module.skip) }
                }
                .padding(.top, 20)
            }
            .lineLimit(1)
            .frame(width: isPomodoro ? 230 : 120, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func dial(_ session: TimerSession, isWaiting: Bool) -> some View {
        TimerDial(
            seconds: module.remaining, length: Int((session.duration / 60).rounded(.up)), isDimmed: !module.isRunning,
            set: module.setRemaining
        ) { size, preview in
            let remaining = preview.map { $0 * 60 } ?? module.remaining
            VStack(spacing: 2) {
                Text(verbatim: TimerModule.format(remaining))
                    .font(.hero(size * 0.25))
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel(L10n.tr("남은 시간 %@", TimerModule.format(remaining)))
                HStack(spacing: 4) {
                    if case .running(let endsAt) = session.progress {
                        let end = preview == nil ? endsAt : Date() + TimeInterval(remaining)
                        Text(verbatim: L10n.tr("%@에 끝남", TimerModule.format(end, now: Date())))
                    } else {
                        Image(systemName: isWaiting ? "hourglass" : "pause.fill").accessibilityHidden(true)
                        Text(verbatim: isWaiting ? L10n.tr("시작 대기 중") : L10n.tr("일시정지됨"))
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .minimumScaleFactor(0.8)
            }
            .lineLimit(1)
            .padding(.horizontal, size * 0.13)
            .allowsHitTesting(false)
        }
        // 단계가 바뀌면 끌던 것을 버린다. 다음 단계의 시간을 바꾸면 안 된다.
        .id("\(session.phase) \(session.cycle)")
    }

    private func detail(_ session: TimerSession, isWaiting: Bool) -> String {
        if isWaiting, let finish = module.lastFinish {
            return L10n.tr("%@ 끝 · %@", finish.phase.title, TimerModule.format(finish.at, now: Date()))
        }
        let length = L10n.tr("전체 %@", CalendarModule.span(session.duration))
        guard session.phase != .countdown else { return length }
        guard let next = module.nextSession else { return L10n.tr("%@ · 마지막 단계", length) }
        return L10n.tr("%@ · 다음은 %@", length, next.phase.title)
    }

    /// 끝낸 집중은 채운 점, 지금 집중은 길게 늘인 점, 남은 집중은 흐린 점.
    private func cycles(_ session: TimerSession) -> some View {
        let count = max(session.cycle, module.pomodoro.cycles)
        return HStack(spacing: 5) {
            ForEach(1...count, id: \.self) { cycle in
                let isCurrent = cycle == session.cycle && session.phase == .focus
                Capsule()
                    .fill(cycle <= session.cycle ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.selected))
                    .frame(width: isCurrent ? 20 : 8, height: 8)
            }
            Text(verbatim: "\(session.cycle)/\(count)").font(.notchNumber).foregroundStyle(Theme.secondary).padding(.leading, 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("집중 %lld회 중 %lld번째", count, session.cycle))
    }

    private func control(_ label: String, _ symbol: String, isMain: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(IconButtonStyle(size: isMain ? 56 : 42))
            .help(label)
            .accessibilityLabel(label)
    }
}

/// 숫자가 크게 들어가는 둥근 버튼.
struct TimerDialStyle: ButtonStyle {
    let diameter: CGFloat
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: diameter, height: diameter)
            .background(configuration.isPressed ? Theme.selected : isHovering ? Theme.raised : Theme.surface, in: .circle)
            .overlay { Circle().strokeBorder(Theme.hairline) }
            .contentShape(.circle)
            .onHover { isHovering = $0 }
    }
}

/// 뽀모도로 한 세트를 시간 비율대로 그린 막대. 집중은 색, 휴식은 회색이다.
private struct PlanBar: View {
    let plan: PomodoroSettings

    var body: some View {
        let blocks: [(minutes: Int, isFocus: Bool)] = (1...max(plan.cycles, 1)).flatMap {
            [(plan.focusMinutes, true), ($0 == plan.cycles ? plan.longBreakMinutes : plan.shortBreakMinutes, false)]
        }
        let total = CGFloat(blocks.reduce(0) { $0 + $1.minutes })
        GeometryReader { geometry in
            let width = geometry.size.width - CGFloat(blocks.count - 1) * 3
            HStack(spacing: 3) {
                ForEach(blocks.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(blocks[index].isFocus ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.selected))
                        .frame(width: width * CGFloat(blocks[index].minutes) / total)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct TimerSettingsView: View {
    @Bindable var module: TimerModule

    var body: some View {
        Form {
            Section(L10n.tr("뽀모도로")) {
                Stepper(L10n.tr("집중 %lld분", module.pomodoro.focusMinutes), value: $module.pomodoro.focusMinutes, in: 1...180)
                Stepper(L10n.tr("짧은 휴식 %lld분", module.pomodoro.shortBreakMinutes), value: $module.pomodoro.shortBreakMinutes, in: 1...60)
                Stepper(L10n.tr("긴 휴식 %lld분", module.pomodoro.longBreakMinutes), value: $module.pomodoro.longBreakMinutes, in: 1...120)
                Stepper(L10n.tr("긴 휴식 전까지 집중 %lld회", module.pomodoro.cycles), value: $module.pomodoro.cycles, in: 1...12)
                Text(L10n.tr("바꾼 값은 다음 단계부터 적용됩니다")).font(.caption).foregroundStyle(.secondary)
                if let problem = module.storageProblem {
                    Text(verbatim: problem).font(.caption).foregroundStyle(.red)
                }
            }
            ambient
            Section(L10n.tr("알림")) {
                Button(L10n.tr("시스템 알림 설정 열기")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { if module.isPreviewing { module.togglePreview() } }
    }

    private var ambient: some View {
        Section(L10n.tr("집중 소리", en: "Focus sound")) {
            Toggle(L10n.tr("집중할 때 소리 재생", en: "Play sound while focusing"), isOn: $module.ambient.isOn)
            Picker(L10n.tr("소리", en: "Sound"), selection: $module.ambient.sound) {
                ForEach(AmbientSound.allCases.filter { $0 != .file || module.ambient.file != nil }, id: \.self) {
                    Text(verbatim: $0.title).tag($0)
                }
            }
            LabeledContent(L10n.tr("내 파일", en: "My file")) {
                if let file = module.ambient.file {
                    Text(verbatim: file.name).lineLimit(1).truncationMode(.middle)
                }
                Button(L10n.tr("파일 고르기", en: "Choose File"), action: module.chooseAmbientFile)
            }
            Slider(value: $module.ambientVolume, in: 0...1) { Text(L10n.tr("소리 크기", en: "Volume")) }
            Button(
                module.isPreviewing ? L10n.tr("미리 듣기 멈춤", en: "Stop Preview") : L10n.tr("미리 듣기", en: "Preview"),
                action: module.togglePreview)
                .disabled(module.isPlayingAmbient && !module.isPreviewing)
            if let problem = module.ambientProblem {
                Text(verbatim: problem).font(.caption).foregroundStyle(.red)
            }
            Text(L10n.tr("뽀모도로의 집중과 일반 타이머가 실행 중일 때만 재생합니다. 재생하는 동안 Mac은 스스로 잠자기에 들어가지 않습니다",
                         en: "Plays only while a focus phase or a timer is running. Your Mac won't go to sleep on its own while it plays"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// 소리 켜기, 종류, 크기. 숫자보다 눈에 띄지 않게 바탕 없이 그린다.
private struct AmbientControl: View {
    @Bindable var module: TimerModule

    var body: some View {
        let ambient = module.ambient
        HStack(spacing: 2) {
            if ambient.isOn {
                Slider(value: $module.ambientVolume, in: 0...1) { Text(L10n.tr("집중 소리 크기", en: "Focus sound volume")) }
                    .labelsHidden()
                    .controlSize(.mini)
                    .frame(width: 56)
                    .padding(.trailing, 6)
            }
            Menu {
                Picker(L10n.tr("소리", en: "Sound"), selection: $module.ambient.sound) {
                    ForEach(AmbientSound.generated, id: \.self) { Text(verbatim: $0.title).tag($0) }
                    if let file = ambient.file { Text(verbatim: file.name).tag(AmbientSound.file) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Button(L10n.tr("내 파일 고르기…", en: "Choose My File…"), action: module.chooseAmbientFile)
            } label: {
                Text(verbatim: ambient.sound.title)
                    .font(.notchLabel)
                    .foregroundStyle(Theme.secondary)
                    .frame(height: 26)
                    .contentShape(.rect)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel("\(L10n.tr("집중 소리", en: "Focus sound")) \(ambient.sound.title)")
            Button { module.ambient.isOn.toggle() } label: {
                Image(systemName: !ambient.isOn ? "speaker.slash.fill" : module.isPlayingAmbient ? "speaker.wave.2.fill" : "speaker.fill")
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(ambient.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
            }
            .buttonStyle(IconButtonStyle(size: 26, quiet: true))
            .help(ambient.isOn && !module.isPlayingAmbient
                ? L10n.tr("집중할 때만 재생합니다", en: "Plays only while focusing")
                : L10n.tr("집중할 때 소리 재생", en: "Play sound while focusing"))
            .accessibilityLabel(L10n.tr("집중할 때 소리 재생", en: "Play sound while focusing"))
            .accessibilityAddTraits(ambient.isOn ? .isSelected : [])
        }
    }
}
