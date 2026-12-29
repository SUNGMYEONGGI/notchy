import Foundation
import Testing
@testable import MyNotch

extension UsageFixture {
    private func append(_ line: String, to path: String) throws {
        let file = directory.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = (try? Data(contentsOf: file)) ?? Data()
        data += Data(line.utf8)
        try data.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
    }

    /// `newline`이 없으면 아직 쓰는 중인 줄이다.
    func claude(
        _ file: String, id: String, model: String = "claude-opus-5-6", at time: String = "2027-01-05T02:00:00.000Z",
        input: Int = 100, output: Int = 10, cached: Int = 5000, newline: Bool = true
    ) throws {
        try append(#"{"type":"assistant","timestamp":"\#(time)","message":{"id":"\#(id)","model":"\#(model)","content":[{"type":"text","text":"비밀"}],"usage":{"input_tokens":1,"cache_creation_input_tokens":\#(input - 1),"cache_read_input_tokens":\#(cached),"output_tokens":\#(output)}}}"#
            + (newline ? "\n" : ""), to: ".claude/projects/p/\(file).jsonl")
    }

    func codex(
        _ file: String, folder: String = "sessions/2027/01/05", total: Int, input: Int, cached: Int, output: Int,
        at time: String = "2027-01-05T02:00:00.000Z", used: Double = 96, turn: Bool = true
    ) throws {
        let usage = #"{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":\#(output),"total_tokens":\#(total)}"#
        // 5시간 한도는 정오에서 한 시간 뒤, 주간 한도는 사흘 뒤에 다시 채워진다.
        let reset = 1_799_118_000 + 3600
        try append((turn ? #"{"type":"turn_context","timestamp":"\#(time)","payload":{"model":"gpt-6.3-astra"}}"# + "\n" : "")
            + #"{"type":"event_msg","timestamp":"\#(time)","payload":{"type":"token_count","info":{"total_token_usage":\#(usage),"last_token_usage":\#(usage)},"rate_limits":{"primary":{"used_percent":\#(used),"window_minutes":300,"resets_at":\#(reset)},"secondary":{"used_percent":47.0,"window_minutes":10080,"resets_at":\#(reset + 3 * 86_400)}}}}"# + "\n",
            to: ".codex/\(folder)/\(file).jsonl")
    }

    func text(_ line: String, to file: String) throws { try append(line, to: ".claude/projects/p/\(file).jsonl") }

    func use(_ day: Int = 5) -> [String: TokenUse] {
        Dictionary(uniqueKeysWithValues: (module.tokens?.models([self.day(day)]) ?? []).map { ($0.model.name, $0.use) })
    }
}

struct TokenTests {
    private func fixture() -> UsageFixture {
        let f = UsageFixture(recording: false)
        f.module.readsTokens = true
        return f
    }

    @Test func nothingIsReadUntilTheUserTurnsItOn() async throws {
        let f = UsageFixture()
        defer { f.close() }
        try f.claude("a", id: "1")
        f.module.subject = .ai
        await f.module.loadTokens()
        #expect(f.module.tokens == nil)
        #expect(!f.module.canGoBack)
        f.module.readsTokens = true
        await f.module.loadTokens()
        #expect(f.use().count == 1)
        #expect(f.module.canGoBack)
        f.launch()
        #expect(f.module.subject == .ai)
        #expect(f.module.readsTokens)
        f.module.readsTokens = false
        #expect(f.module.tokens == nil)
        #expect(!f.allText.contains("claude-opus"), "토큰 기록은 저장하지 않음")
    }

