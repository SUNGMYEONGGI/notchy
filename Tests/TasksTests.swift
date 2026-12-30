import AppKit
import SwiftUI
import Synchronization
import Testing
@testable import MyNotch

/// 실제 미리 알림 대신 응답하고, 받은 호출을 기록한다.
nonisolated final class FakeReminders: Sendable {
    struct State {
        var access = EventAccess.granted
        var answer: EventAccess? = .granted
        var fails = false
        var calls: [String] = []
        var reminders = [
            ReminderItem(id: "r1", title: "우유", list: "장보기"),
            ReminderItem(id: "r2", title: "보고서", list: "장보기", due: DateComponents(year: 2027, month: 1, day: 5)),
        ]
    }

    let state = Mutex(State())
    /// 읽기를 뺀, 사용자에게 묻거나 데이터를 바꾸는 호출.
    var calls: [String] { state.withLock { $0.calls } }

    var source: ReminderSource {
        ReminderSource(
            access: { self.state.withLock { $0.access } },
            requestAccess: {
                try self.state.withLock {
                    $0.calls.append("request")
                    guard let answer = $0.answer else { throw CancellationError() }
                    $0.access = answer
                }
            },
            fetch: { chosen in
                try self.state.withLock {
                    if $0.fails { throw CancellationError() }
                    return ReminderSnapshot(
                        lists: [CalendarInfo(id: "shopping", title: "장보기")],
                        reminders: chosen.contains("shopping") ? $0.reminders : [])
                }
            },
            complete: { id in
                try self.state.withLock {
                    $0.calls.append("complete \(id)")
                    if $0.fails { throw CancellationError() }
                    $0.reminders.removeAll { $0.id == id }
                }
            })
    }
}

struct CalendarDayTests {
    let seoul = TimeZone(identifier: "Asia/Seoul")!
    let newYork = TimeZone(identifier: "America/New_York")!

    func date(_ iso: String) -> Date { try! Date(iso, strategy: .iso8601) }

    @Test func labels() {
        let today = CalendarDay(year: 2027, month: 1, day: 1)
        #expect(CalendarDay(year: 2027, month: 1, day: 4).dDay(from: today) == "D-3")
        #expect(today.dDay(from: today) == "D-DAY")
        #expect(CalendarDay(year: 2026, month: 12, day: 30).dDay(from: today) == "D+2")
        #expect(CalendarDay(year: 2026, month: 12, day: 30).dueText(from: today) == "2일 지남")
        #expect(today.dueText(from: today) == "오늘까지")
        #expect(CalendarDay(year: 2027, month: 1, day: 4).dueText(from: today) == "3일 남음")
        #expect(CalendarDay(year: 2028, month: 3, day: 1).dDay(from: CalendarDay(year: 2028, month: 2, day: 28)) == "D-2")
    }

    @Test func labelChangesExactlyAtMidnight() {
        let due = CalendarDay(year: 2027, month: 1, day: 5)
        #expect(due.dDay(from: CalendarDay(date("2027-01-04T14:59:59Z"), in: seoul)) == "D-1")
        #expect(due.dDay(from: CalendarDay(date("2027-01-04T15:00:00Z"), in: seoul)) == "D-DAY")
    }

    /// 뉴욕의 2027-03-14은 23시간, 2027-11-07은 25시간이다. 어느 시각에 보아도 날 수는 같아야 한다.
    @Test(arguments: [
        ("2027-03-14T04:30:00Z", 3, 15, "D-2"), ("2027-03-14T05:30:00Z", 3, 15, "D-1"), ("2027-03-15T03:30:00Z", 3, 15, "D-1"),
        ("2027-11-07T04:30:00Z", 11, 8, "D-1"), ("2027-11-08T04:30:00Z", 11, 8, "D-1"), ("2027-11-08T05:30:00Z", 11, 8, "D-DAY"),
    ])
    func daylightSaving(now: String, month: Int, day: Int, expected: String) {
        let due = CalendarDay(year: 2027, month: month, day: day)
        #expect(due.dDay(from: CalendarDay(date(now), in: newYork)) == expected)
    }

