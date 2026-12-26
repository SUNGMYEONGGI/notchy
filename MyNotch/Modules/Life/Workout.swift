import AppKit

nonisolated struct WorkoutPlan: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case emom = "EMOM", amrap = "AMRAP", interval = "인터벌"
        var title: String { self == .interval ? L10n.tr(rawValue) : rawValue }
    }

    var emomMinutes = 10
    var amrapMinutes = 12
    var work = 40
    var rest = 20
    var rounds = 8

    static let minuteRange = 1...60
    static let workRange = 5...600
    static let restRange = 0...600
    static let roundRange = 1...50

    /// 마지막 라운드 뒤에는 쉴 이유가 없어 휴식을 넣지 않는다.
    func steps(_ kind: Kind) -> [WorkoutStep] {
        let main: [WorkoutStep] = switch kind {
        case .emom: (1...emomMinutes).map { WorkoutStep(phase: .work, seconds: 60, round: $0) }
        case .amrap: [WorkoutStep(phase: .work, seconds: amrapMinutes * 60, round: 1)]
        case .interval: (1...rounds).flatMap { round in
            [WorkoutStep(phase: .work, seconds: work, round: round)]
                + (rest > 0 && round < rounds ? [WorkoutStep(phase: .rest, seconds: rest, round: round)] : [])
        }
        }
        return [WorkoutStep(phase: .ready, seconds: 3, round: 1)] + main
    }

    func seconds(_ kind: Kind) -> Int { steps(kind).dropFirst().reduce(0) { $0 + $1.seconds } }
}

nonisolated struct WorkoutStep: Equatable, Sendable {
    enum Phase: String, Sendable {
        case ready = "준비", work = "운동", rest = "휴식"
        var title: String { L10n.tr(rawValue) }
    }

    var phase: Phase
    var seconds: Int
    var round: Int
}

enum WorkoutSound: String {
    case work = "Ping", rest = "Tink", finish = "Glass"
}

/// 시작한 때부터 흐른 시간으로 단계를 계산한다. 잠자는 동안에도 흐르는 단조 시계만 쓰므로
/// 시스템 시계를 바꿔도 영향이 없고, 잠에서 깨면 그만큼 지난 단계로 간다.
@Observable
final class WorkoutTimer {
    private enum Progress {
        case running(since: TimeInterval)
        case paused(elapsed: TimeInterval)
    }

    private(set) var kind = WorkoutPlan.Kind.emom
    /// 비어 있으면 운동 중이 아니다.
    private(set) var steps: [WorkoutStep] = []
    private(set) var index = 0
    /// 지금 단계에서 남은 시간(초).
    private(set) var remaining = 0
    /// AMRAP에서 사용자가 센 라운드.
    private(set) var counted = 0
    /// 마지막으로 끝까지 간 운동. 다음 시작 전까지 남긴다.
    private(set) var lastFinish: String?
    private var progress = Progress.paused(elapsed: 0)

    @ObservationIgnored private let uptime: () -> TimeInterval
    @ObservationIgnored private let playSound: (WorkoutSound) -> Void
    @ObservationIgnored private let finished: () -> Void
    @ObservationIgnored private var tick: (any DispatchSourceTimer)?

    init(uptime: @escaping () -> TimeInterval, playSound: @escaping (WorkoutSound) -> Void, finished: @escaping () -> Void) {
        self.uptime = uptime
        self.playSound = playSound
        self.finished = finished
    }

    var step: WorkoutStep? { steps.indices.contains(index) ? steps[index] : nil }
    var next: WorkoutStep? { steps.indices.contains(index + 1) ? steps[index + 1] : nil }
    var rounds: Int { steps.last?.round ?? 0 }
    var isPaused: Bool { if case .paused = progress { true } else { false } }

    /// 준비 시간을 뺀 전체에서 지난 비율.
    var completion: Double {
        guard let step, step.phase != .ready else { return 0 }
        let total = steps.dropFirst().reduce(0) { $0 + $1.seconds }
        let done = steps[1..<index].reduce(0) { $0 + $1.seconds } + step.seconds - remaining
        return Double(done) / Double(total)
    }

    var compact: CompactContent? {
        guard let step else { return nil }
        let time = Self.format(remaining)
        return CompactContent(
            symbol: isPaused ? "pause.fill" : step.phase == .rest ? "figure.cooldown" : "figure.run",
            text: step.phase == .ready ? L10n.tr("준비 %lld", remaining) : rounds > 1 ? "\(step.round)/\(rounds) \(time)" : time)
    }

    func start(_ kind: WorkoutPlan.Kind, plan: WorkoutPlan) {
        self.kind = kind
        steps = plan.steps(kind)
        (index, counted, lastFinish) = (0, 0, nil)
        progress = .running(since: uptime())
        check()
    }

    func pause() {
        check()
        guard step != nil, case .running(let since) = progress else { return }
        progress = .paused(elapsed: uptime() - since)
        cancelTick()
    }

    func resume() {
        guard step != nil, case .paused(let elapsed) = progress else { return }
        progress = .running(since: uptime() - elapsed)
        check()
    }

    func stop() {
        steps = []
        progress = .paused(elapsed: 0)
        cancelTick()
    }

    func count(_ change: Int) { counted = max(0, counted + change) }

    /// 지금 단계를 다시 계산하고 다음 초에 깨어난다. 언제 몇 번 불러도 된다.
    func check() {
        guard step != nil, case .running(let since) = progress else { return }
        let elapsed = uptime() - since
        var current = 0, end = TimeInterval(steps[0].seconds)
        while end <= elapsed {
            current += 1
            guard current < steps.count else { return finish() }
            end += TimeInterval(steps[current].seconds)
        }
        if current != index {
            index = current
            // 잠든 사이 여러 단계를 지났어도 소리는 지금 단계의 것만 한 번 낸다.
            playSound(steps[current].phase == .rest ? .rest : .work)
        }
        let left = end - elapsed
        let seconds = Int(left.rounded(.up))
        if remaining != seconds { remaining = seconds }

        cancelTick()
        // strict가 아니면 App Nap이 단계 전환 소리를 늦출 수 있다.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now() + (left - TimeInterval(seconds - 1)), leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.check() }
        timer.activate()
        tick = timer
    }

    private func finish() {
        lastFinish = switch kind {
        case .emom, .interval: L10n.tr("%@ %lld라운드 완료", kind.title, rounds)
        case .amrap:
            counted > 0
                ? L10n.tr("AMRAP %lld분 · %lld라운드 완료", steps[1].seconds / 60, counted)
                : L10n.tr("AMRAP %lld분 완료", steps[1].seconds / 60)
        }
        stop()
        playSound(.finish)
        finished()
    }

    private func cancelTick() {
        tick?.cancel()
        tick = nil
    }

    static func format(_ seconds: Int) -> String { "\(seconds / 60):" + String(format: "%02d", seconds % 60) }
}
