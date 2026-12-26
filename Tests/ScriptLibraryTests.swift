import Foundation
import Testing
@testable import MyNotch

/// 테스트가 만든 짧은 스크립트만 임시 폴더에서 실행한다.
final class ScriptFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    var data: URL { url.appending(path: "data", directoryHint: .isDirectory) }

    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }

    func script(_ body: String, name: String = "작업.sh", mode: Int = 0o755) throws -> String {
        let file = url.appending(path: name)
        try "#!/bin/sh\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
        return file.path
    }
}

struct ScriptLibraryTests {
    let folder: ScriptFolder
    let library: ScriptLibrary

    init() throws {
        folder = try ScriptFolder()
        library = ScriptLibrary(directory: folder.data)
        library.load()
    }

    private func add(_ body: String, name: String = "작업", arguments: [String] = [], timeout: Int = 10, confirms: Bool = false) throws -> UUID {
        let script = RegisteredScript(
            name: name, path: try folder.script(body, name: "\(name).sh"), arguments: arguments, timeout: timeout, confirms: confirms)
        try library.register(script)
        return script.id
    }

    @Test func passesArgumentsAsTheyAre() async throws {
        let arguments = RegisteredScript.arguments(from: "--이름=홍 길동\n\n$HOME; \"따옴표\"\r\n*")
        #expect(arguments == ["--이름=홍 길동", "$HOME; \"따옴표\"", "*"])
        let id = try add("printf '%s|' \"$#\" \"$@\"", arguments: arguments)
        let run = try await library.run(id, source: "실행기")
        #expect(run.status == .success && run.output == "3|--이름=홍 길동|$HOME; \"따옴표\"|*|")
        #expect(library.history == [run] && run.end != nil && run.source == "실행기")
    }

    @Test func recordsExitCodeAndRedactedErrors() async throws {
        let id = try add("echo 시작; echo 'token=abc123' >&2; exit 3")
        let run = try await library.run(id, source: "규칙")
        #expect(run.status == .exited(3) && run.output == "시작\ntoken=•••")
        let saved = try String(contentsOf: folder.data.appending(path: "script-runs.json"), encoding: .utf8)
        #expect(!saved.contains("abc123"))
    }

