import AppKit
import SwiftUI
import Testing
@testable import MyNotch

/// 시계, 마지막 입력, 맨 앞 앱을 마음대로 바꾸는 사용 기록. 실제 알림 센터와 파일은 쓰지 않는다.
final class UsageFixture {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let defaults: UserDefaults = MemoryDefaults()
    let workspace = NotificationCenter(), session = NotificationCenter(), center = NotificationCenter()
    let notices = NoticeCenter()
    var zone = TimeZone(identifier: "Asia/Seoul")!
    var now = try! Date("2027-01-05T03:00:00Z", strategy: .iso8601) // 화요일 정오
    var uptime: TimeInterval = 1000
    var lastInput: TimeInterval = 1000
    var front: String? = "com.example.editor"
    /// 테스트는 실제 `claude`와 `codex`를 실행하지 않는다.
    var limitReader = LimitReader(paths: [:])
    private(set) var log: ActivityLog!
    private(set) var module: UsageModule!

    init(recording: Bool = true) {
        defaults.set(recording, forKey: "usage.recording")
        launch()
    }

    /// 앱을 새로 실행한 것과 같다. `crash`면 정리할 기회 없이 끝난 것으로 본다.
    func launch(crash: Bool = false) {
        if !crash { module?.stop() }
        log = ActivityLog(directory: directory, defaults: defaults, now: { [unowned self] in now }, timeZone: { [unowned self] in zone })
        module = UsageModule(
            notices: notices, log: log, defaults: defaults, workspace: workspace, session: session, center: center,
            frontmostApp: { [unowned self] in front }, idleSeconds: { [unowned self] in uptime - lastInput },
            now: { [unowned self] in now }, uptime: { [unowned self] in uptime }, firstWeekday: 1,
            tokenReader: TokenReader(home: directory), limitReader: limitReader)
        module.start()
    }

    func close() {
        module.stop()
        try? FileManager.default.removeItem(at: directory)
    }

    func pass(_ seconds: TimeInterval, input: Bool = true) {
        now += seconds
        uptime += seconds
        if input { lastInput = uptime }
    }

    func activate(_ app: String?) {
        front = app
        workspace.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    func day(_ day: Int, _ month: Int = 1) -> CalendarDay { CalendarDay(year: 2027, month: month, day: day) }
    func apps(_ day: Int = 5) -> [String: TimeInterval] { log.summary([self.day(day)]).apps }

    var file: URL { directory.appending(path: "activity.json") }
    var fileText: String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
    var allText: String {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
    }
}

@Suite(.serialized)
struct UsageTrackingTests {
    @Test func nothingIsRecordedUntilTheUserStarts() {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        f.pass(60)
        f.activate("com.example.browser")
        f.pass(60)
        f.module.didOpen()
        #expect(f.log.days.isEmpty)
        #expect(f.module.homeCard == nil)
        #expect(!FileManager.default.fileExists(atPath: f.file.path))

        f.module.isRecording = true
        f.pass(60)
        f.module.isRecording = false
        f.pass(600)
        f.activate("com.example.editor")
        #expect(f.apps() == ["com.example.browser": 60])
        #expect(f.defaults.bool(forKey: "usage.recording") == false)
        #expect(f.module.homeCard != nil)
    }

    @Test func countsEachAppAndSkipsExcludedAndLockScreen() {
        let f = UsageFixture()
        defer { f.close() }
        f.module.excludedApps = ["com.example.secret"]
        f.pass(100)
        f.activate("com.example.browser")
        f.pass(50)
        f.activate("com.example.secret")
        f.pass(500)
        f.activate("com.apple.loginwindow")
        f.pass(500)
        f.activate(nil)
        f.pass(500)
        f.activate("com.example.editor")
        f.pass(20)
        f.module.stop()
        #expect(f.apps() == ["com.example.editor": 120, "com.example.browser": 50])
        #expect(!f.allText.contains("secret"))
    }

    @Test func idleTimeIsLeftOutFromTheLastInput() {
        let f = UsageFixture()
        defer { f.close() }
        f.pass(120)
        #expect(f.module.tick() == 300)
        f.pass(200, input: false)
        // 아직 자리를 비웠는지 모른다. 넘길 수 있는 가장 이른 때에 다시 본다.
        #expect(f.module.tick() == 100)
        #expect(f.apps() == ["com.example.editor": 120])
        f.pass(100, input: false)
        #expect(f.module.tick() == UsageModule.idleInterval)
        f.pass(3000, input: false)
        f.module.tick()
        #expect(f.apps() == ["com.example.editor": 120])
        // 돌아온 뒤부터 다시 센다.
        f.pass(10)
        f.module.tick()
        f.pass(60)
        f.module.tick()
        #expect(f.apps() == ["com.example.editor": 180])
    }

