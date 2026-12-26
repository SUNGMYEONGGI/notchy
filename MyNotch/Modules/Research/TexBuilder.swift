import Foundation

extension URL {
    static var myNotchTex: URL { .cachesDirectory.appending(path: "MyNotch/latex", directoryHint: .isDirectory) }
}

/// 설치된 LaTeX 도구로 빌드하고 로그를 읽는다. 결과는 캐시 폴더에만 쓰므로 사용자의 폴더는 바뀌지 않는다.
@Observable
final class TexBuilder {
    /// 먼저 찾은 것을 쓴다. 패키지를 모두 갖춘 latexmk가 tectonic보다 앞선다.
    static let knownTools = ["latexmk", "tectonic"].flatMap { tool in
        ["/Library/TeX/texbin", "/opt/homebrew/bin", "/usr/local/bin"].map { "\($0)/\(tool)" }
    }

    /// 설치된 도구의 경로. 없으면 `nil`.
    private(set) var tool: String?
    private(set) var reports: [UUID: TexReport] = [:]
    private(set) var problems: [UUID: String] = [:]
    private(set) var building: Set<UUID> = []

    @ObservationIgnored private let output: URL
    @ObservationIgnored private let tools: [String]
    @ObservationIgnored private let timeout: Duration
    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let runner: ProcessRunner
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]

    init(notices: NoticeCenter, output: URL, tools: [String], timeout: Duration) {
        self.notices = notices
        self.output = output
        self.tools = tools
        self.timeout = timeout
        runner = ProcessRunner(allowed: Set(tools))
    }

    var toolName: String? { tool.map { ($0 as NSString).lastPathComponent } }
    func folder(_ id: UUID) -> URL { output.appending(path: id.uuidString, directoryHint: .isDirectory) }

    func findTool() { tool = tools.first { FileManager.default.isExecutableFile(atPath: $0) } }

    func stop() { for task in tasks.values { task.cancel() } }

    /// 빌드 중이면 멈추고, 끝난 뒤 이 앱이 만든 결과만 지운다.
    func forget(_ id: UUID) {
        let task = tasks[id], folder = folder(id)
        task?.cancel()
        Task {
            await task?.value
            (reports[id], problems[id]) = (nil, nil)
            await background { try? FileManager.default.removeItem(at: folder) }
        }
    }

    func cancel(_ id: UUID) { tasks[id]?.cancel() }

    func reload(_ file: ShelfItem) async {
        guard !file.isMissing, !building.contains(file.id) else { return }
        await read(file)
    }

    private func read(_ file: ShelfItem) async {
        let folder = folder(file.id)
        let result = await background { Result { try TexReport.load(tex: file.url, output: folder) } }
        switch result {
        case .success(let report): reports[file.id] = report
        case .failure: problems[file.id] = L10n.tr("로그 파일을 읽지 못했습니다")
        }
    }

    func build(_ file: ShelfItem) {
        findTool()
        guard let tool, building.insert(file.id).inserted else { return }
        problems[file.id] = nil
        tasks[file.id] = Task {
            let problem = await run(tool, file)
            await read(file)
            let errors = problem == nil || reports[file.id]?.isBuilt == true ? reports[file.id]?.count(.error) ?? 0 : 0
            if let problem, errors == 0 || !problem.isFromTool { problems[file.id] = problem.text }
            building.remove(file.id)
            tasks[file.id] = nil
            guard !Task.isCancelled else { return }
            let failed = problem != nil || errors > 0
            notices.post(Notice(
                id: "research.latex", symbol: failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                text: errors > 0 ? L10n.tr("LaTeX 오류 %lld개", errors) : failed ? L10n.tr("LaTeX 빌드 실패") : L10n.tr("LaTeX 빌드 완료"),
                priority: failed ? .alert : .status))
        }
    }

    /// `isFromTool`은 도구가 실행됐지만 실패한 경우. 로그에 오류가 있으면 그것으로 충분하다.
    private struct Problem {
        var text: String
        var isFromTool = false
    }

    private func run(_ tool: String, _ file: ShelfItem) async -> Problem? {
        let name = file.url.lastPathComponent
        // latexmk는 파일 이름을 큰따옴표로 감싸 셸에 넘기므로, 그 안에서 뜻이 있는 글자를 막는다.
        guard !name.contains(where: { "\"$`\\%~".contains($0) || $0.isNewline }) else {
            return Problem(text: L10n.tr("파일 이름에 \" $ ` \\ % ~ 가 있으면 빌드할 수 없습니다"))
        }
        let folder = folder(file.id)
        let log = folder.appending(path: "\(file.url.deletingPathExtension().lastPathComponent).log")
        let prepared = await background {
            Result {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                // 도구가 로그를 남기지 못하고 끝났을 때 이전 결과를 새 결과로 보이지 않게 한다.
                if FileManager.default.fileExists(atPath: log.path) { try FileManager.default.removeItem(at: log) }
                let handle = try FileHandle(forReadingFrom: file.url)
                defer { try? handle.close() }
                return String(decoding: try handle.read(upToCount: 4000) ?? Data(), as: UTF8.self)
            }
        }
        guard case .success(let head) = prepared else { return Problem(text: L10n.tr("파일을 읽거나 결과 폴더를 만들지 못했습니다")) }
        do {
            let arguments = Self.arguments(tool: tool, file: "./\(name)", head: head, output: folder.path)
            let result = try await runner.run(tool, arguments, in: file.url.deletingLastPathComponent(), timeout: timeout)
            guard result.status != 0 else { return nil }
            let message = (result.errorText.isEmpty ? result.text : result.errorText).split(whereSeparator: \.isNewline).last { !$0.allSatisfy(\.isWhitespace) }
            let detail = Redactor.redact(message.map(String.init) ?? L10n.tr("종료 코드 %d", result.status), limit: 200)
            return Problem(text: L10n.tr("빌드 실패: %@", detail), isFromTool: true)
        } catch {
            return Problem(text: error.localizedDescription)
        }
    }

    /// `head`는 파일의 앞부분. 편집기들이 함께 쓰는 `% !TEX program = xelatex` 표시로 엔진을 고른다.
    static func arguments(tool: String, file: String, head: String, output: String) -> [String] {
        if tool.hasSuffix("/tectonic") {
            // --only-cached가 없으면 패키지를 인터넷에서 받는다.
            return ["--only-cached", "--untrusted", "--keep-logs", "--chatter", "minimal", "--outdir", output, file]
        }
        let program = head.firstMatch(of: /(?i)%\s*!\s*TEX\s+(?:TS-)?program\s*=\s*(\w+)/)?.1.lowercased()
        let engine = ["xelatex": "-xelatex", "lualatex": "-lualatex"][program ?? ""] ?? "-pdf"
        // latexmkrc는 실행되는 Perl 코드라 읽지 않는다(-norc). 바뀐 것이 없어도 로그를 새로 쓰게 한다(-g).
        return ["-norc", "-g", engine, "-no-shell-escape", "-interaction=nonstopmode", "-file-line-error", "-outdir=\(output)", file]
    }
}

/// 디스크 작업용. 연결이 끊긴 볼륨에서는 오래 막힐 수 있어 Swift의 공용 스레드를 쓰지 않는다.
private nonisolated let researchQueue = DispatchQueue(label: "MyNotch.Research", qos: .userInitiated, attributes: .concurrent)

nonisolated func background<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        researchQueue.async { continuation.resume(returning: autoreleasepool(invoking: work)) }
    }
}
