import AppKit
import SwiftUI

/// 입력 중인 지출. 금액은 적은 그대로 두고 저장할 때 읽는다.
struct ExpenseDraft: Equatable {
    /// 고치는 중인 지출. 새 지출이면 `nil`.
    var id: UUID?
    var amount = ""
    var category = Expense.categories[0]
    var note = ""
    /// 날짜를 고르지 않으면 `nil`로 두고, 저장하는 날의 오늘로 적는다.
    var day: CalendarDay?
}

@Observable
final class LifeModule: NotchModule {
    enum Part: String, CaseIterable {
        case habits = "습관", spending = "지출", workout = "운동"
        var title: String { L10n.tr(rawValue) }
    }

    let id = "life"
    var title: String { L10n.tr("생활") }
    let symbol = "leaf.fill"
    /// 결제일 알림은 이 시각부터 보낸다. 자정에 바로 보내면 아무도 보지 못한다.
    static let noticeHour = 9

    private(set) var data = LifeData()
    private(set) var today: CalendarDay
    private(set) var firstWeekday: Int
    /// 기존 파일을 열 수 없는 상태. 나중에 합칠 일이 없도록 저장뿐 아니라 편집도 막는다.
    private(set) var isLocked = false
    /// 저장하지 못한 변경이 메모리에 남아 있다.
    private(set) var isUnsaved = false
    private(set) var wasCorrupt = false

    // 노치가 닫혀 화면이 사라져도 보던 곳과 쓰던 내용이 남도록 여기에 둔다.
    var part = Part.habits
    /// 이번 주에서 몇 주 전을 보는지.
    var weeksBack = 0
    var monthsBack = 0
    var newHabit: Habit?
    var editingHabit: Habit?
    var newExpense = ExpenseDraft() { didSet { expenseProblem = nil } }
    var editingExpense: ExpenseDraft? { didSet { expenseProblem = nil } }
    private(set) var expenseProblem: String?

    let workout: WorkoutTimer

    @ObservationIgnored private let store: JSONStore<LifeData>
    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored let calendar: () -> Calendar
    @ObservationIgnored private let changes: PlanChanges
    @ObservationIgnored private var noticeTimer: (any DispatchSourceTimer)?
    @ObservationIgnored private var isRunning = false

    init(
        notices: NoticeCenter, directory: URL = .myNotchData,
        notificationCenters: [NotificationCenter] = PlanChanges.systemCenters,
        now: @escaping () -> Date = Date.init,
        calendar: @escaping () -> Calendar = { .current },
        // 잠자는 동안에도 흐르고, 시스템 시계를 바꿔도 영향을 받지 않는다.
        uptime: @escaping () -> TimeInterval = { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 },
        playSound: @escaping (WorkoutSound) -> Void = { NSSound(named: $0.rawValue)?.play() }
    ) {
        self.notices = notices
        self.now = now
        self.calendar = calendar
        store = JSONStore("life", directory: directory)
        changes = PlanChanges(centers: notificationCenters)
        today = CalendarDay(now(), in: calendar().timeZone)
        firstWeekday = calendar().firstWeekday
        workout = WorkoutTimer(uptime: uptime, playSound: playSound) {
            notices.post(Notice(id: "life.workout", symbol: "figure.run", text: L10n.tr("운동 끝"), priority: .alert, duration: 10))
        }
    }

    var compact: CompactContent? { workout.compact }
    var expandedView: AnyView { AnyView(LifeView(module: self)) }
    var homeCard: AnyView? { data.habits.isEmpty ? nil : AnyView(LifeHomeCard(module: self)) }
    var settingsView: AnyView? { AnyView(LifeSettingsView(module: self)) }

    // MARK: 생명주기

    func start() {
        guard !isRunning else { return }
        isRunning = true
        // 저장하지 못한 변경이 있으면 파일로 덮어쓰지 않고 다시 저장한다.
        if isUnsaved { save() } else { load() }
        changes.start { [weak self] in
            self?.refresh()
            self?.workout.check()
        }
        refresh()
    }

    func stop() {
        if isUnsaved { save() }
        isRunning = false
        changes.stop()
        cancelNoticeTimer()
        workout.stop()
    }

    /// 지난주를 보던 것을 잊고 체크하지 않도록 늘 이번 주와 이번 달에서 시작한다.
    func didOpen() {
        (weeksBack, monthsBack, expenseProblem) = (0, 0, nil)
        if newHabit?.name.isEmpty == true { newHabit = nil }
        refresh()
    }

    func willShowHomeCard() { refresh() }

    private func refresh() {
        guard isRunning else { return }
        let calendar = calendar()
        today = CalendarDay(now(), in: calendar.timeZone)
        firstWeekday = calendar.firstWeekday
        announcePayments(calendar)
    }

    // MARK: 저장

