import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 소리와 시스템 알림. 테스트에서 실제 권한 창이나 소리가 나지 않도록 클로저로 받는다.
struct TimerAlerts {
    /// 처음 부를 때만 권한 창이 뜬다. 허용되지 않았으면 `false`.
    let authorize: () async -> Bool
    let notify: (_ title: String, _ body: String) async throws -> Void
    let playSound: () -> Void

    static let live = TimerAlerts(
        authorize: SystemNotifications.live.authorize,
        notify: { try await SystemNotifications.live.notify("timer", $0, $1) },
        playSound: { NSSound(named: "Glass")?.play() })
}

struct TimerSession: Codable, Equatable {
    enum Phase: String, Codable {
        case countdown, focus, shortBreak, longBreak

        var title: String {
            switch self {
            case .countdown: L10n.tr("타이머")
            case .focus: L10n.tr("집중")
            case .shortBreak: L10n.tr("짧은 휴식")
            case .longBreak: L10n.tr("긴 휴식")
            }
        }
    }

    enum Progress: Codable, Equatable {
        case running(endsAt: Date)
        /// 아직 시작하지 않은 뽀모도로 단계는 전체 시간이 남은 채로 멈춘 상태다.
        case paused(remaining: TimeInterval)
    }

    var phase: Phase
    var duration: TimeInterval
    /// 몇 번째 집중인지. 휴식은 바로 앞 집중의 번호를 쓴다.
    var cycle = 1
    var progress: Progress
    /// 사용 기록에 이미 남긴 시간. 멈췄다 이어도 두 번 세지 않는다.
    var logged: TimeInterval?
}

struct PomodoroSettings: Codable, Equatable {
    var focusMinutes = 25
    var shortBreakMinutes = 5
    var longBreakMinutes = 15
    var cycles = 4
}

/// 남은 시간은 틱을 세지 않고 저장된 종료 시각에서 계산한다.
///
/// 시스템 시계가 바뀌면: 타이머는 "몇 시까지"가 아니라 "몇 분 동안"이므로, 잠자는 동안에도 흐르는
/// 단조 시계와 비교해 종료 시각을 같은 만큼 옮긴다. 앱이 꺼진 동안 바뀐 시계는 알 수 없어서
/// 저장된 종료 시각을 그대로 믿되, 남은 시간이 원래 길이를 넘지는 않게 한다.
///
/// 뽀모도로는 제때 끝난 단계만 다음 단계로 이어진다. 잠자기나 종료 때문에 늦게 알았으면 다음 단계는
/// 멈춘 채로 사용자를 기다리고, 긴 휴식까지 끝나면 전체를 마친다.
@Observable
final class TimerModule: NotchModule {
    struct Finish: Codable, Equatable {
        var phase: TimerSession.Phase
        var at: Date
    }

    /// 바뀌면 재생을 다시 시작해야 하는 것. 볼륨은 재생 중에 바꾼다.
    private struct AmbientSource: Equatable {
        var sound: AmbientSound
        var file: Data?
    }

    private struct Saved: Codable, Equatable {
        var session: TimerSession?
        var finish: Finish?
        var pomodoro = PomodoroSettings()
        /// 이 기능이 생기기 전 파일에는 없다.
        var ambient: AmbientSettings?
    }

    static let minuteRange = 1...1440
    /// 이보다 늦게 알아챈 종료는 사용자가 자리에 없었던 것으로 본다.
    private static let lateAfter: TimeInterval = 60

    let id = "timer"
    var title: String { L10n.tr("타이머") }
    let symbol = "timer"

    /// 화면에 보이는 남은 시간(초). 실행 중에만 1초마다 바뀐다.
    private(set) var remaining = 0
    private(set) var notificationsUnavailable = false
    private(set) var storageProblem: String?
    /// 시작 화면에서 고른 종류. 노치를 닫았다 열어도 유지한다.
    var showsPomodoro = false
    private(set) var ambientProblem: String?
    private(set) var isPreviewing = false
    /// 지금 재생을 맡긴 소리. 재생하지 못했으면 `ambientProblem`이 있다.
    private var playing: AmbientSource?
    private var saved = Saved()

