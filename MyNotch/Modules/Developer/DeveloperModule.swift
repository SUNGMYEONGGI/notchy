import AppKit
import SwiftUI

/// 모듈이 시스템에 하는 일. 테스트와 화면 확인에서는 가짜로 바꾼다.
struct DeveloperSystem {
    var hasGit: () async -> Bool = { await GitClient().isAvailable() }
    var repository: (String) async throws -> RepositoryStatus = { try await GitClient().status(of: $0) }
    var ports: () async throws -> [ListeningPort] = { try await PortScanner.scan() }
    var docker: () async throws -> DockerStatus = { try await DockerClient().status() }
    var identity: (pid_t) -> ProcessIdentity? = { ProcessIdentity($0) }
    /// 성공하면 0, 실패하면 `errno`.
    var signal: (pid_t, Int32) -> Int32 = { kill($0, $1) == 0 ? 0 : errno }
    var application: (TerminalApp) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.rawValue) }
    var open: (URL, _ application: URL) async throws -> Void = {
        _ = try await NSWorkspace.shared.open([$0], withApplicationAt: $1, configuration: .init())
    }
    var openWeb: (OpenTarget) async throws -> Void = { try await OpenTarget.open($0) }
    var chooseFolders: @MainActor (_ message: String) async -> [URL] = { message in
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories, panel.allowsMultipleSelection) = (false, true, true)
        (panel.message, panel.prompt) = (message, L10n.tr("추가"))
        // Dock에 없는 앱은 먼저 활성화해야 창이 앞에 뜬다.
        NSApp.activate()
        return await panel.begin() == .OK ? panel.urls : []
    }
    /// 신호를 보낸 뒤 끝날 때까지 기다리는 시간.
    var exitTimeout = Duration.seconds(3)
    var processes: () async -> [RunningProcess] = { await RunningProcess.mine() }
    var processName: (pid_t) -> String? = { ProcessIdentity.name($0) }
    /// 끝나면 한 번 부른다. 돌려준 클로저로 그만둔다.
    var watchExit: (ProcessIdentity, @escaping @MainActor @Sendable () -> Void) -> () -> Void = { RunningProcess.watchExit(of: $0, $1) }
    var watchFolder: @MainActor (_ path: String, _ onChange: @escaping @MainActor ([String]) -> Void) -> (() -> Void)? = AutomationSources.live.watchFolder
    var copy: (String) -> Void = {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString($0, forType: .string)
    }
}

/// 저장소 상태, 열린 포트, 터미널 바로가기, Docker 상태는 화면을 열거나 새로고침할 때만 읽는다.
/// 작업 완료는 알림함 폴더와 고른 프로세스에서 신호가 올 때 알린다.
@Observable
final class DeveloperModule: NotchModule {
    enum Part: CaseIterable {
        case repositories, ports, terminal, docker, jobs
        var title: String {
            switch self {
            case .repositories: L10n.tr("저장소")
            case .ports: L10n.tr("포트")
            case .terminal: L10n.tr("터미널")
            case .docker: "Docker"
            case .jobs: L10n.tr("작업", en: "Jobs")
            }
        }
    }

    /// 등록한 것만 저장한다. 조회한 결과는 저장하지 않는다.
    struct Saved: Codable, Equatable {
        var repositories: [String] = []
        var folders: [String] = []
        var hosts: [SSHHost] = []
    }

    struct Termination: Equatable {
        var port: ListeningPort
        var isForced: Bool
    }

    let id = "developer"
    var title: String { L10n.tr("개발") }
    let symbol = "chevron.left.forwardslash.chevron.right"

    var part = Part.repositories {
        didSet {
            guard part != oldValue else { return }
            (message, confirming) = (nil, nil)
            refresh()
        }
    }
    private(set) var saved = Saved()
    private(set) var message: String?
    /// 저장된 목록을 읽지 못했을 때의 안내. 다시 열어도 사용자가 닫거나 읽힐 때까지 남는다.
    private(set) var loadProblem: String?
    private(set) var loading: Set<Part> = []

    private(set) var isGitMissing = false
    private(set) var repositories: [String: Result<RepositoryStatus, DeveloperProblem>] = [:]
    var selectedRepository: String?
    /// `nil`이면 아직 읽지 않았다.
    private(set) var ports: Result<[ListeningPort], DeveloperProblem>?
    private(set) var docker: Result<DockerStatus, DeveloperProblem>?
    /// 사용자의 확인을 기다리는 종료.
    private(set) var confirming: Termination?
    private(set) var terminals: [TerminalApp] = []
    var preferredTerminal: TerminalApp? {
        didSet { defaults.set(preferredTerminal?.rawValue, forKey: Self.terminalKey) }
    }

