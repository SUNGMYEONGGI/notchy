import SwiftUI
import Testing
@testable import MyNotch

/// 생활 화면. `galleryFolder`가 있을 때만 그린다.
@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct LifeGallery {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    final class Clock { var uptime: TimeInterval = 1000 }
    let clock = Clock()

    /// 2026년 12월 25일 금요일 정오(서울).
    func module(_ name: String = UUID().uuidString) -> LifeModule {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        calendar.firstWeekday = 2
        let module = LifeModule(
            notices: NoticeCenter(), directory: directory.appending(path: name), notificationCenters: [],
            now: { Date(timeIntervalSince1970: 1_798_167_600) }, calendar: { [calendar] in calendar },
            uptime: { [clock] in clock.uptime }, playSound: { _ in })
        module.start()
        return module
    }

    func day(_ day: Int, _ month: Int = 12, _ year: Int = 2026) -> CalendarDay { CalendarDay(year: year, month: month, day: day) }

    func fillHabits(_ module: LifeModule) {
        let habits: [(String, Int, [Int])] = [
            ("아침 달리기 3km", 3, [21, 23, 25, 14, 16, 18, 8, 10, 12]), ("영어 원서 20쪽 읽기", 7, Array(12...24)),
            ("잠들기 전에 휴대전화 다른 방에 두고 책 읽기", 5, [21, 22, 24]), ("물 2리터", 7, [21, 23, 24, 25]), ("근력 운동", 2, [22]),
        ]
        for (name, target, days) in habits {
            module.commitHabit(Habit(name: name, target: target, since: day(1)))
            days.forEach { module.toggle(module.data.habits.last!, on: day($0)) }
        }
    }

    func fillSpending(_ module: LifeModule, budget: Int? = 800_000) {
        module.setBudget(budget)
        let items: [(String, String, String, Int)] = [
            ("89,000", "생활", "겨울 이불과 베개 커버 세트 교환 차액까지 한 번에 결제", 2), ("52,300", "식비", "장보기", 5), ("120,000", "문화", "연말 공연", 11),
            ("33,000", "건강", "치과", 15), ("1450", "교통", "", 22), ("68,900", "식비", "가족 저녁", 24), ("4,500", "식비", "커피", 25),
        ]
        for (amount, category, note, date) in items { module.commitExpense(ExpenseDraft(amount: amount, category: category, note: note, day: day(date))) }
        let subscriptions: [(String, Int, Subscription.Cycle, Int, Int)] = [
            ("넷플릭스", 17_000, .monthly, 1, 25), ("음악 스트리밍 가족 요금제", 16_900, .monthly, 1, 31), ("클라우드 저장 공간", 99_000, .yearly, 2, 29),
            ("신문", 9_900, .monthly, 1, 3),
        ]
        for (name, amount, cycle, month, date) in subscriptions {
            module.commitSubscription(Subscription(name: name, amount: amount, cycle: cycle, month: month, day: date, since: day(20)))
        }
    }

    @Test func habits() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let module = module()
        try await snapshot("life-habits-empty", [module])
        fillHabits(module)
        try await snapshot("life-habits", [module])
        try await snapshot("life-habits-small", [module], size: .small)
        try await snapshot("life-habits-large", [module], size: .large)
        module.editingHabit = module.data.habits[1]
        // 열 때 이번 주로 돌아가므로 열린 뒤에 바꾼다.
        Task { try? await Task.sleep(for: .milliseconds(150)); module.weeksBack = 1 }
        try await snapshot("life-habits-edit", [module], wait: .milliseconds(600))
        try await snapshot("life-home", [HomeModule(), module], size: .small)
    }

    @Test func spending() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let module = module()
        module.part = .spending
        try await snapshot("life-spending-empty", [module])
        fillSpending(module)
        try await snapshot("life-spending", [module])
        try await snapshot("life-spending-small", [module], size: .small)
        module.setBudget(300_000)
        module.recordPayment(module.data.subscriptions[0], due: day(25))
        module.editExpense(module.data.expenses[5])
        try await snapshot("life-spending-over", [module])
        module.editingExpense = nil
        Task { try? await Task.sleep(for: .milliseconds(150)); module.commitExpense(ExpenseDraft(amount: "12,00")) }
        try await snapshot("life-spending-invalid-small", [module], size: .small, wait: .milliseconds(600))
    }

    @Test func workout() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let module = module(), timer = module.workout
        module.part = .workout
        try await snapshot("life-workout", [module])
        try await snapshot("life-workout-small", [module], size: .small)
        timer.start(.interval, plan: module.workoutPlan)
        try await snapshot("life-workout-ready", [module])
        clock.uptime += 3 + 60 * 2 + 17
        timer.check()
        try await snapshot("life-workout-work", [module])
        clock.uptime += 30
        timer.check()
        timer.pause()
        try await snapshot("life-workout-rest-small", [module], size: .small)
        timer.start(.amrap, plan: module.workoutPlan)
        clock.uptime += 200
        timer.check()
        (0..<12).forEach { _ in timer.count(1) }
        try await snapshot("life-workout-amrap-small", [module], size: .small)
    }

    @Test func problems() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        // 저장할 자리를 폴더가 막고 있다.
        try FileManager.default.createDirectory(at: directory.appending(path: "blocked/life.json/x"), withIntermediateDirectories: true)
        let locked = module("blocked")
        try await snapshot("life-locked-small", [locked], size: .small)
        let parent = directory.appending(path: "unsaved")
        try Data().write(to: parent)
        let unsaved = module("unsaved")
        fillHabits(unsaved)
        fillSpending(unsaved)
        try await snapshot("life-unsaved-habits-small", [unsaved], size: .small)
        unsaved.part = .spending
        try await snapshot("life-unsaved-spending-small", [unsaved], size: .small)
        unsaved.part = .workout
        try await snapshot("life-unsaved-workout-small", [unsaved], size: .small)
    }

    /// 설정 창은 실제 창 안에서만 그려져 따로 저장한다.
    @Test func settings() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let module = module()
        fillSpending(module)
        let view = NSHostingView(rootView: LifeSettingsView(module: module).frame(width: 500, height: 820))
        view.frame = CGRect(x: 0, y: 0, width: 500, height: 820)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        try await Task.sleep(for: .milliseconds(300))
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: #require(galleryFolder).appending(path: "life-settings.png"))
    }
}
