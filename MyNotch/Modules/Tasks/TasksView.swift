import SwiftUI

struct TasksView: View {
    let module: TasksModule

    var body: some View {
        VStack(spacing: 10) {
            if let problem = module.loadProblem {
                PlanNotice(problem) { Button(L10n.tr("확인")) { module.dismissLoadProblem() } }
            }
            if module.isUnsaved {
                PlanNotice(L10n.tr("저장하지 못했습니다. 앱을 끄면 변경 내용이 사라집니다")) { Button(L10n.tr("다시 저장")) { module.save() } }
            }
            HStack(spacing: 10) {
                TaskCard(module: module, section: .checklist)
                TaskCard(module: module, section: .deadlines)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TaskCard: View {
    let module: TasksModule
    let section: TaskSection
    @State private var showsCompleted = false

    private var reminders: [ReminderItem] { section == .checklist ? module.reminders : [] }

    var body: some View {
        TitledCard(title: section.title, symbol: section == .checklist ? "checklist" : "flag") {
            if let label = module.undoLabel(in: section) {
                Button { module.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(IconButtonStyle(size: 22))
                    .help(L10n.tr("%@ 실행 취소", en: "Undo %@", label))
                    .accessibilityLabel(L10n.tr("%@ 실행 취소", en: "Undo %@", label))
            }
            let count = module.active(in: section).count + reminders.count
            if count > 0 {
                Text(verbatim: "\(count)").font(.notchNumber).foregroundStyle(Theme.secondary)
                    .padding(.trailing, 4)
                    .accessibilityLabel(L10n.tr("남은 항목 %lld개", count))
            }
        } content: {
            VStack(spacing: 8) {
                TaskForm(
                    draft: newDraft, section: section, module: module, showsDetails: module.drafts[section] != nil,
                    submitTitle: L10n.tr("추가"), submitSymbol: "plus"
                ) {
                    if module.commit(newDraft.wrappedValue, in: section) { module.drafts[section] = nil }
                }
                if section == .checklist, let text = module.reminderMessage { reminderNotice(text) }
                list
            }
        }
    }

    /// 새 항목의 초안. 데드라인은 날짜가 꼭 필요하므로 오늘로 시작한다.
    private var newDraft: Binding<TaskEntry> {
        let empty = TaskEntry(due: section == .deadlines ? module.today : nil)
        return Binding(
            get: { [section] in module.drafts[section] ?? empty },
            set: { [section] in module.drafts[section] = $0 })
    }

    private func reminderNotice(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            Text(verbatim: text).foregroundStyle(Theme.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if module.canOpenReminderSettings {
                Button(L10n.tr("설정 열기")) { module.openPrivacySettings() }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel(L10n.tr("미리 알림 권한 설정 열기"))
            }
        }
        .font(.notchLabel)
    }

    // MARK: 목록

    @ViewBuilder
    private var list: some View {
        let active = module.active(in: section)
        let completed = module.completed(in: section)
        if active.isEmpty, completed.isEmpty, reminders.isEmpty {
            ModuleMessage(
                title: section == .checklist ? L10n.tr("할 일이 없습니다") : L10n.tr("데드라인이 없습니다"),
                detail: section == .checklist ? L10n.tr("위에 적고 return 키를 누르세요") : L10n.tr("날짜를 정하면 남은 날을 세어 줍니다"))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(active, content: row)
                    ForEach(reminders) { TaskRow(module: module, reminder: $0) }
                    if !completed.isEmpty {
                        completedHeader(completed.count)
                        if showsCompleted { ForEach(completed, content: row) }
                    }
                }
            }
            .fadesCutEdges()
        }
    }

    private func completedHeader(_ count: Int) -> some View {
        HStack {
            Button { showsCompleted.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(showsCompleted ? 90 : 0))
                        .frame(width: 24)
                    Text(verbatim: L10n.tr("완료 %lld", count))
                }
                .frame(height: 26)
                .contentShape(.rect)
            }
            .accessibilityValue(showsCompleted ? L10n.tr("펼침") : L10n.tr("접힘"))
            Spacer()
            if showsCompleted {
                Button(L10n.tr("모두 비우기")) { module.clearCompleted(in: section) }
                    .accessibilityLabel(L10n.tr("완료한 항목 모두 비우기"))
            }
        }
        .buttonStyle(.plain)
        .font(.notchLabel)
        .foregroundStyle(Theme.secondary)
    }

    @ViewBuilder
    private func row(_ entry: TaskEntry) -> some View {
        if let editing = module.editing, editing.id == entry.id {
            TaskForm(
                // 저장한 뒤 사라지는 입력 칸이 값을 한 번 더 쓰므로, 끝난 편집을 되살리지 않게 한다.
                draft: Binding(get: { module.editing ?? editing }, set: { if module.editing?.id == $0.id { module.editing = $0 } }),
                section: section, module: module, showsDetails: true,
                submitTitle: L10n.tr("저장"), submitSymbol: "checkmark", cancel: { module.editing = nil }
            ) {
                if let draft = module.editing, module.commit(draft, in: section) { module.editing = nil }
            }
            .padding(.vertical, 3)
        } else {
            TaskRow(module: module, entry: entry, section: section)
        }
    }
}

/// 할 일, 데드라인, 미리 알림 한 줄.
private struct TaskRow: View {
    let module: TasksModule
    let title: String
    let detail: String
    let due: CalendarDay?
    let isCompleted: Bool
    let showsDDay: Bool
    let checkLabel: String
    var isBusy = false
    let check: () -> Void
    var edit: (() -> Void)?
    var delete: (() -> Void)?
    @State private var isHovering = false
    @FocusState private var focused: Bool

