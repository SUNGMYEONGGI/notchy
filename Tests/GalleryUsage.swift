import SwiftUI
import Testing
@testable import MyNotch

/// 사용 기록 화면. `galleryFolder`가 있을 때만 그린다.
@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct UsageGallery {
    private func fill(_ f: UsageFixture) {
        let apps = ["com.apple.dt.Xcode": 1.0, "com.apple.Safari": 0.62, "com.apple.finder": 0.18, "com.apple.TextEdit": 0.09,
                    "com.example.research.assistant.desktop": 0.4, "com.apple.Notes": 0.3, "com.apple.iCal": 0.05, "com.apple.Preview": 0.003]
        let hours = [27: 2.0, 28: 5.5, 29: 4, 30: 6, 31: 3, 3: 1.2, 4: 5.4, 5: 3.3]
        for (day, hour) in hours {
            let date = day > 20 ? CalendarDay(year: 2026, month: 12, day: day) : f.day(day)
            let end = date.noon(in: f.zone) + 8 * 3600
            for (app, share) in apps { f.log.addUsage(app, seconds: hour * 3600 * share / 2.64, endingAt: end) }
            f.log.addFocus(seconds: hour * 1700, endingAt: end)
            for _ in 0..<Int(hour * 2) { f.log.setTask(UUID(), completedAt: end) }
        }
    }

    @Test func reports() async throws {
        let f = UsageFixture()
        defer { f.close() }
        fill(f)
        try await snapshot("usage-day", [f.module])
        try await snapshot("usage-day-small", [f.module], size: .small)
        f.module.period = .week
        try await snapshot("usage-week", [f.module])
        try await snapshot("usage-week-small", [f.module], size: .small)
        try await snapshot("usage-week-large", [f.module], size: .large)
        f.module.isRecording = false
        try await snapshot("usage-week-paused", [f.module])
    }

    @Test func otherStates() async throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        try await snapshot("usage-first", [f.module])
        f.log.addFocus(seconds: 3000, endingAt: f.now)
        try await snapshot("usage-first-small", [f.module], size: .small)
        f.module.isRecording = true
        try await snapshot("usage-started", [f.module])
        f.module.isRecording = false
        try Data("깨짐".utf8).write(to: f.file)
        f.launch()
        fill(f)
        try await snapshot("usage-problem-small", [f.module], size: .small)
    }

    @Test func tokens() async throws {
        let f = UsageFixture()
        defer { f.close() }
        f.module.subject = .ai
        try await snapshot("usage-ai-first-small", [f.module], size: .small)
        f.module.readsTokens = true
        await f.module.loadTokens()
        try await snapshot("usage-ai-empty-small", [f.module], size: .small)
        for (day, scale) in [(3, 2), (4, 9), (5, 5)] {
            for (model, share) in [("claude-opus-5-6", 60), ("claude-haiku-5-5", 14), ("claude-sonnet-5-6", 3)] {
                try f.claude("a", id: "\(day)\(model)", model: model, at: "2027-01-0\(day)T02:00:00.000Z",
                             input: 5000 * scale * share, output: 700 * scale * share, cached: 90_000 * scale * share)
            }
        }
        try f.codex("b", total: 300_000, input: 260_000, cached: 120_000, output: 40_000, at: "2027-01-05T02:00:00.000Z")
        try f.codex("c", total: 900_000, input: 800_000, cached: 0, output: 100_000, at: "2027-01-04T02:00:00.000Z")
        try await snapshot("usage-ai-offer-small", [f.module], size: .small)
        try f.install(claude: UsageFixture.claudeAnswer(), codex: UsageFixture.codexAnswer)
        f.useFakeTools()
        await f.module.loadTokens()
        try await snapshot("usage-ai-loading-small", [f.module], size: .small)
        await f.module.loadLimits()
        try await snapshot("usage-ai-day", [f.module])
        try await snapshot("usage-ai-day-small", [f.module], size: .small)
        f.now += UsageModule.limitInterval
        try f.install(claude: UsageFixture.claudeAnswer(scoped: true), codex: "exit 1")
        await f.module.loadLimits()
        try await snapshot("usage-ai-failed-small", [f.module], size: .small)
        f.useFakeTools()
        await f.module.loadTokens()
        await f.module.loadLimits()
        try await snapshot("usage-ai-signed-out-small", [f.module], size: .small)
        f.limitReader = LimitReader(paths: [:])
        f.launch()
        await f.module.loadTokens()
        await f.module.loadLimits()
        try await snapshot("usage-ai-not-installed-small", [f.module], size: .small)
        f.useFakeTools()
        await f.module.loadLimits()
        f.module.period = .week
        await f.module.loadTokens()
        try await snapshot("usage-ai-week", [f.module])
        try await snapshot("usage-ai-week-white", [f.module], accent: .white)
        try await snapshot("usage-ai-week-small", [f.module], size: .small)
        defer { L10n.language = .system }
        try await snapshot("usage-ai-week-small-en", [f.module], size: .small, language: .en)
        f.module.period = .day
        try await snapshot("usage-ai-day-small-en", [f.module], size: .small, language: .en)
    }

    @Test func home() async throws {
        let f = UsageFixture()
        defer { f.close() }
        try await snapshot("usage-home-started", [HomeModule(), f.module])
        fill(f)
        let timer = TimerModule(notices: f.notices, directory: f.directory.appending(path: "t"))
        let plan = PlanGallery()
        defer { try? FileManager.default.removeItem(at: plan.directory) }
        try await snapshot("usage-home-small", [HomeModule(), timer, plan.tasks(), SystemModule(notices: f.notices, bluetooth: FakeBluetooth().system), f.module], size: .small)
    }

    /// 설정 창은 노치 밖이라 따로 그린다.
    @Test func settings() async throws {
        let f = UsageFixture()
        defer { f.close() }
        fill(f)
        f.module.excludedApps = ["com.apple.Passwords"]
        let view = NSHostingView(rootView: UsageSettingsView(module: f.module).frame(width: 500, height: 820))
        view.frame = CGRect(x: 0, y: 0, width: 500, height: 820)
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let folder = try #require(galleryFolder)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appending(path: "usage-settings.png"))
    }
}
