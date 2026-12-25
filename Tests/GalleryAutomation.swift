import SwiftUI
import Testing
@testable import MyNotch

/// 갤러리에서 특정 탭 화면을 그대로 끼워 넣기 위한 래퍼.
private final class AutomationTabScreen: NotchModule {
    let id: String
    let title: String
    let symbol: String
    let expandedView: AnyView

    init(_ module: AutomationModule, tab: AutomationView.Tab) {
        id = module.id
        title = module.title
        symbol = module.symbol
        expandedView = AnyView(AutomationView(module: module, tab: tab))
    }

    func start() {}
    func stop() {}
}

@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct AutomationGallery {
    private func makeFixture() throws -> (URL, NoticeCenter, ScriptLibrary, AutomationModule) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "mynotch-auto-gallery-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let notices = NoticeCenter()
        let scripts = ScriptLibrary(directory: dir)
        let fakeSources = AutomationSources(
            observeAppActivation: { _ in {} },
            observeDevice: { _ in {} },
            watchFolder: { _, _ in {} },
            scheduleTimer: { _, _ in {} }
        )
        let module = AutomationModule(
            notices: notices,
            scripts: scripts,
            directory: dir,
            defaults: MemoryDefaults(),
            sources: fakeSources,
            open: { _ in },
            now: { Date(timeIntervalSince1970: 1_799_025_240) },
            calendar: {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
                return cal
            }
        )
        return (dir, notices, scripts, module)
    }

    private func makeScript(_ dir: URL, _ scripts: ScriptLibrary, name: String, filename: String, timeout: Int = 60, confirms: Bool = false) throws -> RegisteredScript {
        let file = dir.appending(path: filename)
        try "#!/bin/sh\necho ok\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        let script = RegisteredScript(name: name, path: file.path, timeout: timeout, confirms: confirms)
        try scripts.register(script)
        return script
    }

    private func saveSettingsPNG(_ module: AutomationModule, name: String) async throws {
        let folder = try #require(galleryFolder)
        let size = CGSize(width: 500, height: 680)
        let view = NSHostingView(rootView: AutomationSettings(module: module).frame(width: size.width, height: size.height))
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appending(path: "\(name).png"))
    }

    @Test func rulesAndStates() async throws {
        let (dir, _, scripts, module) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: dir); module.stop() }
        module.start()

        try await snapshot("automation-rules-empty", [module])

        let backupScript = try makeScript(dir, scripts, name: "문서 폴더 백업", filename: "backup.sh", timeout: 120)
        let cleanupScript = try makeScript(dir, scripts, name: "다운로드 임시 파일 정리 및 오래된 캐시 삭제", filename: "cleanup.sh", timeout: 30, confirms: true)

        let downloads = dir.appending(path: "Downloads", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)

        let rule1 = AutomationRule(
            name: "아침 업무 시작 알림",
            trigger: .schedule(hour: 9, minute: 0, weekdays: [2, 3, 4, 5, 6]),
            action: .notice(text: "오늘 일정과 우선순위를 확인하세요"),
            cooldownSeconds: 60
        )
        let rule2 = AutomationRule(
            name: "PDF 도착 시 백업 스크립트 실행",
            trigger: .folderChanged(path: downloads.path, extensions: ["pdf", "zip"]),
            action: .runScript(scriptID: backupScript.id),
            cooldownSeconds: 300
        )
        let rule3 = AutomationRule(
            name: "임시 파일 일괄 정리 (위험 작업 확인 포함)",
            trigger: .device(.powerConnected),
            action: .runScript(scriptID: cleanupScript.id),
            cooldownSeconds: 600,
            requiresConfirmation: true
        )
        let rule4 = AutomationRule(
            name: "잠자기 해제 후 프로젝트 문서 열기",
            isEnabled: false,
            trigger: .device(.didWake),
            action: .open(OpenTarget(kind: .url, value: "https://example.com/weekly", name: "example.com")),
            cooldownSeconds: 120,
            consecutiveFailures: 3
        )
        module.saveRule(rule1)
        module.saveRule(rule2)
        module.saveRule(rule3)
        module.saveRule(rule4)

        try await snapshot("automation-rules", [module])
        try await snapshot("automation-rules-small", [module], size: .small)

        // 실행 중 상태 + 상단 실행 카운터
        let runDir = FileManager.default.temporaryDirectory.appending(path: "mynotch-auto-run-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: runDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: runDir) }
        let gate = AsyncStream.makeStream(of: Void.self)
        let runModule = AutomationModule(
            notices: NoticeCenter(),
            scripts: scripts,
            directory: runDir,
            defaults: MemoryDefaults(),
            sources: AutomationSources(
                observeAppActivation: { _ in {} },
                observeDevice: { _ in {} },
                watchFolder: { _, _ in {} },
                scheduleTimer: { _, _ in {} }
            ),
            open: { _ in for await _ in gate.stream { break } }
        )
        runModule.start()
        defer { gate.continuation.finish(); runModule.stop() }
        let runningRule = AutomationRule(
            name: "주간 프로젝트 문서 동기화 및 열기",
            trigger: .device(.didWake),
            action: .open(OpenTarget(kind: .url, value: "https://example.com/weekly", name: "example.com")),
            cooldownSeconds: 60
        )
        runModule.saveRule(rule1)
        runModule.saveRule(runningRule)
        runModule.saveRule(rule3)
        runModule.saveRule(rule4)
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            runModule.runNow(runningRule.id)
        }
        try await snapshot("automation-rules-running", [runModule])

        // 확인 대기 배너
        let confirmDir = FileManager.default.temporaryDirectory.appending(path: "mynotch-auto-confirm-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: confirmDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: confirmDir) }
        var deviceTrigger: (@MainActor (DeviceEvent) -> Void)?
        let confirmSources = AutomationSources(
            observeAppActivation: { _ in {} },
            observeDevice: { handler in deviceTrigger = handler; return {} },
            watchFolder: { _, _ in {} },
            scheduleTimer: { _, _ in {} }
        )
        let confirmModule = AutomationModule(
            notices: NoticeCenter(),
            scripts: scripts,
            directory: confirmDir,
            defaults: MemoryDefaults(),
            sources: confirmSources
        )
        confirmModule.start()
        defer { confirmModule.stop() }
        confirmModule.saveRule(rule1)
        confirmModule.saveRule(rule3)
        confirmModule.saveRule(rule4)
        deviceTrigger?(.powerConnected)

        try await snapshot("automation-pending", [confirmModule])
        try await snapshot("automation-pending-small", [confirmModule], size: .small)

        // 전체 자동화 중지 상태
        module.stopAllAutomation()
        try await snapshot("automation-rules-paused", [module])

        // 스크립트 탭 (+ 직접 확인 배너)
        module.isAutomationEnabled = true
        try await snapshot("automation-scripts", [AutomationTabScreen(module, tab: .scripts)])
        module.pendingScript = cleanupScript
        try await snapshot("automation-scripts-small", [AutomationTabScreen(module, tab: .scripts)], size: .small)

        // 기록 탭 (dryRun, success, autoPaused, failed, redacted output, cooldown)
        let logDir = FileManager.default.temporaryDirectory.appending(path: "mynotch-auto-logs-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: logDir) }
        let base = Date(timeIntervalSince1970: 1_799_025_240)
        let seededLogs: [AutomationLog] = [
            AutomationLog(ruleID: rule2.id, ruleName: rule2.name, triggerSummary: "테스트", startedAt: base, endedAt: base, status: .dryRun, detail: "실행 가능 · Downloads 변경 → 실행 · 문서 폴더 백업"),
            AutomationLog(ruleID: rule1.id, ruleName: rule1.name, triggerSummary: "평일 09:00", startedAt: base.addingTimeInterval(-45), endedAt: base.addingTimeInterval(-45), status: .success, detail: "오늘 일정과 우선순위를 확인하세요"),
            AutomationLog(ruleID: rule4.id, ruleName: rule4.name, triggerSummary: "잠자기 해제됨", startedAt: base.addingTimeInterval(-180), endedAt: base.addingTimeInterval(-179), status: .autoPaused, detail: "연속 3회 실패해 자동 중지했습니다 · token=secret-value-123"),
            AutomationLog(ruleID: rule2.id, ruleName: rule2.name, triggerSummary: "변경 · report.pdf", startedAt: base.addingTimeInterval(-420), endedAt: base.addingTimeInterval(-420), status: .skippedCooldown, detail: "쿨다운 214초 남아 건너뛰었습니다"),
            AutomationLog(ruleID: rule3.id, ruleName: rule3.name, triggerSummary: "전원 연결됨", startedAt: base.addingTimeInterval(-900), status: .waitingConfirmation, detail: "사용자 확인을 기다리고 있습니다"),
        ]
        try JSONEncoder().encode(seededLogs).write(to: logDir.appending(path: "automation-logs.json"))
        let logModule = AutomationModule(
            notices: NoticeCenter(),
            scripts: scripts,
            directory: logDir,
            defaults: MemoryDefaults(),
            sources: AutomationSources(
                observeAppActivation: { _ in {} },
                observeDevice: { _ in {} },
                watchFolder: { _, _ in {} },
                scheduleTimer: { _, _ in {} }
            )
        )
        logModule.start()
        defer { logModule.stop() }
        try await snapshot("automation-logs", [AutomationTabScreen(logModule, tab: .logs)])
        try await snapshot("automation-logs-small", [AutomationTabScreen(logModule, tab: .logs)], size: .small)

        // 저장소 오류 배너
        let brokenDir = FileManager.default.temporaryDirectory.appending(path: "mynotch-auto-broken-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: brokenDir.appending(path: "automation.json/inner"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: brokenDir) }
        let brokenModule = AutomationModule(
            notices: NoticeCenter(),
            scripts: ScriptLibrary(directory: brokenDir),
            directory: brokenDir,
            defaults: MemoryDefaults(),
            sources: AutomationSources(
                observeAppActivation: { _ in {} },
                observeDevice: { _ in {} },
                watchFolder: { _, _ in {} },
                scheduleTimer: { _, _ in {} }
            )
        )
        brokenModule.start()
        defer { brokenModule.stop() }
        try await snapshot("automation-problem-small", [brokenModule], size: .small)

        // 설정 화면 PNG
        module.pendingScript = nil
        try await saveSettingsPNG(module, name: "automation-settings")
    }
}
