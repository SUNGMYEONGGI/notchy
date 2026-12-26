import AppKit
import SwiftUI

@Observable
final class TasksModule: NotchModule {
    let id = "tasks"
    var title: String { L10n.tr("할 일") }
    let symbol = "checklist"

    private(set) var isRunning = false
    private(set) var today: CalendarDay

    // MARK: 로컬 할 일

    private(set) var data = TaskData() { didSet { logCompletion(since: oldValue) } }
    /// 저장하지 못한 변경이 메모리에 남아 있다.
    private(set) var isUnsaved = false
    private(set) var loadProblem: String?
    /// 노치가 닫혀 화면이 사라져도 쓰던 내용이 남도록 여기에 둔다.
    var drafts: [TaskSection: TaskEntry] = [:]
    var editing: TaskEntry?
    private enum UndoAction {
        case edit, add, complete, uncomplete, delete, clearCompleted

        var label: String {
            switch self {
            case .edit: L10n.tr("수정")
            case .add: L10n.tr("추가")
            case .complete: L10n.tr("완료")
            case .uncomplete: L10n.tr("완료 취소")
            case .delete: L10n.tr("삭제")
            case .clearCompleted: L10n.tr("완료 항목 비우기")
            }
        }
    }

    private var undoStack: [(action: UndoAction, section: TaskSection, data: TaskData)] = []

    // MARK: 미리 알림. 메모리에만 두고 저장하지 않는다.

    private(set) var remindersEnabled: Bool
    private(set) var chosenLists: Set<String>
    private(set) var reminderAccess: EventAccess?
    private(set) var reminderLists: [CalendarInfo] = []
    private(set) var reminders: [ReminderItem] = []
    private(set) var completing: Set<String> = []
    private var fetchFailed = false
    /// 요청이나 완료 처리처럼 사용자가 한 동작의 실패.
    private(set) var actionProblem: String?

    @ObservationIgnored private let store: JSONStore<TaskData>
    @ObservationIgnored private let source: ReminderSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored let timeZone: () -> TimeZone
    @ObservationIgnored private let open: (URL) -> Bool
    @ObservationIgnored private let changes: PlanChanges
    @ObservationIgnored private let activity: ActivityLog?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var isRequesting = false

    init(
        directory: URL = .myNotchData,
        source: ReminderSource = .live,
        defaults: UserDefaults = .standard,
        notificationCenters: [NotificationCenter] = PlanChanges.systemCenters,
        now: @escaping () -> Date = Date.init,
        timeZone: @escaping () -> TimeZone = { .current },
        open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
        activity: ActivityLog? = nil
    ) {
        store = JSONStore("tasks", directory: directory)
        self.source = source
        self.defaults = defaults
        clock = now
        self.timeZone = timeZone
        self.open = open
        self.activity = activity
        changes = PlanChanges(centers: notificationCenters)
        today = CalendarDay(now(), in: timeZone())
        remindersEnabled = defaults.bool(forKey: "tasks.reminders")
        chosenLists = Set(defaults.stringArray(forKey: "tasks.reminderLists") ?? [])
    }

    var expandedView: AnyView { AnyView(TasksView(module: self)) }
    var homeCard: AnyView? { AnyView(TasksHomeCard(module: self)) }
    var settingsView: AnyView? { AnyView(TasksSettings(module: self)) }

    // MARK: 생명주기

    func start() {
        guard !isRunning else { return }
        isRunning = true
        // 저장하지 못한 변경이 있으면 파일로 덮어쓰지 않고 다시 저장한다.
        if isUnsaved { save() } else { load() }
        changes.start { [weak self] in self?.refresh() }
        refresh()
    }

    func stop() {
        if isUnsaved { save() }
        isRunning = false
        changes.stop()
        clearReminders()
    }

    func didOpen() {
        actionProblem = nil
        // 입력 칸을 눌러 보기만 한 빈 초안은 치운다.
        drafts = drafts.filter { !$0.value.title.isEmpty || !$0.value.project.isEmpty }
        refresh()
    }

    /// 권한은 설정 화면에서만 물으므로 여는 것과 같은 일을 해도 된다.
    func willShowHomeCard() { didOpen() }

    private func refresh() {
        guard isRunning else { return }
        today = CalendarDay(clock(), in: timeZone())
        refreshReminders()
    }

    // MARK: 저장

    private func load() {
        if let loaded = loadStore() { data = loaded }
    }