    @Test func refusesUnsafeFiles() throws {
        #expect(throws: ScriptLibrary.FileProblem.missing) { try ScriptLibrary.check(folder.url.path + "/없음") }
        #expect(throws: ScriptLibrary.FileProblem.missing) { try ScriptLibrary.check("작업.sh") }
        #expect(throws: ScriptLibrary.FileProblem.notFile) { try ScriptLibrary.check(folder.url.path) }
        let path = try folder.script("true", mode: 0o644)
        #expect(throws: ScriptLibrary.FileProblem.notExecutable) { try ScriptLibrary.check(path) }
        for mode in [0o775, 0o757] {
            let path = try folder.script("true", mode: mode)
            #expect(throws: ScriptLibrary.FileProblem.writableByOthers) { try ScriptLibrary.check(path) }
            // 링크로 가려도 실제 파일을 본다.
            let link = folder.url.appending(path: "링크\(mode)").path
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: path)
            #expect(throws: ScriptLibrary.FileProblem.writableByOthers) { try ScriptLibrary.check(link) }
        }
        try ScriptLibrary.check("/bin/echo")
    }

    /// 등록한 뒤에 파일이 바뀌면 실행 직전에 막는다.
    @Test func checksAgainBeforeEachRun() async throws {
        let mark = folder.url.appending(path: "실행됨")
        let id = try add("touch '\(mark.path)'")
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: library.scripts[0].path)
        let run = try await library.run(id, source: "실행기")
        #expect(run.status == .failed && run.output.contains("다른 사용자가 고칠 수 있는"))
        #expect(!FileManager.default.fileExists(atPath: mark.path))
    }

    @Test func refusesUnregisteredUnconfirmedAndSecondRuns() async throws {
        await #expect(throws: ScriptLibrary.Refusal.notRegistered) { try await library.run(UUID(), source: "실행기") }
        let risky = try add("true", name: "위험", confirms: true)
        await #expect(throws: ScriptLibrary.Refusal.needsConfirmation("위험")) { try await library.run(risky, source: "규칙") }
        #expect(library.history.isEmpty)
        #expect(try await library.run(risky, source: "실행기", confirmed: true).status == .success)

        let slow = try add("sleep 20", name: "느림", timeout: 30)
        let first = Task { try await library.run(slow, source: "실행기") }
        try await waitUntil { library.isRunning(slow) }
        await #expect(throws: ScriptLibrary.Refusal.alreadyRunning("느림")) { try await library.run(slow, source: "규칙") }
        // 다른 곳에서 시작한 실행은 건드리지 않는다.
        library.cancelAll(source: "규칙")
        try await Task.sleep(for: .milliseconds(100))
        #expect(library.isRunning(slow))
        library.cancelAll()
        #expect(try await first.value.status == .cancelled)
        #expect(!library.isRunning(slow))
    }

    @Test func stopsOnTimeoutAndWhenTheCallerIsCancelled() async throws {
        let id = try add("sleep 20", timeout: 1)
        #expect(try await library.run(id, source: "실행기").status == .timedOut)
        let caller = Task { try await library.run(id, source: "규칙") }
        try await waitUntil { library.isRunning(id) }
        caller.cancel()
        #expect(try await caller.value.status == .cancelled)
    }

    @Test func explainsAMissingInterpreter() async throws {
        let id = try add("true")
        try "#!/없는/프로그램\n".write(toFile: library.scripts[0].path, atomically: false, encoding: .utf8)
        let run = try await library.run(id, source: "실행기")
        #expect(run.status == .failed && run.output.contains("#!"))
    }

    @Test func keepsScriptsAndMarksInterruptedRuns() async throws {
        let id = try add("sleep 20", timeout: 99_999)
        let task = Task { try await library.run(id, source: "실행기") }
        try await waitUntil { library.isRunning(id) }
        let relaunched = ScriptLibrary(directory: folder.data)
        relaunched.load()
        #expect(relaunched.scripts == library.scripts && relaunched.scripts[0].timeout == 3600)
        #expect(relaunched.history.map(\.status) == [.interrupted] && !relaunched.isRunning(id))
        try library.remove(id)
        #expect(try await task.value.status == .cancelled)
        #expect(library.scripts.isEmpty)
    }

    @Test func capsAndClearsHistory() async throws {
        let id = try add("true")
        let old = (0..<60).map { ScriptRun(scriptID: id, source: "규칙", name: "\($0)", start: .now, status: .success) }
        try JSONStore<[ScriptRun]>("script-runs", directory: folder.data).save(old)
        let library = ScriptLibrary(directory: folder.data)
        library.load()
        let run = try await library.run(id, source: "실행기")
        #expect(library.history.count == ScriptLibrary.historyLimit && library.history.first == run)
        library.clearHistory()
        let relaunched = ScriptLibrary(directory: folder.data)
        relaunched.load()
        #expect(relaunched.history.isEmpty && relaunched.scripts.count == 1)
    }

    /// 열 수 없는 파일은 덮어쓰지 않고, 다시 열리면 그사이의 기록과 합친다.
    @Test func neverOverwritesAFileItCannotOpen() async throws {
        let id = try add("true")
        try await library.run(id, source: "실행기")
        let files = ["scripts.json", "script-runs.json"].map { folder.data.appending(path: $0) }
        let before = try files.map { try Data(contentsOf: $0) }
        func allow(_ allowed: Bool) throws {
            for file in files { try FileManager.default.setAttributes([.posixPermissions: allowed ? 0o600 : 0], ofItemAtPath: file.path) }
            try FileManager.default.setAttributes([.posixPermissions: allowed ? 0o700 : 0o500], ofItemAtPath: folder.data.path)
        }
        try allow(false)
        defer { try? allow(true) }
        let blocked = ScriptLibrary(directory: folder.data)
        blocked.load()
        let other = RegisteredScript(name: "새것", path: try folder.script("true"))
        #expect(throws: ScriptLibrary.StoreFailure.self) { try blocked.register(other) }
        blocked.dismissProblem()
        #expect(blocked.problem != nil)
        try allow(true)
        #expect(try files.map { try Data(contentsOf: $0) } == before)

        blocked.dismissProblem()
        #expect(blocked.problem == nil && blocked.history.count == 1)
        try blocked.register(other)
        #expect(blocked.scripts.map(\.name) == ["작업", "새것"])
    }

    @Test func checksAncestorDirectoryPermissionsAndStickyBit() throws {
        let openDir = folder.url.appending(path: "open-dir", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: openDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: openDir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: openDir.path) }

        let scriptInOpen = openDir.appending(path: "run.sh")
        try "#!/bin/sh\ntrue\n".write(to: scriptInOpen, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptInOpen.path)
        #expect(throws: ScriptLibrary.FileProblem.writableByOthers) { try ScriptLibrary.check(scriptInOpen.path) }

        let linkInOpen = openDir.appending(path: "link-echo").path
        try FileManager.default.createSymbolicLink(atPath: linkInOpen, withDestinationPath: "/bin/echo")
        #expect(throws: ScriptLibrary.FileProblem.writableByOthers) { try ScriptLibrary.check(linkInOpen) }

        let stickyDir = folder.url.appending(path: "sticky-dir", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stickyDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o1777], ofItemAtPath: stickyDir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stickyDir.path) }

        let scriptInSticky = stickyDir.appending(path: "run.sh")
        try "#!/bin/sh\ntrue\n".write(to: scriptInSticky, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptInSticky.path)
        try ScriptLibrary.check(scriptInSticky.path)
    }
}
