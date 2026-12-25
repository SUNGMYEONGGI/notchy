import SwiftUI

struct TasksView: View {
    @Bindable var module: TasksModule
    @State private var showsCompleted = false

    private var section: TaskSection { module.section }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("할 일 종류", selection: $module.section) {
                    ForEach(TaskSection.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if let label = module.undoLabel {
                    Button("\(label) 실행 취소", systemImage: "arrow.uturn.backward") { module.undo() }
                }
            }
            messages
            TaskForm(draft: newDraft, section: section, module: module, submitTitle: "추가") {
                if module.commit(newDraft.wrappedValue, in: section) { module.drafts[section] = nil }
            }
            list
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 새 항목의 초안. 데드라인은 날짜가 꼭 필요하므로 오늘로 시작한다.
    private var newDraft: Binding<TaskEntry> {
        let empty = TaskEntry(due: section == .deadlines ? module.today : nil)
        return Binding(
            get: { [section] in module.drafts[section] ?? empty },
            set: { [section] in module.drafts[section] = $0 })
    }

    // MARK: 안내

    @ViewBuilder
    private var messages: some View {
        if let problem = module.loadProblem {
            message(problem) { Button("확인") { module.dismissLoadProblem() } }
        }
        if module.isUnsaved {
            message("저장하지 못했습니다. 앱을 끄면 변경 내용이 사라집니다") { Button("다시 저장") { module.save() } }
        }
        if section == .checklist, let text = module.reminderMessage {
            message(text) {
                if module.canOpenReminderSettings { Button("권한 설정 열기") { module.openPrivacySettings() } }
            }
        }
    }

    private func message(_ text: String, @ViewBuilder action: () -> some View) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
            Text(verbatim: text).lineLimit(1)
            Spacer(minLength: 8)
            action()
        }
        .font(.caption)
        .foregroundStyle(.orange)
    }

    // MARK: 목록

    @ViewBuilder
    private var list: some View {
        let active = module.active(in: section)
        let completed = module.completed(in: section)
        let reminders = section == .checklist ? module.reminders : []
        if active.isEmpty, completed.isEmpty, reminders.isEmpty {
            ModuleMessage(title: section == .checklist ? "할 일이 없습니다" : "데드라인이 없습니다")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(active, content: row)
                    ForEach(reminders, content: reminderRow)
                    if !completed.isEmpty {
                        HStack {
                            Button { showsCompleted.toggle() } label: {
                                Label("완료 \(completed.count)", systemImage: showsCompleted ? "chevron.down" : "chevron.right")
                                    .contentShape(.rect)
                            }
                            .accessibilityValue(showsCompleted ? "펼침" : "접힘")
                            Spacer()
                            if showsCompleted { Button("모두 비우기") { module.clearCompleted(in: section) } }
                        }
                        .buttonStyle(.plain)
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(height: 22)
                        if showsCompleted { ForEach(completed, content: row) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: TaskEntry) -> some View {
        if let editing = module.editing, editing.id == entry.id {
            TaskForm(
                draft: Binding(get: { module.editing ?? editing }, set: { module.editing = $0 }),
                section: section, module: module, submitTitle: "저장", cancel: { module.editing = nil }
            ) {
                if let draft = module.editing, module.commit(draft, in: section) { module.editing = nil }
            }
        } else {
            HStack(spacing: 8) {
                iconButton(
                    "\(entry.title) \(entry.isCompleted ? "완료 취소" : "완료")",
                    entry.isCompleted ? "checkmark.circle.fill" : "circle"
                ) { module.setCompleted(entry, !entry.isCompleted, in: section) }
                Text(verbatim: entry.title)
                    .strikethrough(entry.isCompleted)
                    .foregroundStyle(entry.isCompleted ? .secondary : .primary)
                    .layoutPriority(1)
                if !entry.project.isEmpty {
                    Text(verbatim: entry.project).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let due = entry.due { dueLabel(due, isCompleted: entry.isCompleted) }
                iconButton("\(entry.title) 수정", "pencil") { module.editing = entry }
                iconButton("\(entry.title) 삭제", "trash") { module.delete(entry, in: section) }
            }
            .lineLimit(1)
            .frame(height: 24)
        }
    }

    private func reminderRow(_ reminder: ReminderItem) -> some View {
        HStack(spacing: 8) {
            iconButton("\(reminder.title) 미리 알림 완료", "circle") { module.complete(reminder) }
                .disabled(module.completing.contains(reminder.id))
            Text(verbatim: reminder.title).layoutPriority(1)
            Spacer(minLength: 8)
            Label("미리 알림 · \(reminder.list)", systemImage: "list.bullet")
                .font(.caption).foregroundStyle(.secondary)
            if let due = module.dueDay(reminder) { dueLabel(due, isCompleted: false) }
        }
        .lineLimit(1)
        // 수정과 삭제 버튼이 없는 만큼 비워 로컬 항목과 날짜 줄을 맞춘다.
        .padding(.trailing, 56)
        .frame(height: 24)
    }

    private func dueLabel(_ due: CalendarDay, isCompleted: Bool) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: (due.year == module.today.year ? "" : "\(due.year). ") + "\(due.month). \(due.day).")
                .foregroundStyle(.secondary)
            Text(verbatim: due.dDay(from: module.today))
                .fontWeight(.semibold)
                .foregroundStyle(isCompleted || due > module.today ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                .frame(width: 48, alignment: .trailing)
        }
        .font(.caption.monospacedDigit())
        .fixedSize()
    }

    private func iconButton(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 20, height: 20).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(label)
    }
}

