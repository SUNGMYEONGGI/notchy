import AppKit
import Foundation
import SwiftUI

/// 일정, 앱 전환, 폴더 변경, 기기 이벤트에 반응해 알림·열기·스크립트를 실행하는 자동화 모듈.
@Observable
final class AutomationModule: NotchModule {
    static let logLimit = 100
    private static let enabledKey = "automation.enabled"
    private static let confirmNoticeID = "automation.confirm"
    private static let pausedNoticeID = "automation.paused"
    private static let cooldownLogInterval: TimeInterval = 10
    private static var directScriptSource: String { L10n.tr("자동화") }

    let id = "automation"
    var title: String { L10n.tr("자동화") }
    let symbol = "bolt.fill"

    let notices: NoticeCenter
    let scripts: ScriptLibrary
    let tidy: FolderTidy

    /// 전체 자동화 실행 허용(킬 스위치). 꺼지면 즉시 모든 감시·실행·확인 대기를 정리한다.
    var isAutomationEnabled: Bool {
        didSet {
            defaults.set(isAutomationEnabled, forKey: Self.enabledKey)
            guard oldValue != isAutomationEnabled else { return }
            if isAutomationEnabled {
                if isStarted { armWatchers() }
            } else {
                deactivateAll()
            }
        }
    }

    private(set) var rules: [AutomationRule] = []
    /// 최신 기록이 앞에 온다.
    private(set) var logs: [AutomationLog] = []
    private(set) var pending: [PendingConfirmation] = []
    var pendingScript: RegisteredScript?
    private(set) var runningRules: Set<UUID> = []
    private(set) var problem: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let sources: AutomationSources
    @ObservationIgnored private let open: (OpenTarget) async throws -> Void
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let uptime: () -> TimeInterval
    @ObservationIgnored private let calendar: () -> Calendar
    @ObservationIgnored private let ruleStore: JSONStore<[AutomationRule]>
    @ObservationIgnored private let logStore: JSONStore<[AutomationLog]>

    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var watcherCancels: [() -> Void] = []
    @ObservationIgnored private var scheduleCancels: [UUID: () -> Void] = [:]
    @ObservationIgnored private var timeZoneToken: (any NSObjectProtocol)?
    @ObservationIgnored private var runningTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var runningScriptsByRule: [UUID: UUID] = [:]
    @ObservationIgnored private var directScriptTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var lastTriggered: [UUID: TimeInterval] = [:]
    @ObservationIgnored private var lastCooldownLog: [UUID: TimeInterval] = [:]

    var compact: CompactContent? {
        if !pending.isEmpty { return CompactContent(symbol: "exclamationmark.triangle.fill", text: L10n.tr("확인 %lld", pending.count)) }
        if !runningRules.isEmpty { return CompactContent(symbol: "bolt.fill", text: L10n.tr("실행 %lld", runningRules.count)) }
        return nil
    }

    var expandedView: AnyView { AnyView(AutomationView(module: self)) }
    var settingsView: AnyView? { AnyView(AutomationSettings(module: self)) }

