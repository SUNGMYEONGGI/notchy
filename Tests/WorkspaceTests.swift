import AppKit
import Synchronization
import Testing
@testable import MyNotch

/// 가짜 창 관리기와 앱 목록으로 작업 공간 모듈을 검증한다.
private final class WorkspaceFixture {
    struct WindowState {
        var isTrusted = true
        var trustRequests = 0
        var framesByBundle: [String: [CGRect]] = [:]
        var placements: [(windows: AppWindows, isLastTry: Bool)] = []
        var placementResults: [String: [WindowClient.Placement]] = [:]
    }

    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let data: URL
    let notices = NoticeCenter()
    let scripts: ScriptLibrary
    let opened = Mutex<[OpenTarget]>([])
    let failingTargets = Mutex<Set<String>>([])
    let openDelay = Mutex<Duration?>(nil)
    let windows = Mutex(WindowState())
    let screens = Mutex<[CGRect]>([CGRect(x: 0, y: 25, width: 1440, height: 875)])
    let scanEntries = Mutex<[LauncherEntry]>([])
    let scanCancelled = Mutex(false)
    let frontmost = Mutex<String?>(nil)
    let copied = Mutex<[String]>([])
    let scanGate = Mutex<DispatchSemaphore?>(nil)

    init() throws {
        let dataURL = root.appending(path: "data", directoryHint: .isDirectory)
        data = dataURL
        try FileManager.default.createDirectory(at: dataURL, withIntermediateDirectories: true)
        scripts = ScriptLibrary(directory: dataURL)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    func makeScript(_ body: String, name: String, mode: Int = 0o755) throws -> String {
        let file = root.appending(path: name)
        try "#!/bin/sh\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
        return file.path
    }

    func makeModule(placementWait: Duration = .milliseconds(80)) -> WorkspaceModule {
        let windowClient = WindowClient(
            isTrusted: { self.windows.withLock { $0.isTrusted } },
            requestTrust: { self.windows.withLock { $0.trustRequests += 1 } },
            frames: { bundleID in self.windows.withLock { $0.framesByBundle[bundleID] ?? [] } },
            place: { app, isLastTry in
                self.windows.withLock { state in
                    state.placements.append((app, isLastTry))
                    if var queue = state.placementResults[app.bundleID], !queue.isEmpty {
                        let next = queue.removeFirst()
                        state.placementResults[app.bundleID] = queue
                        return next
                    }
                    return .done
                }
            })
        return WorkspaceModule(
            notices: notices,
            scripts: scripts,
            directory: data,
            open: { target in
                if let delay = self.openDelay.withLock({ $0 }) {
                    try await Task.sleep(for: delay)
                }
                self.opened.withLock { $0.append(target) }
                if self.failingTargets.withLock({ $0.contains(target.value) }) {
                    throw OpenTarget.Failure.missing(target.name)
                }
            },
            windowClient: windowClient,
            screens: { self.screens.withLock { $0 } },
            placementWait: placementWait,
            scan: {
                if let gate = self.scanGate.withLock({ $0 }) { gate.wait() }
                if Task.isCancelled { self.scanCancelled.withLock { $0 = true } }
                return self.scanEntries.withLock { $0 }
            },
            frontmostApp: { self.frontmost.withLock { $0 } },
            copy: { text in self.copied.withLock { $0.append(text) }; return true },
            fetchRates: { throw URLError(.notConnectedToInternet) })
    }
}

@Suite(.serialized)
struct WorkspaceTests {
    @Test func profileCRUDPersistenceAndWindowCleanup() throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let module = f.makeModule()
        module.start()
        defer { module.stop() }

        let empty = WorkspaceProfile(name: "   \n  ", targets: [])
        #expect(!module.save(empty))
        #expect(module.profiles.isEmpty)