    @Test func claudeRepliesCountOnceOnTheirLocalDay() async throws {
        let f = fixture()
        defer { f.close() }
        try f.claude("a", id: "1")
        try f.claude("a", id: "1")
        try f.claude("b", id: "1")
        try f.claude("a", id: "2", model: "claude-haiku-5-5")
        // 서울에서는 1월 5일 0시 30분과 1월 4일 23시 30분.
        try f.claude("a", id: "3", at: "2027-01-04T15:30:00.000Z")
        try f.claude("a", id: "4", at: "2027-01-04T14:30:00.000Z")
        try f.text("깨진 줄\n\n{\"type\":\"user\",\"message\":\"\\\"assistant\\\" \\\"usage\\\"\"}\n", to: "a")
        // 깨진 음수는 0으로 본다. 입력 1만 남는다.
        try f.claude("a", id: "5", input: -500, output: -5, cached: -5)
        await f.module.loadTokens()
        #expect(f.use()["claude-opus-5-6"] == TokenUse(input: 201, output: 20, cached: 10_000))
        #expect(f.use()["claude-haiku-5-5"]?.total == 110)
        #expect(f.use(4)["claude-opus-5-6"]?.total == 110)
    }

    @Test func onlyNewLinesAreAddedAndAHalfWrittenLineWaits() async throws {
        let f = fixture()
        defer { f.close() }
        try f.claude("a", id: "1")
        try f.claude("a", id: "2", newline: false)
        await f.module.loadTokens()
        #expect(f.use()["claude-opus-5-6"]?.total == 110)
        try f.text("\n", to: "a")
        await f.module.loadTokens()
        #expect(f.use()["claude-opus-5-6"]?.total == 220)
        await f.module.loadTokens()
        #expect(f.use()["claude-opus-5-6"]?.total == 220)
    }