    @ObservationIgnored private let store: JSONStore<Saved>
    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let alerts: TimerAlerts
    @ObservationIgnored private let activity: ActivityLog?
    @ObservationIgnored private let player: AmbientPlayer
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let uptime: () -> TimeInterval
    /// 벽시계와 단조 시계의 차이. 값이 달라지면 시스템 시계가 바뀐 것이다.
    @ObservationIgnored private var clockOffset: TimeInterval?
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var screenIsAsleep = false
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var previewEnd: Task<Void, Never>?
    @ObservationIgnored private var volumeSave: Task<Void, Never>?
    @ObservationIgnored private var wakeUp: (any DispatchSourceTimer)?
    @ObservationIgnored private var removeObservers: [() -> Void] = []

    @ObservationIgnored private let workspace: NotificationCenter

    init(
        notices: NoticeCenter, directory: URL = .myNotchData, alerts: TimerAlerts = .live,
        now: @escaping () -> Date = Date.init,
        // 잠자는 동안에도 흐르고, 시스템 시계를 바꿔도 영향을 받지 않는다.
        uptime: @escaping () -> TimeInterval = { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 },
        activity: ActivityLog? = nil, player: AmbientPlayer = .live,
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.notices = notices
        self.alerts = alerts
        self.now = now
        self.uptime = uptime
        self.activity = activity
        self.player = player
        self.workspace = workspace
        store = JSONStore("timer", directory: directory)
    }

    var session: TimerSession? { saved.session }
    /// 마지막으로 끝까지 간 타이머. 알림을 놓쳤을 때 확인할 수 있게 다음 시작 전까지 남긴다.
    var lastFinish: Finish? { saved.finish }

    /// 바꾼 값은 다음 단계부터 적용된다.
    var pomodoro: PomodoroSettings {
        get { saved.pomodoro }
        set {
            saved.pomodoro = newValue
            save()
            // 저장하면서 열 수 없던 파일의 타이머를 되찾았을 수 있다. 꺼진 모듈은 시계를 돌리지 않는다.
            if !removeObservers.isEmpty { refresh() }
        }
    }

    /// 지금 단계가 끝나면 이어질 단계.
    var nextSession: TimerSession? { session.flatMap { next(after: $0, startNow: false) } }

    var isRunning: Bool {
        if case .running = session?.progress { true } else { false }
    }

    var compact: CompactContent? {
        session.map {
            let isBreak = $0.phase == .shortBreak || $0.phase == .longBreak
            // 멈춘 것은 표정으로 구분하기 어려워 기호를 쓴다.
            guard isRunning else { return CompactContent(symbol: "pause.fill", text: Self.format(remaining)) }
            return CompactContent(
                symbol: isBreak ? "cup.and.saucer.fill" : "timer", text: Self.format(remaining), mood: isBreak ? .sleep : .focus)
        }
    }

    var expandedView: AnyView { AnyView(TimerView(module: self)) }
    var homeCard: AnyView? { AnyView(TimerHomeCard(module: self)) }
    var settingsView: AnyView? { AnyView(TimerSettingsView(module: self)) }