    /// 최근에 끝난 작업. 새것부터.
    private(set) var jobs: [JobReport] = []
    /// 끝나기를 기다리는 프로세스. 앱을 끄면 잊는다.
    private(set) var watched: [RunningProcess] = []
    /// `nil`이면 아직 읽지 않았다.
    private(set) var processes: [RunningProcess]?
    private(set) var sendsNotifications = false
    private(set) var isNotificationDenied = false

    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let notifications: SystemNotifications
    @ObservationIgnored private let jobStore: JSONStore<[JobReport]>
    @ObservationIgnored private let inbox: JobInbox
    @ObservationIgnored private var inboxTask: Task<Void, Never>?
    @ObservationIgnored private var stopInbox: (() -> Void)?
    @ObservationIgnored private var stopWatching: [ProcessIdentity: () -> Void] = [:]
    @ObservationIgnored private let store: JSONStore<Saved>
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let system: DeveloperSystem
    @ObservationIgnored private var tasks: [Part: Task<Void, Never>] = [:]
    @ObservationIgnored private var isChoosing = false
    private static let terminalKey = "developer.terminal"
    private static let notificationsKey = "developer.systemNotifications"
    static let maxJobs = 20, maxWatched = 10

    init(
        notices: NoticeCenter = NoticeCenter(), directory: URL = .myNotchData, defaults: UserDefaults = .standard,
        system: DeveloperSystem = DeveloperSystem(), notifications: SystemNotifications = .live
    ) {
        self.notices = notices
        self.notifications = notifications
        jobStore = JSONStore("developer-jobs", directory: directory)
        inbox = JobInbox(folder: directory.appending(path: "inbox", directoryHint: .isDirectory))
        store = JSONStore("developer", directory: directory)
        self.defaults = defaults
        self.system = system
    }

    var expandedView: AnyView { AnyView(DeveloperView(module: self)) }
    var settingsView: AnyView? { AnyView(DeveloperSettings(module: self)) }

    /// 고른 앱이 없어졌으면 설치된 다른 앱을 쓴다.
    var terminal: TerminalApp? { terminals.first { $0 == preferredTerminal } ?? terminals.first }

    func start() {
        preferredTerminal = defaults.string(forKey: Self.terminalKey).flatMap(TerminalApp.init)
        findTerminals()
        load()
        sendsNotifications = defaults.bool(forKey: Self.notificationsKey)
        jobs = jobStore.load() ?? []
        guard stopInbox == nil, inbox.prepare() else { return }
        stopInbox = system.watchFolder(inbox.folder.path) { [weak self] _ in self?.readInbox() }
        readInbox(atLaunch: true)
    }

    func stop() {
        tasks.values.forEach { $0.cancel() }
        (tasks, loading) = ([:], [])
        (message, confirming) = (nil, nil)
        (repositories, ports, docker, processes) = ([:], nil, nil, nil)
        stopInbox?()
        inboxTask?.cancel()
        (stopInbox, inboxTask) = (nil, nil)
        stopWatching.values.forEach { $0() }
        (stopWatching, watched) = ([:], [])
    }

    func didOpen() {
        (message, confirming) = (nil, nil)
        if store.problem == .unreadable { load() }
        findTerminals()
        refresh()
        // 폴더 감시가 시작되는 순간에 놓인 파일은 다음 변화 때까지 알려지지 않는다.
        if stopInbox != nil { readInbox() }
    }

    func dismissMessage() { (message, loadProblem) = (nil, nil) }

    private func findTerminals() { terminals = TerminalApp.allCases.filter { system.application($0) != nil } }

    // MARK: 저장

    private func load() {
        let value = store.load()
        switch store.problem {
        case .unreadable: loadProblem = L10n.tr("저장된 목록을 읽지 못했습니다. 파일은 그대로 있습니다")
        case .corrupt: loadProblem = L10n.tr("저장된 목록이 손상돼 파일을 따로 보관하고 새로 시작했습니다")
        case nil: loadProblem = nil
        }
        saved = value ?? Saved()
        if selectedRepository.map(saved.repositories.contains) != true { selectedRepository = saved.repositories.first }
    }

