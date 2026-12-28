import AppKit
import SwiftUI

nonisolated struct CalendarInfo: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var account = ""
    var color = Color.gray
}

nonisolated struct CalendarEvent: Equatable, Identifiable, Sendable {
    var id: String
    var calendarID: String
    var title: String
    var place: String?
    var start: Date
    var end: Date
    var isAllDay = false
    var color = Color.gray
    var meetingURL: URL?
}

nonisolated struct CalendarSnapshot: Sendable {
    var calendars: [CalendarInfo] = []
    var events: [CalendarEvent] = []
}

/// EventKit에서 읽는 부분. 일정을 만들거나 바꾸는 동작은 두지 않는다.
nonisolated struct CalendarSource: Sendable {
    let access: @Sendable () async -> EventAccess
    let requestAccess: @Sendable () async throws -> Void
    let fetch: @Sendable (DateInterval) async -> CalendarSnapshot

    static let live = {
        let store = EventKitStore(.event)
        return CalendarSource(
            access: { await store.access() },
            requestAccess: { try await store.requestAccess() },
            fetch: { await store.calendar(in: $0) })
    }()
}

@Observable
final class CalendarModule: NotchModule {
    let id = "calendar"
    var title: String { L10n.tr("일정") }
    let symbol = "calendar"

    static let leadChoices = [5, 10, 15, 30, 60]
    /// 오늘을 포함해 보여 줄 날 수.
    static let visibleDays = 4

    /// 아직 확인하지 않았으면 `nil`.
    private(set) var access: EventAccess?
    private(set) var calendars: [CalendarInfo] = []
    private(set) var problem: String?
    /// 시스템 알림을 보낼 수 있는지. 아직 묻지 않았거나 확인하지 않았으면 `nil`.
    private(set) var notificationsAllowed: Bool?
    private(set) var isRunning = false
    private(set) var hiddenCalendars: Set<String>
    var leadMinutes: Int {
        didSet {
            defaults.set(leadMinutes, forKey: "calendar.leadMinutes")
            update()
            requestNotifications()
        }
    }

    private var events: [CalendarEvent] = []
    /// 화면은 이 시각을 기준으로 그린다. 다음 경계가 올 때만 바뀐다.
    private(set) var now: Date

    @ObservationIgnored let calendar: () -> Calendar
    @ObservationIgnored private let source: CalendarSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let notifications: SystemNotifications
    @ObservationIgnored let clock: () -> Date
    @ObservationIgnored private let open: (URL) -> Bool
    @ObservationIgnored private let changes: PlanChanges
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var boundaryTask: Task<Void, Never>?
    @ObservationIgnored private var isRequesting = false
    /// 사용자가 탭을 열었다. 읽기가 다시 시작돼도 잊지 않도록 따로 둔다.
    @ObservationIgnored private var asksAfterRefresh = false

    init(
        notices: NoticeCenter,
        notifications: SystemNotifications = .live,
        source: CalendarSource = .live,
        defaults: UserDefaults = .standard,
        notificationCenters: [NotificationCenter] = PlanChanges.systemCenters,
        now: @escaping () -> Date = Date.init,
        calendar: @escaping () -> Calendar = { .current },
        open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        self.notices = notices
        self.notifications = notifications
        self.source = source
        self.defaults = defaults
        self.clock = now
        self.calendar = calendar
        self.open = open
        self.now = now()
        changes = PlanChanges(centers: notificationCenters)
        let lead = defaults.integer(forKey: "calendar.leadMinutes")
        leadMinutes = Self.leadChoices.contains(lead) ? lead : 10
        hiddenCalendars = Set(defaults.stringArray(forKey: "calendar.hidden") ?? [])
    }

    var expandedView: AnyView { AnyView(CalendarView(module: self)) }
    var homeCard: AnyView? { AnyView(CalendarHomeCard(module: self)) }
    var settingsView: AnyView? { AnyView(CalendarSettings(module: self)) }

    var compact: CompactContent? {
        dueSoon.first.map { CompactContent(symbol: symbol, text: "\(timeText($0.start)) \($0.title)") }
    }

