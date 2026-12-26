import Foundation
import Testing
@testable import MyNotch

@Suite(.serialized)
struct LocalizationTests {
    private func hasHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }
    }

    @Test func englishBundleResolvesEveryModuleTitles() {
        L10n.withLanguage(.en) {
            #expect(L10n.isEnglish)
            let expected: [String: String] = [
                "home": "Home",
                "media": "Media",
                "shelf": "Files",
                "clipboard": "Clipboard",
                "timer": "Timer",
                "notes": "Notes",
                "calendar": "Calendar",
                "mirror": "Mirror",
                "tasks": "Tasks",
                "system": "System",
                "audio": "Sound",
                "workspace": "Workspace",
                "developer": "Developer",
                "research": "Research",
                "usage": "Usage",
                "life": "Life",
                "automation": "Automation",
            ]
            let modules = makeModules(notices: NoticeCenter())
            #expect(modules.count == expected.count)
            for module in modules {
                #expect(module.title == expected[module.id], "Unexpected title for \(module.id): \(module.title)")
                #expect(!hasHangul(module.title), "Hangul leaked in \(module.id): \(module.title)")
            }
        }
    }

    @Test func dataHelpersSwitchBetweenKoreanAndEnglish() {
        let now = Date(timeIntervalSince1970: 1_799_025_240)
        let deadline = Deadline(title: "Paper", date: now.addingTimeInterval(3 * 86_400), zone: Deadline.aoe)
        let past = Deadline(title: "Past", date: now.addingTimeInterval(-3600), zone: Deadline.aoe)
        let today = CalendarDay(year: 2026, month: 12, day: 25)
        let habitDaily = Habit(name: "Run", target: 7, since: today, checks: [today])
        let habitWeekly = Habit(name: "Gym", target: 3, since: today)

        L10n.withLanguage(.en) {
            #expect(!hasHangul(Deadline.text(deadline.date, in: .gmt, now: now)))
            #expect(past.dDay(now: now, in: .gmt) == "Past")
            #expect(!hasHangul(Deadline.zoneName("Asia/Seoul")))
            #expect(!hasHangul(today.dueText(from: today)))
            #expect(LifeDates.weekdays == ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"])
            #expect(!hasHangul(LifeDates.text(today)))
            #expect(Won.text(12_000) == "₩12,000")
            #expect(!hasHangul(habitDaily.targetText))
            #expect(habitDaily.streakText(today: today, firstWeekday: 2).map { !hasHangul($0) } == true)
            #expect(!hasHangul(habitWeekly.targetText))
            #expect(!hasHangul(Expense.displayName("식비")))
            #expect(!hasHangul(Subscription.Cycle.monthly.title))
            #expect(!hasHangul(Subscription(name: "Sub", amount: 1000, cycle: .monthly, month: 1, day: 15, since: today).cycleText))
        }

        L10n.withLanguage(.ko) {
            #expect(past.dDay(now: now, in: .gmt) == "지남")
            #expect(Deadline.zoneName("Asia/Seoul") == "한국")
            #expect(today.dueText(from: today) == "오늘까지")
            #expect(LifeDates.weekdays == ["일", "월", "화", "수", "목", "금", "토"])
            #expect(LifeDates.text(today) == "12월 25일")
            #expect(Won.text(12_000) == "12,000원")
            #expect(habitDaily.targetText == "매일")
            #expect(Expense.displayName("식비") == "식비")
            #expect(Subscription.Cycle.monthly.title == "매월")
        }
    }

    @Test func appSettingsLanguageDefaultsAndPersists() {
        let defaults = MemoryDefaults()
        let first = AppSettings(defaults: defaults)
        #expect(first.language == .system)
        L10n.withLanguage(.ko) {
            first.language = .en
            #expect(L10n.language == .en)
            let second = AppSettings(defaults: defaults)
            #expect(second.language == .en)
        }
        #expect(L10n.language == .system)
    }
}
