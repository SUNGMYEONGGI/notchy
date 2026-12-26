import Foundation

/// 사용자에게 그대로 보여 주는 오류.
nonisolated struct DeveloperProblem: LocalizedError, Equatable {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }

    /// 프로그램이 남긴 오류의 마지막 줄. 비밀로 보이는 값은 가린다.
    init(output: ProcessRunner.Output, fallback: String) {
        let line = output.errorText.split(separator: "\n").last.map(String.init) ?? ""
        self.init(line.isEmpty ? fallback : Redactor.redact(line, limit: 200))
    }
}

nonisolated struct RepositoryStatus: Equatable, Sendable {
    struct Commit: Equatable, Sendable {
        var hash: String
        var date: Date
        var subject: String
    }

    /// 브랜치 없이 커밋을 직접 꺼낸 상태면 `nil`.
    var branch: String?
    var upstream: String?
    /// 마지막으로 받아 둔 원격 정보와 비교한 값. 모르면 `nil`.
    var ahead: Int?
    var behind: Int?
    var staged = 0
    var changed = 0
    var untracked = 0
    var conflicts = 0
    var hasCommits = true
    var commits: [Commit] = []

    var isClean: Bool { staged + changed + untracked + conflicts == 0 }

    /// `git status --porcelain=v2 --branch -z`의 출력.
    init(porcelain text: String) {
        var fields = text.split(separator: "\0").makeIterator()
        while let field = fields.next() {
            if field.hasPrefix("? ") { untracked += 1; continue }
            let parts = field.split(separator: " ", maxSplits: 2)
            guard parts.count >= 2 else { continue }
            switch parts[0] {
            case "#":
                let value = parts.count > 2 ? String(parts[2]) : ""
                switch parts[1] {
                case "branch.oid": hasCommits = value != "(initial)"
                case "branch.head": branch = value == "(detached)" ? nil : Redactor.redact(value)
                case "branch.upstream": upstream = Redactor.redact(value)
                case "branch.ab":
                    let counts = value.split(separator: " ").compactMap { Int($0) }
                    if counts.count == 2 { (ahead, behind) = (counts[0], -counts[1]) }
                default: break
                }
            case "1", "2":
                if parts[1].first != "." { staged += 1 }
                if parts[1].last != "." { changed += 1 }
                // 이름이 바뀐 항목은 원래 경로가 다음 칸에 온다.
                if parts[0] == "2" { _ = fields.next() }
            case "u": conflicts += 1
            default: break
            }
        }
    }

    /// 해시, 시각, 제목이 차례로 NUL로 끝나는 `git log` 출력.
    static func commits(_ text: String) -> [Commit] {
        let fields = text.split(separator: "\0", omittingEmptySubsequences: false)
        return stride(from: 0, to: fields.count - 2, by: 3).compactMap { index in
            TimeInterval(fields[index + 1]).map {
                Commit(hash: String(fields[index]), date: Date(timeIntervalSince1970: $0), subject: Redactor.redact(String(fields[index + 2])))
            }
        }
    }
}