    init(module: TasksModule, entry: TaskEntry, section: TaskSection) {
        self.module = module
        (title, detail, due, isCompleted) = (entry.title, entry.project, entry.due, entry.isCompleted)
        showsDDay = section == .deadlines
        checkLabel = entry.isCompleted ? L10n.tr("%@ 완료 취소", entry.title) : L10n.tr("%@ 완료", entry.title)
        check = { module.setCompleted(entry, !entry.isCompleted, in: section) }
        edit = { module.editing = entry }
        delete = { module.delete(entry, in: section) }
    }

    init(module: TasksModule, reminder: ReminderItem) {
        self.module = module
        (title, detail, due, isCompleted) = (reminder.title, L10n.tr("미리 알림 · %@", reminder.list), module.dueDay(reminder), false)
        showsDDay = false
        checkLabel = L10n.tr("%@ 미리 알림 완료", reminder.title)
        isBusy = module.completing.contains(reminder.id)
        check = { module.complete(reminder) }
    }

    private var isOverdue: Bool { !isCompleted && (due.map { $0 < module.today } ?? false) }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: check) {
                Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(isCompleted ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                    .frame(width: 24, height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
            .accessibilityLabel(checkLabel)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title)
                    .font(.notchBody)
                    .strikethrough(isCompleted)
                    .foregroundStyle(isCompleted ? Theme.secondary : .white)
                if !detail.isEmpty || due != nil { details }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsActions {
                Color.clear.frame(width: 50, height: 1)
            } else if showsDDay, let due {
                Text(verbatim: due.dDay(from: module.today))
                    .font(.hero(18))
                    .foregroundStyle(
                        isCompleted ? AnyShapeStyle(Theme.secondary) : isOverdue ? AnyShapeStyle(.orange)
                            : due == module.today ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                    .fixedSize()
            }
        }
        .lineLimit(1)
        .frame(minHeight: 32)
        .overlay(alignment: .trailing) { actions }
        .contentShape(.rect)
        .onHover { isHovering = $0 }
    }

    /// 마우스를 올리거나 키보드로 옮겨 오면 D-day 자리에 수정과 삭제가 나온다.
    private var showsActions: Bool { edit != nil && (isHovering || focused) }

    @ViewBuilder
    private var actions: some View {
        if let edit, let delete {
            HStack(spacing: 0) {
                Button(action: edit) { Image(systemName: "pencil") }.accessibilityLabel(L10n.tr("%@ 수정", title))
                Button(action: delete) { Image(systemName: "trash") }.accessibilityLabel(L10n.tr("%@ 삭제", title))
            }
            .buttonStyle(IconButtonStyle(size: 26, quiet: true))
            .focused($focused)
            // 0이면 VoiceOver와 키보드로 갈 수 없다.
            .opacity(showsActions ? 1 : 0.01)
        }
    }

    private var details: some View {
        HStack(spacing: 4) {
            if !detail.isEmpty { Text(verbatim: detail) }
            if let due {
                if !detail.isEmpty { Text(verbatim: "·") }
                Text(verbatim: due.dateText(relativeTo: module.today)).fixedSize()
                // 데드라인은 옆의 D-day가 남은 날을 말하므로 지난 것만 글로 덧붙인다.
                if !isCompleted, isOverdue || !showsDDay {
                    Text(verbatim: "·")
                    Text(verbatim: due.dueText(from: module.today))
                        .foregroundStyle(isOverdue ? AnyShapeStyle(.orange) : due == module.today ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                        .fixedSize()
                }
            }
        }
        .font(.notchLabel)
        .foregroundStyle(Theme.secondary)
    }
}

/// 추가와 수정에 함께 쓰는 입력. 새 항목은 쓰기 시작하면 날짜 줄이 펼쳐진다.
private struct TaskForm: View {
    @Binding var draft: TaskEntry
    let section: TaskSection
    let module: TasksModule
    let showsDetails: Bool
    let submitTitle: String
    let submitSymbol: String
    var cancel: (() -> Void)?
    let submit: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                TextField(titlePrompt, text: $draft.title, prompt: Text(titlePrompt).foregroundStyle(Theme.tertiary))
                    .notchField()
                    .focused($isFocused)
                    .onSubmit(submit)
                // 조합 중인 글자는 아직 draft에 없을 수 있어, 제목이 비어 보여도 버튼을 막지 않는다.
                Button(action: finishComposingAndSubmit) { Image(systemName: submitSymbol) }
                    .buttonStyle(IconButtonStyle(size: 28))
                    .accessibilityLabel(submitTitle)
                    .help(submitTitle)
                if let cancel {
                    Button(action: cancel) { Image(systemName: "xmark") }
                        .buttonStyle(IconButtonStyle(size: 28, quiet: true))
                        .accessibilityLabel(L10n.tr("취소"))
                        .help(L10n.tr("취소"))
                }
            }
            if showsDetails { details }
        }
        // 값을 그대로 다시 넣어 초안을 만들면 날짜 줄이 펼쳐진다.
        .onChange(of: isFocused) { if isFocused, !showsDetails { draft = draft } }
    }

    private var titlePrompt: String {
        cancel != nil ? L10n.tr("제목") : section == .checklist ? L10n.tr("할 일 추가") : L10n.tr("데드라인 추가")
    }

    private var details: some View {
        HStack(spacing: 6) {
            if section == .deadlines {
                TextField(L10n.tr("프로젝트", en: "Project"), text: $draft.project, prompt: Text(L10n.tr("프로젝트", en: "Project")).foregroundStyle(Theme.tertiary))
                    .notchField().onSubmit(submit)
            } else {
                Toggle(L10n.tr("기한"), isOn: Binding(
                    get: { draft.due != nil }, set: { draft.due = $0 ? module.today : nil }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.notchBody)
                    .foregroundStyle(Theme.secondary)
                    .padding(.leading, 10)
                Spacer(minLength: 0)
            }
            if let due = draft.due {
                // 팝오버를 쓰는 모양은 패널의 키보드 포커스를 빼앗아 노치를 닫는다.
                DatePicker(L10n.tr("날짜"), selection: Binding(
                    get: { due.noon(in: module.timeZone()) },
                    set: { draft.due = CalendarDay($0, in: module.timeZone()) }
                ), displayedComponents: .date)
                .datePickerStyle(.stepperField)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
        }
        .frame(height: 28)
    }

    /// 버튼을 눌러도 입력 칸의 포커스는 남아 한글 조합이 끝나지 않는다. 먼저 조합을 확정한다.
    private func finishComposingAndSubmit() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        submit()
    }
}

