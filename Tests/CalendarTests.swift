import AppKit
import EventKit
import Synchronization
import Testing
@testable import MyNotch

/// 디스크에 쓰지 않는 설정. suite를 지워도 cfprefsd가 빈 plist를 남기므로 값을 메모리에만 둔다.
/// 재정의하지 않은 메서드가 불려도 실제 앱 설정에 닿지 않도록 고유한 suite로 만든다.
nonisolated final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    convenience init() { self.init(suiteName: "MyNotch-memory-\(UUID().uuidString)")! }

    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
    override func set(_ value: Double, forKey key: String) { values[key] = value }
    override func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
}

/// 실제 캘린더 대신 응답한다.
nonisolated final class FakeCalendar: Sendable {
    struct State {
        var access = EventAccess.granted
        /// 권한 요청에 대한 사용자의 답. `nil`이면 요청이 실패한다.
        var answer: EventAccess? = .granted
        var requests = 0
        var fetches: [DateInterval] = []
        var events: [CalendarEvent] = []
        var calendars = [CalendarInfo(id: "work", title: "업무"), CalendarInfo(id: "home", title: "개인")]
    }

    let state = Mutex(State())
    var requests: Int { state.withLock { $0.requests } }
    var fetches: [DateInterval] { state.withLock { $0.fetches } }

    var source: CalendarSource {
        CalendarSource(
            access: { self.state.withLock { $0.access } },
            requestAccess: {
                try self.state.withLock {
                    $0.requests += 1
                    guard let answer = $0.answer else { throw CancellationError() }
                    $0.access = answer
                }
            },
            fetch: { interval in
                self.state.withLock {
                    $0.fetches.append(interval)
                    return CalendarSnapshot(calendars: $0.calendars, events: $0.events)
                }
            })
    }
}

/// 실제 알림 센터 대신 응답한다.
final class FakeNotifications {
    var allowed: Bool? = true
    /// 권한을 물었을 때 사용자의 답.
    var answer = true
    var asked = 0
    var sent: [String] = []

    var client: SystemNotifications {
        SystemNotifications(
            isAllowed: { self.allowed },
            authorize: {
                self.asked += 1
                self.allowed = self.allowed ?? self.answer
                return self.allowed!
            },
            notify: { id, title, body in
                guard self.allowed == true else { throw CancellationError() }
                self.sent.append("\(id)|\(title)|\(body)")
            })
    }
}

/// 시스템 알림에 담겨 오는 앱.
private nonisolated final class FakeApp: NSRunningApplication, @unchecked Sendable {
    private let id: String
    init(_ id: String) { self.id = id }
    override var bundleIdentifier: String? { id }
}

struct MeetingLinkTests {
    @Test(arguments: [
        "https://us02web.zoom.us/j/123?pwd=a.1", "https://ZOOM.us/my/me", "https://meet.google.com/abc-defg-hij",
        "https://teams.microsoft.com/l/meetup-join/19%3ameeting_a%40thread.v2/0?context=%7b%22Tid%22%3a%221%22%7d",
        "https://teams.live.com/meet/123", "https://acme.webex.com/acme/j.php?MTID=m1", "https://acme.webex.com/meet/me",
        "https://facetime.apple.com/join#v=1",
    ])
    func findsServices(link: String) {
        #expect(MeetingLink.find(url: URL(string: link), texts: [])?.absoluteString == link)
        #expect(MeetingLink.find(url: nil, texts: [nil, "참여: <\(link)>\n감사합니다"])?.absoluteString == link)
    }

    @Test(arguments: [
        "https://zoom.us.evil.com/j/1", "https://evilzoom.us/j/1", "https://evil-zoom.us/j/1", "https://zооm.us/j/1",
        "https://zoom.us@evil.com/j/1", "https://evil.com@zoom.us/j/1", #"https://zoom.us\@evil.com/j/1"#,
        "https://evil.com/https://zoom.us/j/1", "https://evil.com/?next=https://zoom.us/j/1",
        "https://zoom.us가.evil.com/j/1", "https://sub.meet.google.com/abc", "https://meet.google.com.evil.com/abc",
        "http://zoom.us/j/1", "https://zoom.us:8443/j/1", "zoommtg://zoom.us/join?confno=1",
        // 같은 서비스지만 회의 주소가 아닌 것.
        "https://support.zoom.us/hc/articles/1", "https://zoom.us/", "https://meet.google.com/",
        "https://teams.microsoft.com/meetingOptions/?id=1", "https://help.webex.com/article",
        // 풀어 낸 주소도 같은 검사를 거친다.
        "https://www.google.com/url?q=https://zoom.us.evil.com/j/1", "https://www.google.com.evil.com/url?q=https://zoom.us/j/1",
    ])
    func rejectsLookAlikes(link: String) {
        #expect(MeetingLink.find(url: URL(string: link), texts: ["참여 \(link) 끝"]) == nil)
    }

