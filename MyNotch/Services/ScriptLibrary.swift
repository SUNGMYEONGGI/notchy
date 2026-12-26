import Foundation

/// 사용자가 직접 등록한 로컬 스크립트.
nonisolated struct RegisteredScript: Codable, Hashable, Identifiable, Sendable {
    static let timeoutRange = 1...3600

    var id = UUID()
    var name: String
    /// 등록한 파일의 절대 경로. 심볼릭 링크면 링크 경로를 그대로 둔다.
    var path: String
    var arguments: [String] = []
    var timeout = 60
    /// 위험 작업. 실행할 때마다 사용자에게 묻는다.
    var confirms = false

    /// 한 줄이 인자 하나다. 따옴표와 공백은 해석하지 않고 그대로 넘기며, 빈 줄은 뺀다.
    static func arguments(from text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map(String.init)
    }
}

/// 스크립트를 한 번 실행한 기록.
nonisolated struct ScriptRun: Codable, Hashable, Identifiable, Sendable {
    enum Status: Codable, Hashable, Sendable {
        case running, success, timedOut, cancelled
        case exited(Int32)
        /// 파일 검사에서 막혔거나 시작하지 못했다. 이유는 `output`에 있다.
        case failed
        /// 실행 중에 앱이 꺼졌다.
        case interrupted

        var text: String {
            switch self {
            case .running: L10n.tr("실행 중")
            case .success: L10n.tr("성공")
            case .timedOut: L10n.tr("시간 초과")
            case .cancelled: L10n.tr("취소함")
            case .exited(let code): L10n.tr("실패 (종료 코드 %d)", code)
            case .failed: L10n.tr("실행 못 함")
            case .interrupted: L10n.tr("중단됨")
            }
        }
    }

    var id = UUID()
    var scriptID: UUID
    /// 실행한 곳. "실행기" 또는 자동화 규칙 이름.
    var source: String
    var name: String
    var start: Date
    var end: Date?
    var status = Status.running
    /// 비밀로 보이는 값을 가린 출력의 끝부분, 또는 실패한 이유.
    var output = ""
}

/// 등록한 스크립트와 실행 기록. 실행기와 자동화가 하나를 함께 쓴다.
@Observable
final class ScriptLibrary {
    /// 실행을 시작하지 않고 거절한 이유. 기록에는 남지 않는다.
    enum Refusal: LocalizedError, Equatable {
        case notRegistered, alreadyRunning(String), needsConfirmation(String)

        var isAlreadyRunning: Bool { if case .alreadyRunning = self { true } else { false } }

        var errorDescription: String? {
            switch self {
            case .notRegistered: L10n.tr("등록되지 않은 스크립트입니다")
            case .alreadyRunning(let name): L10n.tr("‘%@’ 스크립트가 이미 실행 중입니다", name)
            case .needsConfirmation(let name): L10n.tr("‘%@’ 스크립트는 실행할 때마다 확인이 필요합니다", name)
            }
        }
    }

    /// 실행하기에 안전하지 않은 파일.
    nonisolated enum FileProblem: LocalizedError, Equatable {
        case missing, notFile, notExecutable, wrongOwner, writableByOthers

        var errorDescription: String? {
            switch self {
            case .missing: L10n.tr("스크립트 파일을 찾지 못했습니다")
            case .notFile: L10n.tr("일반 파일이 아니어서 실행할 수 없습니다")
            case .notExecutable: L10n.tr("실행 권한이 없습니다. 터미널에서 chmod u+x로 권한을 주세요")
            case .wrongOwner: L10n.tr("내 계정이나 시스템이 소유한 파일이 아니어서 실행하지 않습니다")
            case .writableByOthers: L10n.tr("다른 사용자가 고칠 수 있는 파일이라 실행하지 않습니다. 터미널에서 chmod go-w로 막아 주세요")
            }
        }
    }

    enum StoreFailure: LocalizedError {
        case notSaved
        var errorDescription: String? { L10n.tr("스크립트 목록을 저장하지 못했습니다") }
    }

    static let historyLimit = 50

    private(set) var scripts: [RegisteredScript] = []
    /// 최근 실행이 앞에 온다.
    private(set) var history: [ScriptRun] = []
    /// 파일을 읽거나 저장하지 못했을 때의 안내.
    private(set) var problem: String?

    @ObservationIgnored private var tasks: [UUID: Task<Outcome, Never>] = [:]
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private let scriptStore: JSONStore<[RegisteredScript]>
    @ObservationIgnored private let historyStore: JSONStore<[ScriptRun]>
    @ObservationIgnored private let now: () -> Date

    init(directory: URL = .myNotchData, now: @escaping () -> Date = Date.init) {
        scriptStore = JSONStore("scripts", directory: directory)
        historyStore = JSONStore("script-runs", directory: directory)
        self.now = now
    }