    @Test func shortPauseInInputStillCounts() {
        let f = UsageFixture()
        defer { f.close() }
        f.pass(250, input: false)
        f.module.tick()
        f.pass(20)
        f.module.tick()
        #expect(f.apps() == ["com.example.editor": 270])
    }

    @Test func switchingAppsAfterBeingAwayDoesNotCountTheAbsence() {
        let f = UsageFixture()
        defer { f.close() }
        f.pass(60)
        f.module.tick()
        f.pass(300, input: false)
        f.module.tick()
        f.pass(3600)
        f.activate("com.example.browser")
        f.pass(30)
        f.module.stop()
        #expect(f.apps() == ["com.example.editor": 60, "com.example.browser": 30])
    }

    @Test(arguments: [
        ("NSWorkspaceWillSleepNotification", "NSWorkspaceDidWakeNotification", false),
        ("NSWorkspaceScreensDidSleepNotification", "NSWorkspaceScreensDidWakeNotification", false),
        ("NSWorkspaceSessionDidResignActiveNotification", "NSWorkspaceSessionDidBecomeActiveNotification", false),
        ("com.apple.screenIsLocked", "com.apple.screenIsUnlocked", true),
    ])
    func absenceIsNotCounted(away: String, back: String, isLock: Bool) {
        let f = UsageFixture()
        defer { f.close() }
        let source = isLock ? f.session : f.workspace
        f.pass(60)
        source.post(name: .init(away), object: nil)
        #expect(f.fileText.contains("com.example.editor"))
        // 사이에 다른 앱이 앞으로 나오거나 겹친 알림이 하나만 끝나도 다시 세지 않는다.
        f.pass(100)
        f.activate("com.example.browser")
        f.workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        f.workspace.post(name: isLock ? NSWorkspace.screensDidWakeNotification : NSWorkspace.didActivateApplicationNotification, object: nil)
        f.pass(3600)
        source.post(name: .init(back), object: nil)
        f.workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        f.pass(30)
        f.module.stop()
        #expect(f.apps() == ["com.example.editor": 60, "com.example.browser": 30])
    }

    @Test func sessionAcrossMidnightIsSplit() {
        let f = UsageFixture()
        defer { f.close() }
        f.now = try! Date("2027-01-05T14:58:00Z", strategy: .iso8601)
        f.pass(200)
        f.module.tick()
        #expect(f.apps(5) == ["com.example.editor": 120])
        #expect(f.apps(6) == ["com.example.editor": 80])
    }

    @Test(arguments: [-86_400.0 * 400, -3600, 3600])
    func clockChangeNeverChangesTheLength(shift: TimeInterval) {
        let f = UsageFixture()
        defer { f.close() }
        f.log.retentionDays = 365
        f.pass(100)
        f.now += shift
        f.module.tick()
        #expect(f.log.summary(f.log.days).appTime == 100)
        #expect(f.log.summary(f.log.days).apps.values.allSatisfy { $0 > 0 })
    }

    /// 앱이 오래 멈춰 있었다면 그사이에 자리를 비웠는지 알 수 없다.
    @Test func suspendedProcessDoesNotAddAHugeSession() {
        let f = UsageFixture()
        defer { f.close() }
        f.pass(36_000)
        f.module.tick()
        #expect(f.log.summary([f.day(5)]).appTime <= 660)
    }

    @Test func crashLosesOnlyTheTimeSinceTheLastTick() {
        let f = UsageFixture()
        defer { f.close() }
        f.module.idleMinutes = 30
        f.pass(120)
        let wait = f.module.tick()
        #expect(wait <= 300)
        f.pass(wait - 1)
        f.launch(crash: true)
        #expect(f.apps() == ["com.example.editor": 120])
    }

    /// 상수만 돌려주면 자리 비움을 영영 알아채지 못한다. 입력 내용이 아니라 지난 시간만 읽는다.
    @Test func systemIdleTimeIsReadable() throws {
        let any = try #require(CGEventType(rawValue: ~0))
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
        #expect(idle > 0 && idle.isFinite)
    }
}

@Suite(.serialized)
struct UsageDataTests {
    private func fill(_ f: UsageFixture) {
        for (day, app) in [(1, "com.example.old"), (4, "com.example.monday"), (5, "com.example.today")] {
            let noon = f.day(day).noon(in: f.zone)
            f.log.addUsage(app, seconds: 600, endingAt: noon)
            f.log.addFocus(seconds: 1500, endingAt: noon)
            f.log.setTask(UUID(), completedAt: noon)
        }
    }

