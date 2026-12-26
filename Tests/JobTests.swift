import Darwin
import Foundation
import Testing
@testable import MyNotch

/// 알림함은 언제나 임시 폴더다.
struct JobInboxTests {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    var data: URL { home.appending(path: "Library/Application Support/MyNotch", directoryHint: .isDirectory) }
    var folder: URL { data.appending(path: "inbox", directoryHint: .isDirectory) }
    var inbox: JobInbox { JobInbox(folder: folder) }

    func write(_ text: String, _ name: String) throws { try Data(text.utf8).write(to: folder.appending(path: name)) }
    func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    /// 앱에 들어 있는 스크립트를 실행한다. 사용자의 언어 설정이 없는 훅과 같은 환경이다.
    func script(_ arguments: String..., input: String = "") throws -> (status: Int32, output: String) {
        let process = Process(), output = Pipe(), stdin = Pipe()
        process.executableURL = try #require(Bundle.main.url(forResource: "mynotch-notify", withExtension: nil))
        process.arguments = arguments
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        (process.standardOutput, process.standardError, process.standardInput) = (output, FileHandle.nullDevice, stdin)
        try process.run()
        try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    @Test func scriptAndInboxAgreeOnTheFormat() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(try script("제목").status == 0 && !FileManager.default.fileExists(atPath: folder.path), "앱을 쓴 적이 없으면 아무것도 만들지 않는다")
        #expect(inbox.prepare())
        #expect(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)

        #expect(try script("따옴표 \" 역\\슬래시\n줄\t탭 100% \u{1}끝\\", "failure", "a\\nb").status == 0)
        var reports = await inbox.drain().reports
        #expect(reports.map(\.title) == ["따옴표 \" 역\\슬래시 줄 탭 100% 끝\\"] && reports[0].status == .failure && reports[0].detail == "a\\nb")
        #expect(try names().isEmpty)

        #expect(try script(String(repeating: "가", count: 5000)).status == 0)
        reports = await inbox.drain().reports
        #expect(reports.map(\.title) == [String(repeating: "가", count: 80)])

        // 오류는 끝에 있으므로 긴 글은 뒤를 남긴다.
        #expect(try script("긴 기록", "failure", String(repeating: "가", count: 5000) + "마지막 오류").status == 0)
        #expect(await inbox.drain().reports.first?.detail.hasSuffix("마지막 오류") == true)

        #expect(try script("a", "bogus").status == 2 && script("run").status == 2 && script().status == 2)
        #expect(try names().isEmpty)
    }

    @Test func scriptRunsTheCommandAsIsAndHidesItsArguments() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(inbox.prepare())
        let result = try script("run", "/bin/sh", "-c", "cat; echo \"$1\"; exit 7", "x", "--token=hunter2 'a  b'", input: "입력\n")
        #expect(result.status == 7 && result.output == "입력\n--token=hunter2 'a  b'\n")
        let file = try #require(try names().first)
        #expect(try !String(contentsOf: folder.appending(path: file), encoding: .utf8).contains("hunter2"))
        let reports = await inbox.drain().reports
        #expect(reports.map(\.headline) == ["sh 실패"] && reports[0].detail == "exit 7")