    @Test(arguments: [
        ("회의(https://zoom.us/j/1?pwd=a).", "https://zoom.us/j/1?pwd=a"),
        ("링크:https://zoom.us/j/123에서 만나요", "https://zoom.us/j/123"),
        ("meet.google.com/abc-defg-hij", "https://meet.google.com/abc-defg-hij"),
        (#"<a href="https://zoom.us/j/1?a=1&amp;pwd=b">참여</a>"#, "https://zoom.us/j/1?a=1&pwd=b"),
        ("https://www.google.com/url?q=https%3A%2F%2Fzoom.us%2Fj%2F1%3Fpwd%3Da&sa=D&source=calendar", "https://zoom.us/j/1?pwd=a"),
        ("https://nam02.safelinks.protection.outlook.com/?url=https%3A%2F%2Fteams.live.com%2Fmeet%2F1&data=05", "https://teams.live.com/meet/1"),
        ("문서 https://example.com/doc 회의 https://zoom.us/j/2 도움말 https://support.zoom.us/hc", "https://zoom.us/j/2"),
    ])
    func findsInText(text: String, expected: String) {
        #expect(MeetingLink.find(url: nil, texts: [text])?.absoluteString == expected)
    }

    @Test func placeLeavesOutLinks() {
        #expect(MeetingLink.place("본관 3층\nhttps://zoom.us/j/1") == "본관 3층")
        #expect(MeetingLink.place("https://zoom.us/j/1") == nil)
        #expect(MeetingLink.place(" ") == nil)
        #expect(MeetingLink.place(nil) == nil)
    }

    @Test func prefersURLThenLocationThenNotes() {
        let texts = ["https://zoom.us/j/2", "https://zoom.us/j/3"]
        #expect(MeetingLink.find(url: URL(string: "https://zoom.us/j/1"), texts: texts)?.path() == "/j/1")
        #expect(MeetingLink.find(url: URL(string: "https://example.com"), texts: texts)?.path() == "/j/2")
    }
}

struct CalendarModuleTests {
    let fake = FakeCalendar()
    let clock = TestClock()
    let notices = NoticeCenter()
    let notifications = FakeNotifications()
    let system = NotificationCenter()
    let defaults = MemoryDefaults()
    let zone = TimeZone(identifier: "Asia/Seoul")!
    /// 2027-01-04 09:00 KST.
    let morning = Date(timeIntervalSince1970: 1_799_020_800)

    init() { clock.now = morning }

    var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    func makeModule(open: @escaping (URL) -> Bool = { _ in true }) -> CalendarModule {
        CalendarModule(
            notices: notices, notifications: notifications.client, source: fake.source, defaults: defaults, notificationCenters: [system],
            now: { [clock] in clock.now }, calendar: { [gregorian] in gregorian }, open: open)
    }

    func event(_ id: String, at minutes: Double, length: Double = 30, calendar: String = "work", allDay: Bool = false) -> CalendarEvent {
        let start = morning.addingTimeInterval(minutes * 60)
        return CalendarEvent(
            id: id, calendarID: calendar, title: id, start: start, end: start.addingTimeInterval(length * 60), isAllDay: allDay)
    }

    func setEvents(_ events: CalendarEvent...) { fake.state.withLock { $0.events = events } }

    /// 시각을 옮기고, 시스템 알림이 온 것처럼 다시 읽게 한다.
    func advance(minutes: Double, _ name: Notification.Name = NSWorkspace.didWakeNotification) async throws {
        clock.now += minutes * 60
        let count = fake.fetches.count
        system.post(name: name, object: nil)
        try await waitUntil { fake.fetches.count > count }
        try await Task.sleep(for: .milliseconds(20))
    }

    @Test(arguments: [
        (EKAuthorizationStatus.notDetermined, EventAccess.notDetermined), (.fullAccess, .granted),
        (.denied, .denied), (.restricted, .restricted), (.writeOnly, .writeOnly),
    ])
    func accessMapping(status: EKAuthorizationStatus, expected: EventAccess) {
        #expect(EventAccess(status) == expected)
    }