    init(
        notices: NoticeCenter,
        scripts: ScriptLibrary,
        tidy: FolderTidy? = nil,
        directory: URL = .myNotchData,
        defaults: UserDefaults = .standard,
        sources: AutomationSources = .live,
        open: @escaping (OpenTarget) async throws -> Void = { try await OpenTarget.open($0) },
        now: @escaping () -> Date = Date.init,
        uptime: @escaping () -> TimeInterval = { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 },
        calendar: @escaping () -> Calendar = { .current }
    ) {
        self.notices = notices
        self.scripts = scripts
        self.tidy = tidy ?? FolderTidy(directory: directory)
        self.defaults = defaults
        self.sources = sources
        self.open = open
        self.now = now
        self.uptime = uptime
        self.calendar = calendar
        ruleStore = JSONStore("automation", directory: directory)
        logStore = JSONStore("automation-logs", directory: directory)
        isAutomationEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    // MARK: 생명주기

    func load() {
        scripts.load()
        guard !isLoaded else { return }
        isLoaded = true
        rules = ruleStore.load() ?? []
        logs = logStore.load() ?? []
        reportProblems()
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        load()
        if isAutomationEnabled { armWatchers() }
        // 예약은 절대 시각이라 시간대를 옮기면 다시 계산해야 한다.
        timeZoneToken = NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rearmIfRunning() }
        }
    }

    func stop() {
        isStarted = false
        if let timeZoneToken { NotificationCenter.default.removeObserver(timeZoneToken) }
        timeZoneToken = nil
        stopWatchers()
        cancelAllTasks()
        pending.removeAll()
        pendingScript = nil
        notices.cancel(id: Self.confirmNoticeID)
    }

    func stopAllAutomation() {
        if isAutomationEnabled {
            isAutomationEnabled = false
        } else {
            deactivateAll()
        }
    }

    private func deactivateAll() {
        stopWatchers()
        cancelAllTasks()
        pending.removeAll()
        pendingScript = nil
        notices.cancel(id: Self.confirmNoticeID)
    }

    private func cancelAllTasks() {
        // 각 Task가 실제로 종료·기록한 뒤에 runningRules에서 내려 중복 실행 경합을 막는다.
        for task in runningTasks.values { task.cancel() }
        for scriptID in runningScriptsByRule.values { scripts.cancel(scriptID) }
        for (scriptID, task) in directScriptTasks {
            task.cancel()
            scripts.cancel(scriptID)
        }
    }

    func dismissProblem() {
        problem = nil
        if ruleStore.problem == .unreadable {
            let merged = merged(rules, with: ruleStore)
            if ruleStore.problem != .unreadable {
                rules = merged
                _ = commitRules(rules)
            }
        }
        if logStore.problem == .unreadable {
            let merged = merged(logs, with: logStore)
            if logStore.problem != .unreadable {
                logs = merged
                saveLogs()
            }
        }
        reportProblems()
    }

    // MARK: 규칙 관리

    @discardableResult
    func saveRule(_ rule: AutomationRule) -> Bool {
        var rule = normalized(rule)
        var changed = rules
        let index = changed.firstIndex(where: { $0.id == rule.id })
        let previous = index.map { changed[$0] }
        if let index, let previous {
            if !previous.isEnabled && rule.isEnabled { rule.consecutiveFailures = 0 }
            changed[index] = rule
            lastTriggered[rule.id] = nil
            lastCooldownLog[rule.id] = nil
        } else {
            changed.append(rule)
        }
        guard commitRules(changed) else { return false }
        if !rule.isEnabled {
            cancel(rule.id)
            removePending(for: rule.id)
        } else if let previous, previous.action != rule.action {
            removePending(for: rule.id)
        }
        rearmIfRunning()
        return true
    }

    func setRuleEnabled(_ id: UUID, _ enabled: Bool) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        var changed = rules
        changed[index].isEnabled = enabled
        if enabled { changed[index].consecutiveFailures = 0 }
        guard commitRules(changed) else { return }
        if !enabled {
            cancel(id)
            removePending(for: id)
        }
        rearmIfRunning()
    }

    @discardableResult
    func deleteRule(_ id: UUID) -> Bool {
        cancel(id)
        removePending(for: id)
        let changed = rules.filter { $0.id != id }
        guard commitRules(changed) else { return false }
        lastTriggered[id] = nil
        lastCooldownLog[id] = nil
        rearmIfRunning()
        return true
    }

    func clearLogs() {
        logs.removeAll()
        saveLogs()
    }

    // MARK: 실행 / 취소 / 확인 / 테스트

    func runNow(_ id: UUID) {
        guard let rule = rules.first(where: { $0.id == id }) else { return }
        trigger(rule, reason: L10n.tr("수동 실행"), ignoreCooldown: true)
    }

    func cancel(_ ruleID: UUID) {
        runningTasks[ruleID]?.cancel()
        if let scriptID = runningScriptsByRule[ruleID] { scripts.cancel(scriptID) }
    }

    func approvePending(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        let item = pending.remove(at: index)
        updateConfirmNotice()
        guard isAutomationEnabled, let rule = rules.first(where: { $0.id == item.ruleID }) else { return }
        trigger(rule, reason: item.triggerSummary, bypassConfirmation: true, ignoreCooldown: true)
    }

    func dismissPending(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        let item = pending.remove(at: index)
        updateConfirmNotice()
        appendLog(AutomationLog(
            ruleID: item.ruleID,
            ruleName: item.ruleName,
            triggerSummary: item.triggerSummary,
            startedAt: now(),
            endedAt: now(),
            status: .cancelled,
            detail: L10n.tr("실행 확인을 취소했습니다")
        ))
    }

    /// 부작용 없이 조건·대상·스크립트 상태만 점검하고 `.dryRun` 기록을 남긴다.
    @discardableResult
    func dryRun(_ rule: AutomationRule) -> DryRunResult {
        var warnings: [String] = []
        var isReady = true

        if !isAutomationEnabled {
            warnings.append(L10n.tr("전체 자동화가 중지되어 있습니다"))
        }
        if rule.isAutoPaused {
            warnings.append(L10n.tr("연속 실패로 자동 중지된 규칙입니다"))
        } else if !rule.isEnabled {
            warnings.append(L10n.tr("비활성화된 규칙입니다"))
        }

        if rule.cooldownSeconds > 0, let last = lastTriggered[rule.id] {
            let elapsed = uptime() - last
            if elapsed < TimeInterval(rule.cooldownSeconds) {
                let remaining = Int(ceil(TimeInterval(rule.cooldownSeconds) - elapsed))
                warnings.append(L10n.tr("쿨다운 대기 중 (%lld초 남음)", remaining))
            }
        }

        var triggerPart = rule.trigger.shortSummary
        switch rule.trigger {
        case .schedule(let hour, let minute, let weekdays):
            if let next = ScheduleMath.nextFireDate(hour: hour, minute: minute, weekdays: weekdays, after: now(), in: calendar()) {
                triggerPart = L10n.tr("다음 예정 %@", Self.shortDateTime(next, calendar: calendar()))
            } else {
                isReady = false
                warnings.append(L10n.tr("다음 실행 시각을 계산할 수 없습니다"))
            }
        case .appActivated(let bundleID):
            if bundleID.isEmpty {
                isReady = false
                warnings.append(L10n.tr("감시할 앱이 지정되지 않았습니다"))
            } else if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) == nil {
                warnings.append(L10n.tr("앱을 찾지 못했습니다 (%@)", bundleID))
            }
        case .folderChanged(let path, _):
            var isDirectory: ObjCBool = false
            if path.isEmpty || !FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
                isReady = false
                warnings.append(L10n.tr("폴더를 찾지 못했습니다"))
            } else if !isDirectory.boolValue {
                isReady = false
                warnings.append(L10n.tr("선택한 경로가 폴더가 아닙니다"))
            }
        case .device:
            break
        }

        switch rule.action {
        case .notice(let text):
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                isReady = false
                warnings.append(L10n.tr("알림 문구가 비어 있습니다"))
            }
        case .open(let target):
            switch target.kind {
            case .app:
                if NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.value) == nil {
                    isReady = false
                    warnings.append(L10n.tr("열 앱을 찾지 못했습니다 (%@)", target.name))
                }
            case .path:
                if !FileManager.default.fileExists(atPath: target.value) {
                    isReady = false
                    warnings.append(L10n.tr("열 파일이나 폴더를 찾지 못했습니다"))
                }
            case .url:
                guard let url = URL(string: target.value),
                      let scheme = url.scheme?.lowercased(),
                      !["file", "javascript", "data"].contains(scheme),
                      !["http", "https"].contains(scheme) || !(url.host() ?? "").isEmpty else {
                    isReady = false
                    warnings.append(L10n.tr("열 수 없는 주소입니다"))
                    break
                }
            }
        case .runScript(let scriptID):
            guard let script = scripts.scripts.first(where: { $0.id == scriptID }) else {
                isReady = false
                warnings.append(L10n.tr("등록된 스크립트를 찾지 못했습니다"))
                break
            }
            do {
                try ScriptLibrary.check(script.path)
            } catch {
                isReady = false
                warnings.append(error.localizedDescription)
            }
            if script.confirms {
                warnings.append(L10n.tr("스크립트 실행 전 확인이 필요합니다"))
            }
        case .tidyFolder(let path):
            if !Self.isFolder(path) {
                isReady = false
                warnings.append(L10n.tr("정리할 폴더를 찾지 못했습니다", en: "The folder to tidy was not found"))
            } else {
                warnings.append(L10n.tr("옮길 목록은 기록에 남깁니다", en: "The files that would move are listed in the logs"))
            }
        }

        if rule.requiresConfirmation {
            warnings.append(L10n.tr("규칙 실행 전 확인이 필요합니다"))
        }

        let summary = isReady
            ? L10n.tr("실행 가능 · %@ → %@", triggerPart, rule.action.summary(scripts: scripts.scripts))
            : L10n.tr("점검 필요 · %@", warnings.first ?? L10n.tr("설정을 확인해 주세요"))
        let detail = warnings.isEmpty ? summary : "\(summary) (\(warnings.joined(separator: ", ")))"
        let result = DryRunResult(isReady: isReady, summary: summary, warnings: warnings)

        func log(_ detail: String) {
            appendLog(AutomationLog(
                ruleID: rule.id,
                ruleName: rule.name,
                triggerSummary: L10n.tr("테스트"),
                startedAt: now(),
                endedAt: now(),
                status: .dryRun,
                detail: detail
            ))
        }
        if case .tidyFolder(let path) = rule.action, isReady {
            // 폴더를 읽는 동안 화면이 멈추지 않도록 목록은 다 읽은 뒤에 적는다.
            Task { log("\(detail)\n\(await tidyPreview(path))") }
        } else {
            log(detail)
        }
        return result
    }

    private func tidyPreview(_ path: String) async -> String {
        do {
            let files = try await tidy.plan(path).files
            // 기록은 끝의 4,000자만 남으므로 앞부분이 잘리지 않을 만큼만 적는다.
            let shown = files.prefix(30).map { "\($0.name) → \($0.category.title)" }
            let rest = files.count > shown.count ? [L10n.tr("그 외 %lld개", en: "%lld more", files.count - shown.count)] : []
            return ([L10n.tr("옮길 파일 %lld개", en: "%lld files to move", files.count)] + shown + rest).joined(separator: "\n")
        } catch {
            return error.localizedDescription
        }
    }

    private static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    // MARK: 스크립트 탭 직접 실행

    func requestRunScript(_ script: RegisteredScript) {
        guard isAutomationEnabled, !scripts.isRunning(script.id) else { return }
        if script.confirms {
            pendingScript = script
        } else {
            runScriptDirectly(script, confirmed: false)
        }
    }

    func confirmPendingScript() {
        guard let script = pendingScript else { return }
        pendingScript = nil
        guard isAutomationEnabled else { return }
        runScriptDirectly(script, confirmed: true)
    }

    func cancelPendingScript() {
        pendingScript = nil
    }

    func cancelScript(_ id: UUID) {
        directScriptTasks[id]?.cancel()
        scripts.cancel(id)
    }

    private func runScriptDirectly(_ script: RegisteredScript, confirmed: Bool) {
        let startedAt = now()
        directScriptTasks[script.id] = Task { [weak self] in
            guard let self else { return }
            do {
                let run = try await scripts.run(script.id, source: Self.directScriptSource, confirmed: confirmed)
                let status: AutomationLog.Status = switch run.status {
                case .success: .success
                case .cancelled: .cancelled
                default: .failed
                }
                appendLog(AutomationLog(
                    ruleID: nil,
                    ruleName: script.name,
                    triggerSummary: L10n.tr("수동 실행"),
                    startedAt: startedAt,
                    endedAt: run.end ?? now(),
                    status: status,
                    detail: run.output.isEmpty ? run.status.text : run.output
                ))
            } catch {
                appendLog(AutomationLog(
                    ruleID: nil,
                    ruleName: script.name,
                    triggerSummary: L10n.tr("수동 실행"),
                    startedAt: startedAt,
                    endedAt: now(),
                    status: .failed,
                    detail: error.localizedDescription
                ))
            }
            directScriptTasks[script.id] = nil
        }
    }

    // MARK: 감시 연결

    private func rearmIfRunning() {
        guard isStarted, isAutomationEnabled else { return }
        armWatchers()
    }

    private func armWatchers() {
        stopWatchers()
        let enabledRules = rules.filter(\.isEnabled)
        guard !enabledRules.isEmpty else { return }

        if enabledRules.contains(where: { if case .appActivated = $0.trigger { true } else { false } }) {
            let cancel = sources.observeAppActivation { [weak self] bundleID in
                self?.handleAppActivated(bundleID)
            }
            watcherCancels.append(cancel)
        }

        if enabledRules.contains(where: { if case .device = $0.trigger { true } else { false } }) {
            let cancel = sources.observeDevice { [weak self] event in
                self?.handleDeviceEvent(event)
            }
            watcherCancels.append(cancel)
        }

        let watchedPaths = Set(enabledRules.compactMap { rule -> String? in
            if case .folderChanged(let path, _) = rule.trigger, !path.isEmpty { return path }
            return nil
        }).sorted()
        for path in watchedPaths {
            if let cancel = sources.watchFolder(path, { [weak self] files in
                self?.handleFolderChanged(path: path, files: files)
            }) {
                watcherCancels.append(cancel)
            }
        }

        for rule in enabledRules {
            if case .schedule = rule.trigger {
                scheduleNext(for: rule, after: now())
            }
        }
    }

    private func scheduleNext(for rule: AutomationRule, after reference: Date) {
        guard isStarted, isAutomationEnabled,
              case .schedule(let hour, let minute, let weekdays) = rule.trigger,
              let fireDate = ScheduleMath.nextFireDate(hour: hour, minute: minute, weekdays: weekdays, after: reference, in: calendar()) else {
            return
        }
        let ruleID = rule.id
        scheduleCancels.removeValue(forKey: ruleID)?()
        let cancelTimer = sources.scheduleTimer(fireDate) { [weak self] in
            guard let self, isStarted, isAutomationEnabled,
                  let current = rules.first(where: { $0.id == ruleID && $0.isEnabled }) else { return }
            scheduleCancels.removeValue(forKey: ruleID)?()
            trigger(current, reason: current.trigger.shortSummary)
            scheduleNext(for: current, after: max(now(), fireDate))
        }
        scheduleCancels[ruleID] = cancelTimer
    }

    private func stopWatchers() {
        let cancels = watcherCancels
        let timers = Array(scheduleCancels.values)
        watcherCancels.removeAll()
        scheduleCancels.removeAll()
        for cancel in cancels { cancel() }
        for cancel in timers { cancel() }
    }

    private func handleAppActivated(_ bundleID: String) {
        guard isAutomationEnabled else { return }
        for rule in rules where rule.isEnabled {
            if case .appActivated(let target) = rule.trigger, target == bundleID {
                trigger(rule, reason: L10n.tr("%@ 전환", AutomationAppName.displayName(for: bundleID)))
            }
        }
    }

    private func handleDeviceEvent(_ event: DeviceEvent) {
        guard isAutomationEnabled else { return }
        for rule in rules where rule.isEnabled {
            if case .device(let target) = rule.trigger, target == event {
                trigger(rule, reason: event.title)
            }
        }
    }

    private func handleFolderChanged(path: String, files: [String]) {
        guard isAutomationEnabled else { return }
        for rule in rules where rule.isEnabled {
            guard case .folderChanged(let rulePath, let extensions) = rule.trigger, rulePath == path else { continue }
            let filter = Set(AutomationTrigger.normalizedExtensions(extensions))
            var matched = filter.isEmpty
                ? files
                : files.filter { filter.contains(URL(filePath: $0).pathExtension.lowercased()) }
            // 정리하면 분류 폴더가 바뀐다. 그 변화로 같은 규칙이 다시 실행되지 않게 한다.
            let isTidy = if case .tidyFolder = rule.action { true } else { false }
            if isTidy { matched.removeAll(where: TidyCategory.folderNames.contains) }
            guard !matched.isEmpty else { continue }
            let sample = matched.prefix(3).joined(separator: ", ")
            let summary = matched.count > 3 ? L10n.tr("%@ 외 %lld개", sample, matched.count - 3) : sample
            let reason = L10n.tr("변경 · %@", summary)
            if isTidy { scheduleTidy(rule.id, reason: reason) } else { trigger(rule, reason: reason) }
        }
    }

    /// 방금 바뀐 파일은 정리에서 빠지므로, 마지막 변경에서 그 시간이 지난 뒤 실행한다. 옮길 것이 없으면 확인도 묻지 않는다.
    /// ponytail: 규칙을 저장하거나 앱을 끄면 기다리던 실행은 사라지고 다음 변경 때 함께 정리한다.
    private func scheduleTidy(_ ruleID: UUID, reason: String) {
        scheduleCancels.removeValue(forKey: ruleID)?()
        scheduleCancels[ruleID] = sources.scheduleTimer(now().addingTimeInterval(FolderTidy.settleTime + 1)) { [weak self] in
            self?.scheduleCancels[ruleID] = nil
            Task { [weak self] in
                guard let self, case .tidyFolder(let path) = rules.first(where: { $0.id == ruleID })?.action else { return }
                let plan = try? await tidy.plan(path)
                guard isStarted, isAutomationEnabled, let rule = rules.first(where: { $0.id == ruleID && $0.isEnabled }) else { return }
                // 아직 쓰는 중인 파일은 폴더에 새 변경을 일으키지 않으므로 다시 기다린다. 그 사이 새 변경이 있었으면 이미 기다리고 있다.
                if plan?.recent.isEmpty == false, scheduleCancels[ruleID] == nil { scheduleTidy(ruleID, reason: reason) }
                if plan?.files.isEmpty != true { trigger(rule, reason: reason) }
            }
        }
    }

    // MARK: 규칙 실행 엔진

    private func trigger(
        _ rule: AutomationRule,
        reason: String,
        bypassConfirmation: Bool = false,
        ignoreCooldown: Bool = false
    ) {
        guard isAutomationEnabled else { return }

        if runningRules.contains(rule.id) {
            appendLog(AutomationLog(
                ruleID: rule.id,
                ruleName: rule.name,
                triggerSummary: reason,
                startedAt: now(),
                endedAt: now(),
                status: .skippedDuplicate,
                detail: L10n.tr("이미 실행 중이어서 건너뛰었습니다")
            ))
            return
        }

        let currentUptime = uptime()
        if !ignoreCooldown, rule.cooldownSeconds > 0, let last = lastTriggered[rule.id] {
            let elapsed = currentUptime - last
            if elapsed < TimeInterval(rule.cooldownSeconds) {
                let lastLogged = lastCooldownLog[rule.id]
                if lastLogged == nil || currentUptime - lastLogged! >= Self.cooldownLogInterval {
                    lastCooldownLog[rule.id] = currentUptime
                    let remaining = Int(ceil(TimeInterval(rule.cooldownSeconds) - elapsed))
                    appendLog(AutomationLog(
                        ruleID: rule.id,
                        ruleName: rule.name,
                        triggerSummary: reason,
                        startedAt: now(),
                        endedAt: now(),
                        status: .skippedCooldown,
                        detail: L10n.tr("쿨다운 %lld초 남아 건너뛰었습니다", remaining)
                    ))
                }
                return
            }
        }

        if !bypassConfirmation, needsConfirmation(rule) {
            // 같은 규칙의 확인 배너가 이미 떠 있으면 중복으로 쌓지 않는다.
            guard !pending.contains(where: { $0.ruleID == rule.id }) else { return }
            lastTriggered[rule.id] = currentUptime
            let item = PendingConfirmation(
                ruleID: rule.id,
                ruleName: rule.name,
                triggerSummary: reason,
                detail: Redactor.redact(rule.action.summary(scripts: scripts.scripts)),
                triggeredAt: now()
            )
            pending.insert(item, at: 0)
            updateConfirmNotice()
            appendLog(AutomationLog(
                ruleID: rule.id,
                ruleName: rule.name,
                triggerSummary: reason,
                startedAt: now(),
                status: .waitingConfirmation,
                detail: L10n.tr("사용자 확인을 기다리고 있습니다")
            ))
            return
        }

        lastTriggered[rule.id] = currentUptime
        runningRules.insert(rule.id)
        if case .runScript(let scriptID) = rule.action {
            runningScriptsByRule[rule.id] = scriptID
        }
        let startedAt = now()

        runningTasks[rule.id] = Task { [weak self] in
            guard let self else { return }
            let outcome = await execute(rule, confirmed: bypassConfirmation)
            let finishedAt = now()
            runningTasks[rule.id] = nil
            runningScriptsByRule[rule.id] = nil
            runningRules.remove(rule.id)
            recordOutcome(outcome, for: rule, reason: reason, startedAt: startedAt, endedAt: finishedAt)
        }
    }

    private func needsConfirmation(_ rule: AutomationRule) -> Bool {
        if rule.requiresConfirmation { return true }
        if case .runScript(let scriptID) = rule.action {
            return scripts.scripts.first(where: { $0.id == scriptID })?.confirms == true
        }
        return false
    }

    private struct ExecutionOutcome {
        var status: AutomationLog.Status
        var detail: String
    }

    private func execute(_ rule: AutomationRule, confirmed: Bool) async -> ExecutionOutcome {
        if Task.isCancelled {
            return ExecutionOutcome(status: .cancelled, detail: L10n.tr("취소했습니다"))
        }
        switch rule.action {
        case .notice(let text):
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else {
                return ExecutionOutcome(status: .failed, detail: L10n.tr("알림 문구가 비어 있습니다"))
            }
            let redacted = Redactor.redact(clean)
            notices.post(Notice(
                id: "automation.\(rule.id.uuidString)",
                symbol: "bolt.fill",
                text: redacted,
                priority: .status,
                duration: 5
            ))
            return ExecutionOutcome(status: .success, detail: redacted)

        case .open(let target):
            do {
                try await open(target)
                return ExecutionOutcome(status: .success, detail: L10n.tr("열기 완료 · %@", target.name))
            } catch is CancellationError {
                return ExecutionOutcome(status: .cancelled, detail: L10n.tr("취소했습니다"))
            } catch {
                if Task.isCancelled { return ExecutionOutcome(status: .cancelled, detail: L10n.tr("취소했습니다")) }
                return ExecutionOutcome(status: .failed, detail: error.localizedDescription)
            }

        case .runScript(let scriptID):
            do {
                let run = try await scripts.run(scriptID, source: rule.name, confirmed: confirmed)
                let detail = run.output.isEmpty ? run.status.text : run.output
                switch run.status {
                case .success:
                    return ExecutionOutcome(status: .success, detail: detail)
                case .cancelled:
                    return ExecutionOutcome(status: .cancelled, detail: detail)
                case .timedOut, .exited, .failed, .interrupted, .running:
                    return ExecutionOutcome(status: .failed, detail: "\(run.status.text) · \(detail)")
                }
            } catch is CancellationError {
                return ExecutionOutcome(status: .cancelled, detail: L10n.tr("취소했습니다"))
            } catch let refusal as ScriptLibrary.Refusal where refusal.isAlreadyRunning {
                // 다른 규칙이나 실행기가 돌리는 중이다. 실패로 세면 정상 규칙이 자동 중지된다.
                return ExecutionOutcome(status: .skippedDuplicate, detail: refusal.localizedDescription)
            } catch {
                if Task.isCancelled { return ExecutionOutcome(status: .cancelled, detail: L10n.tr("취소했습니다")) }
                return ExecutionOutcome(status: .failed, detail: error.localizedDescription)
            }

        case .tidyFolder(let path):
            do {
                let report = try await tidy.tidy(path)
                let status: AutomationLog.Status = report.isCancelled ? .cancelled
                    : report.moved.isEmpty && !report.failed.isEmpty ? .failed : .success
                return ExecutionOutcome(status: status, detail: report.text)
            } catch TidyError.busy {
                return ExecutionOutcome(status: .skippedDuplicate, detail: TidyError.busy.localizedDescription)
            } catch {
                return ExecutionOutcome(status: .failed, detail: error.localizedDescription)
            }
        }
    }

    private func recordOutcome(
        _ outcome: ExecutionOutcome,
        for rule: AutomationRule,
        reason: String,
        startedAt: Date,
        endedAt: Date
    ) {
        var finalStatus = outcome.status
        var finalDetail = outcome.detail

        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            switch outcome.status {
            case .success:
                if rules[index].consecutiveFailures != 0 {
                    var changed = rules
                    changed[index].consecutiveFailures = 0
                    _ = commitRules(changed)
                }
            case .failed:
                var changed = rules
                let failures = changed[index].consecutiveFailures + 1
                changed[index].consecutiveFailures = failures
                if failures >= AutomationRule.maxConsecutiveFailures {
                    changed[index].isEnabled = false
                    finalStatus = .autoPaused
                    finalDetail = L10n.tr("연속 %lld회 실패해 자동 중지했습니다 · %@", failures, outcome.detail)
                    notices.post(Notice(
                        id: Self.pausedNoticeID,
                        symbol: "pause.circle.fill",
                        text: L10n.tr("자동 중지 · %@", changed[index].name),
                        priority: .alert,
                        duration: 8
                    ))
                }
                _ = commitRules(changed)
                if finalStatus == .autoPaused { rearmIfRunning() }
            case .cancelled, .dryRun, .skippedCooldown, .skippedDuplicate, .waitingConfirmation, .autoPaused:
                break
            }
        }

        appendLog(AutomationLog(
            ruleID: rule.id,
            ruleName: rule.name,
            triggerSummary: reason,
            startedAt: startedAt,
            endedAt: endedAt,
            status: finalStatus,
            detail: finalDetail
        ))
    }

    private func removePending(for ruleID: UUID) {
        pending.removeAll { $0.ruleID == ruleID }
        updateConfirmNotice()
    }

    private func updateConfirmNotice() {
        if let first = pending.first {
            let text = pending.count > 1
                ? L10n.tr("확인 필요 · %@ 외 %lld건", first.ruleName, pending.count - 1)
                : L10n.tr("확인 필요 · %@", first.ruleName)
            notices.post(Notice(
                id: Self.confirmNoticeID,
                symbol: "exclamationmark.triangle.fill",
                text: text,
                priority: .alert,
                duration: 8
            ))
        } else {
            notices.cancel(id: Self.confirmNoticeID)
        }
    }

    private func normalized(_ rule: AutomationRule) -> AutomationRule {
        var rule = rule
        rule.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if rule.name.isEmpty { rule.name = rule.trigger.shortSummary }
        rule.cooldownSeconds = min(max(rule.cooldownSeconds, AutomationRule.cooldownRange.lowerBound), AutomationRule.cooldownRange.upperBound)
        switch rule.trigger {
        case .schedule(let hour, let minute, let weekdays):
            rule.trigger = .schedule(
                hour: min(max(hour, 0), 23),
                minute: min(max(minute, 0), 59),
                weekdays: AutomationTrigger.normalizedWeekdays(weekdays)
            )
        case .folderChanged(let path, let extensions):
            rule.trigger = .folderChanged(path: path, extensions: AutomationTrigger.normalizedExtensions(extensions))
        case .appActivated, .device:
            break
        }
        return rule
    }

    private func appendLog(_ entry: AutomationLog) {
        logs.insert(entry, at: 0)
        if logs.count > Self.logLimit { logs.removeLast(logs.count - Self.logLimit) }
        saveLogs()
    }

    // MARK: 파일 저장/불러오기

    private func commitRules(_ changed: [AutomationRule]) -> Bool {
        let candidate = merged(changed, with: ruleStore)
        do {
            try ruleStore.save(candidate)
            rules = candidate
            return true
        } catch {
            problem = ruleStore.problem == .unreadable
                ? L10n.tr("자동화 파일을 열 수 없습니다. 파일을 보호하려고 저장을 멈췄습니다")
                : L10n.tr("자동화 규칙을 저장하지 못했습니다. 디스크 공간을 확인해 주세요")
            return false
        }
    }

    private func saveLogs() {
        let candidate = Array(merged(logs, with: logStore).prefix(Self.logLimit))
        do {
            try logStore.save(candidate)
            logs = candidate
        } catch {
            problem = logStore.problem == .unreadable
                ? L10n.tr("자동화 기록 파일을 열 수 없습니다. 파일을 보호하려고 저장을 멈췄습니다")
                : L10n.tr("자동화 기록을 저장하지 못했습니다. 디스크 공간을 확인해 주세요")
        }
    }

    /// 열 수 없던 파일이 다시 읽히면 기존 항목을 잃지 않도록 병합한다.
    private func merged<Item: Identifiable>(_ items: [Item], with store: JSONStore<[Item]>) -> [Item] {
        guard store.problem == .unreadable, let saved = store.load() else { return items }
        let known = Set(items.map(\.id))
        return items + saved.filter { !known.contains($0.id) }
    }

    private func reportProblems() {
        var messages: [String] = []
        switch ruleStore.problem {
        case .unreadable: messages.append(L10n.tr("자동화 파일을 열 수 없습니다. 파일을 보호하려고 저장을 멈췄습니다"))
        case .corrupt: messages.append(L10n.tr("자동화 파일이 손상되어 따로 보관하고 새로 시작했습니다"))
        case nil: break
        }
        switch logStore.problem {
        case .unreadable: messages.append(L10n.tr("자동화 기록 파일을 열 수 없습니다. 파일을 보호하려고 저장을 멈췄습니다"))
        case .corrupt: messages.append(L10n.tr("자동화 기록 파일이 손상되어 따로 보관하고 새로 시작했습니다"))
        case nil: break
        }
        problem = messages.isEmpty ? nil : messages.joined(separator: "\n")
    }

    private static func shortDateTime(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        return String(format: "%d/%d %02d:%02d", parts.month ?? 1, parts.day ?? 1, parts.hour ?? 0, parts.minute ?? 0)
    }
}
