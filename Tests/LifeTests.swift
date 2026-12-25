import AppKit
import Testing
@testable import MyNotch

private func day(_ year: Int, _ month: Int, _ day: Int) -> CalendarDay { CalendarDay(year: year, month: month, day: day) }

struct LifeRulesTests {
    // MARK: 습관

    @Test func weekFollowsTheUsersFirstWeekday() {
        // 2026-12-25는 금요일. 해가 바뀌는 주도 이어진다.
        #expect(LifeDates.week(of: day(2026, 12, 25), firstWeekday: 1).first == day(2026, 12, 20))
        #expect(LifeDates.week(of: day(2026, 12, 25), firstWeekday: 2).first == day(2026, 12, 21))
        #expect(LifeDates.week(of: day(2026, 12, 27), firstWeekday: 2).first == day(2026, 12, 21))
        #expect(LifeDates.week(of: day(2026, 12, 27), firstWeekday: 1).first == day(2026, 12, 27))
        #expect(LifeDates.week(of: day(2027, 1, 1), firstWeekday: 2).last == day(2027, 1, 3))
    }

    @Test func dailyStreakWaitsForTodayButBreaksOnAGap() {
        var habit = Habit(since: day(2026, 1, 1), checks: [day(2026, 2, 27), day(2026, 2, 28), day(2026, 3, 1), day(2026, 2, 25)])
        #expect(habit.streak(today: day(2026, 3, 1), firstWeekday: 2) == 3)
        #expect(habit.streak(today: day(2026, 3, 2), firstWeekday: 2) == 3)
        #expect(habit.streak(today: day(2026, 3, 3), firstWeekday: 2) == 0)
        habit.checks.remove(day(2026, 2, 28))
        #expect(habit.streak(today: day(2026, 3, 1), firstWeekday: 2) == 1)
    }

    @Test func weeklyStreakCountsWeeksThatMetTheTarget() {
        var habit = Habit(target: 2, since: day(2026, 1, 1))
        habit.checks = [day(2026, 12, 7), day(2026, 12, 13), day(2026, 12, 14), day(2026, 12, 16), day(2026, 12, 21)]
        // 이번 주는 아직 한 번뿐이라 세지 않지만 끊기지도 않는다.
        #expect(habit.streak(today: day(2026, 12, 25), firstWeekday: 2) == 2)
        habit.checks.insert(day(2026, 12, 25))
        #expect(habit.streak(today: day(2026, 12, 25), firstWeekday: 2) == 3)
        #expect(habit.streakText(today: day(2026, 12, 25), firstWeekday: 2) == "3주 연속")
        // 일요일에 시작하면 12월 13일이 다음 주로 넘어가 그 앞 주가 목표에 못 미친다.
        #expect(habit.streak(today: day(2026, 12, 25), firstWeekday: 1) == 2)
    }

    // MARK: 결제일

    @Test func paymentAtMonthEndKeepsItsOwnDay() {
        let sub = Subscription(day: 31, since: day(2026, 1, 1))
        #expect(sub.nextPayment(from: day(2026, 1, 31)) == day(2026, 1, 31))
        #expect(sub.nextPayment(from: day(2027, 2, 1)) == day(2027, 2, 28))
        #expect(sub.nextPayment(from: day(2028, 2, 1)) == day(2028, 2, 29))
        // 2월에 28일로 당겨진 뒤에도 3월에는 31일로 돌아온다.
        #expect(sub.nextPayment(from: day(2027, 3, 1)) == day(2027, 3, 31))
        #expect(sub.lastPayment(until: day(2027, 3, 30)) == day(2027, 2, 28))
        let thirtieth = Subscription(day: 30, since: day(2026, 1, 1))
        #expect(thirtieth.nextPayment(from: day(2026, 12, 31)) == day(2027, 1, 30))
        #expect(thirtieth.lastPayment(until: day(2027, 1, 29)) == day(2026, 12, 30))
    }

    @Test func yearlyPaymentOnLeapDay() {
        let sub = Subscription(cycle: .yearly, month: 2, day: 29, since: day(2024, 2, 29))
        #expect(sub.nextPayment(from: day(2027, 1, 1)) == day(2027, 2, 28))
        #expect(sub.nextPayment(from: day(2027, 3, 1)) == day(2028, 2, 29))
        #expect(sub.nextPayment(from: day(2028, 2, 28)) == day(2028, 2, 29))
        #expect(sub.lastPayment(until: day(2028, 2, 28)) == day(2027, 2, 28))
    }

