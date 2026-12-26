import AppKit
import SwiftUI

/// 한 번에 여는 앱, 폴더, 파일, 웹 주소 묶음.
nonisolated struct WorkspaceProfile: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var targets: [OpenTarget] = []
    /// 앱을 연 뒤 저장한 창 위치로 되돌린다.
    var placesWindows = false
    var windows: [AppWindows] = []
}

@Observable
final class WorkspaceModule: NotchModule {
    enum Part: Hashable { case profiles, launcher, apps }

    /// 화면 아래에 잠깐 남는 결과 안내.
    struct Feedback: Equatable {
        var text: String
        var isFailure = false
        var isCopy = false
    }

    private struct Saved: Codable, Equatable {
        var profiles: [WorkspaceProfile] = []
        /// 실행기에 등록한 폴더, 파일, 주소, 앱.
        var items: [OpenTarget] = []
        /// 최근에 실행한 항목의 id. 최근 것이 앞이다.
        var recents: [String] = []
        /// 사용자가 고친 앱별 목록. 전에 저장한 파일에는 없다.
        var sheets: [AppSheet]?
    }

    static var source: String { L10n.tr("실행기") }

    let id = "workspace"
    var title: String { L10n.tr("작업 공간") }
    let symbol = "square.stack.3d.up.fill"
    let scripts: ScriptLibrary
    let rates: ExchangeRateStore