    /// 자정이 없는 날(카이로 2027-04-30)에도 날짜 선택기를 거쳐 같은 날짜로 돌아온다.
    @Test func pickerRoundTripWithoutMidnight() {
        let zone = TimeZone(identifier: "Africa/Cairo")!
        let day = CalendarDay(year: 2027, month: 4, day: 30)
        #expect(CalendarDay(day.noon(in: zone), in: zone) == day)
    }

    @Test func reminderDue() {
        let allDay = DateComponents(year: 2027, month: 1, day: 5)
        #expect(CalendarDay(due: allDay, in: newYork) == CalendarDay(year: 2027, month: 1, day: 5))
        // 서울 1월 5일 08:00은 뉴욕에서 1월 4일이다.
        let timed = DateComponents(timeZone: seoul, year: 2027, month: 1, day: 5, hour: 8)
        #expect(CalendarDay(due: timed, in: newYork) == CalendarDay(year: 2027, month: 1, day: 4))
        #expect(CalendarDay(due: DateComponents(), in: seoul) == nil)
    }
}

struct TasksModuleTests {
    let fake = FakeReminders()
    let clock = TestClock()
    let system = NotificationCenter()
    let defaults = MemoryDefaults()
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    var file: URL { directory.appending(path: "tasks.json") }

    init() {
        // 2027-01-04 09:00 KST.
        clock.now = Date(timeIntervalSince1970: 1_799_020_800)
    }

    func makeModule(timeZone: @escaping () -> TimeZone = { TimeZone(identifier: "Asia/Seoul")! }) -> TasksModule {
        TasksModule(
            directory: directory, source: fake.source, defaults: defaults, notificationCenters: [system],
            now: { [clock] in clock.now }, timeZone: timeZone, open: { _ in true })
    }