/// 저장소를 읽기만 한다. 저장소의 설정 파일은 남이 만든 것일 수 있어, 거기 적힌 프로그램이 실행되지 않게 막는다.
nonisolated struct GitClient: Sendable {
    /// 테스트가 사용자의 Git 설정을 떼어 낼 때 쓴다.
    var environment: [String: String] = [:]

    private static let git = "/usr/bin/git", xcodeSelect = "/usr/bin/xcode-select"
    private let runner = ProcessRunner(allowed: [git, xcodeSelect], outputLimit: 10_000_000)

    init(environment: [String: String] = [:]) { self.environment = environment }

    /// `/usr/bin/git`은 개발자 도구가 없으면 설치 창을 띄우므로 실제 파일이 있는지 먼저 본다.
    @concurrent func isAvailable() async -> Bool {
        guard let output = try? await runner.run(Self.xcodeSelect, ["-p"]), output.status == 0 else { return false }
        let folder = output.text.trimmingCharacters(in: .newlines)
        return !folder.isEmpty && FileManager.default.isExecutableFile(atPath: folder + "/usr/bin/git")
    }

    @concurrent func status(of path: String) async throws -> RepositoryStatus {
        guard isExistingFolder(path) else { throw DeveloperProblem(L10n.tr("폴더를 찾지 못했습니다")) }
        // 설정을 읽는 것만으로는 아무것도 실행되지 않는다.
        let keys = try await run(["config", "--list", "--show-scope", "--name-only", "-z"], in: path, overrides: [])
        let overrides = Self.overrides(configKeys: keys)
        // 하위 모듈은 그 안의 설정으로 git을 따로 실행하고 여기서 막은 값을 물려받지 않으므로 보지 않는다.
        var status = RepositoryStatus(porcelain: try await run(
            ["status", "--porcelain=v2", "--branch", "--ahead-behind", "-z", "--untracked-files=normal", "--ignore-submodules=all"],
            in: path, overrides: overrides))
        if status.hasCommits {
            status.commits = RepositoryStatus.commits(try await run(
                ["log", "--max-count=5", "-z", "--format=tformat:%h%x00%ct%x00%s", "--no-show-signature", "--no-patch", "--no-color", "--encoding=UTF-8"],
                in: path, overrides: overrides))
        }
        return status
    }

    /// 저장소가 정한 프로그램을 끄는 설정. `git status`는 파일을 비교할 때 `filter.<이름>.clean`과 `process`를 실행한다.
    static func overrides(configKeys text: String) -> [(key: String, value: String)] {
        var result = [("core.fsmonitor", "false"), ("core.hooksPath", "/dev/null"), ("log.showSignature", "false")]
        let fields = text.split(separator: "\0").map(String.init)
        var filters: Set<String> = []
        for index in stride(from: 0, to: fields.count - 1, by: 2) where !["system", "global"].contains(fields[index]) {
            let key = fields[index + 1]
            if key.hasPrefix("filter."), let dot = key.lastIndex(of: "."), dot > key.index(key.startIndex, offsetBy: 6) {
                filters.insert(String(key[..<dot]))
            }
        }
        for filter in filters.sorted() {
            result += [("\(filter).clean", ""), ("\(filter).smudge", ""), ("\(filter).process", ""), ("\(filter).required", "false")]
        }
        return result
    }

    private func run(_ arguments: [String], in path: String, overrides: [(key: String, value: String)]) async throws -> String {
        // GIT_NO_LAZY_FETCH와 GIT_ALLOW_PROTOCOL은 일부만 받은 저장소가 없는 객체를 내려받지 못하게 한다.
        var environment = [
            "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": "none",
            "GIT_CONFIG_COUNT": "\(overrides.count)",
        ].merging(self.environment) { $1 }
        // `-c`는 이름에 "="가 든 필터를 잘못 나누므로 환경 변수로 넘긴다.
        for (index, item) in overrides.enumerated() {
            environment["GIT_CONFIG_KEY_\(index)"] = item.key
            environment["GIT_CONFIG_VALUE_\(index)"] = item.value
        }
        let output = try await runner.run(
            Self.git, ["--no-pager", "--no-optional-locks"] + arguments, in: URL(filePath: path, directoryHint: .isDirectory),
            environment: environment)
        guard output.status == 0 else {
            if output.errorText.contains("not a git repository") { throw DeveloperProblem(L10n.tr("Git 저장소가 아닙니다")) }
            if output.errorText.contains("dubious ownership") { throw DeveloperProblem(L10n.tr("다른 사용자가 소유한 저장소라 Git이 열지 않았습니다")) }
            throw DeveloperProblem(output: output, fallback: L10n.tr("Git 상태를 읽지 못했습니다"))
        }
        // 설정이 잘리면 막지 못한 필터가 남을 수 있다.
        guard !output.isTruncated else { throw DeveloperProblem(L10n.tr("저장소가 너무 커서 읽지 못했습니다")) }
        return output.text
    }
}

/// 파일이 아닌 실제 폴더인지 본다. 디스크를 읽으므로 메인 스레드에서 부르지 않는다.
nonisolated func isExistingFolder(_ path: String) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
}
