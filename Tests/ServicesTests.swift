import Foundation
import Testing
@testable import MyNotch

struct ProcessRunnerTests {
    let runner = ProcessRunner(allowed: ["/bin/sh", "/bin/echo", "/usr/bin/env", "/nonexistent"])

    @Test func returnsOutputAndStatusWithoutAShell() async throws {
        let plain = try await runner.run("/bin/echo", ["$HOME; rm -rf /"])
        #expect(plain == .init(status: 0, text: "$HOME; rm -rf /\n", errorText: ""))
        let failed = try await runner.run("/bin/sh", ["-c", "echo no >&2; exit 3"])
        #expect(failed == .init(status: 3, text: "", errorText: "no\n"))
    }

    @Test func refusesAnythingNotOnTheList() async {
        await #expect(throws: ProcessRunner.Failure.notAllowed) { try await runner.run("/bin/ls") }
        await #expect(throws: ProcessRunner.Failure.notAllowed) { try await runner.run("/bin/../bin/sh") }
        await #expect(throws: ProcessRunner.Failure.notFound) { try await runner.run("/nonexistent") }
    }

    @Test func doesNotPassOnTheAppEnvironment() async throws {
        setenv("MYNOTCH_TEST_TOKEN", "hidden", 1)
        defer { unsetenv("MYNOTCH_TEST_TOKEN") }
        let text = try await runner.run("/usr/bin/env", environment: ["EXTRA": "1"]).text
        #expect(!text.contains("hidden") && text.contains("EXTRA=1") && text.contains("PATH=/usr/bin"))
    }

    /// 자식이 파일에 PID를 남기게 해 자식까지 끝났는지 확인한다.
    @Test(arguments: [true, false]) func stopsChildrenOnTimeoutAndCancel(timesOut: Bool) async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let task = Task {
            try await runner.run(
                "/bin/sh", ["-c", "trap '' TERM; (trap '' TERM; sleep 30) & echo $! > \"$1\"; wait", "sh", file.path],
                timeout: timesOut ? .seconds(1) : .seconds(30))
        }
        try await waitUntil { (try? String(contentsOf: file, encoding: .utf8))?.hasSuffix("\n") == true }
        let child = try #require(pid_t(String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines)))
        if !timesOut { task.cancel() }
        await #expect(throws: timesOut ? ProcessRunner.Failure.timedOut : .cancelled) { try await task.value }
        try await waitUntil { kill(child, 0) != 0 }
    }

    /// 앱이 끝날 때는 SIGTERM을 무시해도 남기지 않는다.
    @Test func leavesNothingRunningWhenTheAppQuits() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let task = Task { try await runner.run("/bin/sh", ["-c", "trap '' TERM; echo $$ > \"$1\"; while :; do sleep 1; done", "sh", file.path], timeout: .seconds(30)) }
        defer { task.cancel() }
        try await waitUntil { (try? String(contentsOf: file, encoding: .utf8))?.hasSuffix("\n") == true }
        let pid = try #require(pid_t(String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines)))
        #expect(ProcessRunner.running.contains(pid))
        ProcessRunner.terminate([pid], grace: 0.1)
        _ = try? await task.value
        #expect(kill(pid, 0) != 0 && !ProcessRunner.running.contains(pid))
    }

    /// 답이 나오면 입력을 닫아 끝나게 하고, 먼저 끝난 프로그램에 써도 앱은 멀쩡하다.
    @Test func closesTheInputAfterTheAnswer() async throws {
        let input = ProcessRunner.Input(text: "hi\n", closesAfter: "got hi")
        let answered = try await runner.run("/bin/sh", ["-c", "read x; echo got $x; cat; echo bye"], input: input)
        #expect(answered.status == 0 && answered.text == "got hi\nbye\n")
        let gone = try await runner.run("/bin/sh", ["-c", "exec <&-; exit 3"], input: input)
        #expect(gone.status == 3)
        await #expect(throws: ProcessRunner.Failure.timedOut) { try await runner.run("/bin/sh", ["-c", "cat"], input: input, timeout: .milliseconds(300)) }
    }

    @Test func keepsReadingPastTheLimit() async throws {
        var small = runner
        small.outputLimit = 100
        let result = try await small.run("/bin/sh", ["-c", "yes | head -c 500000"])
        #expect(result.status == 0 && result.text.utf8.count == 100 && result.isTruncated)
    }

    @Test func doesNotWaitForABackgroundChild() async throws {
        let start = ContinuousClock.now
        let result = try await runner.run("/bin/sh", ["-c", "sleep 30 & echo done"])
        #expect(result.text == "done\n" && ContinuousClock.now - start < .seconds(15))
    }

    @Test func handlesRapidExitWithImmediateCancellation() async {
        for _ in 0..<25 {
            let task = Task { try await runner.run("/bin/echo", ["ok"], timeout: .seconds(5)) }
            task.cancel()
            _ = try? await task.value
        }
    }
}