struct TasksSettings: View {
    let module: TasksModule

    var body: some View {
        Form {
            Section {
                Toggle(L10n.tr("미리 알림을 체크리스트에 함께 표시"), isOn: Binding(
                    get: { module.remindersEnabled }, set: { module.setRemindersEnabled($0) }))
                .disabled(!module.isRunning)
            } footer: {
                Text(module.isRunning
                    ? L10n.tr("미리 알림은 저장하지 않고 표시만 하며, 완료 표시 외에는 바꾸지 않습니다")
                    : L10n.tr("할 일 모듈을 켜면 바꿀 수 있습니다"))
            }
            if module.remindersEnabled, module.isRunning {
                if let text = module.reminderMessage {
                    HStack {
                        Text(verbatim: text).foregroundStyle(.secondary)
                        Spacer()
                        if module.reminderAccess == .notDetermined {
                            Button(L10n.tr("권한 요청")) { module.requestReminderAccess() }
                        } else if module.canOpenReminderSettings {
                            Button(L10n.tr("권한 설정 열기")) { module.openPrivacySettings() }
                        }
                    }
                }
                if !module.reminderLists.isEmpty {
                    Section(L10n.tr("표시할 목록")) {
                        ForEach(module.reminderLists) { list in
                            Toggle(isOn: Binding(
                                get: { module.chosenLists.contains(list.id) },
                                set: { module.setList(list.id, chosen: $0) }
                            )) {
                                HStack(spacing: 6) {
                                    Circle().fill(list.color).frame(width: 8, height: 8)
                                    Text(verbatim: list.title)
                                    Text(verbatim: list.account).foregroundStyle(.secondary)
                                }
                                .lineLimit(1)
                            }
                        }
                    }
                } else if module.reminderAccess == .granted {
                    Text(L10n.tr("미리 알림 목록이 없습니다")).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
