import Foundation

nonisolated struct LifeData: Codable, Equatable, Sendable {
    var habits: [Habit] = []
    var expenses: [Expense] = []
    var subscriptions: [Subscription] = []
    /// 한 달 예산(원). 모든 달에 같은 값을 쓴다.
    var budget: Int?
    var workout = WorkoutPlan()
}

// MARK: 날짜

nonisolated enum LifeDates {
    static var weekdays: [String] {
        L10n.isEnglish ? ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"] : ["일", "월", "화", "수", "목", "금", "토"]
    }

    static func add(_ days: Int, to day: CalendarDay) -> CalendarDay {
        CalendarDay(day.noon(in: .gmt) + TimeInterval(days * 86_400), in: .gmt)
    }

    /// 0이 일요일. 2023년 1월 1일이 일요일이다.
    static func weekday(_ day: CalendarDay) -> Int {
        (CalendarDay(year: 2023, month: 1, day: 1).days(until: day) % 7 + 7) % 7
    }

    /// `firstWeekday`는 `Calendar`와 같이 1이 일요일이다.
    static func week(of day: CalendarDay, firstWeekday: Int) -> [CalendarDay] {
        let start = add(-((weekday(day) - (firstWeekday - 1) + 7) % 7), to: day)
        return (0..<7).map { add($0, to: start) }
    }

    static func text(_ day: CalendarDay) -> String {
        guard L10n.isEnglish else { return "\(day.month)월 \(day.day)일" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = .gmt
        formatter.dateFormat = "MMM d"
        return formatter.string(from: day.noon(in: .gmt))
    }

    static func monthName(_ month: Int) -> String {
        guard L10n.isEnglish else { return "\(month)월" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        return formatter.monthSymbols[max(0, min(11, month - 1))]
    }
}

nonisolated struct SpendingMonth: Hashable, Comparable {
    /// 서기 0년 1월부터 센 달.
    let index: Int

    init(index: Int) { self.index = index }
    init(_ day: CalendarDay) { index = day.year * 12 + day.month - 1 }
    init(year: Int, month: Int) { index = year * 12 + month - 1 }

    var year: Int { index / 12 }
    var month: Int { index % 12 + 1 }
    private var first: CalendarDay { CalendarDay(year: year, month: month, day: 1) }

    /// 31일처럼 그 달에 없는 날은 말일로 당긴다.
    func day(_ day: Int) -> CalendarDay {
        let length = first.days(until: SpendingMonth(index: index + 1).first)
        return CalendarDay(year: year, month: month, day: min(day, length))
    }

    static func < (a: Self, b: Self) -> Bool { a.index < b.index }
}

// MARK: 습관

nonisolated struct Habit: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    /// 일주일에 며칠 할지. 7이면 매일.
    var target = 7
    var since: CalendarDay
    var checks: Set<CalendarDay> = []

    var targetText: String { Self.targetText(target) }
    static func targetText(_ target: Int) -> String { target == 7 ? L10n.tr("매일") : L10n.tr("주 %lld일", target) }

    func count(in week: [CalendarDay]) -> Int { week.count(where: checks.contains) }

    /// 매일 하는 습관은 이어진 날, 나머지는 목표를 채운 이어진 주.
    /// 아직 끝나지 않은 오늘이나 이번 주는 채웠을 때만 세고, 비었다고 끊지 않는다.
    func streak(today: CalendarDay, firstWeekday: Int) -> Int {
        let step = target == 7 ? 1 : 7
        func isMet(_ day: CalendarDay) -> Bool {
            target == 7 ? checks.contains(day) : count(in: LifeDates.week(of: day, firstWeekday: firstWeekday)) >= target
        }
        var day = isMet(today) ? today : LifeDates.add(-step, to: today)
        var streak = 0
        while isMet(day) {
            streak += 1
            day = LifeDates.add(-step, to: day)
        }
        return streak
    }

    func streakText(today: CalendarDay, firstWeekday: Int) -> String? {
        let streak = streak(today: today, firstWeekday: firstWeekday)
        guard streak > 0 else { return nil }
        return target == 7 ? L10n.tr("%lld일 연속", streak) : L10n.tr("%lld주 연속", streak)
    }
}

// MARK: 지출

nonisolated struct Expense: Codable, Equatable, Identifiable, Sendable {
    /// 어느 구독의 며칠 결제를 옮겨 적은 것인지. 같은 결제를 두 번 적지 않으려고 남긴다.
    struct Payment: Codable, Equatable, Sendable {
        var subscription: UUID
        var due: CalendarDay
    }

    var id = UUID()
    var amount: Int
    var category: String
    var note = ""
    var day: CalendarDay
    var payment: Payment?

    static let subscriptionCategory = "구독"
    static let categories = ["식비", "교통", "쇼핑", "생활", "건강", "문화", subscriptionCategory, "기타"]

    static func displayName(_ category: String) -> String { L10n.tr(category) }

    static func symbol(_ category: String) -> String {
        switch category {
        case "식비": "fork.knife"
        case "교통": "tram.fill"
        case "쇼핑": "bag.fill"
        case "생활": "house.fill"
        case "건강": "cross.case.fill"
        case "문화": "ticket.fill"
        case subscriptionCategory: "arrow.triangle.2.circlepath"
        default: "ellipsis"
        }
    }

    /// 엑셀이 한글을 알아보도록 BOM을 붙인다.
    static func csv(_ expenses: [Expense]) -> String {
        let header = L10n.isEnglish ? ["Date", "Amount", "Category", "Note"] : ["날짜", "금액", "분류", "메모"]
        let rows = expenses.sorted { $0.day < $1.day }.map {
            [String(format: "%04d-%02d-%02d", $0.day.year, $0.day.month, $0.day.day), "\($0.amount)", field(displayName($0.category)), field($0.note)]
        }
        return "\u{FEFF}" + ([header] + rows).map { $0.joined(separator: ",") + "\r\n" }.joined()
    }

    /// 스프레드시트가 수식으로 실행할 수 있는 글자로 시작하면 작은따옴표를 앞에 붙인다.
    private static func field(_ text: String) -> String {
        let isFormula = text.unicodeScalars.first { !$0.properties.isWhitespace }.map { "=+-@＝＋－＠".unicodeScalars.contains($0) } ?? false
        let safe = isFormula ? "'" + text : text
        guard safe.unicodeScalars.contains(where: { ",\"\r\n".unicodeScalars.contains($0) }) else { return safe }
        return "\"" + safe.replacing("\"", with: "\"\"") + "\""
    }
}

nonisolated struct Subscription: Codable, Equatable, Identifiable, Sendable {
    enum Cycle: String, Codable, CaseIterable, Sendable {
        case monthly = "매월", yearly = "매년"
        var title: String { L10n.tr(rawValue) }
    }

    var id = UUID()
    var name = ""
    var amount = 0
    var cycle = Cycle.monthly
    /// 매년 결제할 때만 쓴다.
    var month = 1
    /// 1에서 31. 그 달에 없는 날이면 말일에 결제된다고 본다.
    var day = 1
    var since: CalendarDay
    /// 결제일 알림을 마지막으로 보낸 날.
    var noticed: CalendarDay?

    func nextPayment(from today: CalendarDay) -> CalendarDay {
        let due = payment(near: today)
        return due >= today ? due : shifted(due, by: 1)
    }

    func lastPayment(until limit: CalendarDay) -> CalendarDay {
        let due = payment(near: limit)
        return due <= limit ? due : shifted(due, by: -1)
    }

    /// 같은 달(매년이면 같은 해)의 결제일.
    private func payment(near date: CalendarDay) -> CalendarDay {
        SpendingMonth(year: date.year, month: cycle == .monthly ? date.month : month).day(day)
    }

    /// 당겨진 말일이 아니라 원래 정한 날에서 다시 계산한다.
    private func shifted(_ due: CalendarDay, by cycles: Int) -> CalendarDay {
        SpendingMonth(index: SpendingMonth(due).index + cycles * (cycle == .monthly ? 1 : 12)).day(day)
    }

    var cycleText: String {
        cycle == .monthly ? L10n.tr("매월 %lld일", day) : L10n.tr("매년 %lld월 %lld일", month, day)
    }

    /// 매년 결제는 12로 나눠 한 달 몫으로 더한다.
    static func monthlyTotal(_ subscriptions: [Subscription]) -> Int {
        let yearly = subscriptions.filter { $0.cycle == .yearly }.reduce(0) { $0 + $1.amount }
        return subscriptions.filter { $0.cycle == .monthly }.reduce(0) { $0 + $1.amount } + (yearly + 6) / 12
    }
}

nonisolated enum Won {
    static let limit = 1_000_000_000_000

    static func text(_ amount: Int) -> String { L10n.isEnglish ? "₩" + number(amount) : number(amount) + "원" }
    static func number(_ amount: Int) -> String { amount.formatted(.number.locale(L10n.locale)) }

    /// "12000", "12,000원", "1만2천", "3만 5,000". 자릿수가 어긋난 쉼표나 소수점은 잘못 적었을 수 있어 받지 않는다.
    static func parse(_ text: String) -> Int? {
        let compact = text.filter { !$0.isWhitespace }
        guard let match = compact.wholeMatch(of: /₩?(?:([0-9]{1,8})만)?(?:([0-9]{1,8})천)?([0-9]{1,3}(?:,[0-9]{3})+|[0-9]{1,12})?원?/) else { return nil }
        let man = match.1.flatMap { Int($0) }, thousand = match.2.flatMap { Int($0) }
        let rest = match.3.flatMap { Int($0.replacing(",", with: "")) } ?? 0
        // "1만20000"처럼 뒤가 앞 단위보다 크면 무슨 뜻인지 알 수 없다.
        if man != nil, (thousand ?? 0) * 1000 + rest >= 10_000 { return nil }
        if thousand != nil, rest >= 1000 { return nil }
        let amount = (man ?? 0) * 10_000 + (thousand ?? 0) * 1000 + rest
        return (1..<limit).contains(amount) ? amount : nil
    }
}
