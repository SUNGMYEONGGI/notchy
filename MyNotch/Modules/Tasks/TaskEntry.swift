import Foundation

/// 시각과 시간대가 없는 날짜. 다른 시간대로 옮겨도 마감일 자체는 바뀌지 않는다.
nonisolated struct CalendarDay: Codable, Hashable, Comparable, Sendable {
    var year: Int
    var month: Int
    var day: Int

    private static func gregorian(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    init(year: Int, month: Int, day: Int) {
        (self.year, self.month, self.day) = (year, month, day)
    }

    init(_ date: Date, in timeZone: TimeZone) {
        let parts = Self.gregorian(timeZone).dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    /// 미리 알림의 기한. 시각이 있으면 현재 시간대의 날짜로 바꾼다.
    init?(due: DateComponents, in timeZone: TimeZone) {
        guard let year = due.year, let month = due.month, let day = due.day else { return nil }
        self.init(year: year, month: month, day: day)
        guard due.hour != nil else { return }
        var parts = due
        parts.calendar = nil
        let zone = due.timeZone ?? timeZone
        parts.timeZone = zone
        if let date = Self.gregorian(zone).date(from: parts) { self.init(date, in: timeZone) }
    }

    /// 날짜 선택기에 넘길 값. 자정이 없는 서머타임 전환일을 피하려고 정오를 쓴다.
    func noon(in timeZone: TimeZone) -> Date {
        Self.gregorian(timeZone).date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    /// 두 날짜 사이의 날 수. UTC로 계산해 서머타임의 23시간, 25시간짜리 날에 영향받지 않는다.
    func days(until other: CalendarDay) -> Int {
        Int((other.noon(in: .gmt).timeIntervalSince(noon(in: .gmt)) / 86_400).rounded())
    }

    /// D-3, D-DAY, D+2.
    func dDay(from today: CalendarDay) -> String {
        let days = today.days(until: self)
        return days == 0 ? "D-DAY" : days > 0 ? "D-\(days)" : "D+\(-days)"
    }

    /// 색 없이도 상태를 알 수 있는 말. "3일 지남", "오늘까지", "5일 남음".
    func dueText(from today: CalendarDay) -> String {
        switch today.days(until: self) {
        case let days where days < 0: L10n.tr("%lld일 지남", -days)
        case 0: L10n.tr("오늘까지")
        case 1: L10n.tr("내일까지")
        case let days: L10n.tr("%lld일 남음", days)
        }
    }

    func dateText(relativeTo today: CalendarDay) -> String {
        if L10n.isEnglish {
            let style: Date.FormatStyle = year == today.year
                ? Date.FormatStyle(locale: L10n.locale, calendar: Self.gregorian(.gmt), timeZone: .gmt).month(.abbreviated).day()
                : Date.FormatStyle(locale: L10n.locale, calendar: Self.gregorian(.gmt), timeZone: .gmt).year().month(.abbreviated).day()
            return noon(in: .gmt).formatted(style)
        }
        return year == today.year
            ? L10n.tr("%lld월 %lld일", month, day)
            : L10n.tr("%lld년 %lld월 %lld일", year, month, day)
    }

    static func < (a: Self, b: Self) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
}

/// 체크리스트 항목과 데드라인. 편집 중인 값으로도 쓴다.
struct TaskEntry: Codable, Equatable, Identifiable {
    var id = UUID()
    var title = ""
    /// 데드라인에서만 쓴다.
    var project = ""
    /// 데드라인에는 항상 있다.
    var due: CalendarDay?
    var completedAt: Date?

    var isCompleted: Bool { completedAt != nil }
}

enum TaskSection: String, CaseIterable, Identifiable {
    case checklist = "체크리스트"
    case deadlines = "데드라인"

    var id: Self { self }
    var title: String { L10n.tr(rawValue) }
}

struct TaskData: Codable, Equatable {
    var checklist: [TaskEntry] = []
    var deadlines: [TaskEntry] = []

    subscript(section: TaskSection) -> [TaskEntry] {
        get { section == .checklist ? checklist : deadlines }
        set { if section == .checklist { checklist = newValue } else { deadlines = newValue } }
    }
}
