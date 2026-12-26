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
        #expect(Redactor.redact(String(repeating: "a", count: 50) + "error", limit: 5) == "…error")
    }
}

struct OpenTargetTests {
    @Test func acceptsWebAndAppAddressesOnly() {
        #expect(OpenTarget.web("example.com/a")?.value == "https://example.com/a")
        #expect(OpenTarget.web(" localhost:3000 ")?.value == "http://localhost:3000")
        #expect(OpenTarget.web("example.com:8080")?.value == "https://example.com:8080")
        #expect(OpenTarget.web("zotero://select/items/1")?.kind == .url)
        for bad in ["", "a b", "file:///etc/passwd", "javascript:alert(1)", "https://"] { #expect(OpenTarget.web(bad) == nil, "\(bad)") }
    }

    @Test func tellsAppsFromFiles() {
        #expect(OpenTarget.file(URL(filePath: "/System/Applications/Calculator.app")).value == "com.apple.calculator")
        #expect(OpenTarget.file(URL(filePath: "/tmp")).kind == .path)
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