    func start() {
        observe(workspace, NSWorkspace.didWakeNotification) { $0.isAsleep = false; $0.check() }
        observe(workspace, NSWorkspace.willSleepNotification) { $0.isAsleep = true; $0.syncAmbient(waits: true) }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.screenIsAsleep = true; $0.check() }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.screenIsAsleep = false; $0.check() }
        observe(.default, .NSSystemClockDidChange) { $0.check() }
        load()
        if let phase = session?.phase ?? lastFinish?.phase { showsPomodoro = phase != .countdown }
        check()
    }

    func stop() {
        wakeUp?.cancel()
        wakeUp = nil
        removeObservers.forEach { $0() }
        removeObservers = []
        screenIsAsleep = false
        isAsleep = false
        endPreview()
        syncAmbient(waits: true)
        if volumeSave != nil { save() }
    }

    /// 남은 시간은 실행 중에 늘 맞춰져 있어 새로 읽을 것이 없다.
    func willShowHomeCard() {}

    // MARK: 사용자 동작

    func startCountdown(minutes: Int) {
        guard Self.minuteRange.contains(minutes) else { return }
        begin(.countdown, minutes: minutes)
    }

    func startPomodoro() {
        showsPomodoro = true
        begin(.focus, minutes: pomodoro.focusMinutes)
    }

    func pause() {
        check()
        guard case .running(let endsAt) = session?.progress else { return }
        logFocus()
        saved.session?.progress = .paused(remaining: endsAt.timeIntervalSince(now()))
        commit()
    }

    func resume() {
        check()
        guard case .paused(let remaining) = session?.progress else { return }
        saved.session?.progress = .running(endsAt: now() + remaining)
        commit()
    }

    /// 흐른 시간은 그대로 두고 남은 시간만 바꾼다. 그래서 전체 길이도 같은 만큼 바뀐다.
    func setRemaining(minutes: Int) {
        guard Self.minuteRange.contains(minutes), let shown = self.session else { return }
        check()
        // 그 사이 끝났으면 사용자가 보고 바꾼 단계가 아니다.
        guard let session = self.session, session.phase == shown.phase, session.cycle == shown.cycle else { return }
        let time = now(), left = TimeInterval(minutes * 60)
        let elapsed: TimeInterval
        switch session.progress {
        case .running(let endsAt):
            elapsed = session.duration - endsAt.timeIntervalSince(time)
            saved.session?.progress = .running(endsAt: time + left)
        case .paused(let remaining):
            elapsed = session.duration - remaining
            saved.session?.progress = .paused(remaining: left)
        }
        saved.session?.duration = elapsed + left
        commit()
    }

    /// 끝까지 가지 않았으므로 완료로 알리지 않고 바로 다음 단계를 시작한다.
    func skip() {
        check()
        guard let session, session.phase != .countdown else { return }
        logFocus()
        saved.session = next(after: session, startNow: true)
        commit()
    }

    func cancel() {
        logFocus()
        saved.session = nil
        commit()
    }

    private func begin(_ phase: TimerSession.Phase, minutes: Int) {
        check()
        logFocus()
        let duration = TimeInterval(minutes * 60)
        saved.session = TimerSession(phase: phase, duration: duration, progress: .running(endsAt: now() + duration))
        saved.finish = nil
        commit()
        Task { notificationsUnavailable = await !alerts.authorize() }
    }

    // MARK: 집중 소리

    var ambient: AmbientSettings {
        get { saved.ambient ?? AmbientSettings() }
        set {
            saved.ambient = newValue
            save()
            // 재생하지 못한 소리는 사용자가 무언가 바꿨을 때 다시 시도한다.
            if ambientProblem != nil { (ambientProblem, playing) = (nil, nil) }
            syncAmbient()
        }
    }

    /// 끄는 동안 계속 바뀌므로 소리에는 바로, 파일에는 손을 뗀 뒤에 반영한다.
    var ambientVolume: Double {
        get { ambient.volume }
        set {
            var next = ambient
            next.volume = newValue
            saved.ambient = next
            player.setGain(next.gain)
            volumeSave?.cancel()
            volumeSave = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { self?.save() }
            }
        }
    }

    var isPlayingAmbient: Bool { playing != nil && ambientProblem == nil }

    /// 몇 초만 들려주고 스스로 멈춘다.
    func togglePreview() {
        if isPreviewing {
            endPreview()
        } else {
            isPreviewing = true
            if ambientProblem != nil { (ambientProblem, playing) = (nil, nil) }
            previewEnd = Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
                self?.endPreview()
                self?.syncAmbient()
            }
        }
        syncAmbient()
    }

    private func endPreview() {
        previewEnd?.cancel()
        previewEnd = nil
        isPreviewing = false
    }

    func chooseAmbientFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        // Dock에 없는 앱은 먼저 활성화해야 창이 앞에 뜬다.
        NSApp.activate()
        panel.begin { [weak self] response in
            if response == .OK, let url = panel.url { self?.useAmbientFile(url) }
        }
    }

    func useAmbientFile(_ url: URL) {
        guard let bookmark = try? url.bookmarkData() else {
            ambientProblem = AmbientFailure.unreadableFile.message
            return
        }
        var next = ambient
        next.file = AmbientFile(bookmark: bookmark, name: url.lastPathComponent)
        next.sound = .file
        ambient = next
    }

    /// 타이머 상태에 맞춰 재생하거나 멈춘다. 같은 상태에서 몇 번 불러도 된다.
    private func syncAmbient(waits: Bool = false) {
        let isFocusing = isRunning && (session?.phase == .countdown || session?.phase == .focus)
        // 꺼진 모듈은 타이머가 실행 중이어도 소리를 내지 않는다.
        let isWanted = !isAsleep && (isPreviewing || !removeObservers.isEmpty && ambient.isOn && isFocusing)
        let source = isWanted ? AmbientSource(sound: ambient.sound, file: ambient.sound == .file ? ambient.file?.bookmark : nil) : nil
        guard source != playing else { return }
        playing = source
        guard source != nil else { return player.stop(waits) }
        ambientProblem = nil
        player.play(ambient) { [weak self] failure in
            // 그 사이 멈췄거나 다른 소리로 바뀌었으면 지난 일이다.
            if let self, playing == source { ambientProblem = failure.message }
        }
    }

    // MARK: 시간

    /// 시각을 다시 확인해 끝났으면 알리고, 화면 값과 다음 깨어날 때를 맞춘다. 언제 몇 번 불러도 된다.
    func check() {
        correctClock()
        if let session, case .running(let endsAt) = session.progress, endsAt <= now() {
            finish(session, at: endsAt)
        }
        refresh()
    }

    private func correctClock() {
        let offset = now().timeIntervalSince1970 - uptime()
        let shift = offset - (clockOffset ?? offset)
        // 1초 이하의 미세 보정은 쌓일 때까지 둔다.
        guard clockOffset == nil || abs(shift) > 1 else { return }
        clockOffset = offset
        guard shift != 0, case .running(let endsAt) = session?.progress else { return }
        saved.session?.progress = .running(endsAt: endsAt + shift)
        save()
    }

    private func finish(_ session: TimerSession, at end: Date) {
        logFocus()
        let isLate = now().timeIntervalSince(end) > Self.lateAfter
        let next = next(after: session, startNow: !isLate)
        saved.session = next
        saved.finish = Finish(phase: session.phase, at: end)
        // 알리기 전에 저장해야 다시 실행했을 때 같은 종료를 또 알리지 않는다.
        save()

        let time = Self.format(end, now: now())
        let title = L10n.tr("%@ 끝", session.phase.title)
        notices.post(Notice(
            id: id, symbol: "bell.fill", text: isLate ? "\(title) · \(time)" : title, priority: .alert, duration: 10))
        alerts.playSound()
        let body = [
            L10n.tr("%@에 끝났습니다.", time),
            next.map { L10n.tr("다음: %@", $0.phase.title) },
        ].compactMap(\.self).joined(separator: " ")
        Task {
            do { try await alerts.notify(title, body) } catch { notificationsUnavailable = true }
        }
    }

    /// 지난번에 남긴 뒤로 흐른 집중 시간을 사용 기록에 더한다. 휴식과 멈춘 시간은 세지 않는다.
    private func logFocus() {
        guard let activity, let session, session.phase == .countdown || session.phase == .focus,
              case .running(let endsAt) = session.progress else { return }
        let end = min(endsAt, now())
        let elapsed = session.duration - endsAt.timeIntervalSince(end)
        activity.addFocus(seconds: elapsed - (session.logged ?? 0), endingAt: end)
        saved.session?.logged = elapsed
    }

    private func next(after session: TimerSession, startNow: Bool) -> TimerSession? {
        let (phase, minutes, cycle): (TimerSession.Phase, Int, Int)
        switch session.phase {
        case .countdown, .longBreak: return nil
        case .focus where session.cycle >= pomodoro.cycles:
            (phase, minutes, cycle) = (.longBreak, pomodoro.longBreakMinutes, session.cycle)
        case .focus: (phase, minutes, cycle) = (.shortBreak, pomodoro.shortBreakMinutes, session.cycle)
        case .shortBreak: (phase, minutes, cycle) = (.focus, pomodoro.focusMinutes, session.cycle + 1)
        }
        let duration = TimeInterval(minutes * 60)
        return TimerSession(
            phase: phase, duration: duration, cycle: cycle,
            progress: startNow ? .running(endsAt: now() + duration) : .paused(remaining: duration))
    }

    /// 화면 값을 맞추고 한 번짜리 타이머를 건다.
    /// 화면이 켜져 있으면 다음 초에, 꺼져 있으면 끝나는 시각에만 깨어난다.
    private func refresh() {
        wakeUp?.cancel()
        wakeUp = nil

        let left: TimeInterval
        switch session?.progress {
        case .running(let endsAt): left = endsAt.timeIntervalSince(now())
        case .paused(let remaining): left = remaining
        case nil: left = 0
        }
        let seconds = Int(left.rounded(.up))
        if remaining != seconds { remaining = seconds }
        syncAmbient()
        guard isRunning else { return }

        // strict가 아니면 App Nap이 종료 알림을 늦출 수 있다. 벽시계 기준이라 잠에서 깨면 바로 불린다.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(
            wallDeadline: .now() + (screenIsAsleep ? left : left - TimeInterval(seconds - 1)),
            leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.check() }
        timer.activate()
        wakeUp = timer
    }

    // MARK: 저장

    /// 파일을 열 수 없으면 저장할 때마다 다시 시도한다. 그동안 바꾼 값은 파일의 값보다 우선한다.
    private func load() {
        guard !isLoaded else { return }
        let stored = store.load()
        isLoaded = store.problem != .unreadable
        storageProblem = switch store.problem {
        case .unreadable: L10n.tr("타이머 파일을 열 수 없어 저장을 멈췄습니다. 앱을 끄면 지금 내용은 사라집니다")
        case .corrupt: L10n.tr("저장된 타이머를 읽지 못해 따로 보관하고 새로 시작합니다")
        case nil: nil
        }
        guard let stored else { return }
        if saved.session == nil, saved.finish == nil { (saved.session, saved.finish) = (stored.session, stored.finish) }
        if saved.pomodoro == PomodoroSettings() { saved.pomodoro = stored.pomodoro }
        if saved.ambient == nil { saved.ambient = stored.ambient }
        guard let session else { return }
        switch session.progress {
        case .running(let endsAt):
            saved.session?.progress = .running(endsAt: min(endsAt, now() + session.duration))
        case .paused(let remaining):
            saved.session?.progress = .paused(remaining: min(max(remaining, 1), session.duration))
        }
    }

    private func commit() {
        save()
        refresh()
    }

    private func save() {
        volumeSave?.cancel()
        volumeSave = nil
        let wasLoaded = isLoaded
        load()
        guard isLoaded else { return }
        do {
            try store.save(saved)
            // 방금 읽으면서 생긴 안내는 지우지 않는다.
            if wasLoaded { storageProblem = nil }
        } catch {
            storageProblem = L10n.tr("타이머를 저장하지 못했습니다. 앱을 끄면 사라집니다")
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (TimerModule) -> Void) {
        // 시계 변경 알림은 어느 스레드에서 올지 정해져 있지 않아 메인 큐로 받는다.
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
        removeObservers.append { center.removeObserver(token) }
    }

    // MARK: 표시

    static func format(_ seconds: Int) -> String {
        let duration = Duration.seconds(seconds)
        return seconds >= 3600
            ? duration.formatted(.time(pattern: .hourMinuteSecond))
            : duration.formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2)))
    }

    /// 오늘이 아니면 날짜도 붙인다. 타이머는 길어야 하루라 끝나는 때는 늘 오늘 아니면 내일이다.
    static func format(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: L10n.locale))
        if calendar.isDate(date, inSameDayAs: now) { return time }
        let isTomorrow = calendar.date(byAdding: .day, value: 1, to: now).map { calendar.isDate(date, inSameDayAs: $0) } ?? false
        return isTomorrow ? L10n.tr("내일 %@", time) : date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale))
    }
}