    @Test func expiredDaysLeaveTheFile() {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        fill(f)
        f.launch()
        #expect(f.log.days == [f.day(1), f.day(4), f.day(5)])
        f.log.retentionDays = 2
        #expect(f.log.days == [f.day(4), f.day(5)])
        #expect(!f.allText.contains("com.example.old"))
        #expect(f.allText.contains("com.example.monday"))

        // 다시 실행하거나 날짜가 바뀌기만 해도 지운다. 집중 시간과 할 일도 같은 기간을 따른다.
        f.now += 86_400
        f.launch()
        #expect(!f.allText.contains("com.example.monday"))
        #expect(f.log.summary([f.day(4)]).focus == 0)
        #expect(f.log.summary([f.day(5)]).focus == 1500)
        #expect(f.fileText.components(separatedBy: "\"kind\"").count == 3)
    }

    @Test func dayChangePrunesWhileRunning() async throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        fill(f)
        f.log.retentionDays = 1
        f.now += 86_400
        f.center.post(name: .NSCalendarDayChanged, object: nil)
        try await waitUntil { !f.allText.contains("com.example.today") }
        #expect(f.module.today == f.day(6))
    }

    @Test func deletingOneDayKeepsTheOthersAndDoesNotComeBack() {
        let f = UsageFixture()
        defer { f.close() }
        fill(f)
        f.pass(60)
        f.module.delete(f.day(5))
        f.pass(30)
        f.launch()
        #expect(f.apps(5) == ["com.example.editor": 30])
        #expect(f.log.summary([f.day(5)]).focus == 0)
        #expect(f.log.summary([f.day(5)]).tasks == 0)
        #expect(!f.allText.contains("com.example.today"))
        #expect(f.apps(4) == ["com.example.monday": 600])
    }

