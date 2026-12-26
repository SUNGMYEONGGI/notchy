import AppKit
import Testing
@testable import MyNotch

struct FolderTidyTests {
    let folder: TemporaryFolder
    let data: TemporaryFolder
    let tidy: FolderTidy
    /// 방금 만든 테스트 파일이 5분 제한에 걸리지 않는 시각.
    let later = Date().addingTimeInterval(3_600)

    init() throws {
        folder = try TemporaryFolder()
        data = try TemporaryFolder()
        tidy = FolderTidy(directory: data.url, downloads: folder.url, now: { [later] in later })
    }

    private func relaunched() -> FolderTidy {
        FolderTidy(directory: data.url, downloads: folder.url, now: { [later] in later })
    }

    private func preview(_ tidy: FolderTidy) async throws {
        tidy.stop()
        tidy.refresh()
        try await waitUntil { tidy.plan != nil }
    }

    private func text(_ path: String) -> String? { try? String(contentsOf: folder.url.appending(path: path), encoding: .utf8) }

    @Test(arguments: [
        ("PNG", TidyCategory.images), ("heic", .images), ("svg", .images), ("mp4", .videos), ("mov", .videos),
        ("mp3", .music), ("m4a", .music), ("pdf", .documents), ("docx", .documents), ("xlsx", .documents), ("pptx", .documents),
        ("hwp", .documents), ("hwpx", .documents), ("txt", .documents), ("md", .documents), ("csv", .documents),
        ("zip", .archives), ("gz", .archives), ("7z", .archives), ("dmg", .installers), ("pkg", .installers),
        ("swift", .code), ("py", .code), ("json", .code), ("sh", .code), ("ts", nil), ("", nil), ("모르는확장자", nil),
    ] as [(String, TidyCategory?)])
    func classification(ext: String, expected: TidyCategory?) {
        #expect(TidyCategory(fileExtension: ext) == expected)
    }

    @Test func scanLeavesEverythingButSettledTopLevelFiles() async throws {
        try folder.file("사진.png")
        try folder.file(".숨김.png")
        try folder.file("받는 중.zip.crdownload")
        try folder.file("자리만.zip", "")
        try folder.file("나뉜.zip")
        try folder.file("나뉜.zip.part")
        try folder.file("폴더.pdf/안.pdf")
        try folder.file("이미지/전에 옮긴 것.png")
        try folder.file("모름.모르는확장자")
        try FileManager.default.createSymbolicLink(at: folder.url.appending(path: "링크.png"), withDestinationURL: folder.url.appending(path: "사진.png"))
        let plan = try await FolderTidy.scan(folder.url, minDays: 0, now: later)
        #expect(plan.files.map(\.name) == ["사진.png"])
        #expect(plan.recent.isEmpty)

        // 만든 지 5분이 안 됐거나 고른 기간이 지나지 않은 파일은 뺀다.
        let fresh = try await FolderTidy.scan(folder.url, minDays: 0, now: .now)
        #expect(fresh.files.isEmpty && fresh.recent == [.images])
        #expect(try await FolderTidy.scan(folder.url, minDays: 1, now: later).files.isEmpty)
        #expect(try await FolderTidy.scan(folder.url, minDays: 1, now: later.addingTimeInterval(86_400)).files.count == 1)
    }

    @Test func movesWithoutOverwritingAndUndoesAfterRelaunch() async throws {
        try folder.file("사진.png", "새것")
        try folder.file("이미지/사진.png", "먼저")
        try folder.file("이미지/사진 2.png", "둘째")
        try folder.file("글.pdf", "글")
        try folder.file("음악.mp3", "음악")
        tidy.toggle(.music)
        try await preview(tidy)
        #expect(folder.names == ["글.pdf", "사진.png", "음악.mp3", "이미지"].sorted(), "미리보기는 아무것도 옮기지 않아야 함")

        await tidy.move()
        #expect(tidy.message == "2개 옮김")
        #expect(folder.names == ["문서", "음악.mp3", "이미지"].sorted())
        #expect(text("이미지/사진.png") == "먼저" && text("이미지/사진 2.png") == "둘째" && text("이미지/사진 3.png") == "새것")
        #expect(text("문서/글.pdf") == "글")

        // 되돌릴 자리에 새 파일이 생겼으면 덮어쓰지 않고, 치운 뒤 다시 되돌릴 수 있다.
        let blocker = try folder.file("글.pdf", "다른 글")
        let next = relaunched()
        await next.undo()
        #expect(text("사진.png") == "새것" && text("글.pdf") == "다른 글" && text("문서/글.pdf") == "글")
        #expect(next.settings.last?.entries.map(\.name) == ["글.pdf"])
        try FileManager.default.removeItem(at: blocker)
        await next.undo()
        #expect(text("글.pdf") == "글")
        #expect(next.settings.last == nil && next.settings.skipped == [.music])

        // 사용자가 되돌린 파일을 자동화가 다시 옮기지 않는다. 화면에서는 다시 옮길 수 있다.
        #expect(try await next.plan(folder.url.path).files.isEmpty)
        try await preview(next)
        #expect(next.files.count == 2)
    }

