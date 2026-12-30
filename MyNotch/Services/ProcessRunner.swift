import Foundation
import Synchronization

/// 외부 프로그램을 셸 없이 실행한다. 허용 목록에 있는 절대 경로만 실행하고, 시간 제한과 취소는 자식 프로세스까지 끝낸다.
nonisolated struct ProcessRunner: Sendable {
    struct Output: Equatable, Sendable {
        var status: Int32
        var text: String
        var errorText: String
        /// 출력이 `outputLimit`를 넘어 뒷부분을 버렸는지.
        var isTruncated = false
    }

    enum Failure: LocalizedError, Equatable {
        case notAllowed, notFound, timedOut, cancelled
        case launchFailed(String)

        var errorDescription: String? {
            switch self {
            case .notAllowed: L10n.tr("허용하지 않은 프로그램입니다")
            case .notFound: L10n.tr("실행 파일을 찾지 못했습니다")
            case .timedOut: L10n.tr("시간 제한을 넘겨 중지했습니다")
            case .cancelled: L10n.tr("취소했습니다")
            case .launchFailed(let reason): L10n.tr("실행하지 못했습니다: %@", reason)
            }
        }
    }

    /// 프로그램에 보낼 글. 답에서 `closesAfter`가 든 줄이 끝날 때까지 입력을 열어 둔다.
    struct Input: Sendable {
        var text: String
        var closesAfter: String
    }

    /// 실행해도 되는 파일의 절대 경로.
    let allowed: Set<String>
    var outputLimit = 1_000_000

    /// 앱의 환경 변수는 물려주지 않는다. 토큰이 들어 있을 수 있다.
    static let baseEnvironment = [
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:/Library/TeX/texbin",
        "HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8",
    ]

    /// 종료 코드가 0이 아니어도 정상 반환한다. 시작하지 못했거나 중간에 멈춘 경우에만 `Failure`를 던진다.
    func run(
        _ executable: String, _ arguments: [String] = [], in directory: URL? = nil,
        environment: [String: String] = [:], input: Input? = nil, timeout: Duration = .seconds(10)
    ) async throws -> Output {
        guard allowed.contains(executable) else { throw Failure.notAllowed }
        guard executable.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: executable) else { throw Failure.notFound }

        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = Self.baseEnvironment.merging(environment) { $1 }
        let stdin = input.map { _ in Pipe() }
        // 닫은 뒤에 또 닫거나, 먼저 끝난 프로그램에 써도 앱이 죽지 않게 한다.
        let closeInput: @Sendable () -> Void = { try? stdin?.fileHandleForWriting.close() }
        defer { closeInput() }
        if let stdin { _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) }
        process.standardInput = stdin ?? FileHandle.nullDevice
        let output = Collector(limit: outputLimit, marker: input?.closesAfter, onMarker: closeInput), errors = Collector(limit: outputLimit)
        process.standardOutput = output.pipe
        process.standardError = errors.pipe

        let control = Control()
        let timer = Task {
            try await Task.sleep(for: timeout)
            control.stop(.timedOut)
        }
        defer { timer.cancel() }

        let launchError: (any Error)? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                process.terminationHandler = { _ in continuation.resume(returning: nil) }
                do {
                    try process.run()
                    control.started(process.processIdentifier)
                    if let input { try? stdin?.fileHandleForWriting.write(contentsOf: Data(input.text.utf8)) }
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(returning: error)
                }
            }
        } onCancel: {
            control.stop(.cancelled)
        }
        let failure = control.finished()
        if let launchError {
            output.close()
            errors.close()
            throw failure ?? Failure.launchFailed(launchError.localizedDescription)
        }

        // 끝난 프로그램이 남긴 자식이 출력을 붙잡고 있을 수 있어 잠깐만 기다린다.
        for _ in 0..<50 where failure == nil && !(output.isDone && errors.isDone) { try? await Task.sleep(for: .milliseconds(10)) }
        output.close()
        errors.close()
        if let failure { throw failure }
        return Output(
            status: process.terminationStatus, text: output.text, errorText: errors.text,
            isTruncated: output.isTruncated || errors.isTruncated)
    }

    /// 실행 중인 프로세스 그룹. 앱이 끝날 때 남기지 않으려고 기억한다.
    private static let groups = Mutex<Set<pid_t>>([])

    static var running: Set<pid_t> { groups.withLock { $0 } }

    /// 앱이 끝나기 직전에 부른다. SIGTERM을 무시하는 프로그램도 `grace` 뒤에는 끝낸다.
    static func terminate(_ running: Set<pid_t>, grace: TimeInterval = 1) {
        for group in running { kill(-group, SIGTERM) }
        let deadline = Date() + grace
        while running.contains(where: { kill(-$0, 0) == 0 }), Date() < deadline { usleep(20_000) }
        for group in running { kill(-group, SIGKILL) }
    }

    /// 실행 중인 프로세스 묶음. macOS의 `Process`는 자식을 새 프로세스 그룹에서 시작하므로 그룹째 끝낼 수 있다.
    private final class Control: Sendable {
        private struct State {
            var group: pid_t?
            var failure: Failure?
            var isFinished = false
        }
        private let state = Mutex(State())

        func started(_ pid: pid_t) {
            let isStopped = state.withLock {
                guard !$0.isFinished else { return false }
                $0.group = pid
                ProcessRunner.groups.withLock { _ = $0.insert(pid) }
                return $0.failure != nil
            }
            if isStopped { terminate(pid) }
        }

        func stop(_ failure: Failure) {
            let group: pid_t? = state.withLock {
                guard !$0.isFinished, $0.failure == nil else { return nil }
                $0.failure = failure
                return $0.group
            }
            if let group { terminate(group) }
        }

        func finished() -> Failure? {
            let (group, failure) = state.withLock {
                $0.isFinished = true
                return ($0.group, $0.failure)
            }
            if let group { ProcessRunner.groups.withLock { _ = $0.remove(group) } }
            // 멈춘 작업의 자식이 SIGTERM을 무시하고 남지 않게 한다.
            if failure != nil, let group { kill(-group, SIGKILL) }
            return failure
        }

        private func terminate(_ group: pid_t) {
            kill(-group, SIGTERM)
            Task.detached { [self] in
                try? await Task.sleep(for: .seconds(2))
                state.withLock { if !$0.isFinished { _ = kill(-group, SIGKILL) } }
            }
        }
    }

    /// 파이프가 가득 차 프로그램이 멈추지 않도록 계속 읽고, 한도까지만 보관한다.
    private final class Collector: Sendable {
        private struct State {
            var data = Data()
            var isTruncated = false
            var isDone = false
        }
        let pipe = Pipe()
        private let state = Mutex(State())

        /// `marker`가 든 줄이 끝나면 `onMarker`를 부른다.
        init(limit: Int, marker: String? = nil, onMarker: @escaping @Sendable () -> Void = {}) {
            let marker = marker.map { Data($0.utf8) }
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil }
                let isMarked = self?.state.withLock {
                    if chunk.isEmpty { $0.isDone = true }
                    let room = limit - $0.data.count
                    if chunk.count > room { $0.isTruncated = true }
                    $0.data.append(chunk.prefix(max(room, 0)))
                    guard let marker, let found = $0.data.firstRange(of: marker) else { return false }
                    return $0.data[found.upperBound...].contains(0x0A)
                }
                if isMarked == true { onMarker() }
            }
        }

        var isDone: Bool { state.withLock { $0.isDone } }
        var isTruncated: Bool { state.withLock { $0.isTruncated } }
        var text: String { String(decoding: state.withLock { $0.data }, as: UTF8.self) }
        func close() { pipe.fileHandleForReading.readabilityHandler = nil }
    }
}