    /// 저장한 내용을 처음 한 번만 읽는다. 함께 쓰는 모듈이 저마다 `start()`에서 불러도 된다.
    func load() {
        guard !isLoaded else { return }
        isLoaded = true
        scripts = scriptStore.load() ?? []
        history = historyStore.load() ?? []
        report(historyStore)
        report(scriptStore)
        if history.contains(where: { $0.status == .running }) { saveHistory() }
    }

    /// 안내를 닫는다. 파일을 열지 못한 상태면 다시 읽어 보고, 그래도 안 되면 안내를 남긴다.
    func dismissProblem() {
        problem = nil
        if scriptStore.problem == .unreadable { try? commit(scripts) }
        if historyStore.problem == .unreadable { saveHistory() }
    }

    // MARK: 등록

    /// 새로 등록하거나 같은 id의 스크립트를 고친다. 지금 실행할 수 없는 파일이거나 저장하지 못하면 이유를 던진다.
    func register(_ script: RegisteredScript) throws {
        var script = script
        try Self.check(script.path)
        script.name = script.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if script.name.isEmpty { script.name = URL(filePath: script.path).lastPathComponent }
        script.timeout = min(max(script.timeout, RegisteredScript.timeoutRange.lowerBound), RegisteredScript.timeoutRange.upperBound)
        var changed = scripts
        if let index = changed.firstIndex(where: { $0.id == script.id }) { changed[index] = script } else { changed.append(script) }
        try commit(changed)
    }

    /// 목록에서만 뺀다. 파일은 그대로 두고, 실행 중이면 취소한다.
    func remove(_ id: UUID) throws {
        try commit(scripts.filter { $0.id != id })
        cancel(id)
    }

    private func commit(_ changed: [RegisteredScript]) throws {
        let changed = merged(changed, with: scriptStore)
        guard write(changed, to: scriptStore) else { throw StoreFailure.notSaved }
        scripts = changed
    }

