import Foundation

/// 토큰 기록을 남기는 도구.
nonisolated enum AITool: String, CaseIterable, Sendable {
    case claude, codex
    var name: String { self == .claude ? "Claude Code" : "Codex" }
}

nonisolated struct TokenModel: Hashable, Sendable {
    var tool: AITool
    var name: String
}

nonisolated struct TokenUse: Equatable, Sendable {
    /// 새로 보낸 입력. 캐시에 저장한 입력은 넣고, 캐시에서 다시 읽은 입력은 뺀다.
    var input = 0
    var output = 0
    /// 캐시에서 다시 읽은 입력. 다른 값의 수십 배라 합계에 넣으면 나머지가 보이지 않아 따로 둔다.
    var cached = 0

    var total: Int { input + output }

    static func + (a: Self, b: Self) -> Self {
        Self(input: a.input + b.input, output: a.output + b.output, cached: a.cached + b.cached)
    }
}

/// Codex가 마지막 응답과 함께 받은 요금제 한도. Claude Code는 이 값을 파일에 남기지 않는다.
nonisolated struct TokenLimit: Equatable, Sendable {
    /// 0에서 1 사이.
    var used: Double
    var minutes: Int
    var resetsAt: Date

    var percent: Int { Int((used * 100).rounded()) }
    /// 화면에 보이는 숫자와 어긋나지 않게 반올림한 값으로 정한다.
    var isHigh: Bool { percent >= 80 }
}

nonisolated struct TokenSummary: Equatable, Sendable {
    var days: [CalendarDay: [TokenModel: TokenUse]] = [:]
    var limits: [TokenLimit] = []
    /// 이날부터는 빠짐없이 읽었다.
    var since: CalendarDay?

    func models(_ shown: [CalendarDay]) -> [(model: TokenModel, use: TokenUse)] {
        shown.reduce(into: [TokenModel: TokenUse]()) { $0.merge(days[$1] ?? [:], uniquingKeysWith: +) }
            .map { (model: $0.key, use: $0.value) }
            .sorted { ($1.use.total, $0.model.name) < ($0.use.total, $1.model.name) }
    }
}

