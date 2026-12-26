import Foundation
import Synchronization
import Testing
@testable import MyNotch

@Suite(.serialized)
struct AutomationTests {
    private final class FakeSources {
        var appHandler: (@MainActor (String) -> Void)?
        var deviceHandler: (@MainActor (DeviceEvent) -> Void)?
        var folderHandlers: [String: @MainActor ([String]) -> Void] = [:]
        var scheduledTimers: [(fireDate: Date, handler: @MainActor () -> Void, cancelled: Bool)] = []

        var appCancelCount = 0
        var deviceCancelCount = 0
        var folderCancelCount = 0
        var timerCancelCount = 0

        var appObserverCount = 0
        var deviceObserverCount = 0
        var folderWatchCount = 0

        func make() -> AutomationSources {
            AutomationSources(
                observeAppActivation: { [weak self] handler in
                    guard let self else { return {} }
                    appObserverCount += 1
                    appHandler = handler
                    return { [weak self] in
                        self?.appCancelCount += 1
                        self?.appHandler = nil
                    }
                },
                observeDevice: { [weak self] handler in
                    guard let self else { return {} }
                    deviceObserverCount += 1
                    deviceHandler = handler
                    return { [weak self] in
                        self?.deviceCancelCount += 1
                        self?.deviceHandler = nil
                    }
                },
                watchFolder: { [weak self] path, handler in
                    guard let self else { return nil }
                    folderWatchCount += 1
                    folderHandlers[path] = handler
                    return { [weak self] in
                        self?.folderCancelCount += 1
                        self?.folderHandlers[path] = nil
                    }
                },
                scheduleTimer: { [weak self] fireDate, handler in
                    guard let self else { return {} }
                    let index = scheduledTimers.count
                    scheduledTimers.append((fireDate, handler, false))
                    return { [weak self] in
                        guard let self, scheduledTimers.indices.contains(index), !scheduledTimers[index].cancelled else { return }
                        scheduledTimers[index].cancelled = true
                        timerCancelCount += 1
                    }
                }
            )
        }
    }

    private struct Fixture {
        let dir: URL
        let defaults: MemoryDefaults
        let notices: NoticeCenter
        let scripts: ScriptLibrary
        let fakeSources: FakeSources
        let calendar: Calendar
        var now: Date
        var uptime: TimeInterval
        var opened: [OpenTarget] = []

