import Foundation

nonisolated struct ReminderItem: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var list: String
    var due: DateComponents?
}

nonisolated struct ReminderSnapshot: Sendable {
    var lists: [CalendarInfo] = []
    var reminders: [ReminderItem] = []
}

/// 미리 알림과 주고받는 부분. 쓰는 동작은 완료 표시 하나뿐이다.
nonisolated struct ReminderSource: Sendable {
    let access: @Sendable () async -> EventAccess
    let requestAccess: @Sendable () async throws -> Void
    /// 고른 목록의 완료하지 않은 항목. 목록 이름은 모두 돌려준다.
    let fetch: @Sendable (Set<String>) async throws -> ReminderSnapshot
    let complete: @Sendable (String) async throws -> Void

    static let live = {
        let store = EventKitStore(.reminder)
        return ReminderSource(
            access: { await store.access() },
            requestAccess: { try await store.requestAccess() },
            fetch: { try await store.reminders(in: $0) },
            complete: { try await store.completeReminder($0) })
    }()
}
