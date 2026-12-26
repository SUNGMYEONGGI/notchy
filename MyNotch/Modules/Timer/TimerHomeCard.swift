import SwiftUI

/// 홈 화면 카드의 내용. 카드 바탕과 제목은 홈이 그린다.
struct TimerHomeCard: View {
    let module: TimerModule

    var body: some View {
        Group {
            if let session = module.session { running(session) } else { idle }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 진행 중

    private func running(_ session: TimerSession) -> some View {
        let progress = Double(module.remaining) / session.duration
        return ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    Ring(progress: progress, lineWidth: 8).opacity(module.isRunning ? 1 : 0.4)
                    time(34).padding(.horizontal, 18)
                }
                .frame(width: 150, height: 150)
                .frame(maxWidth: .infinity)
                Spacer(minLength: 12)
                HStack {
                    status(session)
                    Spacer(minLength: 6)
                    toggle(40)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                status(session)
                compact(session, progress: progress, size: 36)
            }
            compact(session, progress: progress, size: 30)
        }
    }

    private func compact(_ session: TimerSession, progress: Double, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                time(size)
                Spacer(minLength: 4)
                toggle(34)
            }
            Meter(progress: progress).opacity(module.isRunning ? 1 : 0.4)
        }
    }

    private func time(_ size: CGFloat) -> some View {
        Text(verbatim: TimerModule.format(module.remaining))
            .font(.hero(size))
            .minimumScaleFactor(0.6)
            .accessibilityLabel(L10n.tr("남은 시간 %@", TimerModule.format(module.remaining)))
    }

    private func status(_ session: TimerSession) -> some View {
        HStack(spacing: 4) {
            if let problem = module.storageProblem {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(problem).accessibilityLabel(problem)
            }
            // "타이머"는 카드 제목에 이미 있다.
            Text(verbatim: [session.phase == .countdown ? nil : session.phase.title, module.isRunning ? nil : L10n.tr("멈춤")].compactMap(\.self).joined(separator: " · "))
        }
        .font(.notchLabel)
        .foregroundStyle(Theme.secondary)
    }

    private func toggle(_ size: CGFloat) -> some View {
        Button { module.isRunning ? module.pause() : module.resume() } label: {
            Image(systemName: module.isRunning ? "pause.fill" : "play.fill")
        }
        .buttonStyle(IconButtonStyle(size: size))
        .accessibilityLabel(module.isRunning ? L10n.tr("타이머 일시정지") : L10n.tr("타이머 계속"))
    }

    // MARK: 바로 시작

    private var idle: some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 10) {
                presets(58, [5, 10, 15])
                presets(58, [30, 45, 60])
                pomodoro(detail: true)
                Spacer(minLength: 0)
                if let finish = module.lastFinish {
                    Label(L10n.tr("%@ 끝 · %@", finish.phase.title, TimerModule.format(finish.at, now: Date())), systemImage: "checkmark.circle.fill")
                        .font(.notchLabel).foregroundStyle(Theme.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                presets(56)
                pomodoro(detail: false)
            }
            presets(52)
        }
    }

    private func presets(_ diameter: CGFloat, _ choices: [Int] = [5, 15, 30]) -> some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { minutes in
                if minutes != choices.first { Spacer(minLength: 0) }
                Button { module.startCountdown(minutes: minutes) } label: {
                    VStack(spacing: -2) {
                        Text(verbatim: "\(minutes)").font(.hero(20))
                        Text(L10n.tr("분")).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.secondary)
                    }
                }
                .buttonStyle(TimerDialStyle(diameter: diameter))
                .accessibilityLabel(L10n.tr("%lld분 타이머 시작", minutes))
            }
        }
    }

    private func pomodoro(detail: Bool) -> some View {
        Button(action: module.startPomodoro) {
            Label(detail ? L10n.tr("뽀모도로 %lld분 집중", module.pomodoro.focusMinutes) : L10n.tr("뽀모도로"), systemImage: "play.fill").frame(maxWidth: .infinity)
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityLabel(L10n.tr("뽀모도로 시작"))
    }
}