struct RedactorTests {
    @Test(arguments: [
        ("token=abc123 ok", "token=••• ok"),
        ("export API_KEY='a b'", "export API_KEY=•••"),
        ("--password hunter2 next", "--password ••• next"),
        ("https://user:pw@example.com/x", "https://•••@example.com/x"),
        ("Authorization: Bearer abcdefghij", "Authorization: Bearer •••"),
        ("ghp_abcdefghijklmnopqrstuvwxyz0123456789", "•••"),
        ("tokenizer finished: 3 files", "tokenizer finished: 3 files"),
    ]) func hidesSecrets(input: String, expected: String) {
        #expect(Redactor.redact(input) == expected)
    }

    @Test func hidesTheHomeFolderAndKeepsTheEnd() {
        #expect(Redactor.redact("\(NSHomeDirectory())/a") == "~/a")
        // 끊김 없는 긴 줄에서 시간이 길이의 제곱으로 늘지 않는다. 고치기 전에는 4,000자에 1초가 넘었다.
        let took = ContinuousClock().measure { _ = Redactor.redact(String(repeating: "deadbeef", count: 2_000)) }
        #expect(took < .seconds(1), "\(took)")
        #expect(Redactor.redact(String(repeating: "a", count: 50) + "error", limit: 5) == "…error")
    }
}

struct OpenTargetTests {
    @Test func acceptsWebAndAppAddressesOnly() {
        #expect(OpenTarget.web("example.com/a")?.value == "https://example.com/a")
        #expect(OpenTarget.web(" localhost:3000 ")?.value == "http://localhost:3000")
        #expect(OpenTarget.web("example.com:8080")?.value == "https://example.com:8080")
        #expect(OpenTarget.web("example.com/login?next=https://a.com")?.value == "https://example.com/login?next=https://a.com")
        #expect(OpenTarget.web("localhost:3000/cb?u=http://x.com")?.value == "http://localhost:3000/cb?u=http://x.com")
        #expect(OpenTarget.web("zotero://select/items/1")?.kind == .url)
        for bad in ["", "a b", "file:///etc/passwd", "javascript:alert(1)", "https://"] { #expect(OpenTarget.web(bad) == nil, "\(bad)") }
    }

    @Test func tellsAppsFromFiles() {
        #expect(OpenTarget.file(URL(filePath: "/System/Applications/Calculator.app")).value == "com.apple.calculator")
        #expect(OpenTarget.file(URL(filePath: "/tmp")).kind == .path)
    }

    private func makeApp(_ url: URL, id: String) throws {
        let contents = url.appending(path: "Contents", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"], format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
    }

    @Test func opensTheAppAtItsPathAndFallsBackToTheBundleID() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appending(path: "Tool.app", directoryHint: .isDirectory), other = URL(filePath: "/other/Tool.app")
        try makeApp(app, id: "test.tool")
        let target = OpenTarget.file(app)
        #expect(target.value == "test.tool" && target.path == app.path)
        #expect(try target.appURL(find: { _ in other }).path == app.path)

        // 그 자리의 앱이 바뀌었으면 Bundle ID가 같은 앱이 있어도 열지 않는다.
        try makeApp(app, id: "test.changed")
        #expect(throws: OpenTarget.Failure.replaced(target.name)) { try target.appURL(find: { _ in other }) }

        try FileManager.default.removeItem(at: app)
        #expect(try target.appURL(find: { $0 == "test.tool" ? other : nil }) == other)
        #expect(throws: OpenTarget.Failure.missing(target.name)) { try target.appURL(find: { _ in nil }) }
    }

    @Test func readsAppsSavedBeforePathsExisted() throws {
        let old = #"{"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","kind":"app","value":"com.apple.Safari","name":"Safari"}"#
        let target = try JSONDecoder().decode(OpenTarget.self, from: Data(old.utf8))
        #expect(target.path == nil)
        #expect(LauncherEntry.id(target) == "app:com.apple.Safari")
    }

    @Test func scanShowsEveryCopyOfAnApp() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try makeApp(folder.appending(path: "A/Tool.app"), id: "test.tool")
        try makeApp(folder.appending(path: "B/Tool.app"), id: "test.tool")
        try makeApp(folder.appending(path: "B/Tool Beta.app"), id: "test.tool")
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "Link.app"), withDestinationURL: folder.appending(path: "A/Tool.app"))

        let found = LauncherEntry.scan([folder])
        #expect(found.count == 3 && Set(found.map(\.id)).count == 3)
        #expect(found.count { $0.id == "app:test.tool" } == 1)
        // 이름이 같은 둘만 폴더로 구분한다.
        let same = found.filter { $0.name == "Tool" }
        #expect(Set(same.map { ($0.detail as NSString).lastPathComponent }) == ["A", "B"])
        #expect(found.first { $0.name == "Tool Beta" }?.detail == "앱")
        #expect(Set(found.compactMap(\.appPath)).count == 3)
    }

    @Test func missingTargetsThrowInsteadOfOpening() async {
        await #expect(throws: OpenTarget.Failure.missing("a")) {
            try await OpenTarget.open(OpenTarget(kind: .path, value: "/nonexistent/a", name: "a"))
        }
        await #expect(throws: OpenTarget.Failure.missing("b")) {
            try await OpenTarget.open(OpenTarget(kind: .app, value: "no.such.app", name: "b"))
        }
        await #expect(throws: OpenTarget.Failure.notAllowed("c")) {
            try await OpenTarget.open(OpenTarget(kind: .url, value: "file:///etc", name: "c"))
        }
    }
}