    /// 저장하지 못하면 바꾸지 않은 것으로 되돌린다.
    @discardableResult
    private func change(_ body: (inout Saved) -> Void) -> Bool {
        message = nil
        // 읽지 못한 목록 위에 저장하지 않도록 먼저 다시 읽는다.
        if store.problem == .unreadable { load() }
        guard store.problem != .unreadable else { return false }
        var next = saved
        body(&next)
        guard next != saved else { return true }
        do {
            try store.save(next)
        } catch {
            message = L10n.tr("저장하지 못해 목록을 바꾸지 않았습니다")
            return false
        }
        saved = next
        return true
    }

    // MARK: 등록

    func addFolders(to list: WritableKeyPath<Saved, [String]>) {
        guard !isChoosing else { return }
        isChoosing = true
        Task {
            let isRepository = list == \.repositories
            let urls = await system.chooseFolders(isRepository ? L10n.tr("상태를 볼 Git 저장소 폴더를 고르세요") : L10n.tr("터미널로 열 폴더를 고르세요"))
            isChoosing = false
            let added = urls.map(\.standardizedFileURL.path)
            guard !added.isEmpty, change({ saved in saved[keyPath: list] += added.filter { !saved[keyPath: list].contains($0) } }) else { return }
            if isRepository {
                selectedRepository = added[0]
                refresh()
            }
        }
    }

    func remove(_ path: String, from list: WritableKeyPath<Saved, [String]>) {
        guard change({ $0[keyPath: list].removeAll { $0 == path } }), list == \.repositories else { return }
        repositories[path] = nil
        if selectedRepository == path { selectedRepository = saved.repositories.first }
    }

    /// 주소가 형식에 맞지 않으면 `false`.
    func addHost(_ address: String, name: String = "") -> Bool {
        guard let host = SSHHost(address: address, name: name) else {
            message = L10n.tr("주소를 user@host:port 형식으로 적어 주세요. 비밀번호는 넣지 않습니다")
            return false
        }
        return change { $0.hosts.append(host) }
    }

    func remove(_ host: SSHHost) { change { $0.hosts.removeAll { $0.id == host.id } } }

    // MARK: 조회

    /// 지금 보고 있는 화면만 다시 읽는다. 화면마다 따로 읽으므로 하나가 실패하거나 느려도 다른 화면은 그대로다.
    func refresh() {
        switch part {
        case .repositories: refreshRepositories()
        case .ports: run(.ports) { [self] in
            let result = await Self.result(system.ports)
            guard !Task.isCancelled else { return }
            ports = result
        }
        case .docker: run(.docker) { [self] in
            let result = await Self.result(system.docker)
            guard !Task.isCancelled else { return }
            docker = result
        }
        case .jobs: run(.jobs) { [self] in
            let result = await system.processes()
            guard !Task.isCancelled else { return }
            processes = result
        }
        case .terminal: break
        }
    }

    private func refreshRepositories() {
        let paths = saved.repositories
        guard !paths.isEmpty else { return }
        run(.repositories) { [self] in
            let hasGit = await system.hasGit()
            guard !Task.isCancelled else { return }
            isGitMissing = !hasGit
            guard hasGit else { return }
            let jobs = paths.map { path in
                Task { [self] in
                    let result = await Self.result { [self] in try await system.repository(path) }
                    guard !Task.isCancelled, saved.repositories.contains(path) else { return }
                    repositories[path] = result
                }
            }
            await withTaskCancellationHandler {
                for job in jobs { await job.value }
            } onCancel: {
                for job in jobs { job.cancel() }
            }
        }
    }

    private func run(_ part: Part, _ work: @escaping () async -> Void) {
        tasks[part]?.cancel()
        loading.insert(part)
        tasks[part] = Task {
            await work()
            if !Task.isCancelled { loading.remove(part) }
        }
    }

    private static func result<Value>(_ work: () async throws -> Value) async -> Result<Value, DeveloperProblem> {
        do {
            return .success(try await work())
        } catch {
            return .failure(error as? DeveloperProblem ?? DeveloperProblem(error.localizedDescription))
        }
    }

    // MARK: 포트

    func openInBrowser(_ port: ListeningPort) {
        guard let target = OpenTarget.web("http://localhost:\(port.port)") else { return }
        perform { [system] in try await system.openWeb(target) }
    }

    func askToTerminate(_ port: ListeningPort) {
        guard port.canTerminate else { return }
        message = nil
        confirming = Termination(port: port, isForced: false)
    }