    @Test func monthlyTotalSpreadsYearlyPayments() {
        let since = day(2026, 1, 1)
        #expect(Subscription.monthlyTotal([
            Subscription(amount: 17_000, since: since), Subscription(amount: 100_000, cycle: .yearly, since: since),
        ]) == 25_333)
    }

    // MARK: 금액과 CSV

    @Test(arguments: [
        ("12000", 12_000), ("12,000", 12_000), (" 1,234,567원 ", 1_234_567), ("₩500", 500), ("1만2천", 12_000), ("1만 2천원", 12_000),
        ("3만", 30_000), ("5천", 5_000), ("3만 5,000", 35_000), ("2만500", 20_500),
    ])
    func readsAmounts(_ text: String, _ amount: Int) { #expect(Won.parse(text) == amount) }

    @Test(arguments: ["", "0", "-500", "12,00", "1,2", "12.5", "원", "만", "1만20000", "2천3000", "abc", "1e5", "99999999999999999999", "1000000000000"])
    func rejectsUnclearAmounts(_ text: String) { #expect(Won.parse(text) == nil) }

    @Test func csvQuotesAndNeutralizesFormulas() {
        let csv = Expense.csv([
            Expense(amount: 900, category: "기타", note: "@SUM(A1)", day: day(2026, 12, 3)),
            Expense(amount: 12_000, category: "식비", note: "점심, \"특\"\n둘이서", day: day(2026, 1, 2)),
            Expense(amount: 5, category: "기타", note: " =HYPERLINK(\"x\",1)", day: day(2026, 12, 4)),
            Expense(amount: 6, category: "기타", note: "-3 할인", day: day(2026, 12, 5)),
            Expense(amount: 7, category: "기타", note: "+82", day: day(2026, 12, 6)),
        ])
        #expect(csv == "\u{FEFF}날짜,금액,분류,메모\r\n2026-01-02,12000,식비,\"점심, \"\"특\"\"\n둘이서\"\r\n"
            + "2026-12-03,900,기타,'@SUM(A1)\r\n2026-12-04,5,기타,\"' =HYPERLINK(\"\"x\"\",1)\"\r\n"
            + "2026-12-05,6,기타,'-3 할인\r\n2026-12-06,7,기타,'+82\r\n")
        #expect(Array(Data(csv.utf8).prefix(3)) == [0xEF, 0xBB, 0xBF])
    }

    @Test func workoutSteps() {
        let plan = WorkoutPlan(emomMinutes: 2, amrapMinutes: 3, work: 20, rest: 10, rounds: 3)
        #expect(plan.steps(.interval).map(\.seconds) == [3, 20, 10, 20, 10, 20])
        #expect(plan.steps(.emom).map(\.round) == [1, 1, 2])
        #expect(plan.seconds(.interval) == 80)
        #expect(plan.seconds(.amrap) == 180)
        #expect(WorkoutPlan(rest: 0, rounds: 2).steps(.interval).map(\.phase) == [.ready, .work, .work])
    }
}