    func cleanUp() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try? FileManager.default.removeItem(at: directory)
    }

    func saved() -> TaskData? { JSONStore<TaskData>("tasks", directory: directory).load() }

    // MARK: 로컬

    @Test func changesPersistAndUndoInOrder() throws {
        defer { cleanUp() }
        let module = makeModule()
        module.start()
        var entry = TaskEntry(title: "  논문 읽기 ")
        #expect(module.commit(entry, in: .checklist))
        #expect(!module.commit(TaskEntry(title: "  "), in: .checklist))
        entry.title = "논문 쓰기"
        entry.due = CalendarDay(year: 2027, month: 1, day: 5)
        module.commit(entry, in: .checklist)
        module.setCompleted(entry, true, in: .checklist)
        #expect(module.active(in: .checklist).isEmpty)
        module.clearCompleted(in: .checklist)
        #expect(saved() == TaskData())

        let restarted = makeModule()
        restarted.start()
        #expect(restarted.data == TaskData())

        module.undo()
        #expect(module.completed(in: .checklist).map(\.title) == ["논문 쓰기"])
        module.undo()
        #expect(module.active(in: .checklist) == [entry])
        #expect(saved()?.checklist == [entry])
        module.undo()
        #expect(module.active(in: .checklist).map(\.title) == ["논문 읽기"])
        module.undo()
        #expect(module.data == TaskData())
        #expect(module.undoLabel(in: .checklist) == nil)
        module.undo()
        #expect(saved() == TaskData())
    }

    /// 편집하는 동안 홈 카드에서 완료한 경우.
    @Test func savingAnOldDraftKeepsTheCompletion() throws {
        defer { cleanUp() }
        let module = makeModule()
        module.start()
        var draft = TaskEntry(title: "논문 읽기")
        module.commit(draft, in: .checklist)
        module.setCompleted(draft, true, in: .checklist)
        draft.title = "논문 쓰기"
        module.commit(draft, in: .checklist)
        #expect(module.completed(in: .checklist).map(\.title) == ["논문 쓰기"])
        #expect(saved()?.checklist.first?.completedAt == clock.now)

        // 반대로 편집을 시작한 뒤 완료를 취소했으면 취소된 채로 둔다.
        draft = try #require(module.completed(in: .checklist).first)
        module.setCompleted(draft, false, in: .checklist)
        module.commit(draft, in: .checklist)
        #expect(module.active(in: .checklist).map(\.id) == [draft.id])
    }

    @Test func deadlinesSortByDateAndReopen() throws {
        defer { cleanUp() }
        let module = makeModule()
        module.start()
        let late = TaskEntry(title: "나중", project: "연구", due: CalendarDay(year: 2027, month: 2, day: 1))
        let soon = TaskEntry(title: "먼저", due: CalendarDay(year: 2026, month: 12, day: 31))
        #expect(!module.commit(TaskEntry(title: "날짜 없음"), in: .deadlines))
        module.commit(soon, in: .deadlines)
        module.commit(late, in: .deadlines)
        #expect(module.active(in: .deadlines).map(\.title) == ["먼저", "나중"])
        #expect(module.data.checklist.isEmpty)

        module.setCompleted(soon, true, in: .deadlines)
        #expect(module.completed(in: .deadlines).map(\.id) == [soon.id])
        module.setCompleted(soon, false, in: .deadlines)
        module.delete(late, in: .deadlines)
        #expect(saved()?.deadlines == [soon])
        module.undo()
        #expect(saved()?.deadlines.count == 2)
    }

    @Test func todayFollowsMidnightWakeAndTimeZone() {
        defer { cleanUp() }
        var zone = TimeZone(identifier: "Asia/Seoul")!
        let module = makeModule { zone }
        module.start()
        #expect(module.today == CalendarDay(year: 2027, month: 1, day: 4))
        clock.now += 15 * 3600
        system.post(name: .NSCalendarDayChanged, object: nil)
        #expect(module.today == CalendarDay(year: 2027, month: 1, day: 5))
        clock.now += 86_400
        system.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(module.today == CalendarDay(year: 2027, month: 1, day: 6))
        zone = TimeZone(identifier: "America/New_York")!
        system.post(name: .NSSystemTimeZoneDidChange, object: nil)
        #expect(module.today == CalendarDay(year: 2027, month: 1, day: 5))
        module.stop()
        clock.now += 86_400
        system.post(name: .NSCalendarDayChanged, object: nil)
        #expect(module.today == CalendarDay(year: 2027, month: 1, day: 5))
    }

    @Test func failedSaveIsVisibleAndKept() throws {
        defer { cleanUp() }
        let module = makeModule()
        module.start()
        module.commit(TaskEntry(title: "첫째"), in: .checklist)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        module.commit(TaskEntry(title: "둘째"), in: .checklist)
        #expect(module.isUnsaved)
        #expect(saved()?.checklist.count == 1)

        // 모듈을 껐다 켜도 파일의 옛 내용으로 덮이지 않는다.
        module.stop()
        module.start()
        #expect(module.data.checklist.map(\.title) == ["둘째", "첫째"])

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        module.save()
        #expect(!module.isUnsaved)
        #expect(saved()?.checklist.count == 2)
    }

    @Test func unreadableFileIsNeverOverwritten() throws {
        defer { cleanUp() }
        let old = TaskEntry(title: "기존")
        try JSONStore<TaskData>("tasks", directory: directory).save(TaskData(checklist: [old]))
        let original = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)

        let module = makeModule()
        module.start()
        #expect(module.loadProblem != nil)
        module.commit(TaskEntry(title: "새것"), in: .checklist)
        #expect(module.isUnsaved)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == original)

        module.save()
        #expect(!module.isUnsaved)
        #expect(module.loadProblem == nil)
        #expect(saved()?.checklist.map(\.title) == ["새것", "기존"])
        module.undo()
        #expect(saved()?.checklist.count == 2)
    }

    /// 읽던 파일을 못 읽게 된 뒤 모듈을 껐다 켜면 메모리와 파일에 같은 항목이 있다.
    @Test func mergingAfterUnreadableFileKeepsEachItemOnce() throws {
        defer { cleanUp() }
        let module = makeModule()
        module.start()
        var first = TaskEntry(title: "첫째")
        let deadline = TaskEntry(title: "마감", due: CalendarDay(year: 2027, month: 1, day: 5))
        module.commit(first, in: .checklist)
        module.commit(deadline, in: .deadlines)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        module.stop()
        module.start()
        #expect(module.loadProblem != nil)
        first.title = "고친 첫째"
        module.commit(first, in: .checklist)
        module.commit(TaskEntry(title: "둘째"), in: .checklist)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        module.save()
        #expect(saved()?.checklist.map(\.title) == ["둘째", "고친 첫째"])
        #expect(saved()?.deadlines == [deadline])
    }

    @Test func undoBelongsToTheListThatChanged() {
        defer { cleanUp() }
        let module = makeModule()
        module.start()
        module.commit(TaskEntry(title: "할 일"), in: .checklist)
        module.commit(TaskEntry(title: "마감", due: module.today), in: .deadlines)
        #expect(module.undoLabel(in: .checklist) == nil)
        #expect(module.undoLabel(in: .deadlines) == "추가")
        module.undo()
        #expect(module.data.deadlines.isEmpty)
        #expect(module.undoLabel(in: .checklist) == "추가")
    }

    @Test func corruptFileIsReportedAndKept() throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("깨짐".utf8).write(to: file)
        let module = makeModule()
        module.start()
        #expect(module.loadProblem != nil)
        module.commit(TaskEntry(title: "새것"), in: .checklist)
        #expect(!module.isUnsaved)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.contains("corrupt") })
    }

    // MARK: 미리 알림

    @Test func remindersAreOffAndNeverAskedByDefault() async throws {
        defer { cleanUp() }
        fake.state.withLock { $0.access = .notDetermined }
        let module = makeModule()
        module.start()
        module.didOpen()
        system.post(name: .EKEventStoreChanged, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(module.reminderAccess == nil)
        #expect(module.reminderMessage == nil)

        // 켜 둔 뒤 권한이 초기화돼도 노치를 여는 것만으로는 묻지 않는다.
        defaults.set(true, forKey: "tasks.reminders")
        let enabled = makeModule()
        enabled.start()
        enabled.didOpen()
        enabled.willShowHomeCard()
        try await waitUntil { enabled.reminderAccess == .notDetermined }
        #expect(enabled.reminderMessage != nil)
        #expect(fake.calls.isEmpty)
    }

    @Test func enablingAsksThenShowsOnlyChosenLists() async throws {
        defer { cleanUp() }
        fake.state.withLock { $0.access = .notDetermined }
        let module = makeModule()
        module.start()
        module.setRemindersEnabled(true)
        try await waitUntil { !module.reminderLists.isEmpty }
        #expect(fake.calls == ["request"])
        #expect(module.reminders.isEmpty)
        #expect(module.reminderMessage != nil)

        module.setList("shopping", chosen: true)
        try await waitUntil { module.reminders.map(\.id) == ["r2", "r1"] }
        #expect(module.reminderMessage == nil)
        // 다른 항목을 저장해도 미리 알림은 파일에 들어가지 않는다.
        module.commit(TaskEntry(title: "로컬"), in: .checklist)
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("우유"))

        module.setRemindersEnabled(false)
        #expect(module.reminders.isEmpty)
        #expect(makeModule().chosenLists == ["shopping"])
    }

    @Test(arguments: [EventAccess.denied, nil])
    func refusedRequestKeepsLocalMode(answer: EventAccess?) async throws {
        defer { cleanUp() }
        fake.state.withLock { ($0.access, $0.answer) = (.notDetermined, answer) }
        let module = makeModule()
        module.start()
        module.setRemindersEnabled(true)
        try await waitUntil { module.reminderAccess != nil }
        #expect(module.reminderMessage != nil)
        #expect(module.canOpenReminderSettings == (answer == .denied))
        module.commit(TaskEntry(title: "로컬"), in: .checklist)
        #expect(saved()?.checklist.map(\.title) == ["로컬"])
    }

    func makeModuleWithReminders() async throws -> TasksModule {
        defaults.set(true, forKey: "tasks.reminders")
        defaults.set(["shopping"], forKey: "tasks.reminderLists")
        let module = makeModule()
        module.start()
        try await waitUntil { module.reminders.count == 2 }
        return module
    }

    @Test func revokedAccessFallsBackAndRecovers() async throws {
        defer { cleanUp() }
        let module = try await makeModuleWithReminders()
        module.commit(TaskEntry(title: "로컬"), in: .checklist)
        fake.state.withLock { $0.access = .denied }
        system.post(name: .EKEventStoreChanged, object: nil)
        try await waitUntil { module.reminders.isEmpty }
        #expect(module.reminderMessage != nil)
        #expect(module.canOpenReminderSettings)
        #expect(module.active(in: .checklist).map(\.title) == ["로컬"])

        fake.state.withLock { $0.access = .granted }
        module.didOpen()
        try await waitUntil { module.reminders.count == 2 }
        #expect(module.reminderMessage == nil)
    }

    @Test func completingWritesOnlyTheCompletionFlagOnce() async throws {
        defer { cleanUp() }
        let module = try await makeModuleWithReminders()
        let milk = try #require(module.reminders.first { $0.id == "r1" })
        module.complete(milk)
        module.complete(milk)
        try await waitUntil { module.reminders.map(\.id) == ["r2"] && module.completing.isEmpty }
        #expect(fake.calls == ["complete r1"])
        #expect(module.data == TaskData())
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func failedCompletionKeepsTheReminder() async throws {
        defer { cleanUp() }
        let module = try await makeModuleWithReminders()
        fake.state.withLock { $0.fails = true }
        module.complete(module.reminders[0])
        try await waitUntil { module.completing.isEmpty }
        #expect(module.reminders.count == 2)
        #expect(module.reminderMessage?.contains("보고서") == true)
    }

    @Test func stopDropsReminders() async throws {
        defer { cleanUp() }
        let module = try await makeModuleWithReminders()
        module.stop()
        #expect(module.reminders.isEmpty)
        #expect(module.reminderAccess == nil)
    }
}