    func cancelTermination() { confirming = nil }

    /// 사용자가 확인한 종료를 실행한다. 확인한 것이 없으면 아무 일도 하지 않는다.
    func confirmTermination() {
        guard let request = confirming, let process = request.port.process, process.canTerminate else { return }
        confirming = nil
        let label = "\(request.port.name)(\(process.pid))"
        // 확인하는 사이 PID가 다른 프로세스로 넘어갔을 수 있어, 보내기 직전에 시작 시각까지 비교한다.
        guard system.identity(process.pid) == process else {
            message = L10n.tr("%@은(는) 이미 끝나 신호를 보내지 않았습니다", label)
            return refresh()
        }
        let error = system.signal(process.pid, request.isForced ? SIGKILL : SIGTERM)
        guard error == 0 || error == ESRCH else {
            message = L10n.tr("%@을(를) 종료하지 못했습니다: %@", label, String(cString: strerror(error)))
            return
        }
        run(.ports) { [self] in
            let deadline = ContinuousClock.now + system.exitTimeout
            while system.identity(process.pid) == process, ContinuousClock.now < deadline, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
            let isAlive = system.identity(process.pid) == process
            let result = await Self.result(system.ports)
            guard !Task.isCancelled else { return }
            ports = result
            // 포트를 놓았거나 사용자가 다른 화면으로 옮겼으면 다시 묻지 않는다.
            guard isAlive, part == .ports, case .success(let ports) = result, ports.contains(where: { $0.id == request.port.id }) else { return }
            // 이미 강제로 끝내려 했다면 더 할 수 있는 일이 없다.
            if request.isForced {
                message = L10n.tr("%@이(가) 아직 끝나지 않았습니다", label)
            } else if confirming == nil {
                confirming = Termination(port: request.port, isForced: true)
            }
        }
    }

    // MARK: 작업 알림

    /// 알림함에 쌓인 것을 읽어 알린다. 한꺼번에 여러 개면 하나로 묶는다.
    private func readInbox(atLaunch: Bool = false) {
        let previous = inboxTask
        inboxTask = Task { [weak self, inbox] in
            await previous?.value
            var reports: [JobReport] = [], hasMore = true
            while hasMore, !Task.isCancelled {
                let batch = await inbox.drain()
                hasMore = batch.hasMore
                guard let self, !batch.reports.isEmpty else { continue }
                reports += batch.reports
                // 파일은 이미 지웠으므로 그사이 멈췄어도 기록은 남긴다.
                record(batch.reports)
                if !Task.isCancelled { announce(reports, atLaunch: atLaunch) }
            }
        }
    }

    private func record(_ reports: [JobReport]) {
        jobs = Array((reports + jobs).sorted { $0.date > $1.date }.prefix(Self.maxJobs))
        saveJobs()
    }

    func clearJobs() {
        jobs = []
        saveJobs()
    }

    private func saveJobs() {
        do { try jobStore.save(jobs) } catch { message = L10n.tr("완료 목록을 저장하지 못했습니다", en: "Couldn't save the finished jobs") }
    }

    private func announce(_ reports: [JobReport], atLaunch: Bool = false) {
        let failures = reports.count { $0.status == .failure }
        var text = reports[0].headline, symbol = reports[0].symbol
        var body = [reports[0].elapsed, reports[0].detail].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        if reports.count > 1 {
            text = atLaunch
                ? L10n.tr("꺼진 동안 작업 %lld개 끝남", en: "%lld jobs finished while away", reports.count) : L10n.tr("작업 %lld개 끝남", en: "%lld jobs finished", reports.count)
            symbol = failures > 0 ? "xmark.circle.fill" : "checkmark.circle.fill"
            body = failures > 0 ? L10n.tr("%lld개 실패", en: "%lld failed", failures) : ""
        }
        notices.post(Notice(id: "developer.job", symbol: symbol, text: text, priority: .alert, duration: 8))
        guard sendsNotifications else { return }
        // 묶음을 이어 읽는 동안에는 같은 알림을 고친다.
        let id = "developer.job.\(reports[0].id)"
        Task { [notifications] in
            do { try await notifications.notify(id, text, body) } catch { isNotificationDenied = true }
        }
    }

    /// 켤 때만 권한을 묻는다.
    func setSendsNotifications(_ isOn: Bool) {
        isNotificationDenied = false
        guard isOn else { return saveSendsNotifications(false) }
        Task {
            let isAllowed = await notifications.authorize()
            isNotificationDenied = !isAllowed
            saveSendsNotifications(isAllowed)
        }
    }