        init() throws {
            dir = FileManager.default.temporaryDirectory.appending(path: "mynotch-auto-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defaults = MemoryDefaults()
            notices = NoticeCenter()
            scripts = ScriptLibrary(directory: dir)
            fakeSources = FakeSources()
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
            calendar = cal
            // 2027-01-04 09:00:00 KST (월요일, weekday = 2)
            now = Date(timeIntervalSince1970: 1_799_020_800)
            uptime = 1_000
        }

        func makeScript(_ body: String, name: String = "test.sh", confirms: Bool = false, timeout: Int = 10) throws -> RegisteredScript {
            let file = dir.appending(path: "\(UUID().uuidString)-\(name)")
            try "#!/bin/sh\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            let script = RegisteredScript(name: name, path: file.path, timeout: timeout, confirms: confirms)
            try scripts.register(script)
            return script
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func makeModule(
        _ f: Fixture,
        clock: @escaping () -> Date,
        uptime: @escaping () -> TimeInterval,
        open: @escaping (OpenTarget) async throws -> Void = { _ in }
    ) -> AutomationModule {
        AutomationModule(
            notices: f.notices,
            scripts: f.scripts,
            directory: f.dir,
            defaults: f.defaults,
            sources: f.fakeSources.make(),
            open: open,
            now: clock,
            uptime: uptime,
            calendar: { f.calendar }
        )
    }

    // MARK: 일정 수학 & 4종 트리거

    @Test func scheduleMathComputesNextOccurrences() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        // 2027-01-04 09:00:00 KST (월요일 = 2)
        let base = Date(timeIntervalSince1970: 1_799_020_800)

        let sameDay = ScheduleMath.nextFireDate(hour: 9, minute: 30, weekdays: [], after: base, in: cal)
        #expect(sameDay == base.addingTimeInterval(1800))

        let nextDay = ScheduleMath.nextFireDate(hour: 9, minute: 0, weekdays: [], after: base, in: cal)
        #expect(nextDay == base.addingTimeInterval(86_400))

        // 수요일(4)과 금요일(6) 중 가장 가까운 10:15 -> 2027-01-06 10:15 KST (+2일 +1시간 15분)
        let wednesday = ScheduleMath.nextFireDate(hour: 10, minute: 15, weekdays: [6, 4], after: base, in: cal)
        #expect(wednesday == base.addingTimeInterval(2 * 86_400 + 3600 + 900))

        // 범위 밖 요일만 넣으면 매일로 처리한다.
        let normalized = ScheduleMath.nextFireDate(hour: 9, minute: 0, weekdays: [0, 8], after: base, in: cal)
        #expect(normalized == base.addingTimeInterval(86_400))

        // 23:59 / 00:00 클램프
        let clamped = ScheduleMath.nextFireDate(hour: 99, minute: 99, weekdays: [], after: base, in: cal)
        let parts = clamped.map { cal.dateComponents([.hour, .minute], from: $0) }
        #expect(parts?.hour == 23 && parts?.minute == 59)
    }

    @Test func triggersFireForScheduleAppFolderAndDevice() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let clock = TestClock()
        clock.now = f.now
        let uptimeBox = Mutex<TimeInterval>(1000)

        let watchDir = f.dir.appending(path: "watched", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)

        let module = makeModule(f, clock: { clock.now }, uptime: { uptimeBox.withLock { $0 } })
        module.start()
        defer { module.stop() }

        let scheduleRule = AutomationRule(
            name: "아침 알림",
            trigger: .schedule(hour: 9, minute: 30, weekdays: []),
            action: .notice(text: "일정 시작"),
            cooldownSeconds: 0
        )
        let appRule = AutomationRule(
            name: "Xcode 열림",
            trigger: .appActivated(bundleID: "com.apple.dt.Xcode"),
            action: .notice(text: "코딩 시작"),
            cooldownSeconds: 0
        )
        let folderRule = AutomationRule(
            name: "PDF 감지",
            trigger: .folderChanged(path: watchDir.path, extensions: [".PDF"]),
            action: .notice(text: "PDF 도착"),
            cooldownSeconds: 0
        )
        let deviceRule = AutomationRule(
            name: "전원 연결",
            trigger: .device(.powerConnected),
            action: .notice(text: "충전 시작"),
            cooldownSeconds: 0
        )
        #expect(module.saveRule(scheduleRule))
        #expect(module.saveRule(appRule))
        #expect(module.saveRule(folderRule))
        #expect(module.saveRule(deviceRule))

        // 1) 일정 트리거 발동 + 다음 일정 재등록 (규칙 저장 때마다 기존 타이머는 취소되고 하나만 활성 유지)
        let activeBefore = f.fakeSources.scheduledTimers.filter { !$0.cancelled }
        #expect(activeBefore.count == 1)
        let firstFire = activeBefore[0].fireDate
        #expect(firstFire == f.now.addingTimeInterval(1800))
        activeBefore[0].handler()
        try await waitUntil { module.logs.contains { $0.ruleID == scheduleRule.id && $0.status == .success } }
        let nextTimer = try #require(f.fakeSources.scheduledTimers.last)
        #expect(!nextTimer.cancelled)
        #expect(nextTimer.fireDate == firstFire.addingTimeInterval(86_400))

        // 2) 앱 전환 (불일치 무시, 일치 실행)
        f.fakeSources.appHandler?("com.apple.Safari")
        try await Task.sleep(for: .milliseconds(30))
        #expect(!module.logs.contains { $0.ruleID == appRule.id })
        f.fakeSources.appHandler?("com.apple.dt.Xcode")
        try await waitUntil { module.logs.contains { $0.ruleID == appRule.id && $0.status == .success } }

        // 3) 폴더 변경 (확장자 불일치 무시, pdf 일치 실행)
        f.fakeSources.folderHandlers[watchDir.path]?( ["notes.txt"] )
        try await Task.sleep(for: .milliseconds(30))
        #expect(!module.logs.contains { $0.ruleID == folderRule.id })
        f.fakeSources.folderHandlers[watchDir.path]?( ["report.pdf"] )
        try await waitUntil { module.logs.contains { $0.ruleID == folderRule.id && $0.status == .success } }

        // 4) 기기 이벤트 (다른 이벤트 무시, 일치 실행)
        f.fakeSources.deviceHandler?(.didWake)
        try await Task.sleep(for: .milliseconds(30))
        #expect(!module.logs.contains { $0.ruleID == deviceRule.id })
        f.fakeSources.deviceHandler?(.powerConnected)
        try await waitUntil { module.logs.contains { $0.ruleID == deviceRule.id && $0.status == .success } }
    }

