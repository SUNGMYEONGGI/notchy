import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AutomationSettings: View {
    @Bindable var module: AutomationModule
    @State private var editingRule: RuleDraft?
    @State private var editingScript: ScriptDraft?
    @State private var scriptError: String?
    @State private var dryRunPreview: (ruleName: String, result: DryRunResult)?
    @State private var confirmsClearLogs = false

    var body: some View {
        Form {
            Section {
                Toggle("자동화 실행 허용", isOn: $module.isAutomationEnabled)
            } header: {
                Text("전체 제어")
            } footer: {
                Text("끄면 모든 감시와 일정 타이머를 멈추고, 실행 중인 규칙과 스크립트를 즉시 취소합니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let problem = module.problem {
                Section {
                    HStack {
                        Text(verbatim: problem).foregroundStyle(.red)
                        Spacer()
                        Button("확인") { module.dismissProblem() }
                    }
                }
            }
            if let scriptProblem = module.scripts.problem {
                Section {
                    HStack {
                        Text(verbatim: scriptProblem).foregroundStyle(.red)
                        Spacer()
                        Button("확인") { module.scripts.dismissProblem() }
                    }
                }
            }

            Section {
                if module.rules.isEmpty {
                    Text("등록된 규칙이 없습니다").foregroundStyle(.secondary)
                } else {
                    ForEach(module.rules) { rule in
                        ruleSettingsRow(rule)
                    }
                }
                Button("규칙 추가…") {
                    editingRule = RuleDraft.blank(defaultScriptID: module.scripts.scripts.first?.id)
                }
                if let dryRunPreview {
                    dryRunLine(dryRunPreview.ruleName, dryRunPreview.result)
                }
            } header: {
                Text("규칙 관리")
            } footer: {
                Text("연속 3회 실패한 규칙은 자동으로 꺼집니다. 다시 켜면 실패 횟수가 초기화됩니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                if module.scripts.scripts.isEmpty {
                    Text("등록된 스크립트가 없습니다").foregroundStyle(.secondary)
                } else {
                    ForEach(module.scripts.scripts) { script in
                        scriptSettingsRow(script)
                    }
                }
                Button("스크립트 추가…") {
                    scriptError = nil
                    editingScript = ScriptDraft()
                }
                if let scriptError {
                    Text(verbatim: scriptError).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("등록한 스크립트")
            } footer: {
                Text("절대 경로의 실행 파일만 셸 없이 실행합니다. 다른 사용자가 고칠 수 있는 파일은 거부됩니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("실행 기록") {
                HStack {
                    Text(verbatim: "저장된 기록 \(module.logs.count)건").foregroundStyle(.secondary)
                    Spacer()
                    Button("기록 지우기…", role: .destructive) { confirmsClearLogs = true }
                        .disabled(module.logs.isEmpty)
                        .confirmationDialog("자동화 실행 기록을 모두 지울까요?", isPresented: $confirmsClearLogs) {
                            Button("모두 지우기", role: .destructive) { module.clearLogs() }
                            Button("취소", role: .cancel) {}
                        }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editingRule) { draft in
            RuleEditorSheet(
                module: module,
                draft: draft,
                onSave: { rule in
                    if module.saveRule(rule) { editingRule = nil }
                },
                onDelete: draft.isExisting ? { id in
                    if module.deleteRule(id) { editingRule = nil }
                } : nil
            )
        }
        .sheet(item: $editingScript) { draft in
            ScriptEditorSheet(
                draft: draft,
                onSave: { script in
                    do {
                        try module.scripts.register(script)
                        scriptError = nil
                        editingScript = nil
                    } catch {
                        return error.localizedDescription
                    }
                    return nil
                },
                onDelete: draft.isExisting ? { id in
                    do {
                        try module.scripts.remove(id)
                        scriptError = nil
                        editingScript = nil
                    } catch {
                        scriptError = error.localizedDescription
                    }
                } : nil
            )
        }
    }

    private func ruleSettingsRow(_ rule: AutomationRule) -> some View {
        HStack(spacing: 10) {
            Toggle(
                rule.name,
                isOn: Binding(
                    get: { rule.isEnabled },
                    set: { module.setRuleEnabled(rule.id, $0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: rule.name).fontWeight(.medium).lineLimit(1)
                    if rule.isAutoPaused {
                        Text("자동 중지")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .fixedSize()
                            .layoutPriority(1)
                    } else if rule.requiresConfirmation {
                        Text("확인 필요")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .layoutPriority(1)
                    }
                }
                Text(verbatim: "\(rule.trigger.shortSummary) → \(rule.action.summary(scripts: module.scripts.scripts)) · 쿨다운 \(rule.cooldownText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("테스트") {
                dryRunPreview = (rule.name, module.dryRun(rule))
            }
            .controlSize(.small)
            Button("편집") {
                editingRule = RuleDraft(rule: rule, defaultScriptID: module.scripts.scripts.first?.id)
            }
            .controlSize(.small)
            Button("삭제", systemImage: "trash", role: .destructive) {
                module.deleteRule(rule.id)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
    }

    private func scriptSettingsRow(_ script: RegisteredScript) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: script.name).fontWeight(.medium).lineLimit(1)
                    if script.confirms {
                        Text("확인 필요")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .fixedSize()
                            .layoutPriority(1)
                    }
                }
                Text(verbatim: "\(Redactor.redact(script.path)) · 제한 \(script.timeout)초")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button("편집") {
                scriptError = nil
                editingScript = ScriptDraft(script: script)
            }
            .controlSize(.small)
            Button("삭제", systemImage: "trash", role: .destructive) {
                do {
                    try module.scripts.remove(script.id)
                    scriptError = nil
                } catch {
                    scriptError = error.localizedDescription
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
    }

    private func dryRunLine(_ name: String, _ result: DryRunResult) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "[\(name)] \(result.summary)")
                .font(.caption.weight(.medium))
                .foregroundStyle(result.isReady ? Color.primary : Color.orange)
            ForEach(result.warnings, id: \.self) { warning in
                Text(verbatim: "• \(warning)").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: 규칙 편집기

private struct RuleDraft: Identifiable {
    enum TriggerKind: String, CaseIterable { case schedule, app, folder, device }
    enum ActionKind: String, CaseIterable { case notice, open, script }

    let id: UUID
    let isExisting: Bool
    var name = ""
    var isEnabled = true
    var consecutiveFailures = 0
    var cooldownSeconds = 60
    var requiresConfirmation = false

    var triggerKind: TriggerKind = .schedule
    var scheduleDate: Date = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
    var weekdays: Set<Int> = []
    var triggerBundleID = ""
    var folderPath = ""
    var folderExtensions = ""
    var deviceEvent: DeviceEvent = .powerConnected

    var actionKind: ActionKind = .notice
    var noticeText = ""
    var openKind: OpenTarget.Kind = .app
    var openAppBundleID = ""
    var openPath = ""
    var openURLText = ""
    var selectedScriptID: UUID?

    static func blank(defaultScriptID: UUID?) -> RuleDraft {
        var draft = RuleDraft(id: UUID(), isExisting: false)
        draft.selectedScriptID = defaultScriptID
        return draft
    }

    init(id: UUID, isExisting: Bool) {
        self.id = id
        self.isExisting = isExisting
    }

    init(rule: AutomationRule, defaultScriptID: UUID?) {
        id = rule.id
        isExisting = true
        name = rule.name
        isEnabled = rule.isEnabled
        consecutiveFailures = rule.consecutiveFailures
        cooldownSeconds = rule.cooldownSeconds
        requiresConfirmation = rule.requiresConfirmation
        selectedScriptID = defaultScriptID

        switch rule.trigger {
        case .schedule(let hour, let minute, let days):
            triggerKind = .schedule
            scheduleDate = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
            weekdays = Set(days)
        case .appActivated(let bundleID):
            triggerKind = .app
            triggerBundleID = bundleID
        case .folderChanged(let path, let extensions):
            triggerKind = .folder
            folderPath = path
            folderExtensions = extensions.joined(separator: ", ")
        case .device(let event):
            triggerKind = .device
            deviceEvent = event
        }

        switch rule.action {
        case .notice(let text):
            actionKind = .notice
            noticeText = text
        case .open(let target):
            actionKind = .open
            openKind = target.kind
            switch target.kind {
            case .app: openAppBundleID = target.value
            case .path: openPath = target.value
            case .url: openURLText = target.value
            }
        case .runScript(let scriptID):
            actionKind = .script
            selectedScriptID = scriptID
        }
    }

    func build() -> Result<AutomationRule, DraftError> {
        let trigger: AutomationTrigger
        switch triggerKind {
        case .schedule:
            let parts = Calendar.current.dateComponents([.hour, .minute], from: scheduleDate)
            trigger = .schedule(
                hour: parts.hour ?? 9,
                minute: parts.minute ?? 0,
                weekdays: AutomationTrigger.normalizedWeekdays(Array(weekdays))
            )
        case .app:
            let trimmed = triggerBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .failure(DraftError("감시할 앱을 선택해 주세요")) }
            trigger = .appActivated(bundleID: trimmed)
        case .folder:
            let trimmed = folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .failure(DraftError("감시할 폴더를 선택해 주세요")) }
            trigger = .folderChanged(path: trimmed, extensions: AutomationTrigger.extensions(from: folderExtensions))
        case .device:
            trigger = .device(deviceEvent)
        }

        let action: AutomationAction
        switch actionKind {
        case .notice:
            let trimmed = noticeText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .failure(DraftError("알림 문구를 입력해 주세요")) }
            action = .notice(text: trimmed)
        case .open:
            switch openKind {
            case .app:
                let trimmed = openAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return .failure(DraftError("열 앱을 선택해 주세요")) }
                action = .open(OpenTarget(kind: .app, value: trimmed, name: AutomationAppName.displayName(for: trimmed)))
            case .path:
                let trimmed = openPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return .failure(DraftError("열 파일이나 폴더를 선택해 주세요")) }
                action = .open(OpenTarget.file(URL(filePath: trimmed)))
            case .url:
                guard let target = OpenTarget.web(openURLText) else {
                    return .failure(DraftError("올바른 웹 주소를 입력해 주세요 (file/javascript 제외)"))
                }
                action = .open(target)
            }
        case .script:
            guard let scriptID = selectedScriptID else {
                return .failure(DraftError("실행할 스크립트를 선택해 주세요"))
            }
            action = .runScript(scriptID: scriptID)
        }

        return .success(AutomationRule(
            id: id,
            name: name,
            isEnabled: isEnabled,
            trigger: trigger,
            action: action,
            cooldownSeconds: cooldownSeconds,
            requiresConfirmation: requiresConfirmation,
            consecutiveFailures: consecutiveFailures
        ))
    }

    struct DraftError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }
}

private struct RuleEditorSheet: View {
    let module: AutomationModule
    @State var draft: RuleDraft
    let onSave: (AutomationRule) -> Void
    let onDelete: ((UUID) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var validationError: String?
    @State private var testResult: DryRunResult?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("기본") {
                    TextField("규칙 이름", text: $draft.name, prompt: Text("비워 두면 조건 이름으로 저장됩니다"))
                    Toggle("활성화", isOn: $draft.isEnabled)
                    Toggle("실행 전 확인", isOn: $draft.requiresConfirmation)
                    HStack {
                        Text("쿨다운 (초)")
                        Spacer()
                        TextField("60", value: $draft.cooldownSeconds, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Stepper("쿨다운", value: $draft.cooldownSeconds, in: AutomationRule.cooldownRange, step: 10)
                            .labelsHidden()
                    }
                }

                Section("조건 (Trigger)") {
                    Picker("종류", selection: $draft.triggerKind) {
                        Text("일정").tag(RuleDraft.TriggerKind.schedule)
                        Text("앱 실행").tag(RuleDraft.TriggerKind.app)
                        Text("폴더 변경").tag(RuleDraft.TriggerKind.folder)
                        Text("기기 이벤트").tag(RuleDraft.TriggerKind.device)
                    }
                    triggerFields
                }

                Section("동작 (Action)") {
                    Picker("종류", selection: $draft.actionKind) {
                        Text("알림 표시").tag(RuleDraft.ActionKind.notice)
                        Text("대상 열기").tag(RuleDraft.ActionKind.open)
                        Text("스크립트 실행").tag(RuleDraft.ActionKind.script)
                    }
                    actionFields
                }

                if let testResult {
                    Section("테스트 결과") {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: testResult.summary)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(testResult.isReady ? Color.primary : Color.orange)
                            ForEach(testResult.warnings, id: \.self) { warning in
                                Text(verbatim: "• \(warning)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if let validationError {
                    Section {
                        Text(verbatim: validationError).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                if let onDelete {
                    Button("삭제", role: .destructive) { onDelete(draft.id) }
                }
                Button("테스트 (Dry-run)") { runDryTest() }
                Spacer()
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                // 한글 조합 중인 글자가 확정되도록 저장 시점에 포커스를 먼저 해제한다.
                Button("저장") { commitAndSave() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 490, height: 510)
    }

    @ViewBuilder
    private var triggerFields: some View {
        switch draft.triggerKind {
        case .schedule:
            DatePicker("시각", selection: $draft.scheduleDate, displayedComponents: .hourAndMinute)
                .datePickerStyle(.stepperField)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(1...7, id: \.self) { day in
                        let selected = draft.weekdays.contains(day)
                        Button {
                            if selected { draft.weekdays.remove(day) } else { draft.weekdays.insert(day) }
                        } label: {
                            Text(verbatim: AutomationTrigger.weekdayTitle(day))
                                .font(.caption.weight(.medium))
                                .frame(width: 28, height: 24)
                                .background(selected ? Color.accentColor : Color.secondary.opacity(0.18), in: .capsule)
                                .foregroundStyle(selected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(verbatim: draft.weekdays.isEmpty ? "요일을 선택하지 않으면 매일 실행합니다" : AutomationTrigger.weekdaySummary(Array(draft.weekdays)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case .app:
            LabeledContent("선택된 앱") {
                Text(verbatim: draft.triggerBundleID.isEmpty ? "없음" : AutomationAppName.displayName(for: draft.triggerBundleID))
                    .foregroundStyle(draft.triggerBundleID.isEmpty ? .secondary : .primary)
            }
            HStack {
                Menu("실행 중인 앱") {
                    ForEach(runningAppIDs, id: \.self) { bundleID in
                        Button(AutomationAppName.displayName(for: bundleID)) { draft.triggerBundleID = bundleID }
                    }
                }
                Button("다른 앱 선택…") { chooseApp { draft.triggerBundleID = $0 } }
            }

        case .folder:
            LabeledContent("경로") {
                Text(verbatim: draft.folderPath.isEmpty ? "없음" : Redactor.redact(draft.folderPath))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(draft.folderPath.isEmpty ? .secondary : .primary)
            }
            Button("폴더 선택…") { chooseFolder { draft.folderPath = $0 } }
            TextField("확장자 필터", text: $draft.folderExtensions, prompt: Text("예: pdf, png (비우면 전체)"))

        case .device:
            Picker("이벤트", selection: $draft.deviceEvent) {
                ForEach(DeviceEvent.allCases, id: \.self) { event in
                    Text(verbatim: event.title).tag(event)
                }
            }
        }
    }

    @ViewBuilder
    private var actionFields: some View {
        switch draft.actionKind {
        case .notice:
            TextField("알림 문구", text: $draft.noticeText, prompt: Text("노치에 표시할 짧은 문구"))

        case .open:
            Picker("대상 종류", selection: $draft.openKind) {
                Text("앱").tag(OpenTarget.Kind.app)
                Text("파일·폴더").tag(OpenTarget.Kind.path)
                Text("웹 주소").tag(OpenTarget.Kind.url)
            }
            switch draft.openKind {
            case .app:
                LabeledContent("선택된 앱") {
                    Text(verbatim: draft.openAppBundleID.isEmpty ? "없음" : AutomationAppName.displayName(for: draft.openAppBundleID))
                        .foregroundStyle(draft.openAppBundleID.isEmpty ? .secondary : .primary)
                }
                HStack {
                    Menu("실행 중인 앱") {
                        ForEach(runningAppIDs, id: \.self) { bundleID in
                            Button(AutomationAppName.displayName(for: bundleID)) { draft.openAppBundleID = bundleID }
                        }
                    }
                    Button("다른 앱 선택…") { chooseApp { draft.openAppBundleID = $0 } }
                }
            case .path:
                LabeledContent("경로") {
                    Text(verbatim: draft.openPath.isEmpty ? "없음" : Redactor.redact(draft.openPath))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(draft.openPath.isEmpty ? .secondary : .primary)
                }
                Button("파일 또는 폴더 선택…") { chooseAnyPath { draft.openPath = $0 } }
            case .url:
                TextField("주소", text: $draft.openURLText, prompt: Text("https://example.com"))
            }

        case .script:
            if module.scripts.scripts.isEmpty {
                Text("먼저 '등록한 스크립트'에서 스크립트를 추가해 주세요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker("스크립트", selection: $draft.selectedScriptID) {
                    ForEach(module.scripts.scripts) { script in
                        Text(verbatim: script.name).tag(Optional(script.id))
                    }
                }
            }
        }
    }

    private var runningAppIDs: [String] {
        Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier))
            .sorted { AutomationAppName.displayName(for: $0).localizedStandardCompare(AutomationAppName.displayName(for: $1)) == .orderedAscending }
    }

    private func runDryTest() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        switch draft.build() {
        case .success(let rule):
            validationError = nil
            testResult = module.dryRun(rule)
        case .failure(let error):
            validationError = error.message
            testResult = nil
        }
    }

    private func commitAndSave() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        switch draft.build() {
        case .success(let rule):
            validationError = nil
            onSave(rule)
        case .failure(let error):
            validationError = error.message
        }
    }

    private func chooseApp(_ apply: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        panel.begin { response in
            guard response == .OK, let bundleID = panel.url.flatMap({ Bundle(url: $0)?.bundleIdentifier }) else { return }
            apply(bundleID)
        }
    }

    private func chooseFolder(_ apply: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            apply(url.path)
        }
    }

    private func chooseAnyPath(_ apply: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            apply(url.path)
        }
    }
}

// MARK: 스크립트 편집기

private struct ScriptDraft: Identifiable {
    let id: UUID
    let isExisting: Bool
    var name = ""
    var path = ""
    var argumentsText = ""
    var timeout = 60
    var confirms = false

    init() {
        id = UUID()
        isExisting = false
    }

    init(script: RegisteredScript) {
        id = script.id
        isExisting = true
        name = script.name
        path = script.path
        argumentsText = script.arguments.joined(separator: "\n")
        timeout = script.timeout
        confirms = script.confirms
    }

    func toScript() -> RegisteredScript {
        RegisteredScript(
            id: id,
            name: name,
            path: path.trimmingCharacters(in: .whitespacesAndNewlines),
            arguments: RegisteredScript.arguments(from: argumentsText),
            timeout: timeout,
            confirms: confirms
        )
    }
}

private struct ScriptEditorSheet: View {
    @State var draft: ScriptDraft
    let onSave: (RegisteredScript) -> String?
    let onDelete: ((UUID) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var fileProblem: String?
    @State private var saveError: String?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("실행 파일") {
                    LabeledContent("경로") {
                        Text(verbatim: draft.path.isEmpty ? "선택되지 않음" : Redactor.redact(draft.path))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(draft.path.isEmpty ? .secondary : .primary)
                    }
                    Button("파일 선택…", action: chooseScript)
                    if let fileProblem {
                        Text(verbatim: fileProblem).font(.caption).foregroundStyle(.orange)
                    }
                }

                Section("옵션") {
                    TextField("이름", text: $draft.name, prompt: Text("비워 두면 파일 이름으로 저장됩니다"))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("인자 (한 줄당 하나)").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $draft.argumentsText)
                            .font(.system(.caption, design: .monospaced))
                            .frame(height: 82)
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)) }
                    }
                    HStack {
                        Text("시간 제한 (초)")
                        Spacer()
                        TextField("60", value: $draft.timeout, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Stepper("시간 제한", value: $draft.timeout, in: RegisteredScript.timeoutRange, step: 10)
                            .labelsHidden()
                    }
                    Toggle("위험 작업 확인 (실행할 때마다 묻기)", isOn: $draft.confirms)
                }

                if let saveError {
                    Section {
                        Text(verbatim: saveError).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                if let onDelete {
                    Button("삭제", role: .destructive) { onDelete(draft.id) }
                }
                Spacer()
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("저장") { commitAndSave() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 470, height: 430)
        .onAppear { inspectPath() }
    }

    private func chooseScript() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            draft.path = url.path
            if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draft.name = url.lastPathComponent
            }
            inspectPath()
        }
    }

    private func inspectPath() {
        guard !draft.path.isEmpty else { fileProblem = nil; return }
        do {
            try ScriptLibrary.check(draft.path)
            fileProblem = nil
        } catch {
            fileProblem = error.localizedDescription
        }
    }

    private func commitAndSave() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        saveError = onSave(draft.toScript())
    }
}