    @Test func asksOnlyWhenOpened() async throws {
        fake.state.withLock { $0.access = .notDetermined }
        let module = makeModule()
        defer { module.stop() }
        module.start()
        try await waitUntil { module.access == .notDetermined }
        system.post(name: .EKEventStoreChanged, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        module.willShowHomeCard()
        try await Task.sleep(for: .milliseconds(50))
        #expect(fake.requests == 0)
        #expect(fake.fetches.isEmpty)

        module.didOpen()
        try await waitUntil { module.access == .granted && !module.calendars.isEmpty }
        #expect(fake.requests == 1)
    }

    @Test(arguments: [EventAccess.denied, .restricted, .writeOnly])
    func refusedAccessNeverAsksOrReads(access: EventAccess) async throws {
        fake.state.withLock { $0.access = access }
        let module = makeModule()
        defer { module.stop() }
        module.start()
        module.didOpen()
        try await waitUntil { module.access == access }
        #expect(fake.requests == 0)
        #expect(fake.fetches.isEmpty)
    }

    @Test func failedRequestIsVisible() async throws {
        fake.state.withLock { ($0.access, $0.answer) = (.notDetermined, nil) }
        let module = makeModule()
        defer { module.stop() }
        module.start()
        module.didOpen()
        try await waitUntil { module.problem != nil && module.access == .notDetermined }
    }

    @Test func revokedAccessClearsEvents() async throws {
        setEvents(event("회의", at: 5))
        let module = makeModule()
        defer { module.stop() }
        module.start()
        try await waitUntil { module.compact != nil }
        fake.state.withLock { $0.access = .denied }
        system.post(name: .EKEventStoreChanged, object: nil)
        try await waitUntil { module.access == .denied }
        #expect(module.compact == nil)
        #expect(module.upcoming.isEmpty)
    }

    @Test func compactAppearsWithinLeadTimeAndLeavesAtStart() async throws {
        setEvents(event("종일", at: 5, allDay: true), event("회의", at: 20), event("다음", at: 25))
        let module = makeModule()
        defer { module.stop() }
        module.start()
        try await waitUntil { module.access == .granted }
        #expect(module.compact == nil)
        #expect(notices.current == nil)

        try await advance(minutes: 10)
        #expect(module.compact?.text == "09:20 회의")
        #expect(notices.current?.text == "10분 후 회의")
        try await advance(minutes: 10)
        #expect(module.compact?.text == "09:25 다음")
        try await advance(minutes: 5)
        #expect(module.compact == nil)
    }

    @Test func noticeIsPostedOnceEvenAfterRestart() async throws {
        setEvents(event("회의", at: 8), event("면담", at: 8))
        let module = makeModule()
        module.start()
        try await waitUntil { notices.current != nil }
        #expect(notices.current?.text == "8분 후 면담 외 1건" || notices.current?.text == "8분 후 회의 외 1건")

        notices.cancel(id: "calendar")
        try await advance(minutes: 1, .EKEventStoreChanged)
        module.leadMinutes = 30
        #expect(notices.current == nil)

        module.stop()
        let restarted = makeModule()
        defer { restarted.stop() }
        restarted.start()
        try await waitUntil { restarted.compact != nil }
        #expect(notices.current == nil)

        // 시작 시각이 바뀐 일정은 다시 알린다.
        setEvents(event("회의|2", at: 9))
        try await advance(minutes: 1, .EKEventStoreChanged)
        #expect(notices.current?.text == "7분 후 회의|2")
    }

    // MARK: 시스템 알림

    /// 노치가 보이지 않아도 닿도록 함께 보낸다. 일정이 겹쳐도 하나로 묶어 한 번만 보낸다.
    @Test func systemNotificationGoesOutOnceWithTheNotice() async throws {
        setEvents(event("회의", at: 8), event("면담", at: 8))
        let module = makeModule()
        module.start()
        try await waitUntil { !notifications.sent.isEmpty }
        let text = try #require(notices.current?.text)
        #expect(notifications.sent == ["calendar|\(text)|09:08 시작"])

        try await advance(minutes: 1, .EKEventStoreChanged)
        module.stop()
        let restarted = makeModule()
        defer { restarted.stop() }
        restarted.start()
        try await waitUntil { restarted.compact != nil }
        try await Task.sleep(for: .milliseconds(20))
        #expect(notifications.sent.count == 1)
        #expect(notifications.asked == 0, "켜거나 알리는 것만으로는 묻지 않음")
    }

    @Test func asksForNotificationsOnlyAfterTheUserOpensTheTab() async throws {
        fake.state.withLock { $0.access = .notDetermined }
        notifications.allowed = nil
        let module = makeModule()
        defer { module.stop() }
        module.start()
        module.willShowHomeCard()
        try await waitUntil { module.access == .notDetermined }
        try await Task.sleep(for: .milliseconds(50))
        #expect(notifications.asked == 0)

        module.didOpen()
        try await waitUntil { module.access == .granted && module.notificationsAllowed == true }
        #expect(notifications.asked == 1)
        // 캘린더를 이미 허용한 사용자에게는 탭을 열 때 바로 묻는다.
        module.didOpen()
        try await waitUntil { notifications.asked == 2 }
    }

    @Test func doesNotAskForNotificationsWithoutCalendarAccess() async throws {
        fake.state.withLock { ($0.access, $0.answer) = (.notDetermined, .denied) }
        let module = makeModule()
        defer { module.stop() }
        module.start()
        module.didOpen()
        try await waitUntil { module.access == .denied }
        try await Task.sleep(for: .milliseconds(50))
        #expect(notifications.asked == 0)
    }

    @Test func changingTheLeadTimeAsksForNotifications() async throws {
        (notifications.allowed, notifications.answer) = (nil, false)
        let module = makeModule()
        defer { module.stop() }
        module.start()
        try await waitUntil { module.access == .granted }
        #expect(notifications.asked == 0)
        module.leadMinutes = 30
        try await waitUntil { module.notificationsAllowed == false }
        #expect(notifications.asked == 1)
    }

    @Test func deniedNotificationsStillShowInTheNotchAndAreReported() async throws {
        notifications.allowed = false
        setEvents(event("회의", at: 5))
        let module = makeModule()
        defer { module.stop() }
        module.start()
        try await waitUntil { module.notificationsAllowed == false }
        #expect(notices.current?.text == "5분 후 회의")
        #expect(notifications.asked == 0)

        notifications.allowed = true
        system.post(name: .EKEventStoreChanged, object: nil)
        try await waitUntil { module.notificationsAllowed == true }
    }

    // MARK: 권한 변경

    /// 시스템 설정에서 권한을 바꾸고 돌아오면 EventKit은 아무 알림도 보내지 않는다.
    @Test(arguments: [
        (NSApplication.didBecomeActiveNotification, nil),
        (NSWorkspace.didDeactivateApplicationNotification, "com.apple.systempreferences"),
        (NSWorkspace.didTerminateApplicationNotification, "com.apple.systempreferences"),
    ])
    func rereadsAccessAfterSystemSettings(name: Notification.Name, app: String?) async throws {
        fake.state.withLock { $0.access = .denied }
        let module = makeModule()
        defer { module.stop() }
        module.start()
        try await waitUntil { module.access == .denied }
        fake.state.withLock { $0.access = .granted }
        // 다른 앱을 오가는 것만으로는 다시 읽지 않는다.
        system.post(
            name: NSWorkspace.didDeactivateApplicationNotification, object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: FakeApp("com.example.editor")])
        try await Task.sleep(for: .milliseconds(50))
        #expect(module.access == .denied)

        system.post(name: name, object: nil, userInfo: app.map { [NSWorkspace.applicationUserInfoKey: FakeApp($0)] })
        try await waitUntil { module.access == .granted }
        #expect(fake.requests == 0)
    }