/// 추가와 저장 버튼은 `NSApp.keyWindow`에서 조합을 확정하므로 패널이 키 창이어야 한다. 그래서 `PanelTests`와 함께 하나씩 실행한다.
extension PanelTests {
    struct TaskKeyTests {
        let tasks = TasksModuleTests()

        /// 한글을 조합하는 중에 추가나 저장 버튼을 눌러도 마지막 글자가 빠지지 않는다.
        @Test(arguments: [false, true])
        func submitButtonKeepsTheComposingSyllable(edits: Bool) async throws {
            defer { tasks.cleanUp() }
            let module = tasks.makeModule()
            module.start()
            if edits {
                let entry = TaskEntry(title: "우유")
                module.commit(entry, in: .checklist)
                module.editing = entry
            }
            let panel = NotchPanel()
            panel.acceptsKey = true
            panel.setFrame(CGRect(x: -9000, y: -9000, width: 668, height: 274), display: false)
            panel.contentView = NSHostingView(rootView: module.expandedView)
            panel.orderFrontRegardless()
            panel.makeKey()
            defer { panel.close() }
            // 왼쪽 체크리스트 카드의 입력 칸. 위가 추가, 아래가 수정이다.
            var fields: [NSTextField] {
                panel.contentView!.textFields.filter { $0.convert($0.bounds, to: nil).minX < 300 }
                    .sorted { $0.convert($0.bounds, to: nil).minY > $1.convert($1.bounds, to: nil).minY }
            }
            // 다른 테스트와 함께 돌면 화면이 늦게 그려질 수 있다.
            try await waitUntil { fields.count == (edits ? 2 : 1) }
            let field = try #require(edits ? fields.last : fields.first)
            #expect(fields.count == (edits ? 2 : 1))
            #expect(panel.makeFirstResponder(field))
            let editor = try #require(panel.firstResponder as? NSTextView)
            let none = NSRange(location: NSNotFound, length: 0)
            editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
            editor.insertText("안", replacementRange: none)
            editor.setMarkedText("녕", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
            try await Task.sleep(for: .milliseconds(100))
            #expect(editor.hasMarkedText())

            // 버튼은 입력 칸 안쪽 여백과 간격 다음에 있다.
            let frame = field.convert(field.bounds, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(try #require(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: frame.maxX + 10 + 6 + 14, y: frame.midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            try await waitUntil { module.data.checklist.first?.title == (edits ? "우유안녕" : "안녕") }
            #expect(module.data.checklist.count == 1)
            try await Task.sleep(for: .milliseconds(100))
            #expect(module.editing == nil)
            #expect(module.drafts[.checklist]?.title ?? "" == "")
        }
    }
}

private extension NSView {
    var textFields: [NSTextField] {
        if let field = self as? NSTextField, field.isEditable { return [field] }
        return subviews.flatMap(\.textFields)
    }
}
