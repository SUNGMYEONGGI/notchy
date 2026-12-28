import SwiftUI
import Testing
@testable import MyNotch

/// 타이머, 일정, 할 일 화면. `galleryFolder`가 있을 때만 그린다.
@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct PlanGallery {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    // MARK: 타이머

    /// 시계를 앞당길 수 있는 타이머. 소리와 시스템 알림은 쓰지 않는다.
    func timer(allowed: Bool = true) -> (TimerModule, (TimeInterval) -> Void) {
        var shift: TimeInterval = 0
        let module = TimerModule(
            notices: NoticeCenter(), directory: directory.appending(path: UUID().uuidString),
            alerts: TimerAlerts(authorize: { allowed }, notify: { _, _ in }, playSound: {}),
            now: { Date() + shift }, uptime: { Date().timeIntervalSince1970 + shift })
        return (module, { shift += $0; module.check() })
    }

    @Test func timerSetup() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (module, _) = timer()
        module.start()
        try await snapshot("timer-presets", [module])
        module.showsPomodoro = true
        try await snapshot("timer-pomodoro", [module])
        try await snapshot("timer-pomodoro-large", [module], size: .large)

        let (finished, skip) = timer(allowed: false)
        finished.start()
        finished.startCountdown(minutes: 1)
        try await waitUntil { finished.notificationsUnavailable }
        skip(60)
        try await snapshot("timer-finished-small", [finished], size: .small)
        finished.showsPomodoro = true
        try await snapshot("timer-pomodoro-small", [finished], size: .small)
    }

    @Test func timerRunning() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (countdown, advance) = timer()
        countdown.start()
        countdown.startCountdown(minutes: 90)
        advance(17 * 60)
        try await snapshot("timer-countdown", [countdown])
        try await snapshot("timer-countdown-large", [countdown], size: .large)

        let (pomodoro, skip) = timer(allowed: false)
        pomodoro.start()
        pomodoro.startPomodoro()
        try await waitUntil { pomodoro.notificationsUnavailable }
        pomodoro.skip()
        pomodoro.skip()
        skip(7 * 60)
        try await snapshot("timer-focus-small", [pomodoro], size: .small)
        pomodoro.pause()
        try await snapshot("timer-paused", [pomodoro])
        pomodoro.resume()
        skip(3600)
        try await snapshot("timer-waiting", [pomodoro])

        // 저장할 자리를 폴더가 막고 있다.
        let blocked = directory.appending(path: "blocked")
        try FileManager.default.createDirectory(at: blocked.appending(path: "timer.json/x"), withIntermediateDirectories: true)
        let failing = TimerModule(
            notices: NoticeCenter(), directory: blocked,
            alerts: TimerAlerts(authorize: { true }, notify: { _, _ in }, playSound: {}))
        failing.start()
        failing.startCountdown(minutes: 1440)
        try await snapshot("timer-storage-small", [failing], size: .small)
    }

    /// 집중 소리. 재생기는 아무것도 하지 않는다.
    @Test func timerAmbient() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        // 영어로 찍은 뒤 다른 화면까지 영어가 되지 않게 한다.
        let language = L10n.language
        defer { L10n.language = language }
        var fail: (() -> Void)?
        func ambientTimer(allowed: Bool = true) -> TimerModule {
            let module = TimerModule(
                notices: NoticeCenter(), directory: directory.appending(path: UUID().uuidString),
                alerts: TimerAlerts(authorize: { allowed }, notify: { _, _ in }, playSound: {}),
                player: AmbientPlayer(
                    play: { _, onFailure in fail = { onFailure(.missingFile) } }, setGain: { _ in }, stop: { _ in }))
            module.start()
            module.ambient.isOn = true
            return module
        }
        let module = ambientTimer()
        try await snapshot("timer-ambient-idle", [module], size: .small)
        module.showsPomodoro = true
        module.startPomodoro()
        try await snapshot("timer-ambient-focus-small", [module], size: .small)
        try await snapshot("timer-ambient-focus", [module])
        module.skip()
        try await snapshot("timer-ambient-break-small", [module], size: .small)
        module.ambient.isOn = false
        module.skip()
        try await snapshot("timer-ambient-off-small", [module], size: .small)
        module.cancel()
        module.startCountdown(minutes: 90)
        try await snapshot("timer-ambient-countdown-off", [module], size: .small)
        module.ambient.isOn = true
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "카페.m4a")
        try Data([1]).write(to: file)
        module.useAmbientFile(file)
        fail?()
        try await snapshot("timer-ambient-problem-small", [module], size: .small)

        // 안내 줄이 있어 세로로 가장 좁고 제목이 가장 긴 경우.
        let tight = ambientTimer(allowed: false)
        tight.startPomodoro()
        try await waitUntil { tight.notificationsUnavailable }
        tight.ambient.sound = .brown
        try await snapshot("timer-ambient-focus-en", [tight], size: .small, language: .en)
        tight.skip()
        try await snapshot("timer-ambient-tight-en", [tight], size: .small, language: .en)
    }

    // MARK: 일정

    func calendar(_ state: FakeCalendar.State, opens: Bool = true) -> CalendarModule {
        let fake = FakeCalendar()
        fake.state.withLock { $0 = state }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "Asia/Seoul")!
        // 2027-01-04 10:14 KST.
        let module = CalendarModule(
            notices: NoticeCenter(), source: fake.source, defaults: MemoryDefaults(), notificationCenters: [],
            now: { Date(timeIntervalSince1970: 1_799_025_240) }, calendar: { [gregorian] in gregorian }, open: { _ in opens })
        module.start()
        return module
    }

    func event(
        _ title: String, _ hour: Double, _ length: Double = 1, color: Color = .blue, place: String? = nil,
        link: Bool = false, allDay: Bool = false
    ) -> CalendarEvent {
        // 2027-01-04 0시 KST부터 센 시간.
        let start = Date(timeIntervalSince1970: 1_798_988_400 + hour * 3600)
        return CalendarEvent(
            id: "\(title)\(hour)", calendarID: "work", title: title, place: place, start: start, end: start + length * 3600,
            isAllDay: allDay, color: color, meetingURL: link ? URL(string: "https://zoom.us/j/1") : nil)
    }

    @Test func calendarStates() async throws {
        var busy = FakeCalendar.State()
        busy.events = [
            event("학회 출장", 0, 48, color: .orange, allDay: true),
            event("디자인 검토 주간 회의", 10, color: .blue, place: "본관 3층 대회의실", link: true),
            // 시간 막대에만 남는 끝난 일정과, 겹쳐서 두 줄이 되는 일정.
            event("아침 세미나", 8.5, color: .mint),
            event("팀 질의응답", 10.5, color: .teal),
            event("지도교수님 면담 및 2학기 연구 계획 발표 자료 점검", 11.5, 0.5, color: .green, place: "별관 412호", link: true),
            event("점심 약속", 12.5, color: .pink),
            event("보고서 마감", 18, 0, color: .blue),
            event("팀 스프린트 계획", 34, color: .purple, link: true),
            event("설 연휴", 72, 24, color: .red, allDay: true),
        ]
        try await snapshot("calendar", [calendar(busy)])
        try await snapshot("calendar-large", [calendar(busy)], size: .large)
        let failing = calendar(busy, opens: false)
        // 다시 열면 문제 안내가 지워지므로 펼친 뒤에 실패시킨다.
        Task { try? await Task.sleep(for: .milliseconds(150)); failing.join(busy.events[1]) }
        try await snapshot("calendar-problem-small", [failing], size: .small)

        var finished = FakeCalendar.State()
        finished.events = [event("아침 세미나", 8, 1.5, color: .mint)]
        try await snapshot("calendar-finished-small", [calendar(finished)], size: .small)

        var allDay = FakeCalendar.State()
        allDay.events = [event("휴가", 0, 72, color: .orange, allDay: true), event("창립 기념일", 0, 24, color: .green, allDay: true)]
        try await snapshot("calendar-allday-small", [calendar(allDay)], size: .small)

        try await snapshot("calendar-empty", [calendar(.init())])
        var none = FakeCalendar.State()
        none.calendars = []
        try await snapshot("calendar-none", [calendar(none)])
        var undecided = FakeCalendar.State()
        (undecided.access, undecided.answer) = (.notDetermined, nil)
        try await snapshot("calendar-undecided-small", [calendar(undecided)], size: .small)
        for (name, access) in [("denied", EventAccess.denied), ("writeonly", .writeOnly)] {
            var state = FakeCalendar.State()
            state.access = access
            try await snapshot("calendar-\(name)-small", [calendar(state)], size: .small)
        }
    }

    // MARK: 할 일

    func tasks(_ fake: FakeReminders? = nil) -> TasksModule {
        let defaults = MemoryDefaults()
        if fake != nil {
            defaults.set(true, forKey: "tasks.reminders")
            defaults.set(["shopping"], forKey: "tasks.reminderLists")
        }
        return TasksModule(
            directory: directory.appending(path: UUID().uuidString), source: (fake ?? FakeReminders()).source, defaults: defaults,
            notificationCenters: [], now: { Date(timeIntervalSince1970: 1_799_020_800) },
            timeZone: { TimeZone(identifier: "Asia/Seoul")! }, open: { _ in true })
    }

    func fill(_ module: TasksModule) {
        module.start()
        func day(_ day: Int, _ month: Int = 1) -> CalendarDay { CalendarDay(year: 2027, month: month, day: day) }
        for entry in [
            TaskEntry(title: "세탁소 들르기", completedAt: Date()), TaskEntry(title: "회의록 정리해서 공유하기", due: day(8)),
            TaskEntry(title: "도서관 책 반납", due: day(2)), TaskEntry(title: "실험 참가자에게 보낼 안내 메일 초안 쓰고 교수님께 검토 받기"),
        ] { module.commit(entry, in: .checklist) }
        for entry in [
            TaskEntry(title: "CHI 논문 카메라레디 제출", project: "연구", due: day(4)),
            TaskEntry(title: "장학금 신청서", project: "학교 행정", due: day(2)),
            TaskEntry(title: "졸업 논문 1차 심사본과 발표 자료 제출", project: "하반기 연구 과제 최종 정리", due: day(12)),
            TaskEntry(title: "여권 갱신", due: day(3, 3)),
        ] { module.commit(entry, in: .deadlines) }
    }

    @Test func tasksStates() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let empty = tasks()
        empty.start()
        try await snapshot("tasks-empty-small", [empty], size: .small)

        let full = tasks(FakeReminders())
        fill(full)
        try await waitUntil { !full.reminders.isEmpty }
        try await snapshot("tasks", [full])
        try await snapshot("tasks-small", [full], size: .small)
        full.drafts[.checklist] = TaskEntry(title: "우산 사기", due: full.today)
        full.editing = full.active(in: .deadlines)[1]
        try await snapshot("tasks-editing", [full])

        let denied = FakeReminders()
        denied.state.withLock { $0.access = .denied }
        let problem = tasks(denied)
        fill(problem)
        try await snapshot("tasks-denied-small", [problem], size: .small)
    }

    // MARK: 홈 카드

    /// 홈이 줄 수 있는 세 가지 크기를 나란히 그린다. 제목 줄 자리는 비워 둔다.
    private func homeCards(_ name: String, _ id: String, _ card: AnyView?) async throws {
        let card = try #require(card)
        let sizes = [CGSize(width: 176, height: 56), CGSize(width: 196, height: 88), CGSize(width: 196, height: 230)]
        let view = NSHostingView(rootView: HStack(alignment: .top, spacing: 10) {
            ForEach(sizes, id: \.height) { card.frame(width: $0.width, height: $0.height).padding(12).card() }
        }
        .padding(16)
        .background(Theme.floor)
        .foregroundStyle(.white)
        .tint(Theme.hue(id))
        .environment(\.colorScheme, .dark))
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(view.frame.width * 2), pixelsHigh: Int(view.frame.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = view.frame.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let folder = try #require(galleryFolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appending(path: "home-\(name).png"))
    }

    @Test func home() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (idle, advance) = timer()
        idle.start()
        idle.startCountdown(minutes: 1)
        advance(60)
        try await homeCards("timer-idle", "timer", idle.homeCard)
        idle.startCountdown(minutes: 90)
        advance(17 * 60)
        try await homeCards("timer-running", "timer", idle.homeCard)
        idle.startPomodoro()
        idle.pause()
        try await homeCards("timer-paused", "timer", idle.homeCard)

        var current = FakeCalendar.State()
        current.events = [
            event("디자인 검토 주간 회의", 10, link: true), event("지도교수님 면담 및 연구 계획 점검", 11.5, color: .green),
            event("설 준비", 14, color: .pink), event("팀 스프린트 계획", 34, color: .purple), event("설 연휴", 72, 24, color: .red, allDay: true),
        ]
        var next = current
        next.events = [event("지도교수님 면담 및 연구 계획 점검", 11.5, color: .green, place: "별관 412호", link: true), event("팀 스프린트 계획", 34)]
        var done = current
        done.events = Array(current.events.suffix(2))
        var undecided = current
        undecided.access = .notDetermined
        for (name, state) in [("current", current), ("next", next), ("done", done), ("empty", .init()), ("undecided", undecided)] {
            let module = calendar(state)
            module.willShowHomeCard()
            try await waitUntil { module.access != nil }
            try await homeCards("calendar-\(name)", "calendar", module.homeCard)
            module.stop()
        }

        let full = tasks(FakeReminders())
        fill(full)
        try await waitUntil { !full.reminders.isEmpty }
        try await homeCards("tasks", "tasks", full.homeCard)
        try await homeCards("tasks-empty", "tasks", tasks().homeCard)
    }
}