    /// 노치를 눌러 열면 앱 활성화 알림이 바로 뒤따라와 읽기가 다시 시작된다.
    @Test func openingStillAsksWhenAnotherRefreshInterrupts() async throws {
        fake.state.withLock { $0.access = .notDetermined }
        let module = makeModule()
        defer { module.stop() }
        module.start()
        module.didOpen()
        system.post(name: .EKEventStoreChanged, object: nil)
        try await waitUntil { module.access == .granted }
        #expect(fake.requests == 1)
    }

    @Test func boundaryTimerFiresWithoutNotifications() async throws {
        // 시작 10분 전이 되기 0.1초 전.
        setEvents(event("회의", at: 10 + 0.1 / 60))
        let started = Date()
        let module = CalendarModule(
            notices: notices, notifications: notifications.client, source: fake.source, defaults: defaults, notificationCenters: [system],
            now: { [morning] in morning.addingTimeInterval(Date().timeIntervalSince(started)) })
        defer { module.stop() }
        module.start()
        try await waitUntil { module.compact != nil }
        #expect(notices.current?.text == "10분 후 회의")
        #expect(fake.fetches.count == 1)
    }

    @Test func groupsByDayAndHidesCalendars() async throws {
        setEvents(
            event("끝남", at: -60), event("진행 중", at: -10), event("휴가", at: -24 * 60, length: 48 * 60, allDay: true),
            event("개인", at: 60, calendar: "home"), event("내일", at: 24 * 60))
        let module = makeModule()
        module.start()
        try await waitUntil { module.access == .granted }
        #expect(module.days.map { $0.events.map(\.title) } == [["휴가", "진행 중", "개인"], ["내일"]])

        module.setCalendar("home", visible: false)
        #expect(!module.upcoming.contains { $0.title == "개인" })
        let restarted = makeModule()
        defer { restarted.stop() }
        #expect(restarted.hiddenCalendars == ["home"])
    }