    /// 한 번에 읽는 크기보다 긴 줄이 있어도 뒤의 줄을 잃지 않는다.
    @Test func linesLongerThanOneReadAreKept() async throws {
        let f = fixture()
        defer { f.close() }
        try f.claude("a", id: "1")
        try f.text(#"{"type":"user","image":""# + String(repeating: "A", count: 9 << 20) + "\"}\n", to: "a")
        try f.claude("a", id: "2")
        await f.module.loadTokens()
        #expect(f.use()["claude-opus-5-6"]?.total == 220)
    }

    @Test func codexLeavesOutCachedInputAndRepeats() async throws {
        let f = fixture()
        defer { f.close() }
        try f.codex("a", total: 1100, input: 1000, cached: 900, output: 100)
        // 한도만 바뀌어 같은 값을 다시 적은 줄과, 다른 파일이 시각을 새로 찍어 이어받은 같은 응답.
        try f.codex("a", total: 1100, input: 1000, cached: 900, output: 100, at: "2027-01-05T02:10:00.000Z", used: 97)
        try f.codex("a", folder: "archived_sessions", total: 1100, input: 1000, cached: 900, output: 100, at: "2027-01-05T02:15:00.000Z")
        try f.codex("a", total: 1600, input: 400, cached: 0, output: 100, at: "2027-01-05T02:20:00.000Z", used: 98)
        await f.module.loadTokens()
        #expect(f.use() == ["gpt-6.3-astra": TokenUse(input: 500, output: 200, cached: 900)])
        #expect(f.module.tokenLimits.map(\.used) == [0.98, 0.47])
        // 다시 채워진 한도는 예전 값을 보여 주지 않는다. 화면을 띄워 두었어도 다음에 읽을 때 사라진다.
        f.now += 2 * 3600
        #expect(f.module.tokenLimits.map(\.minutes) == [10_080])
        await f.module.loadTokens()
        #expect(f.module.tokens?.limits.map(\.minutes) == [10_080])
    }

    /// 이어받은 대화는 원래 파일이 오래되어 열지 않아도 다시 세지 않는다.
    @Test func codexSkipsHistoryBeforeTheFirstTurn() async throws {
        let f = fixture()
        defer { f.close() }
        try f.codex("a", total: 1100, input: 1000, cached: 0, output: 100, turn: false)
        try f.codex("a", total: 1600, input: 400, cached: 0, output: 100)
        await f.module.loadTokens()
        #expect(f.use()["gpt-6.3-astra"]?.total == 500)
        #expect(f.module.tokenLimits.count == 2)
    }

    @Test func changingTheTimeZoneMovesTheDays() async throws {
        let f = fixture()
        defer { f.close() }
        try f.claude("a", id: "1")
        await f.module.loadTokens()
        #expect(f.use(5).count == 1)
        f.zone = TimeZone(identifier: "America/Los_Angeles")!
        await f.module.loadTokens()
        #expect(f.module.shownDays == [f.day(4)])
        #expect(f.use(4)["claude-opus-5-6"]?.total == 110)
        #expect(f.use(5).isEmpty)
    }

    @Test func goingBackReadsOlderFiles() async throws {
        let f = fixture()
        defer { f.close() }
        f.now -= 3 * 86_400
        try f.claude("old", id: "1", at: "2027-01-02T02:00:00.000Z")
        f.now += 3 * 86_400
        f.module.subject = .ai
        await f.module.loadTokens()
        #expect(f.module.tokens?.since == f.day(5))
        #expect(f.use(2).isEmpty)
        for _ in 0..<3 { f.module.go(-1) }
        await f.module.loadTokens()
        #expect(f.module.tokens?.since == f.day(2))
        #expect(f.use(2)["claude-opus-5-6"]?.total == 110)
    }

    @Test func modelNamesAreReadable() {
        let names = [
            "claude-opus-5-6": "Opus 5.6", "claude-sonnet-4-5-20250929": "Sonnet 4.5", "claude-3-5-sonnet-20241022": "Sonnet 3.5",
            "claude-opus-4-20250514": "Opus 4", "gpt-6.3-astra": "GPT-6.3 Astra", "gpt-5": "GPT-5", "gpt-5-codex": "GPT-5 Codex",
        ]
        for (raw, name) in names { #expect(TokenText.model(raw) == name) }
        for raw in ["", "o3", "gpt-4o", "gpt-5-2025-08-07", "claude-opus", "claude-opus-20250514", "claude-opus-5-6[1m]", "my-claude-opus-5-6"] {
            #expect(TokenText.model(raw) == raw)
        }
    }

    @Test func averageLeavesOutDaysToCome() {
        let week = (3...9).map { CalendarDay(year: 2027, month: 1, day: $0) }
        #expect(TokenText.average(7_000_000, week, today: week[2]) == 2_333_333)
        #expect(TokenText.average(7_000_000, week, today: week[6]) == 1_000_000)
        #expect(TokenText.average(7_000_000, week, today: CalendarDay(year: 2027, month: 1, day: 20)) == 1_000_000)
    }

    @Test func limitsWarnFromEightyPercent() {
        let high = [0, 0.79, 0.8, 1].map { TokenLimit(used: $0, minutes: 300, resetsAt: .distantFuture).isHigh }
        #expect(high == [false, false, true, true])
    }

    @Test func resetShowsTheTimeTodayAndTheDateOtherwise() throws {
        let seoul = try #require(TimeZone(identifier: "Asia/Seoul")), today = CalendarDay(year: 2027, month: 1, day: 5)
        let soon = try Date("2027-01-05T05:20:00Z", strategy: .iso8601)
        // 서울에서는 1월 6일 0시 30분, 런던에서는 아직 1월 5일이다.
        let night = try Date("2027-01-05T15:30:00Z", strategy: .iso8601)
        L10n.withLanguage(.ko) {
            #expect(TokenText.reset(soon, today: today, in: seoul) == "14:20 초기화")
            #expect(TokenText.reset(night, today: today, in: seoul) == "1월 6일 초기화")
            #expect(TokenText.reset(night, today: today, in: .gmt) == "15:30 초기화")
        }
        L10n.withLanguage(.en) {
            #expect(TokenText.reset(soon, today: today, in: seoul) == "resets 14:20")
            #expect(TokenText.reset(night, today: today, in: seoul) == "resets Jan 6")
        }
    }

    @Test func text() {
        L10n.withLanguage(.ko) {
            #expect([0, 9999, 10_000, 12_345, 1_753_000, 99_999_999, 123_000_000].map(TokenText.count) == ["0", "9999", "1만", "1.2만", "175만", "9999만", "1.2억"])
        }
        L10n.withLanguage(.en) {
            #expect([999, 1000, 12_345, 175_900, 1_753_000].map(TokenText.count) == ["999", "1K", "12.3K", "175K", "1.7M"])
        }
    }
}