    // MARK: 생명주기

    func start() {
        guard !isRunning else { return }
        isRunning = true
        changes.start { [weak self] in self?.refresh() }
        refresh()
    }

    func stop() {
        isRunning = false
        changes.stop()
        refreshTask?.cancel()
        boundaryTask?.cancel()
        notices.cancel(id: id)
        access = nil
        calendars = []
        events = []
        problem = nil
        notificationsAllowed = nil
        asksAfterRefresh = false
    }

    func didOpen() {
        problem = nil
        refresh(askIfNeeded: true)
    }

    /// 홈에서는 권한을 묻지 않는다.
    func willShowHomeCard() {
        problem = nil
        refresh()
    }

    // MARK: 읽기

    /// `askIfNeeded`는 사용자가 노치를 열었을 때만 `true`로 한다.
    private func refresh(askIfNeeded: Bool = false) {
        guard isRunning else { return }
        if askIfNeeded { asksAfterRefresh = true }
        refreshTask?.cancel()
        refreshTask = Task { [source, notifications] in
            let access = await source.access()
            guard !Task.isCancelled else { return }
            // 오늘 이미 끝난 일정도 시간 막대에 남도록 0시부터 읽는다.
            let today = calendar().startOfDay(for: clock())
            let end = calendar().date(byAdding: .day, value: Self.visibleDays, to: today)!
            let snapshot = access == .granted ? await source.fetch(DateInterval(start: today, end: end)) : CalendarSnapshot()
            let notificationsAllowed = await notifications.isAllowed()
            guard !Task.isCancelled else { return }
            self.access = access
            self.notificationsAllowed = notificationsAllowed
            calendars = snapshot.calendars
            events = snapshot.events.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
            if access == .granted { problem = nil }
            update()
            guard asksAfterRefresh else { return }
            asksAfterRefresh = false
            if access == .notDetermined { requestAccess() }
            if access == .granted { requestNotifications() }
        }
    }

    /// 버튼이나 `didOpen()`에서만 부른다.
    func requestAccess() {
        guard isRunning, !isRequesting else { return }
        isRequesting = true
        Task {
            var failed = false
            do { try await source.requestAccess() } catch { failed = true }
            isRequesting = false
            guard isRunning else { return }
            problem = failed ? L10n.tr("권한을 요청하지 못했습니다") : nil
            refresh()
            // 두 권한 창이 겹치지 않도록 캘린더를 허용한 다음에 묻는다.
            if await source.access() == .granted { requestNotifications() }
        }
    }

    /// 사용자가 탭을 열거나 알림 설정을 만졌을 때만 부른다.
    func requestNotifications() {
        guard isRunning else { return }
        Task { notificationsAllowed = await notifications.authorize() }
    }

    // MARK: 시각에 따른 표시

    /// 보이는 일정에서 끝난 것을 뺀다.
    var upcoming: [CalendarEvent] {
        events.filter { !hiddenCalendars.contains($0.calendarID) && ($0.end > now || $0.start >= now) }
    }

    /// 오늘에 걸친 시간 일정. `upcoming`과 달리 끝난 것도 들어간다.
    var today: [CalendarEvent] {
        let day = calendar().dateInterval(of: .day, for: now)!
        return events.filter {
            !$0.isAllDay && !hiddenCalendars.contains($0.calendarID) && $0.start < day.end && ($0.end > day.start || $0.start >= day.start)
        }
    }

    /// 날짜별 일정. 어제부터 이어진 일정은 오늘에 넣고, 종일 일정은 그날의 맨 위에 둔다.
    var days: [(day: Date, events: [CalendarEvent])] {
        let calendar = calendar()
        return Dictionary(grouping: upcoming) { calendar.startOfDay(for: max($0.start, now)) }
            .sorted { $0.key < $1.key }
            .map { ($0.key, $0.value.filter(\.isAllDay) + $0.value.filter { !$0.isAllDay }) }
    }

