import AppKit
import SwiftUI
import Testing
@testable import MyNotch

@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct WorkspaceGallery {
    private func sampleApps() -> [LauncherEntry] {
        [
            ("com.apple.dt.Xcode", "Xcode", "Xcode"),
            ("com.apple.Safari", "Safari", "Safari"),
            ("com.spotify.client", "스포티파이", "Spotify"),
            ("com.apple.finder", "Finder", "Finder"),
            ("com.apple.Terminal", "터미널", "Terminal"),
            ("com.apple.calculator", "계산기", "Calculator"),
            ("com.microsoft.VSCode", "Visual Studio Code", "Visual Studio Code"),
            ("md.obsidian", "Obsidian", "Obsidian"),
        ].map { id, name, alias in
            LauncherEntry(
                id: "app:\(id)",
                name: name,
                detail: "앱",
                action: .open(OpenTarget(kind: .app, value: id, name: name)),
                aliases: [alias])
        }
    }

    private func makeModule(
        directory: URL,
        isTrusted: Bool = true,
        frontmost: String? = nil,
        open: @escaping (OpenTarget) async throws -> Void = { _ in }
    ) -> WorkspaceModule {
        let scripts = ScriptLibrary(directory: directory)
        let windowClient = WindowClient(
            isTrusted: { isTrusted },
            requestTrust: {},
            frames: { _ in [CGRect(x: 0, y: 25, width: 900, height: 700)] },
            place: { _, _ in .done })
        return WorkspaceModule(
            notices: NoticeCenter(),
            scripts: scripts,
            directory: directory,
            open: open,
            windowClient: windowClient,
            screens: { [CGRect(x: 0, y: 25, width: 1512, height: 957)] },
            placementWait: .milliseconds(50),
            scan: { [apps = sampleApps()] in apps },
            frontmostApp: { frontmost },
            copy: { _ in true },
            fetchRates: { throw URLError(.notConnectedToInternet) })
    }

    private func makeScript(_ folder: URL, name: String, body: String) throws -> String {
        let file = folder.appending(path: name)
        try "#!/bin/sh\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file.path
    }

    private func seed(_ module: WorkspaceModule, scriptFolder: URL) throws {
        let xcode = OpenTarget(kind: .app, value: "com.apple.dt.Xcode", name: "Xcode")
        let safari = OpenTarget(kind: .app, value: "com.apple.Safari", name: "Safari")
        let terminal = OpenTarget(kind: .app, value: "com.apple.Terminal", name: "터미널")
        let obsidian = OpenTarget(kind: .app, value: "md.obsidian", name: "Obsidian")
        let project = OpenTarget(kind: .path, value: "/Users/hong/Projects/MyNotch", name: "MyNotch")
        let notes = OpenTarget(kind: .path, value: "/Users/hong/Documents/연구노트/2026-하반기.md", name: "2026-하반기.md")
        let docs = OpenTarget(kind: .url, value: "https://developer.apple.com/documentation/swiftui", name: "developer.apple.com")
        let repo = OpenTarget(kind: .url, value: "https://github.com/example/notchy-workspace", name: "github.com")

        _ = module.save(WorkspaceProfile(
            name: "개발 환경",
            targets: [xcode, terminal, project, docs],
            placesWindows: true,
            windows: [
                AppWindows(bundleID: xcode.value, frames: [CGRect(x: 0, y: 25, width: 1000, height: 800)]),
                AppWindows(bundleID: terminal.value, frames: [CGRect(x: 1000, y: 25, width: 512, height: 800)]),
            ]))
        _ = module.save(WorkspaceProfile(
            name: "논문 작성과 자료 정리용 아주 긴 프로필 이름 테스트",
            targets: [obsidian, safari, notes, repo],
            placesWindows: true,
            windows: []))
        _ = module.save(WorkspaceProfile(
            name: "오후 집중",
            targets: [xcode, project]))
        _ = module.save(WorkspaceProfile(
            name: "주간 회의 준비",
            targets: [safari, docs, repo]))

        module.add([project, notes, docs])

        try module.scripts.register(RegisteredScript(
            name: "로컬 빌드 정리",
            path: try makeScript(scriptFolder, name: "clean-build.sh", body: "echo '정리 완료: 248MB 확보'"),
            timeout: 120))
        try module.scripts.register(RegisteredScript(
            name: "운영 서버 캐시 비우기",
            path: try makeScript(scriptFolder, name: "purge-cache.sh", body: "echo 'token=secret-value-123' >&2; exit 2"),
            arguments: ["--env=prod", "--dry-run=false"],
            timeout: 30,
            confirms: true))
    }

    @Test func profilesAndLauncher() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let empty = makeModule(directory: dir.appending(path: "empty"))
        empty.start()
        defer { empty.stop() }
        try await snapshot("workspace-profiles-empty", [empty])

        let module = makeModule(directory: dir.appending(path: "data"), isTrusted: true)
        module.start()
        defer { module.stop() }
        try seed(module, scriptFolder: dir)

        try await snapshot("workspace-profiles", [module])
        try await snapshot("workspace-profiles-small", [module], size: .small)

        module.focusLauncher()
        try await snapshot("workspace-launcher", [module])
        try await snapshot("workspace-launcher-small", [module], size: .small)

        module.focusLauncher()
        module.query = "ㅅㅍ"
        #expect(module.wantsFocus && module.query == "ㅅㅍ")
        try await snapshot("workspace-launcher-search", [module])
        #expect(module.query == "ㅅㅍ", "snapshot 이후 query=\(module.query), results=\(module.results.map(\.name))")

        if let risky = module.scripts.scripts.first(where: \.confirms) {
            module.focusLauncher()
            let entry = try #require(module.results.first { $0.id == "script:\(risky.id)" })
            module.launch(entry)
            try await snapshot("workspace-script-confirm-small", [module], size: .small)
            module.answerPending(false)
        }
    }

    @Test func appSheets() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: dir) }
        let module = makeModule(directory: dir, frontmost: "com.apple.dt.Xcode")
        module.start()
        defer { module.stop() }
        module.part = .apps
        try await snapshot("workspace-apps-default-small", [module], size: .small)

        var sheet = try #require(module.sheets.first { $0.id == "com.apple.dt.Xcode" })
        sheet.shortcuts = [.init(keys: "⌃⌥⇧⌘↩", title: "선택한 테스트만 다시 실행하는 긴 이름")]
        sheet.bookmarks = [
            OpenTarget(kind: .url, value: "https://developer.apple.com/documentation/swiftui", name: "developer.apple.com"),
            OpenTarget(kind: .path, value: "/Users/hong/Projects/MyNotch", name: "MyNotch"),
            OpenTarget(kind: .path, value: "/Users/hong/Documents/2026-하반기-릴리스-점검표.md", name: "2026-하반기-릴리스-점검표.md"),
        ]
        #expect(module.save(sheet))
        try await snapshot("workspace-apps", [module])
        try await snapshot("workspace-apps-small", [module], size: .small)
        L10n.language = .en
        defer { L10n.language = .system }
        try await snapshot("workspace-apps-small-en", [module], size: .small, language: .en)
        L10n.language = .system
        try await savePNG("workspace-apps-editor", AppSheetEditor(module: module, initial: sheet), CGSize(width: 480, height: 480))
        // 기본 목록이 없는 앱은 추가하는 칸부터 보인다.
        sheet.bundleID = "com.example.editor"
        try await savePNG("workspace-apps-editor-own", AppSheetEditor(module: module, initial: sheet), CGSize(width: 480, height: 480))

        let unknown = makeModule(directory: dir.appending(path: "unknown"), frontmost: "com.example.figma")
        unknown.start()
        defer { unknown.stop() }
        unknown.part = .apps
        try await snapshot("workspace-apps-none-small", [unknown], size: .small)
    }

    @Test func launcherAnswers() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: dir) }
        let module = makeModule(directory: dir)
        module.start()
        defer { module.stop() }
        for (name, query) in [("calc", "1,250,000*1.1"), ("unit", "30평 to m2"), ("time", "2pm PST in KST"), ("off", "32000 KRW to USD")] {
            module.focusLauncher()
            module.query = query
            try await snapshot("workspace-answer-\(name)-small", [module], size: .small)
        }
        module.focusLauncher()
        module.query = "sqrt(2)*(1+2+3+4+5+6+7+8+9+10+11+12+13+14+15+16+17+18+19+20+21+22+23+24+25+26+27+28)"
        module.launchSelected()
        try await snapshot("workspace-answer-copied-small", [module], size: .small)

        L10n.language = .en
        defer { L10n.language = .system }
        module.focusLauncher()
        module.query = "2pm PST in KST"
        try await snapshot("workspace-answer-time-en", [module], language: .en)
        module.focusLauncher()
        module.query = "$20 to krw"
        try await snapshot("workspace-answer-off-small-en", [module], size: .small, language: .en)
    }

    private func savePNG(_ name: String, _ view: some View, _ size: CGSize) async throws {
        let folder = try #require(galleryFolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let hosting = NSHostingView(rootView: view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
            .background(Color(nsColor: .windowBackgroundColor)))
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appending(path: "\(name).png"))
    }

    @Test func openingHistoryProblemAndSettings() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // 프로필 여는 중 화면.
        let slowModule = makeModule(directory: dir.appending(path: "slow"), isTrusted: false) { _ in
            try? await Task.sleep(for: .seconds(5))
        }
        slowModule.start()
        defer { slowModule.stop() }
        try seed(slowModule, scriptFolder: dir)
        slowModule.run(slowModule.profiles[0])
        try await snapshot("workspace-opening", [slowModule])
        slowModule.cancelOpening()

        // 실행 기록 화면 (성공, 실패/비밀 가림, 실행 중).
        let historyModule = makeModule(directory: dir.appending(path: "history"), isTrusted: true)
        historyModule.start()
        defer { historyModule.stop() }
        try seed(historyModule, scriptFolder: dir)
        let okID = historyModule.scripts.scripts[0].id
        let failID = historyModule.scripts.scripts[1].id
        _ = try await historyModule.scripts.run(okID, source: "실행기")
        _ = try await historyModule.scripts.run(failID, source: "자동화", confirmed: true)
        let slowScript = RegisteredScript(
            name: "테스트 로그 수집",
            path: try makeScript(dir, name: "collect-logs.sh", body: "sleep 15"),
            timeout: 60)
        try historyModule.scripts.register(slowScript)
        let runTask = Task { try? await historyModule.scripts.run(slowScript.id, source: "실행기") }
        try await waitUntil { historyModule.scripts.isRunning(slowScript.id) }
        historyModule.part = .launcher
        historyModule.showsHistory = true
        try await snapshot("workspace-history", [historyModule])
        historyModule.scripts.cancel(slowScript.id)
        _ = await runTask.value

        // 파일 오류 + 실패 안내가 겹친 작은 화면.
        let problemDir = dir.appending(path: "problem", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: problemDir, withIntermediateDirectories: true)
        let file = problemDir.appending(path: "workspace.json")
        try Data("{\"broken\":".utf8).write(to: file)
        let problemModule = makeModule(directory: problemDir, isTrusted: false) { target in
            throw OpenTarget.Failure.missing(target.name)
        }
        problemModule.start()
        defer { problemModule.stop() }
        let failingProfile = WorkspaceProfile(
            name: "권한 테스트",
            targets: [OpenTarget(kind: .app, value: "com.apple.dt.Xcode", name: "Xcode")],
            placesWindows: true)
        _ = problemModule.save(failingProfile)
        problemModule.run(failingProfile)
        try await waitUntil { problemModule.openingProfile == nil }
        try await snapshot("workspace-problem-small", [problemModule], size: .small)

        // 설정 화면.
        try await savePNG("workspace-settings", WorkspaceSettings(module: historyModule), CGSize(width: 500, height: 1500))
    }
}