    private func load() {
        if let loaded = store.load() { data = loaded }
        isLocked = store.problem == .unreadable
        wasCorrupt = store.problem == .corrupt
    }

    private func save() {
        guard !isLocked else { return }
        do {
            try store.save(data)
            isUnsaved = false
        } catch {
            isUnsaved = true
        }
    }

    private func change(_ body: (inout LifeData) -> Void) {
        guard !isLocked else { return }
        var new = data
        body(&new)
        guard new != data else { return }
        data = new
        save()
    }

    /// 화면 위에 보일 문제와, 누르면 할 일.
    var problem: (text: String, button: String, action: () -> Void)? {
        if isLocked { return (L10n.tr("기록 파일을 열 수 없어 저장을 멈췄습니다"), L10n.tr("다시 시도"), { self.load(); self.refresh() }) }
        if isUnsaved { return (L10n.tr("저장하지 못했습니다. 앱을 끄면 변경 내용이 사라집니다"), L10n.tr("다시 저장"), { self.save() }) }
        if wasCorrupt { return (L10n.tr("기록 파일이 손상되어 따로 보관하고 새로 시작했습니다"), L10n.tr("확인"), { self.wasCorrupt = false }) }
        return nil
    }

    // MARK: 습관

    var week: [CalendarDay] {
        LifeDates.week(of: LifeDates.add(-7 * weeksBack, to: today), firstWeekday: firstWeekday)
    }

    /// 보고 있는 주의 목표 합계와 채운 날. 목표보다 더 한 날은 다른 습관의 빈자리를 메우지 않는다.
    /// 그 주가 지난 뒤에 만든 습관은 기록이 있을 때만 센다.
    var weekProgress: (done: Int, target: Int) {
        let week = week
        return data.habits.reduce(into: (0, 0)) { sum, habit in
            let count = habit.count(in: week)
            guard habit.since <= week[6] || count > 0 else { return }
            sum.0 += min(count, habit.target)
            sum.1 += habit.target
        }
    }

    @discardableResult
    func commitHabit(_ draft: Habit) -> Bool {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        change { data in
            if let index = data.habits.firstIndex(where: { $0.id == draft.id }) {
                // 고치는 동안 체크한 날이 사라지지 않도록 이름과 목표만 옮긴다.
                data.habits[index].name = name
                data.habits[index].target = draft.target
            } else {
                data.habits.append(Habit(id: draft.id, name: name, target: draft.target, since: today))
            }
        }
        return true
    }

    func toggle(_ habit: Habit, on day: CalendarDay) {
        guard day <= today, let index = data.habits.firstIndex(where: { $0.id == habit.id }) else { return }
        change { if $0.habits[index].checks.remove(day) == nil { $0.habits[index].checks.insert(day) } }
    }

    func deleteHabit(_ id: Habit.ID) { change { $0.habits.removeAll { $0.id == id } } }

    // MARK: 지출

    var month: SpendingMonth { SpendingMonth(index: SpendingMonth(today).index - monthsBack) }
    /// 시간대를 옮겨 다음 달 날짜로 적힌 지출이 있으면 그 달까지 갈 수 있다.
    var canShowNextMonth: Bool { month < max(SpendingMonth(today), data.expenses.map { SpendingMonth($0.day) }.max() ?? month) }

    /// 보고 있는 달의 지출. 최근 것이 위.
    var expenses: [Expense] {
        data.expenses.reversed().filter { SpendingMonth($0.day) == month }.sorted { $0.day > $1.day }
    }

    static func byCategory(_ expenses: [Expense]) -> [(category: String, amount: Int)] {
        Dictionary(grouping: expenses, by: \.category)
            .map { ($0.key, $0.value.reduce(0) { $0 + $1.amount }) }
            .sorted { ($1.1, $0.0) < ($0.1, $1.0) }
    }

    @discardableResult
    func commitExpense(_ draft: ExpenseDraft) -> Bool {
        guard let amount = Won.parse(draft.amount) else {
            expenseProblem = L10n.tr("금액을 숫자로 적어 주세요. 예: 12,000")
            return false
        }
        let day = draft.day ?? today, note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        change { data in
            if let index = data.expenses.firstIndex(where: { $0.id == draft.id }) {
                let old = data.expenses[index]
                data.expenses[index] = Expense(
                    id: old.id, amount: amount, category: draft.category, note: note, day: day, payment: old.payment)
            } else {
                data.expenses.append(Expense(amount: amount, category: draft.category, note: note, day: day))
            }
        }
        show(day)
        return true
    }

    func editExpense(_ expense: Expense) {
        editingExpense = ExpenseDraft(
            id: expense.id, amount: Won.number(expense.amount), category: expense.category, note: expense.note, day: expense.day)
    }

    func deleteExpense(_ id: Expense.ID) {
        change { $0.expenses.removeAll { $0.id == id } }
        if editingExpense?.id == id { editingExpense = nil }
    }