    /// 문서 앱은 새 파일로 바꿔 저장하므로 inode, 크기, 시각이 모두 달라진다.
    @Test func undoKeepsTheRecordOfAFileEditedAfterMoving() async throws {
        try folder.file("글.pdf", "글")
        try await preview(tidy)
        await tidy.move()
        let edited = try folder.file("임시", "고친 글")
        _ = try FileManager.default.replaceItemAt(folder.url.appending(path: "문서/글.pdf"), withItemAt: edited)
        await tidy.undo()
        #expect(text("문서/글.pdf") == "고친 글")
        #expect(tidy.settings.last?.entries.map(\.name) == ["글.pdf"])
    }

    @Test func skipsFilesChangedAfterPreview() async throws {
        let changed = try folder.file("바뀜.pdf"), gone = try folder.file("사라짐.pdf")
        try folder.file("그대로.pdf")
        try await preview(tidy)
        try Data("더 긴 내용으로 바꿈".utf8).write(to: changed)
        try FileManager.default.removeItem(at: gone)
        await tidy.move()
        #expect(tidy.message == "1개 옮김 · 바뀌었거나 사라져 건너뜀: 바뀜.pdf 외 1개")
        #expect(folder.names == ["문서", "바뀜.pdf"].sorted())
    }

    @Test func neverMovesThroughLinksOrWithoutUndoRecord() async throws {
        let outside = try TemporaryFolder()
        try folder.file("사진.png")
        // 분류 폴더가 다른 곳을 가리키는 링크면 다른 볼륨으로 나갈 수 있다.
        try FileManager.default.createSymbolicLink(at: folder.url.appending(path: "이미지"), withDestinationURL: outside.url)
        let report = try await tidy.tidy(folder.url.path)
        #expect(report.moved.isEmpty && report.failed == ["사진.png"])
        #expect(outside.names.isEmpty && tidy.settings.last == nil)

        try folder.file("글.pdf")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: data.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: data.url.path) }
        await #expect(throws: TidyError.unsaved) { try await tidy.tidy(folder.url.path) }
        #expect(folder.names.contains("글.pdf"))
    }

    @Test func nothingToMoveKeepsLastRun() async throws {
        try folder.file("글.pdf")
        _ = try await tidy.tidy(folder.url.path)
        let last = tidy.settings.last
        #expect(last?.entries.count == 1)
        _ = try await tidy.tidy(folder.url.path)
        #expect(tidy.settings.last == last)
    }

    @Test func reportsMissingAndDeniedFolders() async throws {
        await #expect(throws: TidyError.missing) { try await tidy.plan(folder.url.appending(path: "없음").path) }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.url.path) }
        tidy.refresh()
        try await waitUntil { tidy.problem == .denied }
    }

    @Test func chosenFolderIsFollowedAfterRename() async throws {
        let chosen = try folder.file("원래 이름/글.pdf").deletingLastPathComponent()
        await tidy.setFolder(chosen)
        try FileManager.default.moveItem(at: chosen, to: folder.url.appending(path: "새 이름"))
        let next = relaunched()
        try await preview(next)
        #expect(next.files.map(\.name) == ["글.pdf"])
    }
}

/// 자동화 규칙의 "폴더 정리" 동작.
struct FolderTidyAutomationTests {
    let folder: TemporaryFolder
    let data: TemporaryFolder
    let clock = TestClock()
    let sources = Sources()
    let module: AutomationModule

    final class Sources {
        var folderChanged: @MainActor ([String]) -> Void = { _ in }
        var timers: [(date: Date, fire: @MainActor () -> Void)] = []
    }

    init() throws {
        folder = try TemporaryFolder()
        data = try TemporaryFolder()
        clock.now = Date().addingTimeInterval(3_600)
        let tidy = FolderTidy(directory: data.url, downloads: folder.url, now: { [clock] in clock.now })
        module = AutomationModule(
            notices: NoticeCenter(), scripts: ScriptLibrary(directory: data.url), tidy: tidy, directory: data.url, defaults: MemoryDefaults(),
            sources: AutomationSources(
                observeAppActivation: { _ in {} }, observeDevice: { _ in {} },
                watchFolder: { [sources] _, change in
                    sources.folderChanged = change
                    return {}
                },
                scheduleTimer: { [sources] date, fire in
                    sources.timers.append((date, fire))
                    return {}
                }),
            now: { [clock] in clock.now })
        module.start()
    }

