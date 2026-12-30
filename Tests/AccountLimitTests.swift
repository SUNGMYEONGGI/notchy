import SwiftUI
import Testing
@testable import MyNotch

extension UsageFixture {
    /// 실제 프로그램 대신 답을 적어 주는 스크립트를 쓴다. 부를 때마다 `calls` 파일에 한 글자를 더한다.
    func install(claude: String? = nil, codex: String? = nil) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (tool, body) in [(AITool.claude, claude), (.codex, codex)] {
            let file = directory.appending(path: tool.rawValue)
            try? FileManager.default.removeItem(at: file)
            guard let body else { continue }
            try "#!/bin/sh\nprintf x >> '\(directory.path)/calls-\(tool.rawValue)'\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
    }

    func useFakeTools() {
        limitReader = LimitReader(paths: [.claude: [directory.appending(path: "claude").path], .codex: [directory.appending(path: "codex").path]], timeout: .seconds(60))
        launch()
        (module.readsTokens, module.readsLimits) = (true, true)
    }

    func calls(_ tool: AITool) -> Int { (try? String(contentsOf: directory.appending(path: "calls-\(tool.rawValue)"), encoding: .utf8))?.count ?? 0 }

    /// 5시간 한도는 정오에서 한 시간 뒤, 주간 한도는 사흘 뒤에 다시 채워진다.
    static func claudeAnswer(session: Int = 18, scoped: Bool = false) -> String {
        let model = scoped ? #",{"kind":"weekly_scoped","group":"weekly","percent":12,"resets_at":null,"scope":{"model":{"id":null,"display_name":"Opus"}}},{"kind":"weekly_scoped","group":"weekly","percent":91,"resets_at":"2027-01-08T04:00:00+00:00","scope":{"model":{"id":null,"display_name":"Fable"},"surface":null}}"# : ""
        return """
            cat <<'END'
            {"type":"system","subtype":"init"}
            {"type":"assistant","usage_report":{"session":{},"rate_limits":{"limits":[{"kind":"session","group":"session","percent":\(session),"resets_at":"2027-01-05T03:59:59.812+00:00","scope":null},{"kind":"weekly_all","group":"weekly","percent":55,"resets_at":"2027-01-08T04:00:00+00:00","scope":null}\(model)]}}}
            {"type":"result","subtype":"success"}
            END
            """
    }

    /// 진짜처럼 요청 세 줄을 다 받아야 답하고, 입력이 끝나야 꺼진다.
    static let codexAnswer = """
        read a; read b; read c
        echo '{"id":1,"result":{"platformOs":"macos"}}'
        echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":98,"windowDurationMins":300,"resetsAt":1799121600},"secondary":{"usedPercent":31,"windowDurationMins":10080,"resetsAt":1799380800}}}}'
        cat > /dev/null
        """
}