    /// 방금 적은 지출이 보이는 달로 간다.
    private func show(_ day: CalendarDay) { monthsBack = SpendingMonth(today).index - SpendingMonth(day).index }

    func setBudget(_ budget: Int?) { change { $0.budget = budget } }

    func eraseSpending(includingSubscriptions: Bool) {
        change {
            $0.expenses = []
            if includingSubscriptions { ($0.subscriptions, $0.budget) = ([], nil) }
        }
        (newExpense, editingExpense, monthsBack) = (ExpenseDraft(), nil, 0)
    }

    /// 고른 위치가 느린 디스크일 수 있어 메인 스레드 밖에서 쓴다.
    func exportExpenses(to url: URL) async throws {
        let expenses = data.expenses
        try await Task.detached { try Data(Expense.csv(expenses).utf8).write(to: url, options: .atomic) }.value
    }

    // MARK: 구독

    /// 오늘 결제를 이미 적었으면 그다음 결제일.
    func nextPayment(_ subscription: Subscription) -> CalendarDay {
        let due = subscription.nextPayment(from: today)
        return isRecorded(subscription, due) ? subscription.nextPayment(from: LifeDates.add(1, to: due)) : due
    }

    var upcoming: [(subscription: Subscription, due: CalendarDay)] {
        data.subscriptions.map { ($0, nextPayment($0)) }.sorted { ($0.due, $0.subscription.name) < ($1.due, $1.subscription.name) }
    }

    /// 보고 있는 달까지의 마지막 결제 중 아직 지출로 적지 않은 것. 구독을 등록하기 전 달의 결제는 묻지 않는다.
    func pendingPayment(_ subscription: Subscription) -> CalendarDay? {
        let due = subscription.lastPayment(until: min(today, month.day(31)))
        return SpendingMonth(due) >= SpendingMonth(subscription.since) && !isRecorded(subscription, due) ? due : nil
    }

    /// 결제일을 나중에 고쳐도 같은 달의 결제는 한 번만 적는다.
    private func isRecorded(_ subscription: Subscription, _ due: CalendarDay) -> Bool {
        data.expenses.contains {
            $0.payment?.subscription == subscription.id && $0.payment.map { SpendingMonth($0.due) } == SpendingMonth(due)
        }
    }

    func recordPayment(_ subscription: Subscription, due: CalendarDay) {
        guard !isRecorded(subscription, due) else { return }
        change {
            $0.expenses.append(Expense(
                amount: subscription.amount, category: Expense.subscriptionCategory, note: subscription.name, day: due,
                payment: .init(subscription: subscription.id, due: due)))
        }
        show(due)
    }

    func newSubscription() -> Subscription { Subscription(month: today.month, day: today.day, since: today) }

    @discardableResult
    func commitSubscription(_ draft: Subscription) -> Bool {
        var subscription = draft
        subscription.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subscription.name.isEmpty, subscription.amount > 0 else { return false }
        change { data in
            if let index = data.subscriptions.firstIndex(where: { $0.id == draft.id }) {
                subscription.noticed = data.subscriptions[index].noticed
                data.subscriptions[index] = subscription
            } else {
                data.subscriptions.append(subscription)
            }
        }
        refresh()
        return true
    }

    func deleteSubscription(_ id: Subscription.ID) { change { $0.subscriptions.removeAll { $0.id == id } } }

    /// 오늘 결제되는 구독을 하루에 한 번만 알린다. 여러 건이면 서로 가리지 않도록 하나로 묶는다.
    private func announcePayments(_ calendar: Calendar) {
        cancelNoticeTimer()
        let due = data.subscriptions.filter {
            $0.nextPayment(from: today) == today && !isRecorded($0, today) && ($0.noticed.map { $0 < today } ?? true)
        }
        guard !due.isEmpty, !isLocked else { return }
        let date = now()
        if let opening = calendar.date(bySettingHour: Self.noticeHour, minute: 0, second: 0, of: date), date < opening {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(wallDeadline: .now() + opening.timeIntervalSince(date), leeway: .seconds(30))
            timer.setEventHandler { [weak self] in self?.refresh() }
            timer.activate()
            noticeTimer = timer
            return
        }
        let ids = Set(due.map(\.id))
        change { data in
            for index in data.subscriptions.indices where ids.contains(data.subscriptions[index].id) {
                data.subscriptions[index].noticed = today
            }
        }
        notices.post(Notice(
            id: "life.payment", symbol: "creditcard.fill",
            text: due.count == 1 ? L10n.tr("오늘 결제 %@", due[0].name) : L10n.tr("오늘 결제 %lld건", due.count), duration: 10))
    }

    private func cancelNoticeTimer() {
        noticeTimer?.cancel()
        noticeTimer = nil
    }

    // MARK: 운동

    var workoutPlan: WorkoutPlan {
        get { data.workout }
        set {
            data.workout = newValue
            save()
        }
    }
}