        let xcode = OpenTarget(kind: .app, value: "com.apple.dt.Xcode", name: "Xcode")
        let safari = OpenTarget(kind: .app, value: "com.apple.Safari", name: "Safari")
        let docs = OpenTarget(kind: .path, value: "/Users/test/Docs", name: "Docs")
        var profile = WorkspaceProfile(
            name: "  개발 환경  ",
            targets: [xcode, safari, docs],
            placesWindows: true,
            windows: [
                AppWindows(bundleID: xcode.value, frames: [CGRect(x: 0, y: 25, width: 900, height: 700)]),
                AppWindows(bundleID: safari.value, frames: [CGRect(x: 900, y: 25, width: 500, height: 700)]),
                AppWindows(bundleID: "com.removed.app", frames: [CGRect(x: 10, y: 30, width: 400, height: 400)]),
            ])
        #expect(module.save(profile))
        #expect(module.profiles.count == 1)
        #expect(module.profiles[0].name == "개발 환경")
        #expect(Set(module.profiles[0].windows.map(\.bundleID)) == [xcode.value, safari.value])

        // 앱을 빼면 그 앱의 저장된 창 위치도 함께 지운다.
        profile.targets = [xcode, docs]
        #expect(module.save(profile))
        #expect(module.profiles[0].windows.map(\.bundleID) == [xcode.value])

        // 바로가기 추가(중복 방지)와 삭제.
        let web = try #require(OpenTarget.web("example.com"))
        module.add([docs, docs, web])
        #expect(module.items.count == 2)
        module.remove(docs)
        #expect(module.items == [web])

        // 다시 시작해도 저장된 내용이 그대로 읽힌다.
        let reloaded = f.makeModule()
        reloaded.start()
        defer { reloaded.stop() }
        #expect(reloaded.profiles == module.profiles)
        #expect(reloaded.items == [web])

        reloaded.delete(profile)
        #expect(reloaded.profiles.isEmpty)
    }

    @Test func handlesUnreadableAndCorruptStoreSafely() throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let file = f.data.appending(path: "workspace.json")

        // 손상된 파일은 백업해 두고 안내를 띄운다.
        try Data("{not valid json".utf8).write(to: file)
        let corrupt = f.makeModule()
        corrupt.start()
        defer { corrupt.stop() }
        #expect(corrupt.storeProblem?.contains("손상") == true)
        let backups = try FileManager.default.contentsOfDirectory(at: f.data, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("corrupt") }
        #expect(backups.count == 1)
        corrupt.dismissStoreProblem()
        #expect(corrupt.storeProblem == nil)