struct AccountLimitTests {
    @Test func asksBothToolsOnlyAfterTheUserTurnsItOn() async throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        try f.install(claude: UsageFixture.claudeAnswer(scoped: true), codex: UsageFixture.codexAnswer)
        f.useFakeTools()
        f.module.readsLimits = false
        await f.module.loadLimits()
        #expect(f.calls(.claude) == 0 && f.calls(.codex) == 0)
        f.module.readsLimits = true
        await f.module.loadLimits()
        #expect(f.module.limits(.claude).map(\.percentLeft) == [82, 45, 9, 88])
        #expect(f.module.limits(.claude).map(\.model) == [nil, nil, "Fable", "Opus"])
        #expect(f.module.limits(.codex).map(\.percentLeft) == [2, 69])
        #expect(f.module.limits(.codex).map(\.minutes) == [300, 10_080])
        #expect(f.module.limits(.claude).first?.resetsAt == f.now + 3600)
        #expect(f.module.limits(.codex).first?.resetsAt == f.now + 3600)
        f.module.readsLimits = false
        #expect(f.module.accounts.isEmpty)
    }

    @Test func asksAgainAfterTheIntervalOrAReset() async throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        try f.install(claude: UsageFixture.claudeAnswer())
        f.useFakeTools()
        await f.module.loadLimits()
        await f.module.loadLimits()
        #expect(f.calls(.claude) == 1)
        f.now += UsageModule.limitInterval
        await f.module.loadLimits()
        #expect(f.calls(.claude) == 2)
        // 5시간 한도가 다시 채워지기 1분 전에 읽고, 채워진 뒤에는 간격을 기다리지 않는다.
        f.now += 3600 - UsageModule.limitInterval - 60
        await f.module.loadLimits()
        f.now += 90
        #expect(f.module.limits(.claude).map(\.minutes) == [10_080])
        await f.module.loadLimits()
        #expect(f.calls(.claude) == 4)
        // 그래도 예전 값이 오면 되풀이해 묻지 않는다.
        f.now += 30
        await f.module.loadLimits()
        #expect(f.calls(.claude) == 4)
    }

    @Test func aFailureKeepsTheLastValues() async throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        try f.install(claude: UsageFixture.claudeAnswer(), codex: "exit 1")
        f.useFakeTools()
        await f.module.loadLimits()
        let first = f.now
        #expect(f.module.accounts[.codex] == .init(isFailed: true))
        // API 키로 쓰면 요금제 한도가 없다.
        try f.install(claude: #"echo '{"type":"assistant","usage_report":{"session":{},"rate_limits":null}}'"#)
        f.now += UsageModule.limitInterval
        await f.module.loadLimits()
        #expect(f.module.accounts[.claude]?.isFailed == true && f.module.accounts[.claude]?.readAt == first)
        #expect(f.module.limits(.claude).count == 2)
        #expect(f.module.accounts[.codex] == nil, "지운 도구는 사라진다")
    }

    /// 로그아웃한 Codex는 오류를 답하고 입력이 끝나기를 기다린다. 오류에서는 `id`가 맨 뒤에 온다.
    @Test func anErrorAnswerDoesNotWaitForTheTimeout() async throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        try f.install(codex: #"read a; read b; read c; echo '{"error":{"code":-32600,"message":"no"},"id":2}'; cat > /dev/null; "# + "printf x >> '\(f.directory.path)/calls-codex'")
        f.useFakeTools()
        await f.module.loadLimits()
        #expect(f.module.accounts[.codex] == .init(isFailed: true))
        #expect(f.calls(.codex) == 2, "시간 제한으로 끝내지 않고 입력을 닫아 스스로 끝나게 했다")
    }

    /// 화면을 처음 열면 토큰을 읽는 동안 내용이 바뀌어도 한 번만 묻는다.
    @Test func openingTheViewAsksOnce() async throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        try f.claude("a", id: "1")
        try f.install(claude: "sleep 0.5\n" + UsageFixture.claudeAnswer())
        f.useFakeTools()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TokenView(module: f.module))
        window.orderFrontRegardless()
        defer { window.close() }
        try await waitUntil { f.module.tokens != nil && f.module.hasTriedLimits }
        #expect(f.module.limits(.claude).count == 2 && f.calls(.claude) == 1)
    }

    @Test func missingToolsShowNothing() async throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        f.module.readsLimits = true
        #expect(!f.module.hasTriedLimits)
        await f.module.loadLimits()
        #expect(f.module.hasTriedLimits && f.module.accounts.isEmpty)
    }

    /// 화면을 닫으면 멈추고, 실패로 남기지 않아 다음에 바로 다시 묻는다.
    @Test func closingTheViewIsNotAFailure() async throws {
        let f = UsageFixture(recording: false)
        defer { f.close() }
        try f.install(claude: "sleep 30")
        f.useFakeTools()
        let task = Task { await f.module.loadLimits() }
        try await waitUntil { f.calls(.claude) == 1 }
        task.cancel()
        await task.value
        #expect(f.module.accounts.isEmpty && !f.module.hasTriedLimits)
    }

    @Test func warnsFromTwentyPercentLeft() {
        let limits = [0, 79.4, 79.5, 100, 130, -5].map { AccountLimit(usedPercent: $0, minutes: 300) }
        #expect(limits.map(\.percentLeft) == [100, 21, 20, 0, 0, 100])
        #expect(limits.map(\.isLow) == [false, false, true, true, true, false])
    }
}