    /// 이틀 이상 걸친 일정은 날마다 나오고, 자정에 끝난 일정은 다음 날에 나오지 않는다.
    @Test func dayStripCoversEveryDayAnEventTouches() async throws {
        setEvents(
            event("끝남", at: -60), event("휴가", at: -9 * 60, length: 48 * 60, allDay: true),
            event("자정까지", at: 14 * 60, length: 60), event("모레", at: 48 * 60, length: 0))
        let module = makeModule()
        defer { module.stop() }
        module.start()
        try await waitUntil { module.access == .granted }
        #expect(module.dayStrip.map { $0.events.map(\.title) } == [["휴가", "자정까지"], ["휴가"], ["모레"], []])
    }

    @Test func spans() {
        #expect([0, 60, 61, 3600, 4800, 86_400, 97_200].map(CalendarModule.span)
            == ["1분", "1분", "2분", "1시간", "1시간 20분", "1일", "1일 3시간"])
    }

    @Test func dayChangeMovesTheWindow() async throws {
        let module = makeModule()
        defer { module.stop() }
        module.start()
        try await waitUntil { fake.fetches.count == 1 }
        // 1월 4일 0시부터 4일 동안, 8일 0시까지. 오늘 끝난 일정도 읽는다.
        let start = morning.addingTimeInterval(-9 * 3600)
        #expect(fake.fetches[0] == DateInterval(start: start, duration: 4 * 86_400))
        try await advance(minutes: 15 * 60, .NSCalendarDayChanged)
        #expect(fake.fetches.last == DateInterval(start: start.addingTimeInterval(86_400), duration: 4 * 86_400))
    }

    // MARK: 오늘 타임라인

    @Test func todayKeepsFinishedEventsWithoutAnnouncingThem() async throws {
        setEvents(
            event("끝남", at: -60), event("방금 끝남", at: -30), event("회의", at: 60), event("개인", at: 90, calendar: "home"),
            event("휴가", at: -9 * 60, length: 24 * 60, allDay: true),
            event("어제 자정까지", at: -10 * 60, length: 60), event("자정을 넘김", at: -10 * 60, length: 120),
            event("오늘 0시", at: -9 * 60, length: 0), event("내일 0시", at: 15 * 60, length: 0))
        let module = makeModule()
        defer { module.stop() }
        module.start()
        try await waitUntil { module.access == .granted }
        module.setCalendar("home", visible: false)
        #expect(module.today.map(\.title) == ["자정을 넘김", "오늘 0시", "끝남", "방금 끝남", "회의"])
        #expect(module.upcoming.map(\.title) == ["휴가", "회의", "내일 0시"])
        #expect(module.days.map { $0.events.map(\.title) } == [["휴가", "회의"], ["내일 0시"]])
        try await Task.sleep(for: .milliseconds(20))
        #expect(module.compact == nil)
        #expect(notices.current == nil)
        #expect(notifications.sent.isEmpty)
    }

    /// `minutes`는 09:00부터 센 지금 시각.
    func timeline(_ events: CalendarEvent..., now minutes: Double = 0) -> DayTimeline {
        DayTimeline(events, now: morning.addingTimeInterval(minutes * 60), calendar: gregorian)
    }