/// 기록이나 화면에 남기기 전에 비밀로 보이는 값과 사용자 폴더 이름을 가린다. 보조 수단이며 모든 비밀을 찾지는 못한다.
nonisolated enum Redactor {
    private static let rules: [(NSRegularExpression, String)] = [
        (#"-----BEGIN [A-Z ]*PRIVATE KEY( BLOCK)?-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY( BLOCK)?-----|$)"#, "•••"),
        (#"\b(gh[opsur]_[A-Za-z0-9]{20,}|github_pat_\w{20,}|AKIA[A-Z0-9]{16}|sk-[\w-]{16,}|xox[abprs]-[\w-]{10,})\b"#, "•••"),
        (#"(?i)\b(bearer|basic)\s+[\w.~+/=-]{8,}"#, "$1 •••"),
        // 앞의 `(?<!…)`가 없으면 끊김 없는 긴 문자열에서 글자마다 끝까지 다시 훑어 앱이 멈춘다.
        (#"(?i)(?<![\w-])([\w-]*(?:password|passwd|passphrase|token|secret|api[_-]?key)[\w-]*["']?\s*[=:]\s*)("[^"\n]*"|'[^'\n]*'|[^\s,;&]+)"#, "$1•••"),
        (#"(?i)(--?(?:password|passwd|passphrase|token|secret|api[_-]?key)\s+)\S+"#, "$1•••"),
        (#"://[^\s/@]+@"#, "://•••@"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static func redact(_ text: String, limit: Int = 4000) -> String {
        var result = text.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        for (rule, replacement) in rules {
            result = rule.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: replacement)
        }
        // 오류는 대개 마지막에 있으므로 뒤쪽을 남긴다.
        return result.count > limit ? "…" + result.suffix(limit) : result
    }
}