/// Claude Code와 Codex가 이 Mac에 남긴 대화 기록에서 날짜, 모델, 토큰 수만 꺼낸다.
/// 기록은 뒤에만 덧붙으므로 파일마다 읽은 곳을 기억해 다음에는 늘어난 부분만 읽는다. 아무것도 저장하지 않는다.
actor TokenReader {
    private struct Position {
        var offset: UInt64 = 0
        /// Codex는 모델 이름을 토큰 수와 다른 줄에 적는다. 그 줄이 나오기 전의 토큰 수는 이어받은 대화의 것이다.
        var model: String?
        var total: Int?
    }

    private struct ClaudeLine: Decodable {
        struct Message: Decodable { var id: String; var model: String; var usage: Usage }
        struct Usage: Decodable {
            var input_tokens: Int?
            var output_tokens: Int?
            var cache_creation_input_tokens: Int?
            var cache_read_input_tokens: Int?
        }
        var type: String
        var timestamp: String
        var message: Message
    }

    private struct CodexLine: Decodable {
        struct Payload: Decodable { var type: String?; var model: String?; var info: Info?; var rate_limits: Limits? }
        struct Info: Decodable, Hashable { var total_token_usage: Usage; var last_token_usage: Usage }
        struct Usage: Decodable, Hashable { var input_tokens: Int; var cached_input_tokens: Int?; var output_tokens: Int; var total_tokens: Int }
        struct Limits: Decodable { var primary: Limit?; var secondary: Limit? }
        struct Limit: Decodable { var used_percent: Double; var window_minutes: Int?; var resets_at: Double? }
        var type: String
        var timestamp: String
        var payload: Payload
    }

    /// 한도는 오늘 Codex를 쓰지 않았어도 주간 한도가 끝날 때까지 뜻이 있다.
    private static let limitAge: TimeInterval = 7 * 86_400
    private static let chunk = 4 << 20

    private let folders: [(tool: AITool, url: URL)]
    private var timeZone = TimeZone.current
    private var positions: [String: Position] = [:]
    /// 이미 센 응답. Claude Code는 응답 하나를 여러 줄로 나눠 적으면서 같은 토큰 수를 되풀이한다.
    /// Codex는 응답 id가 없고 대화를 이어받으면 시각을 새로 찍으므로, 누적값과 이번 값이 모두 같으면 같은 응답으로 본다.
    private var counted: Set<Int> = []
    private var summary = TokenSummary()
    private var limitsDate = Date.distantPast

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        folders = [
            (.claude, home.appending(path: ".claude/projects")),
            (.codex, home.appending(path: ".codex/sessions")),
            (.codex, home.appending(path: ".codex/archived_sessions")),
        ]
    }

    /// `day`부터의 기록을 읽는다. 그 전에 마지막으로 바뀐 파일은 열지 않는다.
    func read(since day: CalendarDay, now: Date, in zone: TimeZone) throws -> TokenSummary {
        // 날짜별로 합친 뒤에는 옮길 수 없으므로 시간대가 바뀌면 처음부터 다시 읽는다.
        if zone != timeZone { (timeZone, positions, counted, summary, limitsDate) = (zone, [:], [], TokenSummary(), .distantPast) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = calendar.startOfDay(for: day.noon(in: timeZone))
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        for (tool, folder) in folders {
            let oldest = tool == .codex ? min(start, now - Self.limitAge) : start
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys))
            while let file = files?.nextObject() as? URL {
                try Task.checkCancellation()
                guard file.pathExtension == "jsonl", let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                      let changed = values.contentModificationDate, changed >= oldest, let size = values.fileSize else { continue }
                var position = positions[file.path] ?? Position()
                // 파일을 새로 썼다. 이미 센 응답은 `counted`가 거른다.
                if size < position.offset { position = Position() }
                guard size > position.offset else { continue }
                // 읽지 못한 파일 하나 때문에 나머지를 버리지 않는다. 다음에 다시 시도한다.
                try? scan(file, tool, &position)
                positions[file.path] = position
            }
        }
        summary.since = min(summary.since ?? day, day)
        return summary
    }

    /// 끝나지 않은 마지막 줄은 남겨 두고 다음에 읽는다.
    private func scan(_ file: URL, _ tool: AITool, _ position: inout Position) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: position.offset)
        var rest = Data()
        while true {
            let isDone = try autoreleasepool {
                guard let data = try handle.read(upToCount: Self.chunk), !data.isEmpty else { return true }
                rest.append(data)
                let used = rest.withUnsafeBytes { bytes in
                    var start = 0
                    while let end = memchr(bytes.baseAddress! + start, 0x0A, bytes.count - start) {
                        let next = bytes.baseAddress!.distance(to: end)
                        read(UnsafeRawBufferPointer(rebasing: bytes[start..<next]), tool, &position)
                        start = next + 1
                        if start == bytes.count { break }
                    }
                    return start
                }
                position.offset += UInt64(used)
                rest = Data(rest.dropFirst(used))
                return false
            }
            if isDone { return }
        }
    }

    /// 대화가 든 줄은 해석하지 않고 넘긴다.
    private func read(_ line: UnsafeRawBufferPointer, _ tool: AITool, _ position: inout Position) {
        func has(_ text: StaticString) -> Bool {
            line.count > 0 && memmem(line.baseAddress!, line.count, text.utf8Start, text.utf8CodeUnitCount) != nil
        }
        switch tool {
        case .claude:
            guard has("\"assistant\""), has("\"usage\""), let line = try? JSONDecoder().decode(ClaudeLine.self, from: Data(line)),
                  line.type == "assistant", let date = Self.date(line.timestamp) else { return }
            let usage = line.message.usage
            add(TokenUse(input: Self.count(usage.input_tokens) + Self.count(usage.cache_creation_input_tokens),
                         output: Self.count(usage.output_tokens), cached: Self.count(usage.cache_read_input_tokens)),
                TokenModel(tool: tool, name: line.message.model), id: line.message.id, at: date)
        case .codex:
            guard has("\"token_count\"") || has("\"turn_context\""), let line = try? JSONDecoder().decode(CodexLine.self, from: Data(line)),
                  let date = Self.date(line.timestamp) else { return }
            if line.type == "turn_context" { position.model = line.payload.model ?? position.model }
            guard line.payload.type == "token_count" else { return }
            let limits = [line.payload.rate_limits?.primary, line.payload.rate_limits?.secondary].compactMap { $0 }.compactMap { limit in
                limit.resets_at.map { TokenLimit(used: min(max(limit.used_percent / 100, 0), 1), minutes: limit.window_minutes ?? 0, resetsAt: Date(timeIntervalSince1970: $0)) }
            }
            if !limits.isEmpty, date > limitsDate { (summary.limits, limitsDate) = (limits, date) }
            // 한도만 바뀌어도 직전 토큰 수를 그대로 다시 적는다.
            guard let info = line.payload.info, info.total_token_usage.total_tokens != position.total else { return }
            position.total = info.total_token_usage.total_tokens
            guard let model = position.model else { return }
            let last = info.last_token_usage, cached = Self.count(last.cached_input_tokens)
            add(TokenUse(input: max(Self.count(last.input_tokens) - cached, 0), output: Self.count(last.output_tokens), cached: cached),
                TokenModel(tool: tool, name: model), id: info, at: date)
        }
    }

    private func add(_ use: TokenUse, _ model: TokenModel, id: some Hashable, at date: Date) {
        guard use != TokenUse(), counted.insert(id.hashValue).inserted else { return }
        let day = CalendarDay(date, in: timeZone)
        summary.days[day, default: [:]][model] = (summary.days[day]?[model] ?? TokenUse()) + use
    }

    /// 깨진 값 하나로 합계가 넘치거나 음수가 되지 않게 한다.
    private static func count(_ value: Int?) -> Int { min(max(value ?? 0, 0), 1_000_000_000) }

    private static func date(_ text: String) -> Date? {
        try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}
