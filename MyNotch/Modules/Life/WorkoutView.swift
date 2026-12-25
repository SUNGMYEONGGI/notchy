import SwiftUI

struct WorkoutView: View {
    @Bindable var module: LifeModule
    let timer: WorkoutTimer

    var body: some View {
        if let step = timer.step { running(step) } else { setup }
    }

    // MARK: 시작 화면

    private var setup: some View {
        HStack(spacing: 10) {
            preset(.emom, "1분마다 시작") {
                bigStepper("분", $module.workoutPlan.emomMinutes)
            }
            preset(.amrap, "시간 안에 최대 라운드") {
                bigStepper("분", $module.workoutPlan.amrapMinutes)
            }
            preset(.interval, nil) {
                VStack(spacing: 4) {
                    row("운동", "초", $module.workoutPlan.work, WorkoutPlan.workRange, step: 5)
                    row("휴식", "초", $module.workoutPlan.rest, WorkoutPlan.restRange, step: 5)
                    row("라운드", "회", $module.workoutPlan.rounds, WorkoutPlan.roundRange, step: 1)
                }
            }
        }
    }

    private func preset(_ kind: WorkoutPlan.Kind, _ hint: String?, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: kind.rawValue).font(.notchTitle).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text(verbatim: hint ?? "총 \(CalendarModule.span(TimeInterval(module.workoutPlan.seconds(kind))))")
                    .font(.notchLabel).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 4)
            content()
            Spacer(minLength: 4)
            Button { timer.start(kind, plan: module.workoutPlan) } label: {
                Label("시작", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle())
            .accessibilityLabel("\(kind.rawValue) 시작")
        }
        .lineLimit(1)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private func bigStepper(_ unit: String, _ value: Binding<Int>) -> some View {
        HStack(spacing: 0) {
            stepButton("minus", "\(unit) 줄이기", value, WorkoutPlan.minuteRange, -1, size: 28)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(verbatim: "\(value.wrappedValue)").font(.hero(48))
                Text(verbatim: unit).font(.notchBody).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            stepButton("plus", "\(unit) 늘리기", value, WorkoutPlan.minuteRange, 1, size: 28)
        }
    }

    private func row(_ title: String, _ unit: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, step: Int) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: title).font(.notchBody).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
            stepButton("minus", "\(title) 줄이기", value, range, -step, size: 22)
            Text(verbatim: "\(value.wrappedValue)\(unit)").font(.notchNumber).frame(width: 42)
                .accessibilityLabel("\(title) \(value.wrappedValue)\(unit)")
            stepButton("plus", "\(title) 늘리기", value, range, step, size: 22)
        }
    }

    private func stepButton(
        _ symbol: String, _ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, _ change: Int, size: CGFloat
    ) -> some View {
        Button { value.wrappedValue = min(max(value.wrappedValue + change, range.lowerBound), range.upperBound) } label: {
            Image(systemName: symbol)
        }
        .buttonStyle(IconButtonStyle(size: size))
        .buttonRepeatBehavior(.enabled)
        .disabled(value.wrappedValue == (change < 0 ? range.lowerBound : range.upperBound))
        .accessibilityLabel(label)
    }

    // MARK: 진행 화면

    private func running(_ step: WorkoutStep) -> some View {
        HStack(spacing: 36) {
            dial(step)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: step.phase.rawValue).font(.system(size: 26, weight: .semibold))
                Text(verbatim: detail(step)).font(.notchBody).foregroundStyle(Theme.secondary).padding(.top, 3)
                Meter(progress: timer.completion, height: 6).frame(width: 200).padding(.top, 14)
                HStack(spacing: 12) {
                    control("정지", "stop.fill", timer.stop)
                    if timer.isPaused {
                        control("계속", "play.fill", isMain: true, timer.resume)
                    } else {
                        control("일시정지", "pause.fill", isMain: true, timer.pause)
                    }
                    if timer.kind == .amrap { counter }
                }
                .padding(.top, 18)
            }
            .lineLimit(1)
            .frame(width: 270, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func dial(_ step: WorkoutStep) -> some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            ZStack {
                // 색은 운동 구간에만 쓴다.
                let ring = Ring(progress: Double(timer.remaining) / Double(step.seconds), lineWidth: 10)
                Group { if step.phase == .work { ring } else { ring.tint(.white) } }
                    .opacity(timer.isPaused ? 0.4 : 1)
                VStack(spacing: 0) {
                    Text(verbatim: step.seconds > 60 ? WorkoutTimer.format(timer.remaining) : "\(timer.remaining)")
                        .font(.hero(size * (step.seconds > 60 ? 0.27 : 0.42)))
                        .accessibilityLabel("남은 시간 \(timer.remaining)초")
                    if timer.isPaused {
                        Text("일시정지됨").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, size * 0.13)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .padding(.vertical, 4)
    }

    private func detail(_ step: WorkoutStep) -> String {
        if step.phase == .ready { return "\(timer.kind.rawValue) · 곧 시작합니다" }
        if timer.kind == .amrap { return "AMRAP · 전체 \(step.seconds / 60)분" }
        let round = "\(timer.kind.rawValue) · 라운드 \(step.round)/\(timer.rounds)"
        guard let next = timer.next else { return "\(round) · 마지막" }
        return timer.kind == .emom ? round : "\(round) · 다음은 \(next.phase.rawValue) \(next.seconds)초"
    }

    /// AMRAP의 라운드는 사용자가 직접 센다.
    private var counter: some View {
        HStack(spacing: 6) {
            Button { timer.count(-1) } label: { Image(systemName: "minus") }
                .buttonStyle(IconButtonStyle(size: 28))
                .disabled(timer.counted == 0)
                .accessibilityLabel("라운드 빼기")
            VStack(spacing: -2) {
                Text(verbatim: "\(timer.counted)").font(.hero(24))
                Text("라운드").font(.notchLabel).foregroundStyle(Theme.secondary)
            }
            .frame(width: 40)
            .accessibilityElement(children: .combine)
            Button { timer.count(1) } label: { Image(systemName: "plus") }
                .buttonStyle(IconButtonStyle(size: 42, prominent: true))
                .accessibilityLabel("라운드 더하기")
        }
        .padding(.leading, 4)
    }

    private func control(_ label: String, _ symbol: String, isMain: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(IconButtonStyle(size: isMain ? 56 : 42))
            .help(label)
            .accessibilityLabel(label)
    }
}