        // 저장된 정상 파일이 열리지 않으면 덮어쓰지 않고, 권한이 돌아오면 다시 읽는다.
        let saved = WorkspaceProfile(name: "보존됨", targets: [OpenTarget(kind: .path, value: "/tmp", name: "tmp")])
        #expect(corrupt.save(saved))
        let original = try Data(contentsOf: file)

        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }

        let blocked = f.makeModule()
        blocked.start()
        defer { blocked.stop() }
        #expect(blocked.storeProblem?.contains("열 수 없습니다") == true)
        #expect(!blocked.save(WorkspaceProfile(name: "덮어쓰기 시도", targets: [])))

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == original)

        blocked.dismissStoreProblem()
        #expect(blocked.storeProblem == nil)
        #expect(blocked.profiles == [saved])
    }

    @Test func runsProfileContinuesPastFailureAndRestoresWindows() async throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let appA = OpenTarget(kind: .app, value: "com.test.A", name: "앱A")
        let appB = OpenTarget(kind: .app, value: "com.test.B", name: "앱B")
        let missing = OpenTarget(kind: .path, value: "/nope/missing", name: "없는폴더")
        let offscreen = CGRect(x: 3000, y: 200, width: 1600, height: 1000)
        let profile = WorkspaceProfile(
            name: "작업",
            targets: [appA, missing, appB],
            placesWindows: true,
            windows: [
                AppWindows(bundleID: appA.value, frames: [offscreen]),
                AppWindows(bundleID: appB.value, frames: [CGRect(x: 50, y: 50, width: 400, height: 300)]),
            ])

        let module = f.makeModule(placementWait: .milliseconds(40))
        module.start()
        defer { module.stop() }
        #expect(module.save(profile))

        f.failingTargets.withLock { $0 = [missing.value] }
        f.windows.withLock {
            $0.isTrusted = true
            $0.placementResults[appA.value] = [.notReady, .done]
            $0.placementResults[appB.value] = [.notReady, .notReady]
        }

        module.run(profile)
        try await waitUntil { module.openingProfile == nil }

        // 실패한 항목이 있어도 나머지 항목을 모두 연다.
        #expect(f.opened.withLock { $0.map(\.value) } == [appA.value, missing.value, appB.value])
        #expect(module.feedback?.isFailure == true)
        #expect(module.feedback?.text.contains("열지 못함: 없는폴더") == true)
        #expect(module.feedback?.text.contains("창 위치를 되돌리지 못함: 앱B") == true)

        // 모니터 밖 좌표는 화면 안으로 클램프되어 전달되고, 준비되지 않은 앱은 재시도된다.
        let placedA = f.windows.withLock { $0.placements.filter { $0.windows.bundleID == appA.value } }
        #expect(placedA.count == 2)
        #expect(!placedA[0].isLastTry)
        #expect(placedA[0].windows.frames == [CGRect(x: 0, y: 25, width: 1440, height: 875)])
        let placedB = f.windows.withLock { $0.placements.filter { $0.windows.bundleID == appB.value } }
        #expect(placedB.count >= 2)
        #expect(placedB.last?.isLastTry == true)
    }

    @Test func skipsWindowRestoreWithoutAccessibilityPermission() async throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let app = OpenTarget(kind: .app, value: "com.test.A", name: "앱A")
        let profile = WorkspaceProfile(
            name: "권한없음",
            targets: [app],
            placesWindows: true,
            windows: [AppWindows(bundleID: app.value, frames: [CGRect(x: 0, y: 25, width: 500, height: 500)])])

        let module = f.makeModule()
        module.start()
        defer { module.stop() }
        f.windows.withLock { $0.isTrusted = false }
        #expect(module.save(profile))

        module.run(profile)
        try await waitUntil { module.openingProfile == nil }

        #expect(f.windows.withLock { $0.placements.isEmpty })
        #expect(module.feedback?.isFailure == true)
        #expect(module.feedback?.text.contains("손쉬운 사용 권한") == true)

        let captured = await module.captureWindows(of: profile)
        #expect(captured.message.isFailure)
        #expect(captured.message.text.contains("손쉬운 사용 권한"))
    }

    @Test func cancellingProfileStopsRemainingTargets() async throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let targets = (0..<4).map { OpenTarget(kind: .path, value: "/tmp/t\($0)", name: "항목\($0)") }
        let profile = WorkspaceProfile(name: "느린 열기", targets: targets)
        let module = f.makeModule()
        module.start()
        defer { module.stop() }
        f.openDelay.withLock { $0 = .milliseconds(120) }

        module.run(profile)
        #expect(module.openingProfile == profile.id)
        try await Task.sleep(for: .milliseconds(40))
        module.cancelOpening()

        #expect(module.openingProfile == nil)
        #expect(module.feedback?.text == "프로필 열기를 멈췄습니다")
        try await Task.sleep(for: .milliseconds(250))
        #expect(f.opened.withLock { $0.count } < targets.count)
    }

    @Test func windowLayoutMatchAndClampAcrossMonitors() {
        let main = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)

        let saved = [
            CGRect(x: 100, y: 100, width: 600, height: 500),
            CGRect(x: 1500, y: 80, width: 800, height: 600),
        ]
        // 현재 창 순서를 뒤집어 두어도 가장 가까운 창끼리 짝짓는다.
        let current = [
            CGRect(x: 1520, y: 90, width: 800, height: 600),
            CGRect(x: 110, y: 105, width: 600, height: 500),
        ]
        let matched = WindowLayout.match(saved, to: current)
        #expect(matched.count == 2)
        #expect(matched[0].window == 1 && matched[0].frame == saved[0])
        #expect(matched[1].window == 0 && matched[1].frame == saved[1])

        // 보조 모니터에 걸친 창은 겹치는 넓이가 더 큰 보조 모니터로 맞춘다.
        let overlappingRight = CGRect(x: 1380, y: -40, width: 2100, height: 1200)
        #expect(WindowLayout.clamp(overlappingRight, to: [main, right]) == right)

        // 어느 모니터와도 겹치지 않으면 주 화면 안으로 가져온다.
        let lost = CGRect(x: -5000, y: 2000, width: 800, height: 600)
        #expect(WindowLayout.clamp(lost, to: [main, right]) == CGRect(x: 0, y: 300, width: 800, height: 600))
    }

    @Test func searchScoringRecentsAndKeyboardSelection() async throws {
        let exact = SearchKey("Spotify")
        #expect(exact.score(SearchKey("spotify")) == 0)
        #expect(exact.score(SearchKey("spo")) == 1)
        #expect(SearchKey("Visual Studio Code").score(SearchKey("studio")) == 2)
        #expect(SearchKey("Visual Studio Code").score(SearchKey("vsc")) == 3)
        #expect(SearchKey("MySuperApp").score(SearchKey("super")) == 2)
        #expect(SearchKey("Finder").score(SearchKey("nde")) == 4)
        #expect(SearchKey("스포티파이").score(SearchKey("ㅅㅍㅌ")) == 1)
        #expect(SearchKey("계산기").score(SearchKey("ㄱㅅㄱ")) == 0)
        #expect(SearchKey("산업 리포트").score(SearchKey("사")) == 1)
        #expect(SearchKey("산업 리포트").score(SearchKey("산")) == 1)
        #expect(SearchKey("Safari").score(SearchKey("zzz")) == nil)

        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let app1 = LauncherEntry(id: "app:a", name: "Alpha", detail: "앱", action: .open(OpenTarget(kind: .app, value: "a", name: "Alpha")))
        let app2 = LauncherEntry(id: "app:b", name: "Beta", detail: "앱", action: .open(OpenTarget(kind: .app, value: "b", name: "Beta")))
        let app3 = LauncherEntry(id: "app:c", name: "Gamma", detail: "앱", action: .open(OpenTarget(kind: .app, value: "c", name: "Gamma")))
        f.scanEntries.withLock { $0 = [app1, app2, app3] }

        let module = f.makeModule()
        module.start()
        defer { module.stop() }
        module.focusLauncher()
        #expect(module.part == .launcher && module.wantsFocus)
        #expect(module.takeFocusRequest())
        #expect(!module.wantsFocus)
        #expect(!module.takeFocusRequest())

        module.didOpen()
        try await waitUntil { module.apps.count == 3 }
        #expect(module.results.map(\.id) == ["app:a", "app:b", "app:c"])

        module.moveSelection(by: 1)
        module.moveSelection(by: 1)
        module.moveSelection(by: 5) // 끝에서 멈춘다.
        #expect(module.selected(in: module.results)?.id == "app:c")
        module.launchSelected()
        // 방금 실행한 항목이 맨 앞으로 온다.
        #expect(module.results.first?.id == "app:c")

        module.moveSelection(by: -5) // 처음에서 멈춘다.
        #expect(module.selected(in: module.results)?.id == "app:c")

        // 검색어를 바꾸면 선택이 첫 결과로 초기화된다.
        module.moveSelection(by: 1)
        #expect(module.selected(in: module.results)?.id == "app:a")
        module.query = "be"
        #expect(module.selected(in: module.results)?.id == "app:b")
    }

    @Test func sheetsFollowTheAppInUse() throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let module = f.makeModule()
        module.start()
        defer { module.stop() }
        #expect(module.currentSheet == nil)

        f.frontmost.withLock { $0 = "com.apple.finder" }
        module.didOpen()
        #expect(module.currentSheet?.visibleShortcuts.isEmpty == false)
        module.pickedApp = "com.apple.Safari"
        #expect(module.currentSheet?.name == "Safari")

        // 이 앱이 맨 앞이면 그 전에 쓰던 앱을 보여 준다. 직접 고른 것은 다시 열면 풀린다.
        f.frontmost.withLock { $0 = Bundle.main.bundleIdentifier }
        module.didOpen()
        #expect(module.currentSheet?.id == "com.apple.finder")

        f.frontmost.withLock { $0 = "test.unknown" }
        module.didOpen()
        #expect(module.currentSheet == nil && module.activeApp?.bundleID == "test.unknown")
    }

    @Test func sheetsHideDefaultsKeepAdditionsAndReset() throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let module = f.makeModule()
        module.start()
        defer { module.stop() }
        let count = AppSheet.builtIn.count
        var finder = try #require(module.sheets.first { $0.id == "com.apple.finder" })
        #expect(finder.shortcuts.isEmpty && !module.isCustomized(finder))
        let hidden = finder.visibleShortcuts[0]
        finder.hidden = [hidden.id]
        finder.shortcuts = [.init(keys: "⌘J", title: "보기 옵션")]
        finder.bookmarks = [try #require(OpenTarget.web("example.com"))]
        #expect(module.save(finder))
        module.add(finder.bookmarks)

        let reloaded = f.makeModule()
        reloaded.start()
        defer { reloaded.stop() }
        #expect(reloaded.sheets.count == count)
        let saved = try #require(reloaded.sheets.first { $0.id == finder.id })
        #expect(saved == finder)
        #expect(!saved.visibleShortcuts.contains(hidden) && saved.visibleShortcuts.last?.keys == "⌘J")
        // 바로가기에도 있는 북마크는 실행기에 한 번만 나온다.
        reloaded.query = "example"
        #expect(reloaded.results.map(\.name) == ["example.com"])
        reloaded.remove(reloaded.items[0])
        #expect(reloaded.results.first?.detail.contains("Finder") == true)

        reloaded.delete(saved)
        #expect(reloaded.sheets.first { $0.id == finder.id }?.visibleShortcuts.contains(hidden) == true)
        #expect(reloaded.sheets.count == count && reloaded.results.isEmpty)
    }

    @Test func builtInShortcutsHaveUniqueIDs() {
        for sheet in AppSheet.builtIn { #expect(Set(sheet.shortcuts.map(\.id)).count == sheet.shortcuts.count, "\(sheet.name)") }
    }

    @Test func readsFilesSavedBeforeSheetsExisted() throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let old = #"{"profiles":[],"recents":[],"items":[{"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","kind":"url","value":"https://example.com","name":"example.com"}]}"#
        try Data(old.utf8).write(to: f.data.appending(path: "workspace.json"))
        let module = f.makeModule()
        module.start()
        defer { module.stop() }
        #expect(module.storeProblem == nil && module.items.count == 1)
    }

    @Test func answersComeFirstAndCopyOnEnter() throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let module = f.makeModule()
        module.start()
        defer { module.stop() }
        module.add([OpenTarget(kind: .path, value: "/tmp/1500*2", name: "1500*2")])

        module.query = "1500*2"
        #expect(module.results.map(\.name) == ["3,000", "1500*2"])
        module.launchSelected()
        #expect(f.copied.withLock { $0 } == ["3000"])
        #expect(module.feedback?.text.contains("3000") == true && module.feedback?.isFailure == false)
        #expect(f.opened.withLock { $0.isEmpty })

        // 식을 고치면 앞의 안내는 사라지고, 답이 없으면 검색 결과만 남는다.
        module.query = "1500*"
        #expect(module.feedback == nil)
        #expect(module.results.map(\.name) == ["1500*2"])

        // 안내 줄에서 Enter를 눌러도 아무것도 복사하거나 실행하지 않는다.
        module.query = "32000 KRW to USD"
        #expect(module.results.first?.action == .info)
        module.launchSelected()
        #expect(f.copied.withLock { $0.count } == 1 && module.feedback == nil)
        module.query = ""
        #expect(module.results.map(\.name) == ["1500*2"])
    }

    @Test func confirmsDangerousScriptBeforeRunning() async throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let mark = f.root.appending(path: "ran")
        let path = try f.makeScript("touch '\(mark.path)'\necho done", name: "위험.sh")
        let script = RegisteredScript(name: "위험 작업", path: path, arguments: ["--force"], confirms: true)

        let module = f.makeModule()
        module.start()
        defer { module.stop() }
        try module.scripts.register(script)

        let entry = try #require(module.results.first { $0.id == "script:\(script.id)" })
        module.launch(entry)
        #expect(module.pending?.id == script.id)
        #expect(module.scripts.history.isEmpty)

        // 거절하면 실행하지 않는다.
        module.answerPending(false)
        #expect(module.pending == nil)
        try await Task.sleep(for: .milliseconds(80))
        #expect(!FileManager.default.fileExists(atPath: mark.path))
        #expect(module.scripts.history.isEmpty)

        // 승인하면 실행하고 결과를 남긴다.
        module.launch(entry)
        #expect(module.pending?.id == script.id)
        module.answerPending(true)
        try await waitUntil { module.lastRun != nil }
        #expect(module.pending == nil)
        #expect(module.lastRun?.status == .success)
        #expect(module.lastRun?.output == "done")
        #expect(FileManager.default.fileExists(atPath: mark.path))
    }

    @Test func stopCancelsOpeningAndLauncherScripts() async throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let slowPath = try f.makeScript("sleep 20", name: "slow.sh")
        let script = RegisteredScript(name: "느린 스크립트", path: slowPath, timeout: 30)
        let profile = WorkspaceProfile(name: "대기", targets: [OpenTarget(kind: .path, value: "/tmp", name: "tmp")])

        let module = f.makeModule()
        module.start()
        try module.scripts.register(script)
        f.openDelay.withLock { $0 = .seconds(5) }
        module.run(profile)
        #expect(module.openingProfile == profile.id)

        let entry = try #require(module.results.first { $0.id == "script:\(script.id)" })
        module.launch(entry)
        try await waitUntil { module.scripts.isRunning(script.id) }

        module.stop()
        #expect(module.openingProfile == nil)
        #expect(module.pending == nil)
        try await waitUntil { !module.scripts.isRunning(script.id) }
        #expect(module.scripts.history.first?.status == .cancelled)
    }

    @Test func focusLauncherSwitchesPartAndSetsFlag() throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let module = f.makeModule()
        module.start()
        defer { module.stop() }
        module.query = "이전검색"
        module.showsHistory = true

        module.focusLauncher()
        #expect(module.part == .launcher)
        #expect(!module.showsHistory)
        #expect(module.query.isEmpty)
        #expect(module.wantsFocus)

        // wantsFocus가 켜져 있으면 didOpen()이 검색어를 지우지 않는다.
        module.query = "ㅅㅍ"
        module.didOpen()
        #expect(module.query == "ㅅㅍ")
    }

    @Test func stopCancelsLauncherScriptsEvenAfterLanguageChange() async throws {
        let f = try WorkspaceFixture()
        defer { f.cleanUp() }
        let slowPath = try f.makeScript("sleep 20", name: "slow-lang.sh")
        let script = RegisteredScript(name: "언어전환", path: slowPath, timeout: 30)
        var sourceName = "실행기"
        let module = WorkspaceModule(
            notices: f.notices,
            scripts: f.scripts,
            directory: f.data,
            open: { _ in },
            windowClient: WindowClient(isTrusted: { false }, requestTrust: {}, frames: { _ in [] }, place: { _, _ in .done }),
            screens: { [] },
            placementWait: .milliseconds(40),
            scan: { [] },
            scriptSource: { sourceName })
        module.start()
        try module.scripts.register(script)

        let entry = try #require(module.results.first { $0.id == "script:\(script.id)" })
        module.launch(entry)
        try await waitUntil { module.scripts.isRunning(script.id) }

        sourceName = "Launcher"
        module.stop()
        try await waitUntil { !module.scripts.isRunning(script.id) }
        #expect(module.scripts.history.first?.status == .cancelled)
    }
}
