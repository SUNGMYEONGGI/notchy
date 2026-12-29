import SwiftUI
import Testing
@testable import MyNotch

@Suite(.serialized)
final class TimerTests {
    /// 벽시계와 단조 시계를 따로 움직인다.
    final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var uptime: TimeInterval = 1000
        func advance(_ seconds: TimeInterval) {
            now += seconds
            uptime += seconds
        }
    }

    final class FakeAlerts {
        var allowed = true
        var asked = 0
        var sounds = 0
        var notified: [String] = []
        var alerts: TimerAlerts {
            TimerAlerts(
                authorize: { self.asked += 1; return self.allowed },
                notify: { title, _ in
                    guard self.allowed else { throw CocoaError(.userCancelled) }
                    self.notified.append(title)
                },
                playSound: { self.sounds += 1 })
        }
    }

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let clock = Clock()
    let fake = FakeAlerts()
    let notices = NoticeCenter()
    /// 진짜 센터로 보내면 같은 프로세스에서 도는 `PanelTests`의 패널이 화면이 꺼진 줄 알고 닫힌다.
    let workspace = NotificationCenter()
    var modules: [TimerModule] = []

    isolated deinit {
        modules.forEach { $0.stop() }
        try? FileManager.default.removeItem(at: directory)
    }

    /// 앱을 새로 실행한 것과 같다.
    func launch() -> TimerModule {
        modules.forEach { $0.stop() }
        let clock = clock
        let module = TimerModule(
            notices: notices, directory: directory, alerts: fake.alerts, now: { clock.now }, uptime: { clock.uptime },
            workspace: workspace)
        module.start()
        modules.append(module)
        return module
    }

    @Test func pausedTimeDoesNotCount() {
        let module = launch()
        #expect(module.compact == nil)
        module.startCountdown(minutes: 10)
        #expect(module.compact == CompactContent(symbol: "timer", text: "10:00", mood: .focus))
        clock.advance(60.5)
        module.pause()
        #expect(module.compact == CompactContent(symbol: "pause.fill", text: "09:00"))
        clock.advance(5000)
        module.check()
        #expect(module.remaining == 540)
        module.resume()
        clock.advance(539)
        module.check()
        #expect(module.remaining == 1)
        #expect(fake.sounds == 0)
        clock.advance(0.5)
        module.check()
        #expect(module.session == nil)
        #expect(module.compact == nil)
        #expect(fake.sounds == 1)
    }

    @Test func endingDuringSleepIsReportedOnceWithItsEndTime() async throws {
        let module = launch()
        module.startCountdown(minutes: 5)
        let end = clock.now + 300
        clock.advance(4 * 3600)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(module.session == nil)
        #expect(module.lastFinish == .init(phase: .countdown, at: end))
        #expect(notices.current?.priority == .alert)
        #expect(notices.current?.text == "타이머 끝 · \(TimerModule.format(end, now: clock.now))")

        module.check()
        _ = launch()
        try await waitUntil { !fake.notified.isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        #expect(fake.notified == ["타이머 끝"])
        #expect(fake.sounds == 1)
    }

    @Test func relaunchContinuesRunningAndPausedTimers() {
        launch().startCountdown(minutes: 10)
        clock.advance(120)
        let running = launch()
        #expect(running.isRunning)
        #expect(running.remaining == 480)
        running.pause()
        clock.advance(9999)
        let paused = launch()
        #expect(!paused.isRunning)
        #expect(paused.remaining == 480)
        paused.cancel()
        #expect(launch().session == nil)
        #expect(fake.sounds == 0)
    }

    @Test func endingWhileQuitIsReportedOnceAfterRelaunch() {
        launch().startCountdown(minutes: 1)
        let end = clock.now + 60
        clock.advance(3600)
        #expect(launch().lastFinish?.at == end)
        #expect(fake.sounds == 1)
        // 놓친 알림은 다음 실행에도 화면에는 남지만 다시 울리지 않는다.
        #expect(launch().lastFinish?.at == end)
        #expect(fake.sounds == 1)
    }

    @Test(arguments: [7200.0, -7200])
    func changingTheSystemClockKeepsTheRemainingTime(jump: TimeInterval) {
        let module = launch()
        module.startCountdown(minutes: 10)
        clock.advance(60)
        clock.now += jump
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        #expect(module.remaining == 540)
        #expect(fake.sounds == 0)
        // 옮긴 종료 시각도 저장된다.
        #expect(launch().remaining == 540)
        clock.advance(540)
        modules.last?.check()
        #expect(fake.sounds == 1)
        #expect(modules.last?.lastFinish?.at == clock.now)
    }

    @Test func clockMovedBackWhileQuitNeverExceedsTheDuration() {
        launch().startCountdown(minutes: 10)
        clock.now -= 86_400
        clock.uptime = 0
        #expect(launch().remaining == 600)
    }

    @Test func pomodoroRunsThroughOneSetAndEnds() {
        let module = launch()
        module.pomodoro = PomodoroSettings(focusMinutes: 20, shortBreakMinutes: 4, longBreakMinutes: 12, cycles: 2)
        module.startPomodoro()
        var phases: [String] = []
        while let session = module.session, phases.count < 10 {
            #expect((module.nextSession == nil) == (session.phase == .longBreak))
            #expect(module.isRunning)
            phases.append("\(session.phase) \(session.cycle) \(module.remaining / 60)")
            clock.advance(session.duration)
            module.check()
        }
        #expect(phases == ["focus 1 20", "shortBreak 1 4", "focus 2 20", "longBreak 2 12"])
        #expect(fake.sounds == 4)
    }

    @Test func pomodoroStopsAtTheNextPhaseAfterSleep() {
        let module = launch()
        module.startPomodoro()
        let end = clock.now + 25 * 60
        clock.advance(8 * 3600)
        module.check()
        module.check()
        #expect(module.session?.phase == .shortBreak)
        #expect(!module.isRunning)
        #expect(module.remaining == 300)
        #expect(module.lastFinish == .init(phase: .focus, at: end))
        #expect(fake.sounds == 1)

        // 기다리는 상태도 재실행 뒤에 그대로다.
        let relaunched = launch()
        #expect(relaunched.session?.phase == .shortBreak)
        #expect(!relaunched.isRunning)
        relaunched.resume()
        #expect(relaunched.isRunning)
        #expect(fake.sounds == 1)
    }

    @Test func skipStartsTheNextPhaseWithoutReporting() {
        let module = launch()
        module.startPomodoro()
        module.pause()
        module.skip()
        #expect(module.session?.phase == .shortBreak)
        #expect(module.isRunning)
        #expect(module.compact?.mood == .sleep, "쉴 때는 존다")
        module.skip()
        #expect(module.session?.phase == .focus)
        #expect(module.session?.cycle == 2)
        #expect(fake.sounds == 0)
        #expect(notices.current == nil)
    }

    @Test func deniedNotificationsStillFinishAndTellTheUser() async throws {
        fake.allowed = false
        let module = launch()
        module.didOpen()
        // 켜거나 여는 것만으로는 권한을 묻지 않는다.
        try await Task.sleep(for: .milliseconds(50))
        #expect(fake.asked == 0)
        module.startCountdown(minutes: 1)
        try await waitUntil { module.notificationsUnavailable }
        #expect(module.isRunning)
        clock.advance(60)
        module.check()
        #expect(notices.current?.text == "타이머 끝")
        #expect(fake.sounds == 1)

        fake.allowed = true
        module.startCountdown(minutes: 1)
        try await waitUntil { !module.notificationsUnavailable }
    }

    @Test func outOfRangeMinutesAreIgnored() {
        let module = launch()
        for minutes in [0, -5, 1441, .max] { module.startCountdown(minutes: minutes) }
        #expect(module.session == nil)
        #expect(fake.asked == 0)
    }

    /// 100x100 눈금 위의 점을 분으로 바꾼다.
    private func dial(_ x: Double, _ y: Double, turn: Int = 60, from previous: Int? = nil) -> Int {
        TimerDial<EmptyView>.minutes(at: CGPoint(x: x, y: y), in: CGSize(width: 100, height: 100), turn: turn, from: previous)
    }

    @Test func dialTurnsClockwiseFromTheTop() {
        #expect(dial(100, 50) == 15)
        #expect(dial(50, 100) == 30)
        #expect(dial(0, 50) == 45)
        #expect(dial(50, 100, turn: 90) == 45)
        #expect(dial(50, 0) == 1)
        // 방향만 보므로 눈금에서 멀리 벗어나도 같다.
        #expect(dial(5000, 50, from: 14) == 15)
    }

    @Test func dialDoesNotWrapOverTheTop() {
        // (45, 0)은 꼭대기 바로 왼쪽, (55, 0)은 바로 오른쪽이다.
        #expect(dial(45, 0) == 59)
        #expect(dial(55, 0) == 1)
        #expect(dial(55, 0, from: 59) == 60)
        #expect(dial(99, 40, from: 60) == 60)
        #expect(dial(45, 0, from: 60) == 59)
        #expect(dial(45, 0, from: 2) == 1)
        #expect(dial(1, 40, from: 1) == 1)
        #expect(dial(100, 50, from: 1) == 15)
    }

    @Test func stepGoesToTheNextWholeMinute() {
        func step(_ seconds: Int, up: Bool) -> Int? { TimerDial<EmptyView>.step(from: seconds, up: up) }
        #expect([580, 600, 0, 86_399].map { step($0, up: true) } == [10, 11, 1, 1440])
        #expect([580, 600, 61].map { step($0, up: false) } == [9, 9, 1])
        #expect(step(86_400, up: true) == nil)
        // 1분보다 적게 남았을 때 줄이려다 늘어나지 않는다.
        #expect([60, 30, 0].map { step($0, up: false) } == [nil, nil, nil])
    }

    @Test func remainingTimeChangesWhileRunningAndPaused() {
        let module = launch()
        module.startCountdown(minutes: 10)
        clock.advance(60.5)
        module.setRemaining(minutes: 25)
        #expect(module.isRunning)
        #expect(module.remaining == 1500)
        #expect(module.session?.duration == 1560.5)
        #expect(launch().remaining == 1500)

        let paused = modules.last!
        paused.pause()
        paused.setRemaining(minutes: 5)
        #expect(paused.session?.progress == .paused(remaining: 300))
        #expect(paused.session?.duration == 360.5)
        #expect(paused.remaining == 300)
        paused.resume()
        clock.advance(299)
        paused.check()
        #expect(paused.remaining == 1)
        clock.advance(1)
        paused.check()
        #expect(paused.session == nil)
        #expect(fake.sounds == 1)
    }

    @Test func waitingPhaseStillWaitsAfterItsTimeChanges() {
        let module = launch()
        module.startPomodoro()
        clock.advance(8 * 3600)
        module.check()
        module.setRemaining(minutes: 8)
        #expect(module.session?.phase == .shortBreak)
        #expect(module.session?.duration == 480)
        #expect(module.session?.progress == .paused(remaining: 480))
        module.resume()
        #expect(module.isRunning)
        #expect(module.remaining == 480)
    }

    @Test func remainingTimeIsNotSetWithoutAMatchingSession() {
        let module = launch()
        module.setRemaining(minutes: 5)
        #expect(module.session == nil)

        module.startCountdown(minutes: 10)
        let session = module.session
        for minutes in [0, -5, 1441, .max] { module.setRemaining(minutes: minutes) }
        #expect(module.session == session)
        clock.advance(600)
        module.setRemaining(minutes: 5)
        #expect(module.session == nil)
        #expect(fake.sounds == 1)

        // 집중이 막 끝났으면 이어진 휴식의 시간은 그대로다.
        module.startPomodoro()
        clock.advance(25 * 60)
        module.setRemaining(minutes: 20)
        #expect(module.session?.phase == .shortBreak)
        #expect(module.session?.duration == 300)
        #expect(module.remaining == 300)
    }

    @Test func changingTheRemainingTimeKeepsTheFocusRecord() {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        let module = TimerModule(
            notices: f.notices, directory: f.directory.appending(path: "timer"), alerts: fake.alerts,
            now: { [unowned f] in f.now }, uptime: { [unowned f] in f.uptime }, activity: f.log)
        module.start()
        defer { module.stop() }
        func focus() -> TimeInterval { f.log.summary([f.day(5)]).focus }

        module.startCountdown(minutes: 10)
        f.pass(120)
        module.setRemaining(minutes: 30)
        f.pass(60)
        module.pause()
        #expect(focus() == 180)
        module.setRemaining(minutes: 1)
        module.resume()
        f.pass(60)
        module.check()
        #expect(module.session == nil)
        #expect(focus() == 240)
    }

    @Test func stopRemovesObservers() {
        let module = launch()
        module.startCountdown(minutes: 1)
        module.stop()
        clock.advance(120)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(fake.sounds == 0)
        // 다시 켜면 그 사이 끝난 것을 알린다.
        module.start()
        #expect(fake.sounds == 1)
    }

    @Test func storageProblemsAreShown() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "timer.json")
        try Data("깨짐".utf8).write(to: file)
        let module = launch()
        #expect(module.storageProblem != nil)

        // 저장할 파일 자리를 폴더가 막고 있으면 저장은 실패하지만 타이머는 돈다.
        try FileManager.default.createDirectory(at: file.appending(path: "x"), withIntermediateDirectories: true)
        module.startCountdown(minutes: 1)
        #expect(module.storageProblem != nil)
        #expect(module.isRunning)
        try FileManager.default.removeItem(at: file)
        module.pause()
        #expect(module.storageProblem == nil)
    }

    /// 파일을 열 수 없는 동안에도 타이머는 돌고, 열 수 있게 되면 지금 타이머와 이전 설정이 모두 남는다.
    @Test func unreadableFileIsNeverOverwritten() throws {
        let old = launch()
        old.pomodoro.focusMinutes = 50
        old.startCountdown(minutes: 30)
        let file = directory.appending(path: "timer.json"), original = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)

        let module = launch()
        #expect(module.storageProblem != nil)
        module.startCountdown(minutes: 5)
        #expect(module.isRunning)
        #expect(module.storageProblem != nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == original)

        module.pause()
        #expect(module.storageProblem == nil)
        let next = launch()
        #expect(next.session?.duration == 300)
        #expect(next.pomodoro.focusMinutes == 50)
    }

    @Test func timerInAnUnreadableFileComesBack() throws {
        launch().startCountdown(minutes: 30)
        let file = directory.appending(path: "timer.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let module = launch()
        #expect(module.session == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        module.pomodoro.focusMinutes = 50
        #expect(module.session?.duration == 1800)
        #expect(module.remaining == 1800)
        #expect(launch().session?.duration == 1800)
        #expect(launch().pomodoro.focusMinutes == 50)
    }

    /// 실제 시계로 화면 값이 매초 바뀌고, 멈추면 바뀌지 않는다.
    @Test func displayTicksOnlyWhileRunning() async throws {
        let module = TimerModule(notices: notices, directory: directory, alerts: fake.alerts)
        module.start()
        defer { module.stop() }
        module.startCountdown(minutes: 1)
        try await waitUntil { module.remaining == 59 }
        module.pause()
        try await Task.sleep(for: .milliseconds(1200))
        #expect(module.remaining >= 58)
        let shown = module.remaining
        try await Task.sleep(for: .milliseconds(1100))
        #expect(module.remaining == shown)
    }

    /// 화면이 꺼져 있으면 매초 깨어나지 않고, 끝나는 시각에만 스스로 깨어나 알린다.
    @Test func screenOffWakesOnlyForTheEnd() async throws {
        // 58.5초 전에 시작한 1분 타이머가 실제 시계로 이어진다.
        var shift: TimeInterval = -58.5
        let module = TimerModule(
            notices: notices, directory: directory, alerts: fake.alerts,
            now: { Date() + shift }, uptime: { Date().timeIntervalSince1970 + shift }, workspace: workspace)
        module.start()
        defer { module.stop() }
        module.startCountdown(minutes: 1)
        shift = 0
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        #expect(module.remaining == 2)
        try await Task.sleep(for: .milliseconds(900))
        #expect(module.remaining == 2)
        try await waitUntil { fake.sounds == 1 }
    }
}