    private func loadStore() -> TaskData? {
        let wasUnreadable = store.problem == .unreadable
        let loaded = store.load()
        switch store.problem {
        case .unreadable: if !wasUnreadable { loadProblem = L10n.tr("기존 할 일 파일을 열 수 없습니다. 파일을 보호하려고 저장을 멈췄습니다") }
        case .corrupt: loadProblem = L10n.tr("할 일 파일이 손상되어 따로 보관하고 새로 시작했습니다")
        case nil: if wasUnreadable { loadProblem = nil }
        }
        return loaded
    }

    func dismissLoadProblem() { loadProblem = nil }

    func save() {
        if store.problem == .unreadable, let loaded = loadStore() {
            // 파일을 못 읽는 동안 바꾼 항목과 합친다. 양쪽에 있으면 메모리에 있는 것이 최신이다.
            // 이전 상태로 되돌리면 파일 내용이 사라지므로 실행 취소는 비운다.
            for section in TaskSection.allCases {
                let known = Set(data[section].map(\.id))
                data[section] += loaded[section].filter { !known.contains($0.id) }
            }
            undoStack = []
        }
        do {
            try store.save(data)
            isUnsaved = false
        } catch {
            isUnsaved = true
        }
    }

    // MARK: 편집

    /// 마지막 변경이 이 목록에서 일어났을 때만 되돌릴 동작의 이름을 돌려준다.
    func undoLabel(in section: TaskSection) -> String? {
        undoStack.last.flatMap { $0.section == section ? $0.action.label : nil }
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        data = last.data
        save()
    }

    private func change(_ action: UndoAction, in section: TaskSection, _ body: (inout [TaskEntry]) -> Void) {
        var new = data
        body(&new[section])
        guard new != data else { return }
        undoStack.append((action, section, data))
        if undoStack.count > 20 { undoStack.removeFirst() }
        data = new
        save()
    }

    /// 새 항목이면 추가하고, 있던 항목이면 고친다. 제목이 비었거나 데드라인에 날짜가 없으면 `false`.
    @discardableResult
    func commit(_ draft: TaskEntry, in section: TaskSection) -> Bool {
        var entry = draft
        entry.title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.project = entry.project.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.title.isEmpty, section == .checklist || entry.due != nil else { return false }
        if let index = data[section].firstIndex(where: { $0.id == entry.id }) {
            // 편집하는 동안 홈 카드에서 완료했을 수 있다. 완료 표시는 `setCompleted`만 바꾼다.
            entry.completedAt = data[section][index].completedAt
            change(.edit, in: section) { $0[index] = entry }
        } else {
            change(.add, in: section) { $0.insert(entry, at: 0) }
        }
        return true
    }

    func setCompleted(_ entry: TaskEntry, _ completed: Bool, in section: TaskSection) {
        guard let index = data[section].firstIndex(where: { $0.id == entry.id }) else { return }
        change(completed ? .complete : .uncomplete, in: section) { $0[index].completedAt = completed ? clock() : nil }
    }

    /// 실행 취소로 완료가 바뀌는 것까지 사용 기록에 남긴다. 한쪽에만 있는 항목은 추가, 삭제, 파일 읽기라서 넘어간다.
    private func logCompletion(since old: TaskData) {
        guard let activity else { return }
        for section in TaskSection.allCases {
            let before = Dictionary(old[section].map { ($0.id, $0.completedAt) }) { $1 }
            for entry in data[section] where before[entry.id].map({ $0 != entry.completedAt }) ?? false {
                activity.setTask(entry.id, completedAt: entry.completedAt)
            }
        }
    }

    func delete(_ entry: TaskEntry, in section: TaskSection) {
        change(.delete, in: section) { $0.removeAll { $0.id == entry.id } }
    }

    func clearCompleted(in section: TaskSection) {
        change(.clearCompleted, in: section) { $0.removeAll(where: \.isCompleted) }
    }

    func active(in section: TaskSection) -> [TaskEntry] {
        let entries = data[section].filter { !$0.isCompleted }
        return section == .checklist ? entries : Self.sortedByDate(entries)
    }

    func completed(in section: TaskSection) -> [TaskEntry] {
        let entries = data[section].filter(\.isCompleted)
        return section == .checklist
            ? entries.sorted { $0.completedAt! > $1.completedAt! }
            : Self.sortedByDate(entries)
    }

    private static func sortedByDate(_ entries: [TaskEntry]) -> [TaskEntry] {
        entries.sorted {
            guard let a = $0.due, let b = $1.due, a != b else { return $0.title < $1.title }
            return a < b
        }
    }