    /// 오늘부터 하루씩, 그날에 걸친 일정. 여러 날 이어지는 일정은 날마다 들어간다.
    var dayStrip: [(day: Date, events: [CalendarEvent])] {
        let calendar = calendar()
        let today = calendar.startOfDay(for: now), upcoming = upcoming
        return (0..<Self.visibleDays).map { offset in
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            let end = calendar.date(byAdding: .day, value: 1, to: day)!
            return (day, upcoming.filter { $0.start < end && ($0.end > day || $0.start >= day) })
        }
    }

    private var dueSoon: [CalendarEvent] {
        upcoming.filter { !$0.isAllDay && $0.start > now && $0.start <= now.addingTimeInterval(lead) }
    }

    private var lead: TimeInterval { TimeInterval(leadMinutes * 60) }

    private func update() {
        guard isRunning else { return }
        now = clock()
        notify()

        boundaryTask?.cancel()
        let next = upcoming.filter { !$0.isAllDay }
            .flatMap { [$0.start.addingTimeInterval(-lead), $0.start, $0.end] }
            .filter { $0 > now }.min()
        guard let next else { return }
        // 자정과 절전 복귀는 PlanChanges가 알려 준다.
        boundaryTask = Task { [weak self, now] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSince(now)), tolerance: .seconds(1))
            if !Task.isCancelled { self?.update() }
        }
    }

    /// 앱을 다시 켜도 같은 일정을 두 번 알리지 않도록 알린 일정을 저장한다.
    private func notify() {
        let key = "calendar.notified"
        var notified = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        let new = dueSoon.filter { notified[$0.id] == nil }
        guard let first = new.first else { return }

        notified = notified.filter { $0.value > now.timeIntervalSince1970 - 86_400 }
        for event in new { notified[event.id] = event.start.timeIntervalSince1970 }
        defaults.set(notified, forKey: key)

        let minutes = Int((first.start.timeIntervalSince(now) / 60).rounded(.up))
        let text = new.count > 1
            ? L10n.tr("%lld분 후 %@ 외 %lld건", minutes, first.title, new.count - 1)
            : L10n.tr("%lld분 후 %@", minutes, first.title)
        notices.post(Notice(id: id, symbol: symbol, text: text, priority: .alert, duration: 8))
        // 노치는 숨겨져 있거나 덮개가 닫혀 안 보일 수 있다. 둘 다 소리가 없어 함께 보낸다.
        Task {
            do { try await notifications.notify(id, text, L10n.tr("%@ 시작", en: "Starts at %@", timeText(first.start))) } catch { notificationsAllowed = false }
        }
    }

    // MARK: 동작

    func setCalendar(_ calendarID: String, visible: Bool) {
        if visible { hiddenCalendars.remove(calendarID) } else { hiddenCalendars.insert(calendarID) }
        defaults.set(hiddenCalendars.sorted(), forKey: "calendar.hidden")
        update()
    }

    func join(_ event: CalendarEvent) {
        guard let url = event.meetingURL else { return }
        problem = open(url) ? nil : L10n.tr("회의 링크를 열지 못했습니다")
    }

    func openPrivacySettings() {
        problem = open(PrivacyPane.calendars.url) ? nil : L10n.tr("시스템 설정을 열지 못했습니다")
    }

    func openNotificationSettings() {
        problem = open(SystemNotifications.settingsURL) ? nil : L10n.tr("시스템 설정을 열지 못했습니다")
    }

    func timeText(_ date: Date) -> String {
        let parts = calendar().dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// 남은 시간. "35분", "1시간 20분", "2일 3시간".
    static func span(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        let (large, small) = minutes < 1440 ? (minutes / 60, minutes % 60) : (minutes / 1440, minutes % 1440 / 60)
        return [
            large > 0 ? (minutes < 1440 ? L10n.tr("%lld시간", large) : L10n.tr("%lld일", en: "%lldd", large)) : nil,
            small > 0 ? (minutes < 1440 ? L10n.tr("%lld분", small) : L10n.tr("%lld시간", small)) : nil,
        ].compactMap(\.self).joined(separator: " ")
    }
}