    /// 링크를 따라간 실제 파일이 나만 고칠 수 있는 실행 파일인지 본다.
    nonisolated static func check(_ path: String) throws {
        guard path.hasPrefix("/") else { throw FileProblem.missing }
        var linkInfo = stat()
        guard lstat(path, &linkInfo) == 0 else { throw FileProblem.missing }
        if (linkInfo.st_mode & S_IFMT) == S_IFLNK {
            guard linkInfo.st_uid == getuid() || linkInfo.st_uid == 0 else { throw FileProblem.wrongOwner }
        }
        var info = stat()
        guard stat(path, &info) == 0 else { throw FileProblem.missing }
        guard info.st_mode & S_IFMT == S_IFREG else { throw FileProblem.notFile }
        guard info.st_uid == getuid() || info.st_uid == 0 else { throw FileProblem.wrongOwner }
        guard info.st_mode & (S_IWGRP | S_IWOTH) == 0 else { throw FileProblem.writableByOthers }
        try checkAncestors(of: path)
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            try checkAncestors(of: String(cString: resolved))
        }
        guard FileManager.default.isExecutableFile(atPath: path) else { throw FileProblem.notExecutable }
    }

    private nonisolated static func checkAncestors(of path: String) throws {
        var dir = (path as NSString).deletingLastPathComponent
        while !dir.isEmpty {
            var linkInfo = stat()
            guard lstat(dir, &linkInfo) == 0 else { throw FileProblem.missing }
            if (linkInfo.st_mode & S_IFMT) == S_IFLNK {
                guard linkInfo.st_uid == getuid() || linkInfo.st_uid == 0 else { throw FileProblem.wrongOwner }
            }
            var dirInfo = stat()
            guard stat(dir, &dirInfo) == 0 else { throw FileProblem.missing }
            guard dirInfo.st_uid == getuid() || dirInfo.st_uid == 0 else { throw FileProblem.wrongOwner }
            guard (dirInfo.st_mode & S_IWOTH) == 0 || (dirInfo.st_mode & S_ISVTX) != 0 else { throw FileProblem.writableByOthers }
            let parent = (dir as NSString).deletingLastPathComponent
            if parent == dir { break }
            dir = parent
        }
    }

    // MARK: 실행

    func isRunning(_ id: UUID) -> Bool { history.contains { $0.scriptID == id && $0.status == .running } }

    /// 끝날 때까지 기다려 결과를 돌려준다. 실패, 시간 초과, 취소도 던지지 않고 `status`로 알린다.
    /// 호출한 Task를 취소하면 스크립트도 끝낸다.
    /// - Parameter confirmed: `confirms`인 스크립트를 실행해도 된다고 사용자가 방금 확인했는지.
    @discardableResult
    func run(_ id: UUID, source: String, confirmed: Bool = false) async throws -> ScriptRun {
        guard let script = scripts.first(where: { $0.id == id }) else { throw Refusal.notRegistered }
        guard tasks[id] == nil else { throw Refusal.alreadyRunning(script.name) }
        guard confirmed || !script.confirms else { throw Refusal.needsConfirmation(script.name) }

        var run = ScriptRun(scriptID: id, source: source, name: script.name, start: now())
        let task = Task.detached { await Self.execute(script) }
        tasks[id] = task
        history.insert(run, at: 0)
        saveHistory()

        let outcome = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        tasks[id] = nil
        (run.status, run.output, run.end) = (outcome.status, outcome.output, now())
        if let index = history.firstIndex(where: { $0.id == run.id }) { history[index] = run }
        saveHistory()
        return run
    }

    func cancel(_ id: UUID) { tasks[id]?.cancel() }

    /// 실행 중인 스크립트를 모두 끝낸다. `source`를 주면 그곳에서 시작한 것만 끝낸다.
    func cancelAll(source: String? = nil) {
        for run in history where run.status == .running && (source == nil || run.source == source) { cancel(run.scriptID) }
    }

    /// 실행 중인 항목은 남긴다.
    func clearHistory() {
        history.removeAll { $0.status != .running }
        saveHistory()
    }

    private nonisolated struct Outcome: Sendable {
        var status: ScriptRun.Status
        var output: String
    }

    private nonisolated static func execute(_ script: RegisteredScript) async -> Outcome {
        do {
            try check(script.path)
            let result = try await ProcessRunner(allowed: [script.path]).run(
                script.path, script.arguments, in: .homeDirectory, timeout: .seconds(script.timeout))
            // 오류는 대개 끝에 있으므로 뒤에 붙인다.
            var text = tail(result.text)
            if !result.errorText.isEmpty { text += (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + tail(result.errorText) }
            if result.isTruncated { text += "\n" + L10n.tr("(출력이 너무 길어 뒷부분은 남기지 못했습니다)") }
            return Outcome(
                status: result.status == 0 ? .success : .exited(result.status),
                output: Redactor.redact(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        } catch ProcessRunner.Failure.timedOut {
            return Outcome(status: .timedOut, output: L10n.tr("%lld초 안에 끝나지 않아 중지했습니다", script.timeout))
        } catch ProcessRunner.Failure.cancelled {
            return Outcome(status: .cancelled, output: "")
        } catch ProcessRunner.Failure.launchFailed(let reason) {
            return Outcome(status: .failed, output: Redactor.redact(L10n.tr("실행하지 못했습니다. 첫 줄의 #! 경로가 맞는지 확인해 주세요\n%@", reason)))
        } catch {
            return Outcome(status: .failed, output: Redactor.redact(error.localizedDescription))
        }
    }

    /// 가리기는 긴 글에서 느리다. 기록에 남는 4,000자보다 넉넉히 앞에서 잘라 비밀의 앞부분이 잘려 나가지 않게 한다.
    private nonisolated static func tail(_ text: String) -> String { String(text.suffix(16_000)) }

    // MARK: 파일

    private func saveHistory() {
        history = merged(history, with: historyStore)
        // 실행하는 Task가 없는데 실행 중이면 앱이 꺼지면서 남은 기록이다.
        for index in history.indices where history[index].status == .running && tasks[history[index].scriptID] == nil {
            history[index].status = .interrupted
        }
        while history.count > Self.historyLimit, let index = history.lastIndex(where: { $0.status != .running }) { history.remove(at: index) }
        _ = write(history, to: historyStore)
    }

    /// 열지 못하던 파일이 이제 읽히면, 파일에만 있는 항목을 뒤에 합쳐 그사이의 변경과 함께 남긴다.
    private func merged<Item: Identifiable>(_ items: [Item], with store: JSONStore<[Item]>) -> [Item] {
        guard store.problem == .unreadable, let saved = store.load() else { return items }
        let known = Set(items.map(\.id))
        return items + saved.filter { !known.contains($0.id) }
    }

    private func write<Item>(_ items: [Item], to store: JSONStore<[Item]>) -> Bool {
        do {
            try store.save(items)
            return true
        } catch {
            problem = L10n.tr("스크립트 목록이나 실행 기록을 저장하지 못했습니다. 디스크 공간을 확인해 주세요")
            report(store)
            return false
        }
    }

    private func report<Value>(_ store: JSONStore<Value>) {
        switch store.problem {
        case .unreadable: problem = L10n.tr("스크립트 파일을 열 수 없습니다. 파일을 보호하려고 저장을 멈췄습니다")
        case .corrupt: problem = L10n.tr("스크립트 파일이 손상되어 따로 보관하고 새로 시작했습니다")
        case nil: break
        }
    }
}
