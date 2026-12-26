import AppKit
import EventKit

/// 캘린더와 미리 알림의 접근 권한.
nonisolated enum EventAccess: Equatable, Sendable {
    case notDetermined, granted, denied, restricted
    /// 일정 추가만 허용된 상태. 읽을 수 없으므로 거부와 마찬가지로 목록이 비어 있다.
    case writeOnly

    init(_ status: EKAuthorizationStatus) {
        self = switch status {
        case .notDetermined: .notDetermined
        case .fullAccess: .granted
        case .restricted: .restricted
        case .writeOnly: .writeOnly
        case .denied: .denied
        @unknown default: .denied
        }
    }
}

/// EventKit 객체는 이 actor 밖으로 나가지 않는다. 필요한 값만 옮겨 담아 돌려준다.
actor EventKitStore {
    nonisolated enum Failure: Error { case fetchFailed, reminderNotFound }

    private let entity: EKEntityType
    private var store: EKEventStore?

    init(_ entity: EKEntityType) { self.entity = entity }

    func access() -> EventAccess {
        let access = EventAccess(EKEventStore.authorizationStatus(for: entity))
        // 권한이 없을 때 만든 저장소는 나중에 허용돼도 빈 목록을 돌려줄 수 있어 다시 만든다.
        if access != .granted { store = nil }
        return access
    }

    func requestAccess() async throws {
        let store = EKEventStore()
        if entity == .event {
            _ = try await store.requestFullAccessToEvents()
        } else {
            _ = try await store.requestFullAccessToReminders()
        }
    }

    private func opened() -> EKEventStore {
        let store = store ?? EKEventStore()
        self.store = store
        return store
    }

    // MARK: 캘린더

    func calendar(in interval: DateInterval) -> CalendarSnapshot {
        guard access() == .granted, !Task.isCancelled else { return CalendarSnapshot() }
        let store = opened()
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        return CalendarSnapshot(
            calendars: lists(in: store),
            events: store.events(matching: predicate).compactMap { event in
                guard event.status != .canceled, let start = event.startDate, let end = event.endDate,
                      event.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined else { return nil }
                return CalendarEvent(
                    // 반복 일정은 회차마다 식별자가 같으므로 시작 시각을 더한다.
                    id: "\(event.calendarItemIdentifier)|\(Int(start.timeIntervalSince1970))",
                    calendarID: event.calendar?.calendarIdentifier ?? "",
                    title: event.title.flatMap { $0.isEmpty ? nil : $0 } ?? L10n.tr("제목 없음"),
                    place: MeetingLink.place(event.location),
                    start: start, end: end, isAllDay: event.isAllDay,
                    color: event.calendar.map { .init(cgColor: $0.cgColor) } ?? .gray,
                    meetingURL: MeetingLink.find(url: event.url, texts: [event.location, event.notes]))
            })
    }

    private func lists(in store: EKEventStore) -> [CalendarInfo] {
        store.calendars(for: entity).map {
            CalendarInfo(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "", color: .init(cgColor: $0.cgColor))
        }
        .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
    }

    // MARK: 미리 알림

    func reminders(in chosen: Set<String>) async throws -> ReminderSnapshot {
        guard access() == .granted else { return ReminderSnapshot() }
        let store = opened()
        var snapshot = ReminderSnapshot(lists: lists(in: store))
        let calendars = store.calendars(for: .reminder).filter { chosen.contains($0.calendarIdentifier) }
        // 빈 배열이나 nil을 넘기면 모든 목록을 읽을 수 있으므로 여기서 끝낸다.
        guard !calendars.isEmpty else { return snapshot }

        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        snapshot.reminders = try await withCheckedThrowingContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                guard let reminders else { return continuation.resume(throwing: Failure.fetchFailed) }
                continuation.resume(returning: reminders.map {
                    ReminderItem(
                        id: $0.calendarItemIdentifier, title: $0.title ?? L10n.tr("제목 없음"),
                        list: $0.calendar?.title ?? "", due: $0.dueDateComponents)
                })
            }
        }
        return snapshot
    }

    /// 미리 알림에 쓰는 유일한 동작. 완료 표시만 바꾼다.
    func completeReminder(_ id: String) throws {
        let store = opened()
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { throw Failure.reminderNotFound }
        reminder.isCompleted = true
        do {
            try store.save(reminder, commit: true)
        } catch {
            reminder.reset()
            throw error
        }
    }
}

/// 날짜, 시간대, 시계, 절전 복귀, EventKit 데이터가 바뀌거나 권한이 바뀌었을 수 있을 때 알려 준다.
final class PlanChanges {
    static let names: [Notification.Name] = [
        .NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange,
        .EKEventStoreChanged, NSWorkspace.didWakeNotification, NSApplication.didBecomeActiveNotification,
    ]
    /// 권한이 바뀌었다는 공개 알림은 없고, 이 앱은 활성화되지 않을 수도 있다.
    /// 권한은 시스템 설정에서만 바꾸므로 그 앱을 떠나거나 끝낼 때 확인한다.
    private static let leaving = [NSWorkspace.didDeactivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification]
    static let systemCenters = [NotificationCenter.default, NSWorkspace.shared.notificationCenter]

    private let centers: [NotificationCenter]
    private var tokens: [(NotificationCenter, any NSObjectProtocol)] = []

    init(centers: [NotificationCenter]) { self.centers = centers }

    func start(_ handler: @escaping @MainActor () -> Void) {
        stop()
        for center in centers {
            for name in Self.names {
                // 백그라운드 스레드에서 오는 알림이 있어 메인 큐로 받는다.
                tokens.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { handler() }
                }))
            }
            for name in Self.leaving {
                tokens.append((center, center.addObserver(forName: name, object: nil, queue: .main) { notification in
                    let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    guard app?.bundleIdentifier == "com.apple.systempreferences" else { return }
                    MainActor.assumeIsolated { handler() }
                }))
            }
        }
    }

    func stop() {
        for (center, token) in tokens { center.removeObserver(token) }
        tokens = []
    }
}

enum PrivacyPane: String {
    case calendars = "Privacy_Calendars"
    case reminders = "Privacy_Reminders"
    case camera = "Privacy_Camera"

    var url: URL { URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(rawValue)")! }
}