    // MARK: 미리 알림

    /// 체크리스트 화면에 한 줄로 보여 줄 안내. 로컬 할 일은 이 상태와 관계없이 동작한다.
    var reminderMessage: String? {
        if let actionProblem { return actionProblem }
        guard remindersEnabled else { return nil }
        return switch reminderAccess {
        case nil: nil
        case .notDetermined: L10n.tr("미리 알림 권한이 필요합니다. MyNotch 설정의 할 일에서 요청해 주세요")
        case .granted:
            fetchFailed ? L10n.tr("미리 알림을 읽지 못했습니다")
                : chosenLists.isDisjoint(with: reminderLists.map(\.id)) ? L10n.tr("MyNotch 설정의 할 일에서 표시할 미리 알림 목록을 골라 주세요")
                : nil
        case .restricted: L10n.tr("미리 알림 접근이 제한되어 로컬 할 일만 표시합니다")
        case .denied, .writeOnly: L10n.tr("미리 알림 권한이 꺼져 있어 로컬 할 일만 표시합니다")
        }
    }

    var canOpenReminderSettings: Bool {
        remindersEnabled && [.denied, .restricted, .writeOnly].contains(reminderAccess)
    }

    /// 설정 화면의 토글. 권한은 여기와 `requestReminderAccess()`에서만 묻는다.
    func setRemindersEnabled(_ enabled: Bool) {
        remindersEnabled = enabled
        defaults.set(enabled, forKey: "tasks.reminders")
        actionProblem = nil
        if enabled { requestReminderAccess() } else { clearReminders() }
    }

    func requestReminderAccess() {
        guard isRunning, remindersEnabled, !isRequesting else { return }
        isRequesting = true
        Task {
            var failed = false
            if await source.access() == .notDetermined {
                do { try await source.requestAccess() } catch { failed = true }
            }
            isRequesting = false
            guard isRunning, remindersEnabled else { return }
            actionProblem = failed ? L10n.tr("미리 알림 권한을 요청하지 못했습니다") : nil
            refreshReminders()
        }
    }

    func setList(_ listID: String, chosen: Bool) {
        if chosen { chosenLists.insert(listID) } else { chosenLists.remove(listID) }
        defaults.set(chosenLists.sorted(), forKey: "tasks.reminderLists")
        refreshReminders()
    }

    private func clearReminders() {
        refreshTask?.cancel()
        reminderAccess = nil
        reminderLists = []
        reminders = []
        fetchFailed = false
        actionProblem = nil
    }

    private func refreshReminders() {
        guard isRunning, remindersEnabled else { return }
        refreshTask?.cancel()
        refreshTask = Task { [source, chosenLists] in
            let access = await source.access()
            guard !Task.isCancelled else { return }
            var snapshot = ReminderSnapshot()
            var failed = false
            if access == .granted {
                do { snapshot = try await source.fetch(chosenLists) } catch { failed = true }
            }
            guard !Task.isCancelled else { return }
            reminderAccess = access
            fetchFailed = failed
            // 완료 처리 실패의 원인이 권한이면 권한 안내를 보여 준다.
            if access != .granted, access != .notDetermined { actionProblem = nil }
            // 잠깐 읽지 못했을 때는 이전 목록을 그대로 둔다. 권한이 없어지면 비운다.
            if failed { return }
            reminderLists = snapshot.lists
            reminders = snapshot.reminders.sorted {
                (dueDay($0) ?? .distantFuture, $0.title) < (dueDay($1) ?? .distantFuture, $1.title)
            }
        }
    }

    func dueDay(_ reminder: ReminderItem) -> CalendarDay? {
        reminder.due.flatMap { CalendarDay(due: $0, in: timeZone()) }
    }

    func complete(_ reminder: ReminderItem) {
        guard completing.insert(reminder.id).inserted else { return }
        Task {
            do {
                try await source.complete(reminder.id)
                reminders.removeAll { $0.id == reminder.id }
                actionProblem = nil
            } catch {
                actionProblem = L10n.tr("‘%@’ 미리 알림을 완료로 바꾸지 못했습니다", reminder.title)
            }
            completing.remove(reminder.id)
            refreshReminders()
        }
    }

    func openPrivacySettings() {
        actionProblem = open(PrivacyPane.reminders.url) ? nil : L10n.tr("시스템 설정을 열지 못했습니다")
    }
}

private extension CalendarDay {
    static let distantFuture = CalendarDay(year: 9999, month: 12, day: 31)
}
