import Foundation

/// 요금제 한도 하나. 다른 기기와 웹에서 쓴 양까지 더한 계정 전체의 값이다.
nonisolated struct AccountLimit: Equatable, Sendable {
    /// 쓴 비율. 0에서 100 사이.
    var usedPercent: Double
    var minutes: Int
    /// 아직 쓰지 않아 시작하지 않은 한도에는 없다.
    var resetsAt: Date?
    /// 한 모델에만 걸린 한도의 모델 이름.
    var model: String?

    /// 쓴 양을 반올림해 빼야 도구가 보여 주는 숫자와 더해서 100이 된다.
    var percentLeft: Int { 100 - Int(min(max(usedPercent, 0), 100).rounded()) }
    var isLow: Bool { percentLeft <= 20 }
}

/// 설치된 `claude`와 `codex`에 남은 한도를 물어본다. 모델을 부르지 않아 한도가 줄지 않는다.
/// 로그인은 두 프로그램이 스스로 하고, 이 앱은 로그인 정보를 읽지 않는다.
nonisolated struct LimitReader: Sendable {
    enum Failure: Error { case noLimits }

    var paths: [AITool: [String]] = [
        .claude: [NSHomeDirectory() + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"],
        .codex: [NSHomeDirectory() + "/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"],
    ]
    var timeout = Duration.seconds(20)

    /// 설치되어 있지 않으면 `nil`.
    @concurrent func read(_ tool: AITool) async throws -> [AccountLimit]? {
        guard let program = paths[tool]?.first(where: FileManager.default.isExecutableFile) else { return nil }
        let runner = ProcessRunner(allowed: [program])
        // 프로젝트로 보고 살피지 않도록 빈 곳에서 실행한다.
        let folder = FileManager.default.temporaryDirectory.appending(path: "MyNotch-limits", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let limits: [AccountLimit]
        switch tool {
        case .claude:
            // 사용자의 훅과 플러그인, 도구를 모두 빼고 대화도 남기지 않는다.
            let output = try await runner.run(
                program, ["-p", "/usage", "--output-format", "stream-json", "--verbose", "--safe-mode", "--tools", "", "--no-session-persistence"],
                in: folder, environment: ["DISABLE_AUTOUPDATER": "1"], timeout: timeout)
            limits = Self.claude(output.text)
        case .codex:
            // 입력이 끝나면 답하기 전에 꺼지므로 답을 받을 때까지 열어 둔다.
            let output = try await runner.run(
                program, ["app-server"], in: folder, input: .init(text: Self.codexRequest, closesAfter: "\"id\":2"), timeout: timeout)
            limits = Self.codex(output.text)
        }
        guard !limits.isEmpty else { throw Failure.noLimits }
        return limits
    }

    private static let codexRequest = """
        {"id":1,"method":"initialize","params":{"clientInfo":{"name":"mynotch","title":"MyNotch","version":"1"},"capabilities":null}}
        {"method":"initialized"}
        {"id":2,"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":true}}

        """

    private struct ClaudeLine: Decodable {
        struct Report: Decodable { var rate_limits: Limits? }
        struct Limits: Decodable { var limits: [Limit]? }
        struct Limit: Decodable { var group: String; var percent: Double; var resets_at: String?; var scope: Scope? }
        struct Scope: Decodable { var model: Model? }
        struct Model: Decodable { var display_name: String? }
        var usage_report: Report
    }

    private struct CodexLine: Decodable {
        struct Result: Decodable { var rateLimits: Limits }
        struct Limits: Decodable { var primary: Limit?; var secondary: Limit? }
        struct Limit: Decodable { var usedPercent: Double; var windowDurationMins: Int?; var resetsAt: Double? }
        var id: Int
        var result: Result
    }

    static func claude(_ text: String) -> [AccountLimit] {
        let windows = ["session": 300, "weekly": 10_080]
        let limits = (first(ClaudeLine.self, in: text)?.usage_report.rate_limits?.limits ?? []).compactMap { limit in
            windows[limit.group].map {
                AccountLimit(usedPercent: limit.percent, minutes: $0, resetsAt: limit.resets_at.flatMap(date), model: limit.scope?.model?.display_name)
            }
        }
        // 자리가 모자라면 뒤에서부터 빠지므로 모델별 한도는 적게 남은 것을 앞에 둔다.
        return limits.filter { $0.model == nil } + limits.filter { $0.model != nil }.sorted { $0.usedPercent > $1.usedPercent }
    }

    static func codex(_ text: String) -> [AccountLimit] {
        let limits = first(CodexLine.self, in: text)?.result.rateLimits
        return [limits?.primary, limits?.secondary].compactMap { limit in
            guard let limit, let minutes = limit.windowDurationMins, minutes > 0 else { return nil }
            return AccountLimit(usedPercent: limit.usedPercent, minutes: minutes, resetsAt: limit.resetsAt.map { Date(timeIntervalSince1970: $0) })
        }
    }

    /// 한 줄에 하나씩 오는 JSON 가운데 모양이 맞는 첫 줄.
    private static func first<Line: Decodable>(_: Line.Type, in text: String) -> Line? {
        text.split(separator: "\n").lazy.compactMap { try? JSONDecoder().decode(Line.self, from: Data($0.utf8)) }.first
    }

    private static func date(_ text: String) -> Date? {
        let date = (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        // 12:59:59.8처럼 오면 12:59로 보이지 않게 분 단위로 맞춘다.
        return date.map { Date(timeIntervalSince1970: ($0.timeIntervalSince1970 / 60).rounded() * 60) }
    }
}