@Suite(.serialized)
final class LifeModuleTests {
    final class Clock {
        var now = try! Date("2026-12-25T03:00:00Z", strategy: .iso8601)  // 서울 금요일 정오
        var uptime: TimeInterval = 1000
        var zone = TimeZone(identifier: "Asia/Seoul")!
        var sounds: [WorkoutSound] = []
        func set(_ iso: String) { now = try! Date(iso, strategy: .iso8601) }
        var calendar: Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            calendar.firstWeekday = 2
            return calendar
        }
    }

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let clock = Clock()
    let center = NotificationCenter()
    let notices = NoticeCenter()
    var modules: [LifeModule] = []

    isolated deinit {
        modules.forEach { $0.stop() }
        try? FileManager.default.removeItem(at: directory)
    }

    /// 앱을 새로 실행한 것과 같다.
    func launch() -> LifeModule {
        modules.forEach { $0.stop() }
        let clock = clock
        let module = LifeModule(
            notices: notices, directory: directory, notificationCenters: [center],
            now: { clock.now }, calendar: { clock.calendar }, uptime: { clock.uptime }, playSound: { clock.sounds.append($0) })
        module.start()
        modules.append(module)
        return module
    }

    // MARK: 습관

    @Test func checksSurviveRelaunchAndEditing() throws {
        let module = launch()
        #expect(module.homeCard == nil)
        #expect(!module.commitHabit(Habit(name: "  ", since: module.today)))
        module.commitHabit(Habit(name: " 달리기 ", target: 3, since: module.today))
        let habit = try #require(module.data.habits.first)
        #expect(habit.name == "달리기")
        var draft = habit
        draft.name = "아침 달리기"
        module.toggle(habit, on: day(2026, 12, 25))
        module.toggle(habit, on: day(2026, 12, 21))
        module.toggle(habit, on: day(2026, 12, 26))  // 내일
        module.commitHabit(draft)

        let relaunched = launch()
        #expect(relaunched.homeCard != nil)
        #expect(relaunched.data.habits.first?.name == "아침 달리기")
        #expect(relaunched.data.habits.first?.checks == [day(2026, 12, 25), day(2026, 12, 21)])
        relaunched.toggle(habit, on: day(2026, 12, 25))
        #expect(relaunched.data.habits.first?.checks == [day(2026, 12, 21)])
        relaunched.deleteHabit(habit.id)
        #expect(launch().data.habits.isEmpty)
    }

    @Test func weekProgressIgnoresExtraDaysAndLaterHabits() {
        let module = launch()
        module.commitHabit(Habit(name: "가", target: 1, since: module.today))
        module.commitHabit(Habit(name: "나", target: 4, since: module.today))
        for date in 21...25 { module.toggle(module.data.habits[0], on: day(2026, 12, date)) }
        #expect(module.weekProgress == (1, 5))
        module.weeksBack = 1
        #expect(module.weekProgress == (0, 0))
        module.toggle(module.data.habits[1], on: day(2026, 12, 14))
        #expect(module.weekProgress == (1, 4))
        module.didOpen()
        #expect(module.weeksBack == 0)
    }

    @Test func dayChangesAtMidnightAndWithTheTimeZone() async throws {
        let module = launch()
        clock.set("2026-12-25T15:00:00Z")
        center.post(name: .NSCalendarDayChanged, object: nil)
        try await waitUntil { module.today == day(2026, 12, 26) }
        clock.zone = TimeZone(identifier: "America/New_York")!
        center.post(name: .NSSystemTimeZoneDidChange, object: nil)
        try await waitUntil { module.today == day(2026, 12, 25) }
        clock.set("2026-12-28T15:00:00Z")
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await waitUntil { module.today == day(2026, 12, 28) }
        module.stop()
        clock.set("2026-12-30T15:00:00Z")
        center.post(name: .NSCalendarDayChanged, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(module.today == day(2026, 12, 28))
    }

    // MARK: 지출

    @Test func expensesByMonthAndCategory() throws {
        let module = launch()
        #expect(!module.commitExpense(ExpenseDraft(amount: "만이천")))
        #expect(module.expenseProblem != nil)
        #expect(module.data.expenses.isEmpty)
        module.commitExpense(ExpenseDraft(amount: "1만2천", category: "식비", note: " 점심 "))
        module.commitExpense(ExpenseDraft(amount: "3,000", category: "교통"))
        module.commitExpense(ExpenseDraft(amount: "4,000", category: "식비"))
        #expect(module.expenses.map(\.day) == Array(repeating: day(2026, 12, 25), count: 3))
        #expect(module.expenses.last?.note == "점심")
        #expect(LifeModule.byCategory(module.expenses).map(\.amount) == [16_000, 3_000])
        #expect(!module.canShowNextMonth)

        // 지난달로 적으면 그 달을 보여 준다.
        module.commitExpense(ExpenseDraft(amount: "500", day: day(2026, 11, 30)))
        #expect(module.month == SpendingMonth(year: 2026, month: 11))
        #expect(module.expenses.map(\.amount) == [500])
        #expect(module.canShowNextMonth)

        let expense = try #require(module.expenses.first)
        module.editExpense(expense)
        var draft = try #require(module.editingExpense)
        draft.amount = "700"
        module.commitExpense(draft)
        #expect(launch().data.expenses.count == 4)
        let relaunched = launch()
        #expect(relaunched.data.expenses.first { $0.id == expense.id }?.amount == 700)
        relaunched.deleteExpense(expense.id)
        #expect(relaunched.data.expenses.count == 3)
    }

    func subscribe(_ module: LifeModule, _ name: String = "넷플릭스", day: Int) -> Subscription {
        var draft = module.newSubscription()
        (draft.name, draft.amount, draft.day) = (name, 17_000, day)
        module.commitSubscription(draft)
        return module.data.subscriptions.last!
    }

    @Test func paymentIsRecordedOnlyWhenAskedAndOnlyOnce() throws {
        let module = launch()
        var sub = subscribe(module, day: 25)
        #expect(module.data.expenses.isEmpty)
        #expect(module.pendingPayment(sub) == day(2026, 12, 25))
        module.recordPayment(sub, due: day(2026, 12, 25))
        module.recordPayment(sub, due: day(2026, 12, 25))
        #expect(module.data.expenses.map(\.amount) == [17_000])
        #expect(module.pendingPayment(sub) == nil)
        #expect(module.nextPayment(sub) == day(2027, 1, 25))

        // 기록한 지출의 날짜를 고치거나 결제일을 옮겨도 같은 달의 결제는 다시 묻지 않는다.
        module.editExpense(module.data.expenses[0])
        var draft = try #require(module.editingExpense)
        draft.day = day(2026, 11, 3)
        module.commitExpense(draft)
        module.didOpen()
        #expect(module.pendingPayment(sub) == nil)
        sub.day = 20
        module.commitSubscription(sub)
        #expect(module.pendingPayment(sub) == nil)
        module.recordPayment(sub, due: day(2026, 12, 20))
        #expect(launch().data.expenses.count == 1)

        // 지우면 다시 적을 수 있다.
        let relaunched = launch()
        relaunched.deleteExpense(relaunched.data.expenses[0].id)
        #expect(relaunched.pendingPayment(sub) == day(2026, 12, 20))
    }

    @Test func missedPaymentIsOfferedInItsMonthButNotBeforeRegistration() {
        let module = launch()
        let sub = subscribe(module, day: 31)
        #expect(module.pendingPayment(sub) == nil)
        clock.set("2027-02-10T03:00:00Z")
        module.didOpen()
        #expect(module.pendingPayment(sub) == day(2027, 1, 31))
        module.monthsBack = 2
        #expect(module.pendingPayment(sub) == day(2026, 12, 31))
        module.monthsBack = 3
        #expect(module.pendingPayment(sub) == nil)
    }

    @Test func paymentNoticeOncePerDay() {
        clock.set("2026-12-24T03:00:00Z")
        let module = launch()
        let first = subscribe(module, day: 25)
        #expect(notices.current == nil)
        // 자정에는 알리지 않고 아침까지 기다린다.
        clock.set("2026-12-24T15:00:00Z")
        module.didOpen()
        #expect(notices.current == nil)
        clock.set("2026-12-25T00:00:00Z")
        module.didOpen()
        #expect(notices.current?.text == "오늘 결제 넷플릭스")
        notices.cancel(id: "life.payment")
        module.didOpen()
        launch().didOpen()
        #expect(notices.current == nil)

        // 이미 적은 결제는 알리지 않고, 같은 날의 여러 결제는 하나로 묶는다.
        let relaunched = launch()
        clock.set("2027-01-25T03:00:00Z")
        relaunched.didOpen()
        #expect(notices.current?.text == "오늘 결제 넷플릭스")
        notices.cancel(id: "life.payment")
        clock.set("2027-02-20T03:00:00Z")
        _ = subscribe(relaunched, "음악", day: 25)
        _ = subscribe(relaunched, "신문", day: 25)
        clock.set("2027-02-25T03:00:00Z")
        relaunched.recordPayment(first, due: day(2027, 2, 25))
        relaunched.didOpen()
        #expect(notices.current?.text == "오늘 결제 2건")
    }

    @Test func eraseAndExport() async throws {
        let module = launch()
        module.commitHabit(Habit(name: "독서", since: module.today))
        module.setBudget(800_000)
        _ = subscribe(module, day: 1)
        module.commitExpense(ExpenseDraft(amount: "1000", note: "=1+1"))
        let url = directory.appending(path: "지출.csv")
        try await module.exportExpenses(to: url)
        #expect(try Data(contentsOf: url) == Data("\u{FEFF}날짜,금액,분류,메모\r\n2026-12-25,1000,식비,'=1+1\r\n".utf8))
        await #expect(throws: (any Error).self) { try await module.exportExpenses(to: directory.appending(path: "없는 폴더/a.csv")) }

        module.eraseSpending(includingSubscriptions: false)
        #expect(module.data.expenses.isEmpty)
        #expect(module.data.subscriptions.count == 1)
        module.eraseSpending(includingSubscriptions: true)
        let relaunched = launch()
        #expect(relaunched.data.subscriptions.isEmpty)
        #expect(relaunched.data.budget == nil)
        #expect(relaunched.data.habits.count == 1)
    }

    // MARK: 저장 실패

    @Test func unreadableFileIsNeverOverwritten() throws {
        launch().commitExpense(ExpenseDraft(amount: "1000"))
        modules.forEach { $0.stop() }
        let file = directory.appending(path: "life.json"), original = try Data(contentsOf: file)
        let files = FileManager.default
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let module = launch()
        #expect(module.isLocked)
        module.commitExpense(ExpenseDraft(amount: "2000"))
        module.workoutPlan.rounds = 3
        #expect(module.data.expenses.isEmpty)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == original)
        module.problem?.action()
        #expect(module.problem == nil)
        #expect(module.data.expenses.map(\.amount) == [1000])
    }

    @Test func corruptFileIsKeptAndReported() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{깨짐".utf8).write(to: directory.appending(path: "life.json"))
        let module = launch()
        #expect(module.wasCorrupt)
        module.commitExpense(ExpenseDraft(amount: "1000"))
        #expect(!module.isUnsaved)
        let kept = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains("corrupt") }
        #expect(kept.count == 1)
        module.problem?.action()
        #expect(module.problem == nil)
    }

    @Test func failedSaveIsReportedAndRetried() throws {
        let module = launch()
        // 저장할 폴더 자리를 파일이 막고 있다.
        try Data().write(to: directory)
        module.commitExpense(ExpenseDraft(amount: "1000"))
        #expect(module.isUnsaved)
        try FileManager.default.removeItem(at: directory)
        module.problem?.action()
        #expect(module.problem == nil)
        #expect(launch().data.expenses.count == 1)
    }

    // MARK: 운동

    @Test func intervalRunsThroughItsPhases() {
        let module = launch(), timer = module.workout
        #expect(module.compact == nil)
        module.workoutPlan = WorkoutPlan(work: 20, rest: 10, rounds: 2)
        timer.start(.interval, plan: module.workoutPlan)
        #expect(module.compact == CompactContent(symbol: "figure.run", text: "준비 3"))
        #expect(clock.sounds.isEmpty)
        clock.uptime += 3
        timer.check()
        #expect(module.compact == CompactContent(symbol: "figure.run", text: "1/2 0:20"))
        clock.uptime += 19.5
        timer.check()
        #expect(timer.remaining == 1)
        #expect(clock.sounds == [.work])
        clock.uptime += 0.5
        timer.check()
        #expect(timer.step?.phase == .rest)
        #expect(clock.sounds == [.work, .rest])
        clock.uptime += 10
        timer.check()
        #expect(timer.step == WorkoutStep(phase: .work, seconds: 20, round: 2))
        clock.uptime += 20
        timer.check()
        #expect(module.compact == nil)
        #expect(clock.sounds == [.work, .rest, .work, .finish])
        #expect(notices.current?.text == "운동 끝")
        #expect(timer.lastFinish == "인터벌 2라운드 완료")
        #expect(launch().workoutPlan.work == 20)
    }

    @Test func pausedWorkoutDoesNotAdvance() {
        let timer = launch().workout
        timer.start(.amrap, plan: WorkoutPlan(amrapMinutes: 1))
        clock.uptime += 13.25
        timer.pause()
        #expect(timer.remaining == 50)
        clock.uptime += 5000
        timer.check()
        #expect(timer.remaining == 50)
        #expect(timer.compact?.symbol == "pause.fill")
        timer.resume()
        clock.uptime += 49.5
        timer.check()
        #expect(timer.remaining == 1)
        timer.count(-1)
        timer.count(1)
        timer.count(1)
        clock.uptime += 0.5
        timer.check()
        #expect(timer.lastFinish == "AMRAP 1분 · 2라운드 완료")
    }

    @Test func sleepAndClockChange() async throws {
        let module = launch(), timer = module.workout
        timer.start(.emom, plan: WorkoutPlan(emomMinutes: 10))
        clock.now += 86_400
        center.post(name: .NSSystemClockDidChange, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(timer.step?.phase == .ready)
        // 세 라운드를 자는 동안 지나도 소리는 한 번만 난다.
        clock.uptime += 3 + 200
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await waitUntil { timer.step?.round == 4 }
        #expect(timer.remaining == 40)
        #expect(clock.sounds == [.work])
        clock.uptime += 9999
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await waitUntil { timer.step == nil }
        #expect(clock.sounds == [.work, .finish])
    }

    @Test func workoutTicksByItselfAndEndsWithTheModule() async throws {
        let module = launch(), start = Date()
        let real = WorkoutTimer(uptime: { Date().timeIntervalSince(start) }, playSound: { _ in }, finished: {})
        real.start(.emom, plan: WorkoutPlan())
        try await waitUntil { real.remaining == 2 }
        real.stop()
        module.workout.start(.emom, plan: WorkoutPlan())
        module.stop()
        #expect(module.compact == nil)
    }
}