    private func rule(confirms: Bool = false) -> AutomationRule {
        AutomationRule(
            name: "정리", trigger: .folderChanged(path: folder.url.path, extensions: []), action: .tidyFolder(path: folder.url.path),
            cooldownSeconds: 0, requiresConfirmation: confirms)
    }

    @Test func rulesSavedByOlderVersionsStillLoad() throws {
        let old = """
        [{"id":"6F1A2B3C-0000-4000-8000-000000000001","name":"가","isEnabled":true,"cooldownSeconds":60,"requiresConfirmation":false,"consecutiveFailures":0,
          "trigger":{"folderChanged":{"path":"/tmp/a","extensions":["pdf"]}},"action":{"notice":{"text":"안녕"}}},
         {"id":"6F1A2B3C-0000-4000-8000-000000000002","name":"나","isEnabled":false,"cooldownSeconds":0,"requiresConfirmation":true,"consecutiveFailures":2,
          "trigger":{"device":{"_0":"didWake"}},"action":{"runScript":{"scriptID":"6F1A2B3C-0000-4000-8000-000000000003"}}},
         {"id":"6F1A2B3C-0000-4000-8000-000000000004","name":"다","isEnabled":true,"cooldownSeconds":5,"requiresConfirmation":false,"consecutiveFailures":0,
          "trigger":{"schedule":{"hour":9,"minute":0,"weekdays":[2]}},"action":{"open":{"_0":{"id":"6F1A2B3C-0000-4000-8000-000000000005","kind":"url","value":"https://example.com","name":"예"}}}}]
        """
        let rules = try JSONDecoder().decode([AutomationRule].self, from: Data(old.utf8))
        #expect(rules.map(\.action.kindTitle) == ["알림 표시", "스크립트 실행", "대상 열기"])
        let new = rule()
        #expect(try JSONDecoder().decode(AutomationRule.self, from: JSONEncoder().encode(new)) == new)
    }

    @Test func dryRunOnlyLogsTheList() async throws {
        try folder.file("사진.png")
        #expect(module.dryRun(rule()).isReady)
        try await waitUntil { !module.logs.isEmpty }
        #expect(module.logs[0].status == .dryRun)
        #expect(module.logs[0].detail.contains("사진.png → 이미지"))
        #expect(folder.names == ["사진.png"])
        #expect(!module.dryRun(AutomationRule(name: "", trigger: .device(.didWake), action: .tidyFolder(path: "/없는 폴더"))).isReady)
    }

    @Test func folderChangeWaitsForConfirmationAndDoesNotRepeat() async throws {
        module.saveRule(rule(confirms: true))
        try folder.file("사진.png")
        sources.folderChanged(["사진.png"])
        #expect(module.pending.isEmpty)
        #expect(sources.timers.map(\.date) == [clock.now.addingTimeInterval(FolderTidy.settleTime + 1)])

        sources.timers[0].fire()
        try await waitUntil { module.pending.count == 1 }
        #expect(folder.names == ["사진.png"], "확인하기 전에는 옮기지 않아야 함")
        module.approvePending(module.pending[0].id)
        try await waitUntil { module.logs.first?.status == .success }
        #expect(folder.names == ["이미지"])

        // 정리로 생긴 분류 폴더의 변화는 새 실행으로 이어지지 않는다.
        sources.folderChanged(["이미지"])
        #expect(sources.timers.count == 1 && module.pending.isEmpty)
    }

    @Test func waitsAgainWhileFilesAreStillChanging() async throws {
        module.saveRule(rule())
        try folder.file("사진.png")
        clock.now = Date()
        sources.folderChanged(["사진.png"])
        sources.timers[0].fire()
        try await waitUntil { sources.timers.count == 2 }
        #expect(module.logs.isEmpty && folder.names == ["사진.png"])
        clock.now = clock.now.addingTimeInterval(3_600)
        sources.timers[1].fire()
        try await waitUntil { module.logs.first?.status == .success }
        #expect(folder.names == ["이미지"])
        #expect(sources.timers.count == 2)
    }

    @Test func missingFolderCountsAsFailure() async throws {
        let rule = AutomationRule(name: "없음", trigger: .device(.didWake), action: .tidyFolder(path: folder.url.appending(path: "없음").path))
        module.saveRule(rule)
        module.runNow(rule.id)
        try await waitUntil { module.logs.first?.status == .failed }
    }
}
