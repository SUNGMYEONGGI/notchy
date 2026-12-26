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
                Toggle(L10n.tr("자동화 실행 허용"), isOn: $module.isAutomationEnabled)
            } header: {
                Text(L10n.tr("전체 제어"))
            } footer: {
                Text(L10n.tr("끄면 모든 감시와 일정 타이머를 멈추고, 실행 중인 규칙과 스크립트를 즉시 취소합니다."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let problem = module.problem {
                Section {
                    HStack {
                        Text(verbatim: problem).foregroundStyle(.red)
                        Spacer()
                        Button(L10n.tr("확인")) { module.dismissProblem() }
                    }
                }
            }
            if let scriptProblem = module.scripts.problem {
                Section {
                    HStack {
                        Text(verbatim: scriptProblem).foregroundStyle(.red)
                        Spacer()
                        Button(L10n.tr("확인")) { module.scripts.dismissProblem() }
                    }
                }
            }

            Section {
                if module.rules.isEmpty {
                    Text(L10n.tr("등록된 규칙이 없습니다")).foregroundStyle(.secondary)
                } else {
                    ForEach(module.rules) { rule in
                        ruleSettingsRow(rule)
                    }
                }
                Button(L10n.tr("규칙 추가…")) {
                    editingRule = RuleDraft.blank(defaultScriptID: module.scripts.scripts.first?.id)
                }
                if let dryRunPreview {
                    dryRunLine(dryRunPreview.ruleName, dryRunPreview.result)
                }
            } header: {
                Text(L10n.tr("규칙 관리"))
            } footer: {
                Text(L10n.tr("연속 3회 실패한 규칙은 자동으로 꺼집니다. 다시 켜면 실패 횟수가 초기화됩니다."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                if module.scripts.scripts.isEmpty {
                    Text(L10n.tr("등록된 스크립트가 없습니다")).foregroundStyle(.secondary)
                } else {
                    ForEach(module.scripts.scripts) { script in
                        scriptSettingsRow(script)
                    }
                }
                Button(L10n.tr("스크립트 추가…")) {
                    scriptError = nil
                    editingScript = ScriptDraft()
                }
                if let scriptError {
                    Text(verbatim: scriptError).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text(L10n.tr("등록한 스크립트"))
            } footer: {
                Text(L10n.tr("절대 경로의 실행 파일만 셸 없이 실행합니다. 다른 사용자가 고칠 수 있는 파일은 거부됩니다."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.tr("실행 기록", en: "Logs")) {
                HStack {
                    Text(verbatim: L10n.tr("저장된 기록 %lld건", module.logs.count)).foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.tr("기록 지우기…"), role: .destructive) { confirmsClearLogs = true }
                        .disabled(module.logs.isEmpty)
                        .confirmationDialog(L10n.tr("자동화 실행 기록을 모두 지울까요?"), isPresented: $confirmsClearLogs) {
                            Button(L10n.tr("모두 지우기"), role: .destructive) { module.clearLogs() }
                            Button(L10n.tr("취소"), role: .cancel) {}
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
                        Text(L10n.tr("자동 중지"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .fixedSize()
                            .layoutPriority(1)
                    } else if rule.requiresConfirmation {
                        Text(L10n.tr("확인 필요"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .layoutPriority(1)
                    }
                }
                Text(verbatim: "\(rule.trigger.shortSummary) → \(rule.action.summary(scripts: module.scripts.scripts)) · \(L10n.tr("쿨다운 %@", rule.cooldownText))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(L10n.tr("테스트")) {
                dryRunPreview = (rule.name, module.dryRun(rule))
            }
            .controlSize(.small)
            Button(L10n.tr("편집")) {
                editingRule = RuleDraft(rule: rule, defaultScriptID: module.scripts.scripts.first?.id)
            }
            .controlSize(.small)
            Button(L10n.tr("삭제"), systemImage: "trash", role: .destructive) {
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
                        Text(L10n.tr("확인 필요"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .fixedSize()
                            .layoutPriority(1)
                    }
                }
                Text(verbatim: "\(Redactor.redact(script.path)) · \(L10n.tr("제한 %lld초", script.timeout))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button(L10n.tr("편집")) {
                scriptError = nil
                editingScript = ScriptDraft(script: script)
            }
            .controlSize(.small)
            Button(L10n.tr("삭제"), systemImage: "trash", role: .destructive) {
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
    enum ActionKind: String, CaseIterable { case notice, open, script, tidy }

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
    var tidyPath = URL.downloadsDirectory.path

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
        case .tidyFolder(let path):
            actionKind = .tidy
            tidyPath = path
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
            guard !trimmed.isEmpty else { return .failure(DraftError(L10n.tr("감시할 앱을 선택해 주세요"))) }
            trigger = .appActivated(bundleID: trimmed)
        case .folder:
            let trimmed = folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .failure(DraftError(L10n.tr("감시할 폴더를 선택해 주세요"))) }
            trigger = .folderChanged(path: trimmed, extensions: AutomationTrigger.extensions(from: folderExtensions))
        case .device:
            trigger = .device(deviceEvent)
        }

        let action: AutomationAction
        switch actionKind {
        case .notice:
            let trimmed = noticeText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .failure(DraftError(L10n.tr("알림 문구를 입력해 주세요"))) }
            action = .notice(text: trimmed)
        case .open:
            switch openKind {
            case .app:
                let trimmed = openAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return .failure(DraftError(L10n.tr("열 앱을 선택해 주세요"))) }
                action = .open(OpenTarget(kind: .app, value: trimmed, name: AutomationAppName.displayName(for: trimmed)))
            case .path:
                let trimmed = openPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return .failure(DraftError(L10n.tr("열 파일이나 폴더를 선택해 주세요"))) }
                action = .open(OpenTarget.file(URL(filePath: trimmed)))
            case .url:
                guard let target = OpenTarget.web(openURLText) else {
                    return .failure(DraftError(L10n.tr("올바른 웹 주소를 입력해 주세요 (file/javascript 제외)")))
                }
                action = .open(target)
            }
        case .script:
            guard let scriptID = selectedScriptID else {
                return .failure(DraftError(L10n.tr("실행할 스크립트를 선택해 주세요")))
            }
            action = .runScript(scriptID: scriptID)
        case .tidy:
            action = .tidyFolder(path: tidyPath)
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
                Section(L10n.tr("기본", en: "General")) {
                    TextField(L10n.tr("규칙 이름"), text: $draft.name, prompt: Text(L10n.tr("비워 두면 조건 이름으로 저장됩니다")))
                    Toggle(L10n.tr("활성화"), isOn: $draft.isEnabled)
                    Toggle(L10n.tr("실행 전 확인"), isOn: $draft.requiresConfirmation)
                    HStack {
                        Text(L10n.tr("쿨다운 (초)"))
                        Spacer()
                        TextField("60", value: $draft.cooldownSeconds, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Stepper(L10n.tr("쿨다운"), value: $draft.cooldownSeconds, in: AutomationRule.cooldownRange, step: 10)
                            .labelsHidden()
                    }
                }

                Section(L10n.tr("조건 (Trigger)")) {
                    Picker(L10n.tr("종류"), selection: $draft.triggerKind) {
                        Text(L10n.tr("일정", en: "Schedule")).tag(RuleDraft.TriggerKind.schedule)
                        Text(L10n.tr("앱 실행")).tag(RuleDraft.TriggerKind.app)
                        Text(L10n.tr("폴더 변경")).tag(RuleDraft.TriggerKind.folder)
                        Text(L10n.tr("기기 이벤트")).tag(RuleDraft.TriggerKind.device)
                    }
                    triggerFields
                }

                Section(L10n.tr("동작 (Action)")) {
                    Picker(L10n.tr("종류"), selection: $draft.actionKind) {
                        Text(L10n.tr("알림 표시")).tag(RuleDraft.ActionKind.notice)
                        Text(L10n.tr("대상 열기")).tag(RuleDraft.ActionKind.open)
                        Text(L10n.tr("스크립트 실행")).tag(RuleDraft.ActionKind.script)
                        Text(L10n.tr("폴더 정리", en: "Tidy Folder")).tag(RuleDraft.ActionKind.tidy)
                    }
                    // 파일을 옮기는 동작이므로 확인을 기본으로 켠다. 끄는 것은 사용자가 정한다.
                    .onChange(of: draft.actionKind) { _, kind in if kind == .tidy { draft.requiresConfirmation = true } }
                    actionFields
                }

                if let testResult {
                    Section(L10n.tr("테스트 결과")) {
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
                    Button(L10n.tr("삭제"), role: .destructive) { onDelete(draft.id) }
                }
                Button(L10n.tr("테스트 (Dry-run)")) { runDryTest() }
                Spacer()
                Button(L10n.tr("취소")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                // 한글 조합 중인 글자가 확정되도록 저장 시점에 포커스를 먼저 해제한다.
                Button(L10n.tr("저장")) { commitAndSave() }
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
            DatePicker(L10n.tr("시각"), selection: $draft.scheduleDate, displayedComponents: .hourAndMinute)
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
                                .frame(width: L10n.isEnglish ? 36 : 28, height: 24)
                                .background(selected ? Color.accentColor : Color.secondary.opacity(0.18), in: .capsule)
                                .foregroundStyle(selected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(verbatim: draft.weekdays.isEmpty ? L10n.tr("요일을 선택하지 않으면 매일 실행합니다") : AutomationTrigger.weekdaySummary(Array(draft.weekdays)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case .app:
            LabeledContent(L10n.tr("선택된 앱")) {
                Text(verbatim: draft.triggerBundleID.isEmpty ? L10n.tr("없음") : AutomationAppName.displayName(for: draft.triggerBundleID))
                    .foregroundStyle(draft.triggerBundleID.isEmpty ? .secondary : .primary)
            }
            HStack {
                Menu(L10n.tr("실행 중인 앱")) {
                    ForEach(runningAppIDs, id: \.self) { bundleID in
                        Button(AutomationAppName.displayName(for: bundleID)) { draft.triggerBundleID = bundleID }
                    }
                }
                Button(L10n.tr("다른 앱 선택…")) { chooseApp { draft.triggerBundleID = $0 } }
            }

        case .folder:
            LabeledContent(L10n.tr("경로")) {
                Text(verbatim: draft.folderPath.isEmpty ? L10n.tr("없음") : Redactor.redact(draft.folderPath))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(draft.folderPath.isEmpty ? .secondary : .primary)
            }
            Button(L10n.tr("폴더 선택…")) { chooseFolder { draft.folderPath = $0 } }
            TextField(L10n.tr("확장자 필터"), text: $draft.folderExtensions, prompt: Text(L10n.tr("예: pdf, png (비우면 전체)")))

        case .device:
            Picker(L10n.tr("이벤트"), selection: $draft.deviceEvent) {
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
            TextField(L10n.tr("알림 문구"), text: $draft.noticeText, prompt: Text(L10n.tr("노치에 표시할 짧은 문구")))

        case .open:
            Picker(L10n.tr("대상 종류"), selection: $draft.openKind) {
                Text(L10n.tr("앱")).tag(OpenTarget.Kind.app)
                Text(L10n.tr("파일·폴더")).tag(OpenTarget.Kind.path)
                Text(L10n.tr("웹 주소", en: "Web URL")).tag(OpenTarget.Kind.url)
            }
            switch draft.openKind {
            case .app:
                LabeledContent(L10n.tr("선택된 앱")) {
                    Text(verbatim: draft.openAppBundleID.isEmpty ? L10n.tr("없음") : AutomationAppName.displayName(for: draft.openAppBundleID))
                        .foregroundStyle(draft.openAppBundleID.isEmpty ? .secondary : .primary)
                }
                HStack {
                    Menu(L10n.tr("실행 중인 앱")) {
                        ForEach(runningAppIDs, id: \.self) { bundleID in
                            Button(AutomationAppName.displayName(for: bundleID)) { draft.openAppBundleID = bundleID }
                        }
                    }
                    Button(L10n.tr("다른 앱 선택…")) { chooseApp { draft.openAppBundleID = $0 } }
                }
            case .path:
                LabeledContent(L10n.tr("경로")) {
                    Text(verbatim: draft.openPath.isEmpty ? L10n.tr("없음") : Redactor.redact(draft.openPath))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(draft.openPath.isEmpty ? .secondary : .primary)
                }
                Button(L10n.tr("파일 또는 폴더 선택…")) { chooseAnyPath { draft.openPath = $0 } }
            case .url:
                TextField(L10n.tr("주소"), text: $draft.openURLText, prompt: Text("https://example.com"))
            }

        case .script:
            if module.scripts.scripts.isEmpty {
                Text(L10n.tr("먼저 '등록한 스크립트'에서 스크립트를 추가해 주세요"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker(L10n.tr("스크립트 선택"), selection: $draft.selectedScriptID) {
                    ForEach(module.scripts.scripts) { script in
                        Text(verbatim: script.name).tag(Optional(script.id))
                    }
                }
            }

        case .tidy:
            LabeledContent(L10n.tr("경로")) {
                Text(verbatim: Redactor.redact(draft.tidyPath)).lineLimit(1).truncationMode(.middle)
            }
            Button(L10n.tr("폴더 선택…")) { chooseFolder { draft.tidyPath = $0 } }
            Text(L10n.tr(
                "폴더 바로 아래의 파일을 분류 폴더로 옮깁니다. 분류와 기간은 파일 보관함의 정리 화면을 따르고, 그 화면에서 마지막 실행을 되돌릴 수 있습니다. 폴더 변경 조건에서는 마지막 변경 5분 뒤에 실행합니다.",
                en: "Moves files directly inside the folder into category folders. Categories and file age follow the Tidy screen in Files, where you can undo the last run. With a folder change trigger, it runs 5 minutes after the last change."))
                .font(.caption)
                .foregroundStyle(.secondary)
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
                Section(L10n.tr("실행 파일")) {
                    LabeledContent(L10n.tr("경로")) {
                        Text(verbatim: draft.path.isEmpty ? L10n.tr("선택되지 않음") : Redactor.redact(draft.path))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(draft.path.isEmpty ? .secondary : .primary)
                    }
                    Button(L10n.tr("파일 선택…"), action: chooseScript)
                    if let fileProblem {
                        Text(verbatim: fileProblem).font(.caption).foregroundStyle(.orange)
                    }
                }

                Section(L10n.tr("옵션")) {
                    TextField(L10n.tr("이름"), text: $draft.name, prompt: Text(L10n.tr("비워 두면 파일 이름으로 저장됩니다")))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.tr("인자 (한 줄당 하나)")).font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $draft.argumentsText)
                            .font(.system(.caption, design: .monospaced))
                            .frame(height: 82)
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)) }
                    }
                    HStack {
                        Text(L10n.tr("시간 제한 (초)"))
                        Spacer()
                        TextField("60", value: $draft.timeout, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Stepper(L10n.tr("시간 제한"), value: $draft.timeout, in: RegisteredScript.timeoutRange, step: 10)
                            .labelsHidden()
                    }
                    Toggle(L10n.tr("위험 작업 확인 (실행할 때마다 묻기)"), isOn: $draft.confirms)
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
                    Button(L10n.tr("삭제"), role: .destructive) { onDelete(draft.id) }
                }
                Spacer()
                Button(L10n.tr("취소")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("저장")) { commitAndSave() }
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