    @Test func eraseAllRemovesFileAndSetAsideFiles() throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        fill(f)
        try Data("깨진 com.example.old".utf8).write(to: f.file)
        f.launch()
        #expect(f.log.problem != nil)
        #expect(f.allText.contains("com.example.old"))
        fill(f)
        f.module.eraseAll()
        #expect(f.allText.isEmpty)
        #expect(f.log.problem == nil)
        f.launch()
        #expect(f.log.days.isEmpty)
    }

    @Test func setAsideFileFollowsRetention() throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        fill(f)
        f.now = Date()
        try Data("깨짐".utf8).write(to: f.file)
        f.launch()
        #expect(f.allText.contains("깨짐"))
        f.now += 91 * 86_400
        f.launch()
        #expect(!f.allText.contains("깨짐"))
    }

    @Test func unreadableFileIsKeptAndMergedLater() throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        fill(f)
        let files = FileManager.default
        // 파일도 폴더도 바꿀 수 없으면 옆으로 옮기지도 못한다.
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: f.file.path)
        f.launch()
        #expect(f.log.problem != nil)
        f.log.addFocus(seconds: 60, endingAt: f.now)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.file.path)
        #expect(f.allText.contains("com.example.monday"))
        f.log.addFocus(seconds: 60, endingAt: f.now)
        #expect(f.log.problem == nil)
        f.launch()
        #expect(f.log.summary([f.day(5)]).focus == 1620)
        #expect(f.apps(4) == ["com.example.monday": 600])
    }

    @Test func periodsMoveOnlyWhereThereIsData() {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        #expect(!f.module.canGoBack)
        fill(f)
        #expect(f.module.shownDays == [f.day(5)])
        #expect(!f.module.canGoForward)
        f.module.go(-1)
        #expect(f.module.shownDays == [f.day(4)])
        f.module.go(1)
        f.module.go(1)
        #expect(f.module.shownDays == [f.day(5)])
        f.module.period = .week
        #expect(f.module.shownDays.first == f.day(3))
        #expect(f.module.shownDays.last == f.day(9))
        #expect(f.log.summary(f.module.shownDays).tasks == 2)
        f.module.go(-1)
        #expect(f.module.shownDays.first == CalendarDay(year: 2026, month: 12, day: 27))
        #expect(!f.module.canGoBack)
        f.module.show(f.day(1))
        #expect(f.module.shownDays == [f.day(1)])
        f.module.didOpen()
        #expect(f.module.shownDays == [f.day(5)])
    }

    @Test func csvIsQuotedAndCannotRunFormulas() async throws {
        #expect(UsageCSV.field("=HYPERLINK(\"http://x\",\"y\")") == "\"'=HYPERLINK(\"\"http://x\"\",\"\"y\"\")\"")
        for text in ["+1", "-1", "@SUM(A1)", "\t=1", "\r=1", "＝1"] { #expect(UsageCSV.field(text).hasPrefix("\"'")) }
        #expect(UsageCSV.field("메모, \"초안\"\n") == "\"메모, \"\"초안\"\"\n\"")

        let f = UsageFixture(recording: false)
        defer { f.close() }
        fill(f)
        let url = f.directory.appending(path: "out.csv")
        await f.module.export([f.day(4)], to: url)
        let data = try Data(contentsOf: url)
        #expect(data.prefix(3) == Data([0xEF, 0xBB, 0xBF]))
        #expect(String(decoding: data.dropFirst(3), as: UTF8.self) == """
        "날짜","종류","앱","앱 식별자","시간(초)","개수"\r
        "2027-01-04","집중 시간","","","1500",""\r
        "2027-01-04","완료한 할 일","","","","1"\r
        "2027-01-04","앱 사용","com.example.monday","com.example.monday","600",""\r

        """)
        await f.module.export(to: f.directory.appending(path: "없는 폴더/out.csv"))
        #expect(f.notices.current?.priority == .alert)
    }

    @Test func text() {
        #expect([0, 59, 60, 3600, 3661, 36_000].map(UsageText.duration) == ["0분", "1분 미만", "1분", "1시간", "1시간 1분", "10시간"])
        let today = CalendarDay(year: 2027, month: 1, day: 5)
        #expect(UsageText.title([today], today: today) == "오늘 · 1월 5일 화요일")
        #expect(UsageText.title([CalendarDay(year: 2026, month: 12, day: 31)], today: today) == "2026년 12월 31일 목요일")
    }
}

/// 타이머와 할 일이 기록에 남기는 값.
@Suite(.serialized)
struct ActivitySourceTests {
    private func timer(_ f: UsageFixture) -> TimerModule {
        let module = TimerModule(
            notices: f.notices, directory: f.directory.appending(path: "timer"),
            alerts: TimerAlerts(authorize: { true }, notify: { _, _ in }, playSound: {}),
            now: { [unowned f] in f.now }, uptime: { [unowned f] in f.uptime }, activity: f.log)
        module.start()
        return module
    }

    private func focus(_ f: UsageFixture, _ day: Int = 5) -> TimeInterval { f.log.summary([f.day(day)]).focus }

    @Test func pausesAreNotCountedAndNothingIsCountedTwice() {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        var module = timer(f)
        module.startCountdown(minutes: 10)
        f.pass(120)
        module.pause()
        #expect(focus(f) == 120)
        f.pass(5000)
        // 멈춘 채로 다시 실행해도 같은 시간을 또 남기지 않는다.
        module.stop()
        module = timer(f)
        module.resume()
        f.pass(60)
        module.cancel()
        #expect(focus(f) == 180)
        module.startCountdown(minutes: 5)
        f.pass(4000)
        module.check()
        #expect(focus(f) == 480)
        module.stop()
    }

    @Test func pomodoroCountsFocusOnly() {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        let module = timer(f)
        module.startPomodoro()
        f.pass(25 * 60)
        module.check()
        #expect(module.session?.phase == .shortBreak)
        f.pass(5 * 60)
        module.check()
        #expect(focus(f) == 1500)
        f.pass(300)
        module.skip()
        f.pass(60)
        module.cancel()
        #expect(focus(f) == 1800)
        // 새 타이머로 바꿔도 하던 집중은 남는다.
        module.startPomodoro()
        f.pass(60)
        module.startCountdown(minutes: 1)
        #expect(focus(f) == 1860)
        module.stop()
    }

    @Test func focusAcrossMidnightIsSplit() {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        f.now = try! Date("2027-01-05T14:50:00Z", strategy: .iso8601)
        let module = timer(f)
        module.startCountdown(minutes: 25)
        f.pass(3600)
        module.check()
        #expect(focus(f, 5) == 600)
        #expect(focus(f, 6) == 900)
        module.stop()
    }

    @Test func completionFollowsUndoAndSurvivesDeletingTheTask() throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        func tasks() -> TasksModule {
            let module = TasksModule(
                directory: f.directory.appending(path: "tasks"), source: FakeReminders().source, defaults: f.defaults,
                notificationCenters: [], now: { [unowned f] in f.now }, timeZone: { f.zone }, open: { _ in false }, activity: f.log)
            module.start()
            return module
        }
        let count = { f.log.summary([f.day(5)]).tasks }
        let module = tasks()
        module.commit(TaskEntry(title: "비밀 과제"), in: .checklist)
        let entry = try #require(module.data.checklist.first)
        module.setCompleted(entry, true, in: .checklist)
        #expect(count() == 1)
        module.setCompleted(entry, false, in: .checklist)
        #expect(count() == 0)
        module.setCompleted(entry, true, in: .checklist)
        module.undo()
        #expect(count() == 0)
        module.setCompleted(entry, true, in: .checklist)
        module.delete(entry, in: .checklist)
        #expect(count() == 1)
        module.undo()
        #expect(count() == 1)
        #expect(!f.fileText.contains("비밀"))

        // 지운 기록은 할 일을 다시 읽어도 돌아오지 않는다.
        f.module.eraseAll()
        module.stop()
        tasks().stop()
        #expect(count() == 0)
    }
}