    var part = Part.profiles
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            selection = nil
            // 앞의 답을 복사했다는 안내가 새 답 아래에 남지 않게 한다.
            if feedback?.isCopy == true { feedback = nil }
        }
    }
    /// 화살표로 고른 항목. `nil`이면 첫 결과가 골라진 것이다.
    private(set) var selection: String?
    var showsHistory = false
    private(set) var feedback: Feedback?
    /// 방금 끝난 스크립트.
    private(set) var lastRun: ScriptRun?
    /// 실행해도 되는지 사용자의 대답을 기다리는 스크립트.
    private(set) var pending: RegisteredScript?
    private(set) var openingProfile: UUID?
    private(set) var apps: [LauncherEntry] = []
    private(set) var isScanning = false
    /// 검색 칸이 아직 받지 않은 포커스 요청.
    private(set) var wantsFocus = false
    private(set) var isTrusted = false
    private(set) var storeProblem: String?
    /// 노치를 열기 직전에 쓰던 앱. 이 앱이 앞에 있었으면 그 전의 앱이 남는다.
    private(set) var activeApp: (bundleID: String, name: String)?
    /// 앱별 화면에서 직접 고른 앱. `nil`이면 쓰던 앱을 보여 준다.
    var pickedApp: String?
    private var saved = Saved()

    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var scriptTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let store: JSONStore<Saved>
    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let open: (OpenTarget) async throws -> Void
    @ObservationIgnored private let windowClient: WindowClient
    @ObservationIgnored private let screens: () -> [CGRect]
    @ObservationIgnored private let placementWait: Duration
    @ObservationIgnored private let scan: @Sendable () -> [LauncherEntry]
    @ObservationIgnored private let scriptSource: () -> String
    @ObservationIgnored private let frontmostApp: () -> String?
    @ObservationIgnored private let copy: (String) -> Bool
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let zone: () -> TimeZone

    init(
        notices: NoticeCenter, scripts: ScriptLibrary, directory: URL = .myNotchData,
        open: @escaping (OpenTarget) async throws -> Void = { try await OpenTarget.open($0) },
        windowClient: WindowClient = .live,
        screens: @escaping () -> [CGRect] = { WindowLayout.screens() },
        placementWait: Duration = .seconds(10),
        scan: @escaping @Sendable () -> [LauncherEntry] = { LauncherEntry.scan(LauncherEntry.appFolders) },
        scriptSource: @escaping () -> String = { WorkspaceModule.source },
        frontmostApp: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
        copy: @escaping (String) -> Bool = {
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString($0, forType: .string)
        },
        now: @escaping () -> Date = Date.init,
        zone: @escaping () -> TimeZone = { .current },
        fetchRates: @escaping @Sendable () async throws -> ExchangeRates = { try await ExchangeRateDownload.fetch() }
    ) {
        self.notices = notices
        self.scripts = scripts
        store = JSONStore("workspace", directory: directory)
        self.open = open
        self.windowClient = windowClient
        self.screens = screens
        self.placementWait = placementWait
        self.scan = scan
        self.scriptSource = scriptSource
        self.frontmostApp = frontmostApp
        self.copy = copy
        self.now = now
        self.zone = zone
        rates = ExchangeRateStore(directory: directory, now: now, fetch: fetchRates)
    }

    var expandedView: AnyView { AnyView(WorkspaceView(module: self)) }
    var settingsView: AnyView? { AnyView(WorkspaceSettings(module: self)) }

    // MARK: 생명주기

    func start() {
        guard !isRunning else { return }
        isRunning = true
        scripts.load()
        rates.load()
        load()
    }

    func stop() {
        isRunning = false
        cancelOpening()
        rates.stop()
        scanTask?.cancel()
        (isScanning, pending) = (false, nil)
        for (id, task) in scriptTasks {
            task.cancel()
            scripts.cancel(id)
        }
        scriptTasks = [:]
    }

    func didOpen() {
        if !wantsFocus { query = "" }
        refreshTrust()
        scanApps()
        rates.refresh()
        pickedApp = nil
        // 노치는 앱을 활성화하지 않는 패널이라, 열린 뒤에도 쓰던 앱이 맨 앞이다.
        if let app = frontmostApp(), app != Bundle.main.bundleIdentifier { activeApp = (app, ContextSettings.name(app)) }
    }

    /// 실행기를 고르고, 화면이 나타나면 검색 칸이 포커스를 받게 한다.
    func focusLauncher() {
        part = .launcher
        showsHistory = false
        query = ""
        wantsFocus = true
    }

    func takeFocusRequest() -> Bool {
        defer { wantsFocus = false }
        return wantsFocus
    }

    private func scanApps() {
        guard isRunning, !isScanning else { return }
        isScanning = true
        scanTask = Task {
            let found = await Task.detached(priority: .userInitiated) { [scan] in scan() }.value
            guard !Task.isCancelled else { return }
            apps = found
            isScanning = false
        }
    }

    // MARK: 저장

    var profiles: [WorkspaceProfile] { saved.profiles }
    var items: [OpenTarget] { saved.items }

    private func load() {
        // 저장하지 못한 채 메모리에 남은 변경은 없다. `commit`은 저장한 뒤에만 바꾼다.
        saved = store.load() ?? Saved()
        storeProblem = switch store.problem {
        case .unreadable: L10n.tr("작업 공간 파일을 열 수 없습니다. 파일을 보호하려고 저장을 멈췄습니다")
        case .corrupt: L10n.tr("작업 공간 파일이 손상되어 따로 보관하고 새로 시작했습니다")
        case nil: nil
        }
    }

    /// 안내를 닫는다. 열지 못한 파일은 다시 읽어 본다.
    func dismissStoreProblem() {
        if store.problem == .unreadable { load() } else { storeProblem = nil }
    }

    /// 저장에 성공했을 때만 바꾼다. 파일을 열지 못한 동안에는 바꾼 것이 없으므로 다시 읽은 내용 위에 적용한다.
    @discardableResult
    private func commit(_ change: (inout Saved) -> Void) -> Bool {
        if store.problem == .unreadable { load() }
        var changed = saved
        change(&changed)
        guard changed != saved else { return true }
        do {
            try store.save(changed)
            saved = changed
            return true
        } catch {
            if store.problem != .unreadable { storeProblem = L10n.tr("작업 공간을 저장하지 못했습니다. 디스크 공간을 확인해 주세요") }
            return false
        }
    }

    /// 이름이 비었거나 저장하지 못하면 `false`.
    func save(_ profile: WorkspaceProfile) -> Bool {
        var profile = profile
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profile.name.isEmpty else { return false }
        // 프로필에서 뺀 앱의 창 위치는 남기지 않는다.
        profile.windows.removeAll { windows in !profile.targets.contains { $0.kind == .app && $0.value == windows.bundleID } }
        return commit { saved in
            if let index = saved.profiles.firstIndex(where: { $0.id == profile.id }) {
                saved.profiles[index] = profile
            } else {
                saved.profiles.append(profile)
            }
        }
    }

    func delete(_ profile: WorkspaceProfile) { commit { $0.profiles.removeAll { $0.id == profile.id } } }

    func add(_ targets: [OpenTarget]) {
        commit { saved in
            for target in targets where !saved.items.contains(where: { LauncherEntry.id($0) == LauncherEntry.id(target) }) { saved.items.append(target) }
        }
    }

    func remove(_ item: OpenTarget) { commit { $0.items.removeAll { $0.id == item.id } } }

    // MARK: 앱별 목록

    /// 사용자가 고친 목록이 먼저, 그대로 둔 기본 목록이 뒤.
    var sheets: [AppSheet] {
        let own = saved.sheets ?? []
        return own + AppSheet.builtIn.filter { sheet in !own.contains { $0.id == sheet.id } }.map { AppSheet(bundleID: $0.bundleID, name: $0.name) }
    }

    /// 지금 보여 줄 목록. 쓰던 앱의 목록이 없으면 `nil`.
    var currentSheet: AppSheet? {
        let id = pickedApp ?? activeApp?.bundleID
        return sheets.first { $0.id == id }
    }

    /// 사용자가 추가하거나 고친 것이 있는지. 없으면 지울 것도 없다.
    func isCustomized(_ sheet: AppSheet) -> Bool { saved.sheets?.contains { $0.id == sheet.id } == true }

    @discardableResult
    func save(_ sheet: AppSheet) -> Bool {
        commit { saved in
            var sheets = saved.sheets ?? []
            if let index = sheets.firstIndex(where: { $0.id == sheet.id }) { sheets[index] = sheet } else { sheets.append(sheet) }
            saved.sheets = sheets
        }
    }

    /// 기본 목록이 있는 앱은 기본값으로 돌아간다.
    func delete(_ sheet: AppSheet) { commit { $0.sheets?.removeAll { $0.id == sheet.id } } }

    // MARK: 프로필 실행

    /// 실패한 항목이 있어도 끝까지 열고, 열지 못한 것을 알린다.
    func run(_ profile: WorkspaceProfile) {
        guard isRunning, openingProfile == nil else { return }
        openingProfile = profile.id
        (feedback, lastRun) = (nil, nil)
        openTask = Task {
            var failed: [OpenTarget] = []
            for target in profile.targets {
                do { try await open(target) } catch { failed.append(target) }
                if Task.isCancelled { return }
            }
            var problems: [String] = []
            if !failed.isEmpty { problems.append(L10n.tr("열지 못함: %@", failed.map(\.name).joined(separator: ", "))) }
            if profile.placesWindows, !profile.windows.isEmpty {
                refreshTrust()
                if isTrusted {
                    let unplaced = await restore(profile.windows.filter { windows in !failed.contains { $0.value == windows.bundleID } })
                    if Task.isCancelled { return }
                    let names = profile.targets.filter { $0.kind == .app && unplaced.contains($0.value) }.map(\.name)
                    if !names.isEmpty { problems.append(L10n.tr("창 위치를 되돌리지 못함: %@", names.joined(separator: ", "))) }
                } else {
                    problems.append(L10n.tr("손쉬운 사용 권한이 없어 창 위치는 그대로 두었습니다"))
                }
            }
            openingProfile = nil
            finish(problems.isEmpty
                ? Feedback(text: L10n.tr("‘%@’ 프로필을 열었습니다", profile.name))
                : Feedback(text: problems.joined(separator: " · "), isFailure: true))
            notices.post(Notice(
                id: "workspace.profile", symbol: problems.isEmpty ? symbol : "exclamationmark.triangle.fill",
                text: problems.isEmpty ? L10n.tr("열기 완료") : L10n.tr("일부 실패"), priority: problems.isEmpty ? .status : .alert))
        }
    }

    /// 이미 연 항목은 그대로 둔다.
    func cancelOpening() {
        guard openingProfile != nil else { return }
        openTask?.cancel()
        openingProfile = nil
        finish(Feedback(text: L10n.tr("프로필 열기를 멈췄습니다")))
    }

    private func finish(_ feedback: Feedback?) { (self.feedback, lastRun) = (feedback, nil) }

    func dismissFeedback() { finish(nil) }

    // MARK: 창 위치

    func refreshTrust() { isTrusted = windowClient.isTrusted() }

    /// 창 위치 기능을 켤 때만 부른다.
    func requestTrust() {
        refreshTrust()
        if !isTrusted { windowClient.requestTrust() }
    }

    func openAccessibilitySettings() {
        let address = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        launch(OpenTarget(kind: .url, value: address, name: L10n.tr("시스템 설정")))
    }

    /// 프로필의 앱 중 창이 있는 것의 위치를 지금 것으로 바꾼다. 꺼져 있는 앱은 전에 저장한 위치를 남긴다.
    func captureWindows(of profile: WorkspaceProfile) async -> (profile: WorkspaceProfile, message: Feedback) {
        var profile = profile
        refreshTrust()
        guard isTrusted else { return (profile, Feedback(text: L10n.tr("손쉬운 사용 권한이 필요합니다"), isFailure: true)) }
        var count = 0
        var missing: [String] = []
        var seen: Set<String> = []
        // 창은 Bundle ID로 찾으므로 위치만 다른 같은 앱은 한 번만 센다.
        for target in profile.targets where target.kind == .app && seen.insert(target.value).inserted {
            let frames = await windowClient.frames(target.value)
            guard !frames.isEmpty else {
                missing.append(target.name)
                continue
            }
            count += frames.count
            profile.windows.removeAll { $0.bundleID == target.value }
            profile.windows.append(AppWindows(bundleID: target.value, frames: frames))
        }
        let note = missing.isEmpty ? "" : L10n.tr("창을 찾지 못함: %@", missing.joined(separator: ", "))
        guard count > 0 else { return (profile, Feedback(text: missing.isEmpty ? L10n.tr("프로필에 앱이 없습니다") : note, isFailure: true)) }
        return (profile, Feedback(text: [L10n.tr("창 %lld개의 위치를 기억했습니다", count), note].filter { !$0.isEmpty }.joined(separator: " · ")))
    }

    func saveWindows(of profile: WorkspaceProfile) async {
        let captured = await captureWindows(of: profile)
        // 기다리는 동안 설정에서 프로필을 고치거나 지웠을 수 있다.
        guard var latest = profiles.first(where: { $0.id == profile.id }) else { return }
        latest.windows = captured.profile.windows
        if save(latest) { finish(captured.message) }
    }

    /// 앱이 창을 만들 때까지 정한 시간만 기다린다. 되돌리지 못한 앱의 Bundle ID를 돌려준다.
    private func restore(_ windows: [AppWindows]) async -> Set<String> {
        let deadline = ContinuousClock.now + placementWait
        let screens = screens()
        var waiting = windows.map { AppWindows(bundleID: $0.bundleID, frames: $0.frames.map { WindowLayout.clamp($0, to: screens) }) }
        var failed: Set<String> = []
        while !waiting.isEmpty, !Task.isCancelled {
            let isLastTry = ContinuousClock.now >= deadline
            var next: [AppWindows] = []
            for app in waiting {
                switch await windowClient.place(app, isLastTry) {
                case .done: break
                case .notReady where !isLastTry: next.append(app)
                case .notReady, .failed: failed.insert(app.bundleID)
                }
            }
            waiting = next
            if !waiting.isEmpty { try? await Task.sleep(for: min(.milliseconds(300), placementWait)) }
        }
        return failed
    }

    // MARK: 실행기

    private var answer: LauncherEntry? {
        LauncherAnswer.answer(query, now: now(), zone: zone(), rates: rates.status).map { answer in
            LauncherEntry(
                id: "answer", name: answer.text, detail: [answer.copy == nil ? nil : query, answer.note].compactMap(\.self).joined(separator: " · "),
                action: answer.copy.map { .copy($0) } ?? .info)
        }
    }

    /// 검색어가 없으면 최근 항목부터 모두, 있으면 잘 맞는 순서로. 검색어가 식이나 질문이면 답이 맨 위다.
    var results: [LauncherEntry] {
        let own = saved.profiles.map { LauncherEntry(id: "profile:\($0.id)", name: $0.name, detail: L10n.tr("프로필 · 항목 %lld개", $0.targets.count), action: .profile($0.id)) }
            + saved.items.map { LauncherEntry($0) }
            + (saved.sheets ?? []).flatMap { sheet in sheet.bookmarks.map { LauncherEntry($0, source: L10n.tr("%@ 북마크", en: "%@ bookmark", sheet.name)) } }
            + scripts.scripts.map { LauncherEntry(id: "script:\($0.id)", name: $0.name, detail: $0.confirms ? L10n.tr("스크립트 · 확인 후 실행") : L10n.tr("스크립트", en: "Script"), action: .script($0.id)) }
        var ownIDs: Set<String> = []
        // 바로가기와 여러 앱의 북마크에 같은 것이 있을 수 있다.
        let unique = own.filter { ownIDs.insert($0.id).inserted }
        let ownPaths = Set(unique.compactMap(\.appPath))
        let recents = Dictionary(uniqueKeysWithValues: saved.recents.enumerated().map { ($1, $0) })
        let key = SearchKey(query)
        return (answer.map { [$0] } ?? []) + (unique + apps.filter { !ownIDs.contains($0.id) && $0.appPath.map(ownPaths.contains) != true }).enumerated()
            .compactMap { offset, entry in entry.score(key).map { (entry: entry, rank: ($0, recents[entry.id] ?? .max, offset)) } }
            .sorted { $0.rank < $1.rank }
            .map(\.entry)
    }

    func selected(in results: [LauncherEntry]) -> LauncherEntry? { results.first { $0.id == selection } ?? results.first }

    func moveSelection(by step: Int) {
        let results = results
        guard let current = selected(in: results), let index = results.firstIndex(where: { $0.id == current.id }) else { return }
        selection = results[min(max(index + step, 0), results.count - 1)].id
    }

    func launchSelected() {
        if let entry = selected(in: results) { launch(entry) }
    }

    func launch(_ entry: LauncherEntry) {
        guard isRunning else { return }
        switch entry.action {
        case .info: return
        case .copy(let text):
            let isCopied = copy(text)
            return finish(Feedback(
                text: isCopied ? L10n.tr("복사했습니다: %@", en: "Copied: %@", text) : L10n.tr("복사하지 못했습니다", en: "Could not copy"),
                isFailure: !isCopied, isCopy: true))
        default: break
        }
        commit { saved in
            saved.recents = Array(([entry.id] + saved.recents.filter { $0 != entry.id }).prefix(20))
        }
        finish(nil)
        pending = nil
        switch entry.action {
        case .open(let target): launch(target)
        case .profile(let id): if let profile = profiles.first(where: { $0.id == id }) { run(profile) }
        case .script(let id): runScript(id)
        case .copy, .info: break
        }
    }

    private func launch(_ target: OpenTarget) {
        Task {
            do { try await open(target) } catch {
                finish(Feedback(text: (error as? OpenTarget.Failure)?.localizedDescription ?? L10n.tr("%@을(를) 열지 못했습니다", target.name), isFailure: true))
            }
        }
    }

    private func runScript(_ id: UUID, confirmed: Bool = false) {
        if !confirmed, let script = scripts.scripts.first(where: { $0.id == id }), script.confirms {
            pending = script
            return
        }
        scriptTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer { scriptTasks[id] = nil }
            do {
                let run = try await scripts.run(id, source: scriptSource(), confirmed: confirmed)
                (feedback, lastRun) = (nil, run)
                guard isRunning, run.status != .cancelled else { return }
                let isSuccess = run.status == .success
                notices.post(Notice(
                    id: "workspace.script", symbol: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    text: isSuccess ? L10n.tr("실행 완료") : L10n.tr("실행 실패"), priority: isSuccess ? .status : .alert))
            } catch {
                finish(Feedback(text: error.localizedDescription, isFailure: true))
            }
        }
    }

    func answerPending(_ runs: Bool) {
        guard let script = pending else { return }
        pending = nil
        if runs { runScript(script.id, confirmed: true) }
    }
}