    /// 막대의 처음과 끝. 오늘 0시부터 센 시간.
    func hours(_ timeline: DayTimeline) -> [Double] {
        [timeline.range.start, timeline.range.end].map { $0.timeIntervalSince(morning) / 3600 + 9 }
    }

    @Test func timelineRangeWidensToWholeHours() {
        #expect(hours(timeline(event("회의", at: 60))) == [8, 20])
        #expect(hours(timeline(event("06:30", at: -150))) == [6, 20])
        #expect(hours(timeline(event("20:30", at: 11.5 * 60))) == [8, 21])
        #expect(hours(timeline(event("어제부터 00:30까지", at: -10 * 60, length: 90))) == [0, 20])
        #expect(hours(timeline(event("회의", at: 60), now: -220)) == [5, 20], "05:20")
        #expect(hours(timeline(event("회의", at: 60), now: 11 * 60)) == [8, 20], "20:00")
        #expect(hours(timeline(event("회의", at: 60), now: 11 * 60 + 1)) == [8, 21], "20:01")

        let late = event("23:00부터 01:00까지", at: 14 * 60, length: 120)
        #expect(hours(timeline(late)) == [8, 24])
        #expect(timeline(late).fraction(late.end) == 1)
    }

    @Test func timelineLanes() {
        func lanes(_ timeline: DayTimeline) -> [Int] { timeline.blocks.map(\.lane) }
        let touching = timeline(event("가", at: 0), event("나", at: 30), event("다", at: 60))
        #expect(lanes(touching) == [0, 0, 0])
        #expect(touching.laneCount == 1)

        let overlapping = timeline(event("가", at: 0), event("나", at: 10), event("다", at: 30))
        #expect(lanes(overlapping) == [0, 1, 0])
        #expect(overlapping.laneCount == 2)

        let crowded = timeline(
            event("가", at: 0), event("나", at: 5), event("다", at: 10), event("라", at: 15), event("마", at: 20), event("바", at: 30))
        #expect(lanes(crowded) == [0, 1, 2, 2, 2, 0])
        #expect(crowded.laneCount == 3)

        #expect(lanes(timeline(event("마감", at: 0, length: 0), event("회의", at: 0))) == [0, 1], "길이가 0인 일정을 덮지 않음")
    }

    @Test func timelineKeepsShortEventsInsideTheTrack() {
        let deadline = event("20:00 마감", at: 11 * 60, length: 0)
        let frame = timeline(deadline).frame(deadline, in: 400)
        #expect(frame.x == 397)
        #expect(frame.width == 3)
    }

    /// 2027-03-14 뉴욕은 2시가 없어 23시간이다.
    @Test func timelineOnADaylightSavingDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        func date(_ hour: Int, day: Int = 14) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: day, hour: hour)))
        }
        let noon = try date(12), daytime = DateInterval(start: try date(8), end: try date(20))
        #expect(DayTimeline([], now: noon, calendar: calendar).range == daytime)

        let long = CalendarEvent(id: "a", calendarID: "work", title: "종일 근무", start: try date(0), end: try date(0, day: 15))
        let full = DayTimeline([long], now: noon, calendar: calendar)
        #expect(full.range.duration == 23 * 3600)
        #expect(full.fraction(noon) == 11.0 / 23)
        // 0시와 3시는 두 시간 차이라 3시를 적지 않는다.
        #expect(full.marks.map { calendar.component(.hour, from: $0) } == [0, 6, 9, 12, 15, 18, 21, 0])
    }

    @Test func stopIgnoresNotificationsAndClears() async throws {
        setEvents(event("회의", at: 5))
        let module = makeModule()
        defer { module.stop() }
        module.start()
        try await waitUntil { module.compact != nil }
        module.stop()
        #expect(module.compact == nil)
        #expect(notices.current == nil)
        let count = fake.fetches.count
        system.post(name: .EKEventStoreChanged, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fake.fetches.count == count)
    }

    @Test func joinOpensTheLinkAndReportsFailure() {
        var opened: [URL] = []
        let module = makeModule { opened.append($0); return false }
        defer { module.stop() }
        var meeting = event("회의", at: 5)
        module.join(meeting)
        #expect(opened.isEmpty)
        meeting.meetingURL = URL(string: "https://zoom.us/j/1")
        module.join(meeting)
        #expect(opened == [meeting.meetingURL])
        #expect(module.problem != nil)
        module.openPrivacySettings()
        #expect(opened.last?.query() == "Privacy_Calendars")
    }
}
