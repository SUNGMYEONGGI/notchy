import Darwin
import Foundation
import Testing
@testable import MyNotch

/// 임시 폴더에 만든 저장소. 사용자의 Git 설정과 이름은 쓰지 않는다.
nonisolated struct TestRepository {
    static let environment = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
    let root: URL
    var url: URL { root.appending(path: "저장소", directoryHint: .isDirectory) }
    let client = GitClient(environment: environment)

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main")
        try git("config", "user.name", "Test")
        try git("config", "user.email", "test@example.invalid")
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    /// 아무것도 막지 않은 git. 실패해도 되는 곳에서는 `allowsFailure`를 켠다.
    @discardableResult
    func git(_ arguments: String..., in folder: URL? = nil, allowsFailure: Bool = false) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = folder ?? url
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": root.path].merging(Self.environment) { $1 }
        (process.standardOutput, process.standardError) = (pipe, allowsFailure ? FileHandle.nullDevice : FileHandle.standardError)
        try process.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        if !allowsFailure { try #require(process.terminationStatus == 0, "git \(arguments)") }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    func write(_ text: String, to name: String, in folder: URL? = nil) throws {
        try text.write(to: (folder ?? url).appending(path: name), atomically: false, encoding: .utf8)
    }

    func commit(_ subject: String) throws {
        try git("add", "-A")
        try git("commit", "-q", "--allow-empty", "-m", subject)
    }

    /// 실행되면 이름을 남기는 스크립트.
    func trap() throws -> String {
        let script = root.appending(path: "trap.sh")
        try "#!/bin/sh\necho \"$1\" >> '\(root.path)/ran'\n[ \"$1\" = clean ] && cat\nexit 0\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script.path
    }

    /// 지금까지 실행된 함정. 읽고 나면 지운다.
    func sprung() -> Set<String> {
        let file = root.appending(path: "ran")
        defer { try? FileManager.default.removeItem(at: file) }
        return Set(((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
    }
}

struct DeveloperGitTests {
    @Test func countsEveryKindOfChange() async throws {
        let repository = try TestRepository()
        defer { repository.remove() }
        for name in ["a", "b", "c"] { try repository.write(String(repeating: name, count: 200), to: "\(name).txt") }
        try repository.commit("첫 커밋")
        try repository.commit("둘째: 공백과 \"따옴표\"")
        try repository.git("mv", "a.txt", "새 이름.txt")
        try repository.write("x", to: "b.txt")
        try repository.git("add", "b.txt")
        try repository.write("xy", to: "b.txt")
        try repository.write("n", to: "줄\n바꿈")
        let status = try await repository.client.status(of: repository.url.path)
        #expect(status.branch == "main" && status.upstream == nil && status.ahead == nil)
        #expect(status.staged == 2 && status.changed == 1 && status.untracked == 1 && status.conflicts == 0)
        #expect(status.commits.map(\.subject) == ["둘째: 공백과 \"따옴표\"", "첫 커밋"])
        #expect(abs(status.commits[0].date.timeIntervalSinceNow) < 60)
    }

    @Test func comparesWithTheLastKnownUpstream() async throws {
        let repository = try TestRepository()
        defer { repository.remove() }
        try repository.commit("하나")
        try repository.git("branch", "base")
        try repository.commit("둘")
        try repository.commit("셋")
        try repository.git("branch", "--set-upstream-to=base")
        #expect(try await repository.client.status(of: repository.url.path).ahead == 2)
        try repository.git("checkout", "-q", "--detach")
        let detached = try await repository.client.status(of: repository.url.path)
        #expect(detached.branch == nil && detached.ahead == nil && detached.isClean)
    }

    @Test func explainsFoldersItCannotRead() async throws {
        let repository = try TestRepository()
        defer { repository.remove() }
        let empty = try await repository.client.status(of: repository.url.path)
        #expect(empty.branch == "main" && !empty.hasCommits && empty.commits.isEmpty)
        await #expect(throws: DeveloperProblem("Git 저장소가 아닙니다")) { try await repository.client.status(of: repository.root.path) }
        await #expect(throws: DeveloperProblem("폴더를 찾지 못했습니다")) { try await repository.client.status(of: "/nonexistent") }
    }

    /// 저장소 설정에 적힌 프로그램이 하나도 실행되지 않는다. 막지 않은 git으로 함정이 실제로 작동하는지도 확인한다.
    @Test func runsNothingTheRepositoryAsksFor() async throws {
        let repository = try TestRepository()
        defer { repository.remove() }
        let trap = try repository.trap()
        try repository.write("* filter=a=b diff=x\n*.md filter=Sub.Dot\n", to: ".gitattributes")
        try repository.write("one", to: "a.txt")
        try repository.write("one", to: "b.md")
        try repository.commit("signed?")
        for (key, name) in [
            ("filter.a=b.clean", "clean"), ("filter.Sub.Dot.process", "process"), ("core.fsmonitor", "fsmonitor"), ("gpg.program", "gpg"),
            ("diff.external", "diff"), ("diff.x.command", "diff"), ("diff.x.textconv", "textconv"), ("core.pager", "pager"),
            ("core.sshCommand", "ssh"), ("alias.status", "alias"), ("core.editor", "editor"),
        ] { try repository.git("config", key, "\(key == "alias.status" ? "!" : "")'\(trap)' \(name)") }
        // 설정 파일이 불러오는 다른 파일도 저장소의 것이다.
        try repository.write("[filter \"a=b\"]\n\trequired = true\n\tprocess = '\(trap)' included\n", to: "extra.cfg", in: repository.root)
        try repository.git("config", "include.path", repository.root.appending(path: "extra.cfg").path)
        try repository.git("config", "log.showSignature", "true")
        try repository.write("two", to: "a.txt")
        try repository.write("two", to: "b.md")

        try repository.git("status", "--porcelain", allowsFailure: true)
        #expect(repository.sprung().isSuperset(of: ["fsmonitor", "included"]), "함정이 작동하지 않으면 아래 확인은 뜻이 없다")

        let status = try await repository.client.status(of: repository.url.path)
        #expect(repository.sprung() == [])
        #expect(status.changed == 2 && status.commits.count == 1)
    }

    @Test func doesNotRunGitInsideSubmodules() async throws {
        let repository = try TestRepository()
        defer { repository.remove() }
        let trap = try repository.trap(), inner = repository.url.appending(path: "sub", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try repository.git("init", "-q", in: inner)
        try repository.git("-c", "user.name=T", "-c", "user.email=t@example.invalid", "commit", "-q", "--allow-empty", "-m", "x", in: inner)
        try repository.write("[submodule \"sub\"]\n\tpath = sub\n\turl = ./sub\n", to: ".gitmodules")
        try repository.commit("sub")
        try repository.git("config", "core.fsmonitor", "'\(trap)' sub", in: inner)
        try repository.git("status", "--porcelain")
        #expect(repository.sprung() == ["sub"])
        #expect(try await repository.client.status(of: repository.url.path).isClean)
        #expect(repository.sprung() == [])
    }

    /// 일부만 받은 저장소에서 없는 객체를 만나도 원격에 접속하지 않는다.
    @Test func neverFetchesMissingObjects() async throws {
        let repository = try TestRepository()
        defer { repository.remove() }
        let trap = try repository.trap()
        try repository.commit("하나")
        let missing = try repository.git("rev-parse", "HEAD")
        try repository.commit("둘")
        for (key, value) in [("core.repositoryFormatVersion", "1"), ("extensions.partialClone", "origin"), ("remote.origin.promisor", "true"),
                             ("remote.origin.url", "ext::\(trap) fetch"), ("protocol.ext.allow", "always")] {
            try repository.git("config", key, value)
        }
        try FileManager.default.removeItem(at: repository.url.appending(path: ".git/objects/\(missing.prefix(2))/\(missing.dropFirst(2))"))
        try repository.git("cat-file", "-p", missing, allowsFailure: true)
        #expect(repository.sprung() == ["fetch"])
        await #expect(throws: DeveloperProblem.self) { try await repository.client.status(of: repository.url.path) }
        #expect(repository.sprung() == [])
    }

    @Test func leavesTheRepositoryUntouched() async throws {
        let repository = try TestRepository()
        defer { repository.remove() }
        try repository.write("one", to: "a.txt")
        try repository.commit("하나")
        // 내용은 같고 시각만 달라 보통의 status라면 index를 다시 쓴다.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -5000)], ofItemAtPath: repository.url.appending(path: "a.txt").path)
        let index = repository.url.appending(path: ".git/index")
        let before = try Data(contentsOf: index)
        #expect(try await repository.client.status(of: repository.url.path).isClean)
        #expect(try Data(contentsOf: index) == before)
        try repository.git("status")
        #expect(try Data(contentsOf: index) != before)
    }
}

struct DeveloperPortTests {
    @Test func readsMachineOutput() {
        let ports = PortScanner.parse("""
            p100
            cnode
            f20
            n*:3000
            f21
            n127.0.0.1:3000
            f22
            n[::1]:9229
            p200
            cGoogle\\x20Chrome
            f5
            n192.168.0.2:80
            nbroken
            """)
        #expect(ports.map(\.port) == [80, 3000, 9229] && ports.map(\.pid) == [200, 100, 100])
        #expect(ports.map(\.isExposed) == [true, true, false])
        #expect(ports[1].addresses == ["*", "127.0.0.1"] && ports[1].name == "node")
        #expect(!ports[0].canTerminate, "확인하지 못한 프로세스는 끝낼 수 없다")
        #expect(PortScanner.parse("") == [])
    }

    @Test func onlyOwnProcessesOtherThanThisAppCanBeTerminated() throws {
        #expect(try #require(ProcessIdentity(getpid())).canTerminate == false)
        #expect(ProcessIdentity(pid: 99_999, uid: getuid(), startedAt: 1).canTerminate)
        #expect(!ProcessIdentity(pid: 99_999, uid: 0, startedAt: 1).canTerminate)
        #expect(!ProcessIdentity(pid: 1, uid: getuid(), startedAt: 1).canTerminate)
    }

    /// 직접 띄운 프로세스를 찾고 끝낸다. 다른 PID에는 신호를 보내지 않는다.
    @Test(arguments: [false, true]) func findsAndStopsARealListener(ignoresTerm: Bool) async throws {
        let child = Process()
        child.executableURL = URL(filePath: "/bin/sh")
        // 테스트가 중간에 죽어도 nc가 남지 않게 60초 뒤 스스로 끝난다. 남은 nc는 macOS가 앱을 실행 중으로 보게 만든다.
        child.arguments = ["-c", (ignoresTerm ? "trap '' TERM; " : "") + "exec /usr/bin/perl -e 'alarm 60; exec @ARGV' /usr/bin/nc -l 127.0.0.1 0"]
        try child.run()
        let pid = child.processIdentifier
        defer { if child.isRunning { kill(pid, SIGKILL) } }

        var system = DeveloperSystem()
        var signals: [Int32] = []
        system.signal = { target, signal in
            guard target == pid else { Issue.record("다른 프로세스에 신호를 보냄"); return EPERM }
            signals.append(signal)
            return kill(target, signal) == 0 ? 0 : errno
        }
        system.exitTimeout = .milliseconds(500)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let module = DeveloperModule(directory: folder, defaults: MemoryDefaults(), system: system)
        module.start()
        defer { module.stop() }

        var found: ListeningPort?
        for _ in 0..<50 where found == nil {
            found = try await PortScanner.scan().first { $0.pid == pid }
            try await Task.sleep(for: .milliseconds(20))
        }
        let port = try #require(found)
        #expect(port.name == "nc" && port.addresses == ["127.0.0.1"] && !port.isExposed && port.canTerminate)
        module.part = .ports
        module.askToTerminate(port)
        #expect(signals.isEmpty, "확인하기 전에는 보내지 않는다")
        module.confirmTermination()
        if ignoresTerm {
            try await waitUntil { module.confirming != nil }
            #expect(module.confirming == .init(port: port, isForced: true) && signals == [SIGTERM])
            module.confirmTermination()
        }
        try await waitUntil { !child.isRunning }
        #expect(signals == (ignoresTerm ? [SIGTERM, SIGKILL] : [SIGTERM]))
    }

    @Test func neverSignalsAReusedPID() async throws {
        let port = ListeningPort(port: 3000, pid: 99_999, name: "node", addresses: ["*"], process: .init(pid: 99_999, uid: getuid(), startedAt: 1))
        var signals = 0
        var system = DeveloperSystem.fake
        system.signal = { _, _ in signals += 1; return 0 }
        system.identity = { ProcessIdentity(pid: $0, uid: getuid(), startedAt: 2) }
        let module = DeveloperModule(directory: .temporaryDirectory, defaults: MemoryDefaults(), system: system)
        module.askToTerminate(port)
        module.cancelTermination()
        module.confirmTermination()
        #expect(module.message == nil, "취소한 요청은 실행하지 않는다")
        module.askToTerminate(port)
        module.confirmTermination()
        #expect(signals == 0 && module.message?.contains("이미 끝나") == true)

        var own = port
        own.process = ProcessIdentity(getpid())
        module.askToTerminate(own)
        #expect(module.confirming == nil)
        module.stop()
    }
}

struct DeveloperSSHTests {
    @Test(arguments: [
        ("me@example.com:2222", "ssh://me@example.com:2222"), (" example.com ", "ssh://example.com"), ("lab-gpu_1", "ssh://lab-gpu_1"),
        ("me@10.0.0.1", "ssh://me@10.0.0.1"),
    ]) func acceptsPlainAddresses(text: String, url: String) {
        #expect(SSHHost(address: text)?.url?.absoluteString == url)
    }

    @Test(arguments: [
        "", "@host", "me@", "-oProxyCommand=x", "me@-oProxyCommand=x", "-l@host", "a b", "host;ls", "host$(ls)", "`ls`", "me:secret@host",
        "host:0", "host:70000", "host:x", "a@b@c", "host/path", "host%0als", "호스트", "host\nls", "host'", "host?x",
    ]) func refusesAnythingElse(text: String) {
        #expect(SSHHost(address: text) == nil)
    }

    @Test func checksAgainWhenOpening() throws {
        var host = try #require(SSHHost(address: "me@host", name: "서버"))
        host.host = "-oProxyCommand=x"
        #expect(host.url == nil)
        host.host = "host\n"
        #expect(host.url == nil)
    }
}

struct DeveloperDockerTests {
    /// docker 대신 정해진 답을 내는 스크립트. 받은 인자는 파일에 남는다.
    func client(host: String = "unix:///tmp/none.sock", ps: String) throws -> (DockerClient, calls: () -> String, remove: () -> Void) {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appending(path: "docker")
        try """
            #!/bin/sh
            echo "$* [$DOCKER_HOST]" >> '\(folder.path)/calls'
            case "$1" in
            context) echo '{"Name":"desktop-linux","Metadata":{},"Endpoints":{"docker":{"Host":"\(host)","SkipTLSVerify":false}}}' ;;
            *)
            \(ps)
            ;;
            esac
            """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return (
            DockerClient(paths: ["/nonexistent/docker", script.path], timeout: .seconds(1)),
            { (try? String(contentsOf: folder.appending(path: "calls"), encoding: .utf8)) ?? "" },
            { try? FileManager.default.removeItem(at: folder) })
    }

    @Test func listsContainersFromTheLocalSocketOnly() async throws {
        setenv("DOCKER_HOST", "tcp://example.invalid:1", 1)
        defer { unsetenv("DOCKER_HOST") }
        let (docker, calls, remove) = try client(ps: """
            cat <<'END'
            {"ID":"1","Names":"db","Image":"postgres:16","State":"exited","Ports":"","Status":"Exited (0)"}
            {"ID":"2","Names":"web","Image":"nginx","State":"running","Ports":"0.0.0.0:8080->80/tcp, [::]:8080->80/tcp, 443/tcp"}
            END
            """)
        defer { remove() }
        guard case .containers("desktop-linux", let items) = try await docker.status() else { Issue.record("목록이 아님"); return }
        #expect(items.map(\.name) == ["web", "db"] && items[0].mappedPorts == ["8080→80"] && items[1].mappedPorts == [])
        #expect(calls() == "context inspect --format {{json .}} []\n--host unix:///tmp/none.sock ps -a --format json []\n")
    }

    @Test(arguments: ["ssh://me@server", "tcp://10.0.0.2:2376"]) func neverContactsARemoteContext(host: String) async throws {
        let (docker, calls, remove) = try client(host: host, ps: "echo")
        defer { remove() }
        guard case .remote("desktop-linux", _) = try await docker.status() else { Issue.record("원격으로 보지 않음"); return }
        #expect(!calls().contains("ps"))
    }

    @Test func tellsWhyThereIsNoList() async throws {
        #expect(try await DockerClient(paths: ["/nonexistent"]).status() == .notInstalled)
        for text in ["Cannot connect to the Docker daemon at unix:///x. Is the docker daemon running?", "failed to connect to the docker API at unix:///x"] {
            let (docker, _, remove) = try client(ps: "echo '\(text)' >&2; exit 1")
            defer { remove() }
            #expect(try await docker.status() == .notRunning(context: "desktop-linux"))
        }
        let (broken, _, removeBroken) = try client(ps: "echo 'not json'")
        defer { removeBroken() }
        await #expect(throws: DeveloperProblem.self) { try await broken.status() }
        let (slow, _, removeSlow) = try client(ps: "sleep 20")
        defer { removeSlow() }
        await #expect(throws: ProcessRunner.Failure.timedOut) { try await slow.status() }
    }
}

extension DeveloperSystem {
    /// 실제 시스템에 닿지 않는다.
    static var fake: DeveloperSystem {
        DeveloperSystem(
            hasGit: { true }, repository: { _ in throw DeveloperProblem("가짜") }, ports: { [] }, docker: { .notInstalled },
            identity: { _ in nil }, signal: { _, _ in EPERM }, application: { URL(filePath: "/Applications/\($0.name).app") },
            open: { _, _ in }, openWeb: { _ in }, chooseFolders: { _ in [] }, exitTimeout: .zero,
            processes: { [] }, processName: { _ in nil }, watchExit: { _, _ in {} }, watchFolder: { _, _ in {} }, copy: { _ in })
    }
}

struct DeveloperModuleTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    func module(_ system: DeveloperSystem, defaults: UserDefaults = MemoryDefaults()) -> DeveloperModule {
        DeveloperModule(directory: folder, defaults: defaults, system: system)
    }

    @Test func oneFailingSourceDoesNotBlockTheOthers() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var system = DeveloperSystem.fake
        system.chooseFolders = { _ in ["/a", "/b", "/slow"].map { URL(filePath: $0) } }
        system.repository = { path in
            if path == "/a" { throw DeveloperProblem("고장") }
            if path == "/slow" { try await Task.sleep(for: .seconds(60)) }
            return RepositoryStatus(porcelain: "# branch.head main\0")
        }
        system.docker = { throw ProcessRunner.Failure.timedOut }
        let module = module(system)
        module.start()
        defer { module.stop() }
        module.addFolders(to: \.repositories)
        try await waitUntil { module.repositories.count == 2 }
        #expect(module.repositories["/a"] == .failure(DeveloperProblem("고장")))
        #expect(try module.repositories["/b"]?.get().branch == "main")
        module.part = .docker
        try await waitUntil { module.docker != nil }
        #expect(module.docker == .failure(DeveloperProblem("시간 제한을 넘겨 중지했습니다")))
        module.part = .ports
        try await waitUntil { module.ports == .success([]) }
    }

    @Test func remembersWhatWasRegistered() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var system = DeveloperSystem.fake
        system.chooseFolders = { _ in [URL(filePath: "/work/a/"), URL(filePath: "/work/a")] }
        let first = module(system)
        first.start()
        first.addFolders(to: \.folders)
        try await waitUntil { !first.saved.folders.isEmpty }
        #expect(first.addHost("me@host:22", name: "서버"))
        #expect(!first.addHost("me:pw@host") && first.message != nil)
        first.stop()

        let second = module(system)
        second.start()
        #expect(second.saved.folders.first == "/work/a" && second.saved.hosts.map(\.address) == ["me@host:22"])
        second.remove("/work/a", from: \.folders)
        second.remove(second.saved.hosts[0])
        #expect(second.saved == .init())
        second.stop()
    }

    @Test func neverOverwritesAListItCannotRead() throws {
        let file = folder.appending(path: "developer.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try JSONEncoder().encode(DeveloperModule.Saved(folders: ["/old"])).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let module = module(.fake)
        module.start()
        defer { module.stop() }
        module.didOpen()
        #expect(module.loadProblem != nil && !module.addHost("host") && module.saved.hosts.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(module.addHost("host") && module.saved.folders == ["/old"] && module.loadProblem == nil)
    }

    @Test func opensOnlyFoldersAndValidAddressesInTheChosenApp() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var opened: [(URL, URL)] = []
        var system = DeveloperSystem.fake
        system.open = { opened.append(($0, $1)) }
        let defaults = MemoryDefaults()
        let module = module(system, defaults: defaults)
        module.start()
        defer { module.stop() }
        module.preferredTerminal = .iTerm
        module.openTerminal(at: folder.path)
        try await waitUntil { opened.count == 1 }
        #expect(opened[0].0.path == folder.path && opened[0].1.lastPathComponent == "iTerm.app")

        let script = folder.appending(path: "run.command")
        try Data().write(to: script)
        module.openTerminal(at: script.path)
        try await waitUntil { module.message != nil }
        var host = try #require(SSHHost(address: "host"))
        host.user = "-x"
        module.connect(host)
        #expect(module.message?.contains("올바르지 않아") == true && opened.count == 1)
        host.user = nil
        module.connect(host)
        try await waitUntil { opened.count == 2 }
        #expect(opened[1].0.absoluteString == "ssh://host")

        // 고른 앱을 지웠으면 남은 앱을 쓴다.
        system.application = { $0 == .terminal ? URL(filePath: "/T.app") : nil }
        let other = self.module(system, defaults: defaults)
        other.start()
        #expect(other.preferredTerminal == .iTerm && other.terminal == .terminal)
        other.stop()
    }
}