    private func saveSendsNotifications(_ isOn: Bool) {
        sendsNotifications = isOn
        defaults.set(isOn, forKey: Self.notificationsKey)
    }

    /// 앱에 들어 있는 `mynotch-notify`의 경로를 복사한다. 셸 설정은 고치지 않는다.
    func copyScriptPath() {
        guard let path = Bundle.main.path(forResource: "mynotch-notify", ofType: nil) else { return }
        system.copy(path)
    }

    // MARK: 프로세스 감시

    /// 지켜보기 시작했으면 `true`.
    func watch(pid text: String) -> Bool {
        message = nil
        guard let pid = pid_t(text.trimmingCharacters(in: .whitespaces)), pid > 1 else {
            message = L10n.tr("PID는 1보다 큰 숫자로 적어 주세요", en: "Enter a PID greater than 1")
            return false
        }
        guard let identity = system.identity(pid) else {
            message = system.signal(pid, 0) == EPERM
                ? L10n.tr("다른 사용자의 프로세스는 볼 수 없습니다", en: "Can't watch another user's process")
                : L10n.tr("PID %d는 실행 중이 아닙니다", en: "PID %d isn't running", pid)
            return false
        }
        guard identity.canTerminate else {
            message = L10n.tr("이 프로세스는 볼 수 없습니다", en: "Can't watch this process")
            return false
        }
        return watch(RunningProcess(identity: identity, name: system.processName(pid) ?? "PID \(pid)"))
    }

    @discardableResult
    func watch(_ process: RunningProcess) -> Bool {
        message = nil
        guard !watched.contains(where: { $0.id == process.id }) else { return true }
        guard watched.count < Self.maxWatched else {
            message = L10n.tr("한 번에 %lld개까지 볼 수 있습니다", en: "You can watch up to %lld at a time", Self.maxWatched)
            return false
        }
        // 목록을 본 뒤 끝났거나 PID가 다른 프로세스로 넘어갔을 수 있다.
        guard process.identity.canTerminate, system.identity(process.pid) == process.identity else {
            message = L10n.tr("%@은(는) 이미 끝났습니다", en: "%@ has already ended", process.name)
            processes?.removeAll { $0.id == process.id }
            return false
        }
        watched.append(process)
        stopWatching[process.id] = system.watchExit(process.identity) { [weak self] in self?.finish(process) }
        return true
    }

    func stopWatching(_ process: RunningProcess) {
        watched.removeAll { $0.id == process.id }
        stopWatching.removeValue(forKey: process.id)?()
    }

    private func finish(_ process: RunningProcess) {
        guard watched.contains(where: { $0.id == process.id }) else { return }
        stopWatching(process)
        processes?.removeAll { $0.id == process.id }
        guard let report = JobReport(
            title: L10n.tr("%@ 끝남", en: "%@ ended", process.name), status: .info, detail: "PID \(process.pid)",
            seconds: Date().timeIntervalSince(process.startedAt)) else { return }
        record([report])
        announce([report])
    }

    // MARK: 터미널

    func openTerminal(at path: String) {
        guard let app = terminal.flatMap(system.application) else { return message = L10n.tr("터미널 앱을 찾지 못했습니다") }
        perform { [system] in
            // 등록한 뒤 폴더 자리에 스크립트 파일이 생기면 터미널이 그것을 실행한다.
            guard await Self.isFolder(path) else { throw DeveloperProblem(L10n.tr("폴더를 찾지 못했습니다: %@", (path as NSString).lastPathComponent)) }
            try await system.open(URL(filePath: path, directoryHint: .isDirectory), app)
        }
    }

    func connect(_ host: SSHHost) {
        guard let app = terminal.flatMap(system.application) else { return message = L10n.tr("터미널 앱을 찾지 못했습니다") }
        guard let url = host.url else { return message = L10n.tr("%@의 주소가 올바르지 않아 열지 않았습니다", host.name) }
        perform { [system] in try await system.open(url, app) }
    }

    @concurrent private nonisolated static func isFolder(_ path: String) async -> Bool { isExistingFolder(path) }

    private func perform(_ work: @escaping () async throws -> Void) {
        message = nil
        Task {
            do { try await work() } catch {
                message = (error as? DeveloperProblem)?.errorDescription ?? L10n.tr("열지 못했습니다: %@", error.localizedDescription)
            }
        }
    }
}
