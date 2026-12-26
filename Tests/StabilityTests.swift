import Foundation
import Testing
@testable import MyNotch

/// S3-05: 3회 재시작과 백업·복원을 거친 데이터 유지 및 파일 건전성 검증.
struct StabilityTests {
    @Test func threeRestartsAndBackupPreserveModuleDataWithoutCorruption() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let data = root.appending(path: "support/MyNotch", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: data, withIntermediateDirectories: true)

        let defaults = MemoryDefaults()
        let notices = NoticeCenter()
        let noteID: Note.ID
        let profileID: UUID
        let ruleID: UUID
        let habitID: UUID

        // 1회차 실행: 4개 모듈에 데이터를 기록하고 종료한다.
        do {
            let scripts = ScriptLibrary(directory: data)
            let notes = NotesModule(notices: notices, directory: data)
            let workspace = WorkspaceModule(notices: notices, scripts: scripts, directory: data)
            let life = LifeModule(notices: notices, directory: data, notificationCenters: [])
            let automation = AutomationModule(
                notices: notices, scripts: scripts, directory: data, defaults: defaults,
                sources: AutomationSources(
                    observeAppActivation: { _ in {} },
                    observeDevice: { _ in {} },
                    watchFolder: { _, _ in nil },
                    scheduleTimer: { _, _ in {} }))

            notes.start(); workspace.start(); life.start(); automation.start()

            notes.create()
            noteID = try #require(notes.selection)
            notes.edit(noteID, text: "재시작 검증 메모\n둘째 줄")

            let profile = WorkspaceProfile(name: "연구", targets: [OpenTarget(kind: .url, value: "https://example.com", name: "example.com")])
            profileID = profile.id
            #expect(workspace.save(profile))

            let habit = Habit(name: "독서", target: 5, since: life.today)
            habitID = habit.id
            #expect(life.commitHabit(habit))

            let rule = AutomationRule(
                name: "아침 알림", isEnabled: true,
                trigger: .schedule(hour: 9, minute: 0, weekdays: [2, 3, 4, 5, 6]),
                action: .notice(text: "시작"), cooldownSeconds: 60)
            ruleID = rule.id
            #expect(automation.saveRule(rule))

            automation.stop(); life.stop(); workspace.stop(); notes.stop()
        }

        // 2~3회차 재시작: 모두 같은 값이 남아 있고 손상 보관 파일이 생기지 않는다.
        for round in 2...3 {
            let scripts = ScriptLibrary(directory: data)
            let notes = NotesModule(notices: notices, directory: data)
            let workspace = WorkspaceModule(notices: notices, scripts: scripts, directory: data)
            let life = LifeModule(notices: notices, directory: data, notificationCenters: [])
            let automation = AutomationModule(
                notices: notices, scripts: scripts, directory: data, defaults: defaults,
                sources: AutomationSources(
                    observeAppActivation: { _ in {} },
                    observeDevice: { _ in {} },
                    watchFolder: { _, _ in nil },
                    scheduleTimer: { _, _ in {} }))

            notes.start(); workspace.start(); life.start(); automation.start()
            let expectedText = round == 2 ? "재시작 검증 메모\n둘째 줄" : "재시작 검증 메모\n수정됨"
            #expect(notes.notes.first?.id == noteID && notes.notes.first?.text == expectedText)
            #expect(workspace.profiles.first?.id == profileID && workspace.profiles.first?.name == "연구")
            #expect(life.data.habits.first?.id == habitID && life.data.habits.first?.name == "독서")
            #expect(automation.rules.first?.id == ruleID && automation.rules.first?.name == "아침 알림")
            if round == 2 {
                notes.edit(noteID, text: "재시작 검증 메모\n수정됨")
            }
            automation.stop(); life.stop(); workspace.stop(); notes.stop()
        }

        let names = try files.contentsOfDirectory(atPath: data.path)
        #expect(!names.contains { $0.contains("corrupt") })

        // 백업 → 데이터 변경 → 복원 준비 → 적용 후 백업 시점 데이터로 돌아온다.
        let backup = Backup(data: data)
        let exported = try backup.export(to: root, settings: ["accent": "blue", "automation.enabled": false])
        let changedNotes = NotesModule(notices: notices, directory: data)
        changedNotes.start()
        changedNotes.edit(noteID, text: "백업 이후 변경")
        changedNotes.stop()

        try backup.stage(exported)
        let restoredSettings = try #require(try backup.applyStaged())
        #expect(restoredSettings["accent"] as? String == "blue")

        let reloadedNotes = NotesModule(notices: notices, directory: data)
        reloadedNotes.start()
        #expect(reloadedNotes.notes.first?.text == "재시작 검증 메모\n수정됨")
        reloadedNotes.stop()

        let finalNames = try files.contentsOfDirectory(atPath: data.path)
        #expect(!finalNames.contains { $0.contains("corrupt") })
        let allIDs = makeModules(notices: notices).map(\.id)
        #expect(allIDs.count == 17 && Set(allIDs).count == 17)
    }
}

/// 저장소를 SQLite로 바꿀 때인지 재는 기준(ADR-007). 한 번 저장이 화면 한 프레임(16ms)의 세 배를 넘으면 다시 검토한다.
struct StoreScaleTests {
    @Test(arguments: [500, 2_000, 10_000])
    func savingAndLoadingStaysSmall(count: Int) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let items = (0..<count).map { ClipboardItem(text: String(repeating: "가나다 abc \($0) ", count: 30), date: Date(timeIntervalSince1970: Double($0))) }
        let store = JSONStore<[ClipboardItem]>("scale", directory: folder)
        #expect(store.load() == nil)
        let clock = ContinuousClock()
        let save = try clock.measure { try store.save(items) }
        var loaded: [ClipboardItem]?
        let load = clock.measure { loaded = store.load() }
        #expect(loaded?.count == count)
        let bytes = try FileManager.default.attributesOfItem(atPath: store.url.path)[.size] as? Int ?? 0
        print("STORE_SCALE count=\(count) bytes=\(bytes) save=\(save) load=\(load)")
    }
}