/// 추가와 수정에 함께 쓰는 한 줄 입력.
private struct TaskForm: View {
    @Binding var draft: TaskEntry
    let section: TaskSection
    let module: TasksModule
    let submitTitle: String
    var cancel: (() -> Void)?
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(section == .checklist ? "할 일" : "데드라인", text: $draft.title)
                .onSubmit(submit)
            if section == .deadlines {
                TextField("프로젝트", text: $draft.project).frame(width: 120).onSubmit(submit)
            } else {
                Toggle("기한", isOn: Binding(
                    get: { draft.due != nil }, set: { draft.due = $0 ? module.today : nil }))
            }
            if let due = draft.due {
                // 팝오버를 쓰는 모양은 패널의 키보드 포커스를 빼앗아 노치를 닫는다.
                DatePicker("날짜", selection: Binding(
                    get: { due.noon(in: module.timeZone()) },
                    set: { draft.due = CalendarDay($0, in: module.timeZone()) }
                ), displayedComponents: .date)
                .datePickerStyle(.stepperField)
                .labelsHidden()
                .fixedSize()
            }
            Button(submitTitle, action: submit)
                .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let cancel { Button("취소", action: cancel) }
        }
        .textFieldStyle(.roundedBorder)
        .frame(height: 24)
    }
}

struct TasksSettings: View {
    let module: TasksModule

    var body: some View {
        Form {
            Section {
                Toggle("미리 알림을 체크리스트에 함께 표시", isOn: Binding(
                    get: { module.remindersEnabled }, set: { module.setRemindersEnabled($0) }))
                .disabled(!module.isRunning)
            } footer: {
                Text(module.isRunning
                    ? "미리 알림은 저장하지 않고 표시만 하며, 완료 표시 외에는 바꾸지 않습니다"
                    : "할 일 모듈을 켜면 바꿀 수 있습니다")
            }
            if module.remindersEnabled, module.isRunning {
                if let text = module.reminderMessage {
                    HStack {
                        Text(verbatim: text).foregroundStyle(.secondary)
                        Spacer()
                        if module.reminderAccess == .notDetermined {
                            Button("권한 요청") { module.requestReminderAccess() }
                        } else if module.canOpenReminderSettings {
                            Button("권한 설정 열기") { module.openPrivacySettings() }
                        }
                    }
                }
                if !module.reminderLists.isEmpty {
                    Section("표시할 목록") {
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
                    Text("미리 알림 목록이 없습니다").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