    @Test func liveFolderWatcherDetectsNewMatchingFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "mynotch-watch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var detected: [[String]] = []
        let cancel = AutomationSources.live.watchFolder(dir.path) { files in
            detected.append(files)
        }
        #expect(cancel != nil)
        defer { cancel?() }

        try await Task.sleep(for: .milliseconds(80))
        try "hello".write(to: dir.appending(path: "added.pdf"), atomically: true, encoding: .utf8)
        try await waitUntil { detected.contains { $0.contains("added.pdf") } }
    }

    @Test func liveFolderWatcherFollowsARecreatedFolder() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "mynotch-watch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("old".utf8).write(to: dir.appending(path: "old.pdf"))
        var detected: [String] = []
        let cancel = try #require(AutomationSources.live.watchFolder(dir.path) { detected += $0 })
        defer { cancel() }
        try await Task.sleep(for: .milliseconds(80))
        try FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: dir.appending(path: "first.pdf"))
        try await waitUntil { detected.contains("first.pdf") }
        try Data("new".utf8).write(to: dir.appending(path: "second.pdf"))
        try await waitUntil { detected.contains("second.pdf") }
    }

    /// 상위 폴더만 옮기면 감시하던 폴더에는 이벤트가 오지 않는다.
    @Test func folderWatcherNoticesAReplacedParentFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "mynotch-watch-\(UUID().uuidString)", directoryHint: .isDirectory)
        let parent = root.appending(path: "parent", directoryHint: .isDirectory)
        let dir = parent.appending(path: "watched", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var detected: [String] = []
        let watch = FolderWatch(path: dir.path, checkInterval: .milliseconds(100)) { detected += $0 }
        watch.start()
        defer { watch.cancel() }
        try await Task.sleep(for: .milliseconds(80))
        try FileManager.default.moveItem(at: parent, to: root.appending(path: "moved"))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: dir.appending(path: "first.pdf"))
        try await waitUntil { detected.contains("first.pdf") }
    }

    @Test func timeZoneChangeReschedules() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let module = makeModule(f, clock: { f.now }, uptime: { f.uptime })
        module.start()
        #expect(module.saveRule(AutomationRule(name: "매일", trigger: .schedule(hour: 10, minute: 0, weekdays: []), action: .notice(text: "a"))))
        let count = f.fakeSources.scheduledTimers.count
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        #expect(f.fakeSources.scheduledTimers.count == count + 1)
        #expect(f.fakeSources.scheduledTimers.filter { !$0.cancelled }.count == 1)
        module.stop()
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        #expect(f.fakeSources.scheduledTimers.count == count + 1)
    }

    /// 같은 스크립트가 이미 돌고 있는 것은 규칙의 실패가 아니다.
    @Test func scriptAlreadyRunningElsewhereIsNotAFailure() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let module = makeModule(f, clock: { f.now }, uptime: { f.uptime })
        module.start()
        defer { module.stop() }
        let script = try f.makeScript("sleep 5")
        let rule = AutomationRule(name: "겹침", trigger: .device(.didWake), action: .runScript(scriptID: script.id), cooldownSeconds: 0)
        #expect(module.saveRule(rule))
        let first = Task { try? await f.scripts.run(script.id, source: "실행기", confirmed: true) }
        defer { first.cancel() }
        try await waitUntil { f.scripts.isRunning(script.id) }
        for step in 1...3 {
            f.fakeSources.deviceHandler?(.didWake)
            try await waitUntil { module.logs.count { $0.ruleID == rule.id && $0.status == .skippedDuplicate } == step }
        }
        #expect(module.rules.first { $0.id == rule.id }?.isEnabled == true)
    }

    // MARK: 쿨다운 & 중복 방지

    @Test func cooldownSkipsWithinWindowAndAllowsAfter() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        var now = f.now
        var uptime: TimeInterval = 500
        let module = makeModule(f, clock: { now }, uptime: { uptime })
        module.start()
        defer { module.stop() }

        let rule = AutomationRule(
            name: "쿨다운 테스트",
            trigger: .device(.screenUnlocked),
            action: .notice(text: "열림"),
            cooldownSeconds: 60
        )
        module.saveRule(rule)

        f.fakeSources.deviceHandler?(.screenUnlocked)
        try await waitUntil { module.logs.count { $0.status == .success } == 1 }

        // 20초 뒤 -> 건너뛰고 로그 기록
        uptime = 520
        now = now.addingTimeInterval(20)
        f.fakeSources.deviceHandler?(.screenUnlocked)
        try await Task.sleep(for: .milliseconds(20))
        #expect(module.logs.count { $0.status == .success } == 1)
        #expect(module.logs.count { $0.status == .skippedCooldown } == 1)

        // 65초 뒤 -> 다시 실행
        uptime = 565
        now = now.addingTimeInterval(45)
        f.fakeSources.deviceHandler?(.screenUnlocked)
        try await waitUntil { module.logs.count { $0.status == .success } == 2 }
    }

    @Test func duplicateRunIsSkippedWhileFirstIsActive() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let gate = AsyncStream.makeStream(of: Void.self)
        var openCount = 0
        let module = makeModule(f, clock: { f.now }, uptime: { f.uptime }) { _ in
            openCount += 1
            for await _ in gate.stream { break }
        }
        module.start()
        defer { module.stop() }

        let target = OpenTarget(kind: .url, value: "https://example.com", name: "Example")
        let rule = AutomationRule(
            name: "느린 열기",
            trigger: .device(.didWake),
            action: .open(target),
            cooldownSeconds: 0
        )
        module.saveRule(rule)

        f.fakeSources.deviceHandler?(.didWake)
        try await waitUntil { module.runningRules.contains(rule.id) }

        f.fakeSources.deviceHandler?(.didWake)
        try await Task.sleep(for: .milliseconds(30))
        #expect(openCount == 1)
        #expect(module.logs.contains { $0.status == .skippedDuplicate })

        gate.continuation.yield()
        try await waitUntil { module.runningRules.isEmpty }
        #expect(module.logs.contains { $0.status == .success })
    }

    // MARK: Dry-run

    @Test func dryRunValidatesWithoutSideEffects() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        var openCalled = false
        let module = makeModule(f, clock: { f.now }, uptime: { f.uptime }) { _ in
            openCalled = true
        }
        module.start()
        defer { module.stop() }

        let mark = f.dir.appending(path: "ran")
        let validScript = try f.makeScript("touch '\(mark.path)'", name: "valid.sh", confirms: true)

        // 유효한 스크립트 (확인 경고 포함, 실행되지 않음)
        let okRule = AutomationRule(
            name: "점검 가능",
            trigger: .device(.volumeMounted),
            action: .runScript(scriptID: validScript.id),
            requiresConfirmation: true
        )
        let okResult = module.dryRun(okRule)
        #expect(okResult.isReady)
        #expect(!okResult.warnings.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: mark.path))
        #expect(f.notices.current == nil)
        #expect(!openCalled)

        // 실행 권한 없는 스크립트
        let badPath = f.dir.appending(path: "noexec.sh")
        try "#!/bin/sh\necho hi\n".write(to: badPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: badPath.path)
        let missingScriptRule = AutomationRule(
            name: "없는 스크립트",
            trigger: .device(.didWake),
            action: .runScript(scriptID: UUID())
        )
        let missingScriptResult = module.dryRun(missingScriptRule)
        #expect(!missingScriptResult.isReady)

        // 없는 폴더 / 위험한 URL / 빈 알림
        let badFolder = module.dryRun(AutomationRule(
            name: "없는 폴더",
            trigger: .folderChanged(path: f.dir.appending(path: "missing").path, extensions: []),
            action: .notice(text: "hi")
        ))
        #expect(!badFolder.isReady)

        let badURL = module.dryRun(AutomationRule(
            name: "나쁜 주소",
            trigger: .device(.didWake),
            action: .open(OpenTarget(kind: .url, value: "file:///etc/passwd", name: "passwd"))
        ))
        #expect(!badURL.isReady)

        let emptyNotice = module.dryRun(AutomationRule(
            name: "빈 알림",
            trigger: .device(.didWake),
            action: .notice(text: "   ")
        ))
        #expect(!emptyNotice.isReady)
        #expect(module.logs.count { $0.status == .dryRun } == 5)
    }

    // MARK: 확인 게이트

    @Test func confirmationGateBlocksUntilApprovedOrDismissed() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let module = makeModule(f, clock: { f.now }, uptime: { f.uptime })
        module.start()
        defer { module.stop() }

        let mark = f.dir.appending(path: "confirmed-ran")
        let riskyScript = try f.makeScript("touch '\(mark.path)'", name: "risky.sh", confirms: true)

        // 1) 규칙 자체 확인 필요
        let ruleConfirm = AutomationRule(
            name: "확인 규칙",
            trigger: .device(.powerConnected),
            action: .notice(text: "실행됨"),
            cooldownSeconds: 0,
            requiresConfirmation: true
        )
        // 2) 스크립트 confirms == true (규칙의 requiresConfirmation이 false여도 차단)
        let scriptConfirm = AutomationRule(
            name: "위험 스크립트 규칙",
            trigger: .device(.powerDisconnected),
            action: .runScript(scriptID: riskyScript.id),
            cooldownSeconds: 0,
            requiresConfirmation: false
        )
        module.saveRule(ruleConfirm)
        module.saveRule(scriptConfirm)

        f.fakeSources.deviceHandler?(.powerConnected)
        #expect(module.pending.count == 1)
        #expect(f.notices.current?.id == "automation.confirm")
        #expect(module.logs.contains { $0.ruleID == ruleConfirm.id && $0.status == .waitingConfirmation })

        // 거절 시 실행되지 않고 취소 기록
        let firstPendingID = try #require(module.pending.first?.id)
        module.dismissPending(firstPendingID)
        #expect(module.pending.isEmpty)
        #expect(module.logs.contains { $0.ruleID == ruleConfirm.id && $0.status == .cancelled })
        #expect(!module.logs.contains { $0.ruleID == ruleConfirm.id && $0.status == .success })

        // 스크립트 확인 대기 -> 파일 아직 없음 -> 승인 후 실행
        f.fakeSources.deviceHandler?(.powerDisconnected)
        #expect(module.pending.count == 1)
        #expect(!FileManager.default.fileExists(atPath: mark.path))
        let scriptPendingID = try #require(module.pending.first?.id)
        module.approvePending(scriptPendingID)
        try await waitUntil { module.logs.contains { $0.ruleID == scriptConfirm.id && $0.status == .success } }
        #expect(FileManager.default.fileExists(atPath: mark.path))
    }

    // MARK: 킬 스위치

    @Test func killSwitchStopsWatchersCancelsRunsAndIgnoresTriggers() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let module = makeModule(f, clock: { f.now }, uptime: { f.uptime })
        module.start()
        defer { module.stop() }

        let slowScript = try f.makeScript("sleep 30", name: "slow.sh", timeout: 30)
        let runningRule = AutomationRule(
            name: "긴 작업",
            trigger: .device(.didWake),
            action: .runScript(scriptID: slowScript.id),
            cooldownSeconds: 0
        )
        let pendingRule = AutomationRule(
            name: "대기 작업",
            trigger: .device(.powerConnected),
            action: .notice(text: "안 뜸"),
            cooldownSeconds: 0,
            requiresConfirmation: true
        )
        module.saveRule(runningRule)
        module.saveRule(pendingRule)

        f.fakeSources.deviceHandler?(.powerConnected)
        #expect(module.pending.count == 1)
        f.fakeSources.deviceHandler?(.didWake)
        try await waitUntil { module.runningRules.contains(runningRule.id) }

        let cancelsBefore = f.fakeSources.deviceCancelCount
        module.stopAllAutomation()
        #expect(!module.isAutomationEnabled)
        #expect(f.defaults.bool(forKey: "automation.enabled") == false)
        #expect(module.pending.isEmpty)
        #expect(f.fakeSources.deviceCancelCount > cancelsBefore)

        try await waitUntil { module.runningRules.isEmpty && !f.scripts.isRunning(slowScript.id) }

        // 중지 중에는 트리거가 완전히 무시된다.
        let countBefore = module.logs.count
        module.runNow(pendingRule.id)
        f.fakeSources.deviceHandler?(.didWake)
        try await Task.sleep(for: .milliseconds(30))
        #expect(module.logs.count == countBefore)
        #expect(module.pending.isEmpty)
    }

    // MARK: 오류 복구 (연속 3회 실패 시 자동 중지)

    @Test func threeConsecutiveFailuresAutoPauseRuleAndReenableResets() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let module = makeModule(f, clock: { f.now }, uptime: { f.uptime })
        module.start()
        defer { module.stop() }

        let failingScript = try f.makeScript("echo 'token=supersecret123' >&2; exit 2", name: "fail.sh")
        let rule = AutomationRule(
            name: "실패 규칙",
            trigger: .device(.screenUnlocked),
            action: .runScript(scriptID: failingScript.id),
            cooldownSeconds: 0
        )
        module.saveRule(rule)

        for attempt in 1...3 {
            f.fakeSources.deviceHandler?(.screenUnlocked)
            try await waitUntil { module.runningRules.isEmpty && module.logs.count { $0.status == .failed || $0.status == .autoPaused } >= attempt }
        }

        let paused = try #require(module.rules.first { $0.id == rule.id })
        #expect(!paused.isEnabled)
        #expect(paused.isAutoPaused)
        #expect(paused.consecutiveFailures == 3)
        #expect(module.logs.contains { $0.status == .autoPaused })
        #expect(f.notices.current?.id == "automation.paused")

        // 비밀 값이 기록에서 가려졌는지 확인
        let savedLog = try String(contentsOf: f.dir.appending(path: "automation-logs.json"), encoding: .utf8)
        #expect(!savedLog.contains("supersecret123"))

        // 다시 켜면 실패 횟수가 0으로 초기화된다.
        module.setRuleEnabled(rule.id, true)
        let reenabled = try #require(module.rules.first { $0.id == rule.id })
        #expect(reenabled.isEnabled && reenabled.consecutiveFailures == 0)
    }

    // MARK: 저장소 보호 (unreadable / corrupt)

    @Test func protectsUnreadableAndCorruptRuleAndLogStores() async throws {
        let f = try Fixture()
        defer { f.cleanup() }

        // 1) 손상된 automation.json & automation-logs.json은 백업 후 경고 표시
        try "{broken".write(to: f.dir.appending(path: "automation.json"), atomically: true, encoding: .utf8)
        try "[broken".write(to: f.dir.appending(path: "automation-logs.json"), atomically: true, encoding: .utf8)
        let corruptModule = makeModule(f, clock: { f.now }, uptime: { f.uptime })
        corruptModule.start()
        defer { corruptModule.stop() }
        #expect(corruptModule.problem?.contains("손상") == true)
        let contents = try FileManager.default.contentsOfDirectory(atPath: f.dir.path)
        #expect(contents.contains { $0.hasPrefix("automation.corrupt-") })
        #expect(contents.contains { $0.hasPrefix("automation-logs.corrupt-") })

        // 2) 읽을 수 없는(디렉터리로 막힌) 파일은 덮어쓰지 않고 보호 경고 표시
        let lockedDir = f.dir.appending(path: "locked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: lockedDir.appending(path: "automation.json/inner"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: lockedDir.appending(path: "automation-logs.json/inner"), withIntermediateDirectories: true)
        let lockedSources = FakeSources()
        let lockedModule = AutomationModule(
            notices: NoticeCenter(),
            scripts: ScriptLibrary(directory: lockedDir),
            directory: lockedDir,
            defaults: MemoryDefaults(),
            sources: lockedSources.make()
        )
        lockedModule.start()
        defer { lockedModule.stop() }
        #expect(lockedModule.problem?.contains("보호") == true)
        #expect(!lockedModule.saveRule(AutomationRule(
            name: "저장 실패해야 함",
            trigger: .device(.didWake),
            action: .notice(text: "x")
        )))
        #expect(lockedModule.rules.isEmpty)
        #expect(FileManager.default.fileExists(atPath: lockedDir.appending(path: "automation.json/inner").path))
    }

    // MARK: start/stop 감시 정리

    @Test func startAndStopTearDownWatchersCleanly() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let module = makeModule(f, clock: { f.now }, uptime: { f.uptime })
        module.start()
        module.saveRule(AutomationRule(
            name: "앱",
            trigger: .appActivated(bundleID: "com.apple.Finder"),
            action: .notice(text: "Finder"),
            cooldownSeconds: 0
        ))
        module.saveRule(AutomationRule(
            name: "기기",
            trigger: .device(.volumeMounted),
            action: .notice(text: "Mount"),
            cooldownSeconds: 0
        ))
        module.saveRule(AutomationRule(
            name: "일정",
            trigger: .schedule(hour: 12, minute: 0, weekdays: []),
            action: .notice(text: "Noon"),
            cooldownSeconds: 0
        ))

        let appBefore = f.fakeSources.appCancelCount
        let deviceBefore = f.fakeSources.deviceCancelCount
        let timerBefore = f.fakeSources.timerCancelCount

        module.stop()
        #expect(f.fakeSources.appCancelCount == appBefore + 1)
        #expect(f.fakeSources.deviceCancelCount == deviceBefore + 1)
        #expect(f.fakeSources.timerCancelCount == timerBefore + 1)

        // 다시 start() 해도 중복 없이 감시가 연결된다.
        let appObsBefore = f.fakeSources.appObserverCount
        module.start()
        #expect(f.fakeSources.appObserverCount == appObsBefore + 1)
        module.stop()
    }

    @Test func scheduleRescheduleReplacesPreviousTimerWithoutRetainingOldOnes() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        var now = f.now
        let module = makeModule(f, clock: { now }, uptime: { f.uptime })
        module.start()

        let rule = AutomationRule(
            name: "매일 일정",
            trigger: .schedule(hour: 10, minute: 0, weekdays: []),
            action: .notice(text: "Check"),
            cooldownSeconds: 0
        )
        #expect(module.saveRule(rule))
        #expect(f.fakeSources.scheduledTimers.count == 1)

        // 세 번 연속 발동 시 이전 타이머는 취소·교체되고 마지막 하나만 활성 상태다.
        for step in 1...3 {
            let index = f.fakeSources.scheduledTimers.count - 1
            let current = f.fakeSources.scheduledTimers[index]
            now = current.fireDate
            current.handler()
            try await waitUntil { module.logs.count { $0.ruleID == rule.id && $0.status == .success } == step }
            #expect(f.fakeSources.scheduledTimers[index].cancelled)
            let active = f.fakeSources.scheduledTimers.filter { !$0.cancelled }
            #expect(active.count == 1)
        }

        let cancelsBeforeStop = f.fakeSources.timerCancelCount
        module.stop()
        #expect(f.fakeSources.timerCancelCount == cancelsBeforeStop + 1)
        #expect(f.fakeSources.scheduledTimers.allSatisfy { $0.cancelled })
    }

    @Test func editingEnabledRuleActionClearsStalePendingConfirmation() throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let module = makeModule(f, clock: { f.now }, uptime: { f.uptime })
        module.start()
        defer { module.stop() }

        var rule = AutomationRule(
            name: "확인 규칙",
            trigger: .device(.didWake),
            action: .notice(text: "Original"),
            cooldownSeconds: 0,
            requiresConfirmation: true
        )
        #expect(module.saveRule(rule))
        f.fakeSources.deviceHandler?(.didWake)
        #expect(module.pending.count == 1)

        rule.action = .notice(text: "Changed")
        #expect(module.saveRule(rule))
        #expect(module.pending.isEmpty)
    }

    @Test func liveFolderWatcherRejectsRegularFile() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "mynotch-not-dir-\(UUID().uuidString)")
        try Data("hello".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(AutomationSources.live.watchFolder(file.path, { _ in }) == nil)
    }
}