        #expect(try script("run", "/usr/bin/true").status == 0)
        #expect(await inbox.drain().reports.map(\.headline) == ["true 완료"])
        // 스크립트 안의 함수나 내장 명령이 대신 실행되지 않는다.
        #expect(try script("run", "notify").status == 127)
    }

    @Test func touchesOnlyFilesThatFollowTheConvention() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(inbox.prepare())
        let secret = home.appending(path: "secret.json")
        try Data(#"{"title":"훔친 파일"}"#.utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "link.json"), withDestinationURL: secret)
        try FileManager.default.createDirectory(at: folder.appending(path: "folder.json"), withIntermediateDirectories: true)
        #expect(mkfifo(folder.appending(path: "pipe.json").path, 0o600) == 0)
        try write(#"{"title":"쓰는 중"}"#, ".partial.json")
        try write(#"{"title":"다른 형식"}"#, "note.txt")
        try write(#"{"title":"\#(String(repeating: "x", count: JobInbox.maxBytes))"}"#, "big.json")
        let kept = try names()
        try write("not json", "broken.json")
        try write(#"{"title":" \n "}"#, "blank.json")
        try write(#"{"title":"좋음","status":"unknown","seconds":-5}"#, "good.json")
        let batch = await inbox.drain()
        #expect(batch.reports.map(\.title) == ["좋음"] && batch.reports[0].status == .info && batch.reports[0].seconds == nil && !batch.hasMore)
        #expect(try names() == kept, "읽은 파일만 지운다")
        #expect(FileManager.default.fileExists(atPath: secret.path))
    }

    @Test func refusesALinkedInbox() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let other = home.appending(path: "other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try Data(#"{"title":"x"}"#.utf8).write(to: other.appending(path: "a.json"))
        try FileManager.default.createSymbolicLink(at: URL(filePath: folder.path), withDestinationURL: other)
        #expect(!inbox.prepare())
        #expect(await inbox.drain().reports.isEmpty)
        #expect(FileManager.default.fileExists(atPath: other.appending(path: "a.json").path))
    }

    @Test func limitsAndCleansWhatItShows() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(inbox.prepare())
        for index in 0..<5 { try write(#"{"title":"\#(index)"}"#, "\(index).json") }
        let first = await inbox.drain(limit: 3), second = await inbox.drain(limit: 3)
        #expect(first.reports.map(\.title) == ["0", "1", "2"] && first.hasMore)
        #expect(second.reports.map(\.title) == ["3", "4"] && !second.hasMore)

        let report = try #require(JobReport(
            title: "deploy\u{202E}\u{7} --token=abcdef123456", status: .info, detail: String(repeating: "가", count: 9000) + " password: hunter2", seconds: 3725))
        #expect(!report.title.contains("abcdef") && !report.title.unicodeScalars.contains("\u{202E}") && report.title.hasPrefix("deploy --token="))
        #expect(!report.detail.contains("hunter2") && report.detail.count <= 301)
        #expect(JobReport(title: "\n\u{200E}", status: .info) == nil)
        #expect(JobReport(title: "👨‍👩‍👧 가족", status: .info)?.title == "👨‍👩‍👧 가족")
    }
}

struct JobModuleTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    func drop(_ title: String, _ status: String = "success") throws {
        let inbox = folder.appending(path: "inbox"), temporary = inbox.appending(path: ".\(UUID().uuidString)")
        try Data(#"{"title":"\#(title)","status":"\#(status)"}"#.utf8).write(to: temporary)
        try FileManager.default.moveItem(at: temporary, to: inbox.appending(path: "\(UUID().uuidString).json"))
    }

    @Test func summarizesWhatPiledUpThenAnnouncesEach() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appending(path: "inbox"), withIntermediateDirectories: true)
        for index in 0..<60 { try drop("작업 \(index)", index == 0 ? "failure" : "success") }
        var system = DeveloperSystem.fake
        system.watchFolder = AutomationSources.live.watchFolder
        let notices = NoticeCenter(), notifications = FakeNotifications()
        let module = DeveloperModule(notices: notices, directory: folder, defaults: MemoryDefaults(), system: system, notifications: notifications.client)
        module.start()
        try await waitUntil { notices.current?.text == "꺼진 동안 작업 60개 끝남" }
        #expect(notices.current?.priority == .alert && notices.current?.symbol == "xmark.circle.fill")
        #expect(module.jobs.count == DeveloperModule.maxJobs)
        #expect(notifications.asked == 0 && notifications.sent.isEmpty, "macOS 알림은 켜야 보낸다")

        module.setSendsNotifications(true)
        try await waitUntil { module.sendsNotifications }
        try drop("새 작업", "failure")
        try await waitUntil { notices.current?.text == "새 작업 실패" && !notifications.sent.isEmpty }
        #expect(module.jobs.contains { $0.title == "새 작업" })
        module.stop()

        // 다시 켜도 남아 있고, 멈춘 뒤에는 읽지 않는다.
        try drop("꺼진 뒤")
        let again = DeveloperModule(directory: folder, defaults: MemoryDefaults(), system: .fake)
        #expect(again.jobs.isEmpty)
        again.start()
        #expect(again.jobs.count == DeveloperModule.maxJobs)
        try await waitUntil { again.jobs.contains { $0.title == "꺼진 뒤" } }
        again.clearJobs()
        #expect(again.jobs.isEmpty)
        again.stop()
    }

    @Test func staysOffWhenNotificationsAreRefused() async throws {
        let notifications = FakeNotifications()
        notifications.allowed = false
        let module = DeveloperModule(directory: folder, defaults: MemoryDefaults(), system: .fake, notifications: notifications.client)
        module.setSendsNotifications(true)
        try await waitUntil { module.isNotificationDenied }
        #expect(!module.sendsNotifications && notifications.asked == 1)
    }

    @Test func tellsWhenARealProcessEnds() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let child = Process()
        child.executableURL = URL(filePath: "/bin/sleep")
        child.arguments = ["60"]
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let pid = child.processIdentifier
        var system = DeveloperSystem()
        system.watchFolder = { _, _ in {} }
        let notices = NoticeCenter()
        let module = DeveloperModule(notices: notices, directory: folder, defaults: MemoryDefaults(), system: system)
        #expect(await RunningProcess.mine().contains { $0.pid == pid && $0.name == "sleep" })
        #expect(module.watch(pid: " \(pid) ") && module.watch(pid: "\(pid)") && module.watched.map(\.name) == ["sleep"])
        child.terminate()
        try await waitUntil { module.watched.isEmpty }
        #expect(notices.current?.text == "sleep 끝남" && module.jobs.map(\.detail) == ["PID \(pid)"] && module.jobs[0].status == .info)
        child.waitUntilExit()
        #expect(!module.watch(pid: "\(pid)") && module.message?.contains("실행 중이 아닙니다") == true)
        #expect(!module.watch(pid: "1") && !module.watch(pid: "-1") && !module.watch(pid: "abc") && !module.watch(pid: "\(getpid())"))
        module.stop()
    }

    /// 등록하는 사이에 끝난 프로세스도 놓치지 않는다.
    @Test func noticesAProcessThatEndedWhileRegistering() async throws {
        let gone = ProcessIdentity(pid: getpid(), uid: getuid(), startedAt: 1)
        var ended = 0
        let stop = RunningProcess.watchExit(of: gone) { ended += 1 }
        try await waitUntil { ended == 1 }
        stop()
    }

    @Test func checksIdentityAndLimitsTheNumber() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var startedAt: UInt64 = 1, exits: [@MainActor @Sendable () -> Void] = [], cancelled = 0
        var system = DeveloperSystem.fake
        system.identity = { $0 == 77 ? nil : ProcessIdentity(pid: $0, uid: getuid(), startedAt: startedAt) }
        system.watchExit = { _, onExit in exits.append(onExit); return { cancelled += 1 } }
        let module = DeveloperModule(directory: folder, defaults: MemoryDefaults(), system: system)
        #expect(!module.watch(pid: "77") && module.message?.contains("다른 사용자") == true)
        let old = RunningProcess(identity: .init(pid: 500, uid: getuid(), startedAt: 9), name: "old")
        #expect(!module.watch(old) && module.message?.contains("이미 끝났습니다") == true && exits.isEmpty, "PID를 물려받은 다른 프로세스는 보지 않는다")
        for pid in 1000..<1010 { #expect(module.watch(pid: "\(pid)")) }
        #expect(!module.watch(pid: "2000") && module.watched.count == 10)

        exits[0]()
        exits[0]()
        #expect(module.watched.count == 9 && module.jobs.count == 1 && cancelled == 1)
        module.stopWatching(module.watched[0])
        exits[1]()
        #expect(module.jobs.count == 1 && cancelled == 2, "그만둔 것은 알리지 않는다")
        startedAt = 2
        module.stop()
        #expect(cancelled == 10 && module.watched.isEmpty)
    }
}
