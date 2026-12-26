import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceSettings: View {
    let module: WorkspaceModule

    @State private var editingProfile: WorkspaceProfile?
    @State private var deletingProfile: WorkspaceProfile?
    @State private var editingSheet: AppSheet?
    @State private var deletingSheet: AppSheet?
    @State private var editingScript: RegisteredScript?
    @State private var deletingScript: RegisteredScript?
    @State private var shortcutURLText = ""
    @State private var shortcutError: String?
    @State private var scriptError: String?

    var body: some View {
        Form {
            if let problem = module.storeProblem {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(verbatim: problem).font(.callout)
                        Spacer()
                        Button(L10n.tr("다시 확인")) { module.dismissStoreProblem() }
                    }
                }
            }
            if let feedback = module.feedback {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: feedback.isFailure ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(feedback.isFailure ? Color.orange : Color.accentColor)
                        Text(verbatim: feedback.text).font(.callout)
                        Spacer()
                        Button(L10n.tr("닫기")) { module.dismissFeedback() }
                    }
                }
            }
            profilesSection
            shortcutsSection
            answersSection
            sheetsSection
            scriptsSection
        }
        .formStyle(.grouped)
        .onAppear { module.refreshTrust() }
        .sheet(item: $editingProfile) { profile in
            ProfileEditorSheet(module: module, initial: profile)
        }
        .sheet(item: $editingSheet) { sheet in
            AppSheetEditor(module: module, initial: sheet)
        }
        .confirmationDialog(
            deletingSheet.map { L10n.tr("‘%@’에 추가한 단축키와 북마크를 지울까요?", en: "Delete the shortcuts and bookmarks you added for “%@”?", $0.name) } ?? "",
            isPresented: Binding(get: { deletingSheet != nil }, set: { if !$0 { deletingSheet = nil } }),
            titleVisibility: .visible
        ) {
            Button(L10n.tr("삭제"), role: .destructive) {
                if let sheet = deletingSheet { module.delete(sheet) }
                deletingSheet = nil
            }
            Button(L10n.tr("취소"), role: .cancel) { deletingSheet = nil }
        }
        .sheet(item: $editingScript) { script in
            ScriptEditorSheet(library: module.scripts, initial: script)
        }
        .confirmationDialog(
            deletingProfile.map { L10n.tr("‘%@’ 프로필을 삭제할까요?", $0.name) } ?? "",
            isPresented: Binding(get: { deletingProfile != nil }, set: { if !$0 { deletingProfile = nil } }),
            titleVisibility: .visible
        ) {
            Button(L10n.tr("삭제"), role: .destructive) {
                if let profile = deletingProfile { module.delete(profile) }
                deletingProfile = nil
            }
            Button(L10n.tr("취소"), role: .cancel) { deletingProfile = nil }
        } message: {
            Text(L10n.tr("묶어 둔 앱, 폴더, 주소의 원본은 그대로 유지됩니다."))
        }
        .confirmationDialog(
            deletingScript.map { L10n.tr("‘%@’ 스크립트를 목록에서 뺄까요?", $0.name) } ?? "",
            isPresented: Binding(get: { deletingScript != nil }, set: { if !$0 { deletingScript = nil } }),
            titleVisibility: .visible
        ) {
            Button(L10n.tr("삭제"), role: .destructive) {
                if let script = deletingScript {
                    do {
                        try module.scripts.remove(script.id)
                        scriptError = nil
                    } catch {
                        scriptError = error.localizedDescription
                    }
                }
                deletingScript = nil
            }
            Button(L10n.tr("취소"), role: .cancel) { deletingScript = nil }
        } message: {
            Text(L10n.tr("원본 스크립트 파일은 지우지 않습니다."))
        }
    }

    // MARK: 프로필

    private var profilesSection: some View {
        Section {
            if module.profiles.isEmpty {
                Text(L10n.tr("등록된 프로필이 없습니다."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(module.profiles) { profile in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: profile.name).lineLimit(1)
                            HStack(spacing: 6) {
                                Text(verbatim: L10n.tr("항목 %lld개", profile.targets.count))
                                if profile.placesWindows {
                                    let count = profile.windows.reduce(0) { $0 + $1.frames.count }
                                    Text(verbatim: count > 0 ? L10n.tr("· 창 %lld개 저장", count) : L10n.tr("· 창 위치 복원"))
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if profile.placesWindows && module.isTrusted {
                            Button(L10n.tr("창 저장")) {
                                Task { await module.saveWindows(of: profile) }
                            }
                            .controlSize(.small)
                            .disabled(profile.targets.allSatisfy { $0.kind != .app })
                        }
                        Button(L10n.tr("편집")) { editingProfile = profile }
                            .controlSize(.small)
                        Button(L10n.tr("삭제"), role: .destructive) { deletingProfile = profile }
                            .controlSize(.small)
                    }
                }
            }
            if module.profiles.contains(where: \.placesWindows) {
                trustRow
            }
            Button(L10n.tr("프로필 추가…")) { editingProfile = WorkspaceProfile() }
        } header: {
            Text(L10n.tr("프로필"))
        } footer: {
            Text(L10n.tr("앱, 폴더, 파일, 웹 주소를 묶어 한 번에 엽니다."))
        }
    }

    private var trustRow: some View {
        HStack(spacing: 8) {
            Image(systemName: module.isTrusted ? "checkmark.shield" : "lock.shield")
                .foregroundStyle(module.isTrusted ? Color.secondary : Color.orange)
            Text(module.isTrusted ? L10n.tr("손쉬운 사용 권한 허용됨") : L10n.tr("창 위치 복원에 손쉬운 사용 권한이 필요합니다"))
                .font(.caption)
                .foregroundStyle(module.isTrusted ? Color.secondary : Color.primary)
            Spacer()
            if !module.isTrusted {
                Button(L10n.tr("권한 요청")) { module.requestTrust() }
                    .controlSize(.small)
                Button(L10n.tr("시스템 설정 열기")) { module.openAccessibilitySettings() }
                    .controlSize(.small)
            }
        }
    }

    // MARK: 실행기 바로가기

    private var shortcutsSection: some View {
        Section {
            if module.items.isEmpty {
                Text(L10n.tr("추가한 바로가기가 없습니다."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(module.items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: targetSymbol(item))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: item.name).lineLimit(1)
                            Text(verbatim: targetDetail(item))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button { module.remove(item) } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L10n.tr("%@ 삭제", item.name))
                    }
                }
            }
            HStack(spacing: 8) {
                TextField(L10n.tr("웹 주소", en: "Web URL"), text: $shortcutURLText, prompt: Text(verbatim: "https://example.com"))
                    .onSubmit(addShortcutURL)
                Button(L10n.tr("추가")) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    addShortcutURL()
                }
            }
            if let shortcutError {
                Text(verbatim: shortcutError)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button(L10n.tr("폴더·파일 추가…")) {
                pickTargets(contentTypes: nil, canChooseDirectories: true) { urls in
                    module.add(urls.map(OpenTarget.file))
                }
            }
        } header: {
            Text(L10n.tr("실행기 바로가기"))
        } footer: {
            Text(L10n.tr("설치된 앱은 실행기가 자동으로 찾습니다. 여기에는 자주 여는 폴더, 파일, 웹 주소를 추가하세요."))
        }
    }

    private func addShortcutURL() {
        let trimmed = shortcutURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            shortcutError = L10n.tr("주소를 입력해 주세요.")
            return
        }
        guard let target = OpenTarget.web(trimmed) else {
            shortcutError = L10n.tr("열 수 없는 주소입니다.")
            return
        }
        module.add([target])
        shortcutURLText = ""
        shortcutError = nil
    }

    // MARK: 실행기 답

    private var answersSection: some View {
        Section {
            Toggle(L10n.tr("환율 답하기", en: "Answer Currency Questions"), isOn: Binding { module.rates.isEnabled } set: { module.rates.setEnabled($0) })
            switch module.rates.status {
            case .off: EmptyView()
            case .loading: status(L10n.tr("환율을 받는 중입니다", en: "Getting exchange rates"))
            case .failed: status(L10n.tr("환율을 받지 못했습니다. 노치를 다시 열면 한 번 더 받습니다", en: "Could not get exchange rates. Reopen the notch to try again"))
            case .ready(let table): status(L10n.tr("ECB %@ 기준", en: "ECB, %@", table.date))
            }
            if let problem = module.rates.problem {
                Text(verbatim: problem).font(.caption).foregroundStyle(.orange)
            }
        } header: {
            Text(L10n.tr("실행기에서 바로 답하기", en: "Launcher Answers"))
        } footer: {
            Text(L10n.tr("계산(150*1.1), 단위(10km 마일), 시간대(2pm PST in KST)는 인터넷 없이 답합니다. 환율을 켜면 api.frankfurter.dev에서 유럽중앙은행 환율표 전체를 하루에 한 번 받으며, 입력한 금액과 통화는 보내지 않습니다.", en: "Math (150*1.1), units (10 km to mi), and time zones (2pm PST in KST) are answered offline. When currency is on, the full European Central Bank rate table is downloaded once a day from api.frankfurter.dev. The amounts and currencies you type are never sent."))
        }
    }

    private func status(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.secondary)
    }

    // MARK: 앱별 목록

    private var sheetsSection: some View {
        Section {
            ForEach(module.sheets) { sheet in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: sheet.name).lineLimit(1)
                        Text(verbatim: L10n.tr("단축키 %lld개 · 북마크 %lld개", en: "%lld shortcuts · %lld bookmarks", sheet.visibleShortcuts.count, sheet.bookmarks.count))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.tr("편집")) { editingSheet = sheet }
                        .controlSize(.small)
                        .accessibilityLabel(L10n.tr("%@ 목록 편집", en: "Edit list for %@", sheet.name))
                    if module.isCustomized(sheet) {
                        let hasDefaults = !AppSheet.defaults(for: sheet.id).isEmpty
                        Button(hasDefaults ? L10n.tr("기본값으로", en: "Reset") : L10n.tr("삭제"), role: .destructive) { deletingSheet = sheet }
                            .controlSize(.small)
                    }
                }
            }
            Button(L10n.tr("앱 추가…")) {
                pickTargets(contentTypes: [.application], canChooseDirectories: false, allowsMultiple: false, directory: URL(filePath: "/Applications")) { urls in
                    guard let app = urls.first.map(OpenTarget.file), app.kind == .app else { return }
                    editingSheet = module.sheets.first { $0.id == app.value } ?? AppSheet(bundleID: app.value, name: app.name)
                }
            }
        } header: {
            Text(L10n.tr("앱별 단축키와 북마크", en: "Shortcuts and Bookmarks by App"))
        } footer: {
            Text(L10n.tr("노치를 열 때 쓰던 앱의 목록을 보여 줍니다. 단축키는 보기만 하고 대신 누르지 않습니다. 북마크는 실행기에서도 찾을 수 있습니다.", en: "Shows the list for the app you were using when you opened the notch. Shortcuts are for reference and are never pressed for you. Bookmarks also appear in the launcher."))
        }
    }

    // MARK: 등록한 스크립트

    private var scriptsSection: some View {
        Section {
            if let problem = module.scripts.problem {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(verbatim: problem).font(.callout)
                    Spacer()
                    Button(L10n.tr("확인")) { module.scripts.dismissProblem() }
                }
            }
            if let scriptError {
                Text(verbatim: scriptError)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if module.scripts.scripts.isEmpty {
                Text(L10n.tr("등록된 스크립트가 없습니다."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(module.scripts.scripts) { script in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(verbatim: script.name).lineLimit(1)
                                if script.confirms {
                                    Text(L10n.tr("확인 후 실행"))
                                        .font(.caption2)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(.orange.opacity(0.16), in: .capsule)
                                }
                            }
                            Text(verbatim: L10n.tr("%@ · %lld초", (script.path as NSString).abbreviatingWithTildeInPath, script.timeout))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button(L10n.tr("편집")) { editingScript = script }
                            .controlSize(.small)
                        Button(L10n.tr("삭제"), role: .destructive) { deletingScript = script }
                            .controlSize(.small)
                    }
                }
            }
            Button(L10n.tr("스크립트 추가…")) {
                editingScript = RegisteredScript(name: "", path: "")
            }
        } header: {
            Text(L10n.tr("등록한 스크립트", en: "Registered Scripts"))
        } footer: {
            Text(L10n.tr("내 계정이나 시스템 소유이며 다른 사용자가 수정할 수 없는 실행 파일(chmod u+x, go-w)만 등록할 수 있습니다."))
        }
    }
}

// MARK: 프로필 편집 시트

private struct ProfileEditorSheet: View {
    let module: WorkspaceModule
    let initial: WorkspaceProfile
    @Environment(\.dismiss) private var dismiss

    @State private var draft: WorkspaceProfile
    @State private var urlText = ""
    @State private var errorMessage: String?
    @State private var captureMessage: WorkspaceModule.Feedback?

    init(module: WorkspaceModule, initial: WorkspaceProfile) {
        self.module = module
        self.initial = initial
        _draft = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(L10n.tr("기본", en: "General")) {
                    TextField(L10n.tr("프로필 이름"), text: $draft.name)
                }
                Section(L10n.tr("항목 (%lld개)", draft.targets.count)) {
                    if draft.targets.isEmpty {
                        Text(L10n.tr("아직 추가한 항목이 없습니다."))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(draft.targets) { target in
                            HStack(spacing: 8) {
                                Image(systemName: targetSymbol(target))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: target.name).lineLimit(1)
                                    Text(verbatim: targetDetail(target))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Button {
                                    draft.targets.removeAll { $0.id == target.id }
                                    if target.kind == .app, !draft.targets.contains(where: { $0.value == target.value }) {
                                        draft.windows.removeAll { $0.bundleID == target.value }
                                    }
                                } label: {
                                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(L10n.tr("%@ 빼기", target.name))
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Button(L10n.tr("앱 추가…")) {
                            pickTargets(
                                contentTypes: [.application],
                                canChooseDirectories: false,
                                directory: URL(filePath: "/Applications")
                            ) { urls in
                                appendTargets(urls.map(OpenTarget.file))
                            }
                        }
                        Button(L10n.tr("폴더·파일 추가…")) {
                            pickTargets(contentTypes: nil, canChooseDirectories: true) { urls in
                                appendTargets(urls.map(OpenTarget.file))
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        TextField(L10n.tr("웹 주소", en: "Web URL"), text: $urlText, prompt: Text(verbatim: "https://example.com"))
                            .onSubmit(addURL)
                        Button(L10n.tr("추가")) {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            addURL()
                        }
                    }
                }
                Section(L10n.tr("창 위치")) {
                    Toggle(L10n.tr("열 때 창 위치 되돌리기"), isOn: $draft.placesWindows)
                    if draft.placesWindows {
                        HStack(spacing: 8) {
                            Image(systemName: module.isTrusted ? "checkmark.shield" : "lock.shield")
                                .foregroundStyle(module.isTrusted ? Color.secondary : Color.orange)
                            Text(module.isTrusted ? L10n.tr("손쉬운 사용 권한 허용됨") : L10n.tr("손쉬운 사용 권한이 필요합니다"))
                                .font(.caption)
                            Spacer()
                            if !module.isTrusted {
                                Button(L10n.tr("권한 요청")) { module.requestTrust() }
                                Button(L10n.tr("시스템 설정 열기")) { module.openAccessibilitySettings() }
                            }
                        }
                        let windowCount = draft.windows.reduce(0) { $0 + $1.frames.count }
                        HStack {
                            Text(verbatim: windowCount > 0 ? L10n.tr("저장된 창 %lld개", windowCount) : L10n.tr("저장된 창 위치 없음"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(L10n.tr("현재 창 위치 저장")) {
                                Task {
                                    let captured = await module.captureWindows(of: draft)
                                    draft.windows = captured.profile.windows
                                    captureMessage = captured.message
                                }
                            }
                            .disabled(!module.isTrusted || draft.targets.allSatisfy { $0.kind != .app })
                        }
                        if let captureMessage {
                            Text(verbatim: captureMessage.text)
                                .font(.caption)
                                .foregroundStyle(captureMessage.isFailure ? Color.orange : Color.secondary)
                        }
                    }
                }
                if let errorMessage {
                    Section {
                        Text(verbatim: errorMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button(L10n.tr("취소")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("저장")) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 480, height: 440)
        .onAppear { module.refreshTrust() }
    }

    private func appendTargets(_ targets: [OpenTarget]) {
        for target in targets where !draft.targets.contains(where: { LauncherEntry.id($0) == LauncherEntry.id(target) }) {
            draft.targets.append(target)
        }
    }

    private func addURL() {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = OpenTarget.web(trimmed) else {
            errorMessage = L10n.tr("열 수 없는 주소입니다.")
            return
        }
        appendTargets([target])
        urlText = ""
        errorMessage = nil
    }

    private func save() {
        let trimmed = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = L10n.tr("프로필 이름을 입력해 주세요.")
            return
        }
        if module.save(draft) {
            dismiss()
        } else {
            errorMessage = module.storeProblem ?? L10n.tr("프로필을 저장하지 못했습니다.")
        }
    }
}

// MARK: 앱별 목록 편집 시트

struct AppSheetEditor: View {
    let module: WorkspaceModule
    @Environment(\.dismiss) private var dismiss

    @State private var draft: AppSheet
    @State private var keys = ""
    @State private var title = ""
    @State private var urlText = ""
    @State private var errorMessage: String?

    init(module: WorkspaceModule, initial: AppSheet) {
        self.module = module
        _draft = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                let defaults = AppSheet.defaults(for: draft.id)
                if !defaults.isEmpty {
                    Section(L10n.tr("기본 단축키", en: "Built-in Shortcuts")) {
                        ForEach(defaults) { shortcut in
                            Toggle(isOn: Binding { !draft.hidden.contains(shortcut.id) } set: { shows in
                                if shows { draft.hidden.remove(shortcut.id) } else { draft.hidden.insert(shortcut.id) }
                            }) { row(shortcut) }
                        }
                    }
                }
                Section {
                    ForEach(draft.shortcuts) { shortcut in
                        HStack(spacing: 8) {
                            row(shortcut)
                            removeButton(shortcut.title) { draft.shortcuts.removeAll { $0.id == shortcut.id } }
                        }
                    }
                    TextField(L10n.tr("동작", en: "Action"), text: $title, prompt: Text(verbatim: L10n.tr("예: 새 메모", en: "e.g. New note")))
                    HStack(spacing: 8) {
                        TextField(L10n.tr("키", en: "Keys"), text: $keys, prompt: Text(verbatim: "⇧⌘N"))
                        KeyRecorder(title: L10n.tr("눌러서 입력", en: "Record")) { keys = $0.title }
                        Button(L10n.tr("추가")) {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            addShortcut()
                        }
                        .accessibilityLabel(L10n.tr("단축키 추가", en: "Add shortcut"))
                    }
                } header: {
                    Text(L10n.tr("추가한 단축키", en: "Added Shortcuts"))
                }
                Section(L10n.tr("북마크", en: "Bookmarks")) {
                    ForEach(draft.bookmarks) { bookmark in
                        HStack(spacing: 8) {
                            Image(systemName: targetSymbol(bookmark)).foregroundStyle(.secondary).frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: bookmark.name).lineLimit(1)
                                Text(verbatim: targetDetail(bookmark)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            removeButton(bookmark.name) { draft.bookmarks.removeAll { $0.id == bookmark.id } }
                        }
                    }
                    HStack(spacing: 8) {
                        TextField(L10n.tr("웹 주소", en: "Web URL"), text: $urlText, prompt: Text(verbatim: "https://example.com"))
                            .onSubmit(addURL)
                        Button(L10n.tr("추가")) {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            addURL()
                        }
                        .accessibilityLabel(L10n.tr("북마크 추가", en: "Add bookmark"))
                    }
                    Button(L10n.tr("폴더·파일 추가…")) {
                        pickTargets(contentTypes: nil, canChooseDirectories: true) { addBookmarks($0.map(OpenTarget.file)) }
                    }
                }
                if let errorMessage {
                    Section { Text(verbatim: errorMessage).font(.caption).foregroundStyle(.orange) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Text(verbatim: draft.name).font(.headline).lineLimit(1)
                Spacer()
                Button(L10n.tr("취소")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("저장")) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 480, height: 480)
    }

    private func row(_ shortcut: AppSheet.Shortcut) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: shortcut.title).lineLimit(1)
            Spacer()
            Text(verbatim: shortcut.keys).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func removeButton(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
            .buttonStyle(.borderless)
            .accessibilityLabel(L10n.tr("%@ 빼기", name))
    }

    /// 두 칸을 모두 채우지 않았으면 `false`.
    @discardableResult
    private func addShortcut() -> Bool {
        let shortcut = AppSheet.Shortcut(keys: keys.trimmingCharacters(in: .whitespacesAndNewlines), title: title.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !shortcut.keys.isEmpty, !shortcut.title.isEmpty else {
            errorMessage = L10n.tr("동작과 키를 모두 입력해 주세요.", en: "Enter both an action and its keys.")
            return false
        }
        draft.shortcuts.append(shortcut)
        (keys, title, errorMessage) = ("", "", nil)
        return true
    }

    private func addBookmarks(_ targets: [OpenTarget]) {
        for target in targets where !draft.bookmarks.contains(where: { LauncherEntry.id($0) == LauncherEntry.id(target) }) {
            draft.bookmarks.append(target)
        }
    }

    private func addURL() {
        guard let target = OpenTarget.web(urlText) else {
            errorMessage = L10n.tr("열 수 없는 주소입니다.")
            return
        }
        addBookmarks([target])
        (urlText, errorMessage) = ("", nil)
    }

    private func save() {
        // 추가를 누르지 않고 저장한 입력을 버리지 않는다.
        if !(keys + title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !addShortcut() { return }
        if module.save(draft) {
            dismiss()
        } else {
            errorMessage = module.storeProblem ?? L10n.tr("목록을 저장하지 못했습니다.", en: "The list could not be saved.")
        }
    }
}

// MARK: 스크립트 편집 시트

private struct ScriptEditorSheet: View {
    let library: ScriptLibrary
    let initial: RegisteredScript
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var path: String
    @State private var argumentsText: String
    @State private var timeout: Int
    @State private var confirms: Bool
    @State private var errorMessage: String?

    init(library: ScriptLibrary, initial: RegisteredScript) {
        self.library = library
        self.initial = initial
        _name = State(initialValue: initial.name)
        _path = State(initialValue: initial.path)
        _argumentsText = State(initialValue: initial.arguments.joined(separator: "\n"))
        _timeout = State(initialValue: initial.timeout)
        _confirms = State(initialValue: initial.confirms)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(L10n.tr("스크립트 파일")) {
                    HStack(spacing: 8) {
                        TextField(L10n.tr("절대 경로"), text: $path)
                        Button(L10n.tr("선택…")) {
                            pickTargets(contentTypes: nil, canChooseDirectories: false, allowsMultiple: false) { urls in
                                guard let url = urls.first else { return }
                                path = url.path
                                if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    name = url.lastPathComponent
                                }
                                errorMessage = nil
                            }
                        }
                    }
                    TextField(L10n.tr("표시 이름 (비워 두면 파일 이름)"), text: $name)
                }
                Section {
                    TextEditor(text: $argumentsText)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 84)
                } header: {
                    Text(L10n.tr("인자"))
                } footer: {
                    Text(L10n.tr("한 줄이 인자 하나입니다. 따옴표와 공백은 해석하지 않고 그대로 전달하며 빈 줄은 무시합니다."))
                }
                Section {
                    LabeledContent(L10n.tr("제한 시간")) {
                        HStack(spacing: 6) {
                            TextField(L10n.tr("초"), value: $timeout, format: .number)
                                .frame(width: 68)
                                .multilineTextAlignment(.trailing)
                            Stepper(L10n.tr("제한 시간"), value: $timeout, in: RegisteredScript.timeoutRange, step: 10)
                                .labelsHidden()
                            Text(L10n.tr("초"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle(L10n.tr("실행 전 확인"), isOn: $confirms)
                } footer: {
                    Text(L10n.tr("삭제나 외부 전송처럼 되돌리기 어려운 스크립트에 켜 두세요."))
                }
                if let errorMessage {
                    Section {
                        Text(verbatim: errorMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button(L10n.tr("취소")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("저장")) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 480, height: 420)
    }

    private func save() {
        let script = RegisteredScript(
            id: initial.id,
            name: name,
            path: path.trimmingCharacters(in: .whitespacesAndNewlines),
            arguments: RegisteredScript.arguments(from: argumentsText),
            timeout: timeout,
            confirms: confirms)
        do {
            try library.register(script)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: 공통 도우미

func targetSymbol(_ target: OpenTarget) -> String {
    switch target.kind {
    case .app: "app.fill"
    case .path: URL(filePath: target.value).pathExtension.isEmpty ? "folder.fill" : "doc.fill"
    case .url: "globe"
    }
}

private func targetDetail(_ target: OpenTarget) -> String {
    switch target.kind {
    case .app: target.path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? target.value
    case .path: (target.value as NSString).abbreviatingWithTildeInPath
    case .url: target.value
    }
}

private func pickTargets(
    contentTypes: [UTType]?,
    canChooseDirectories: Bool,
    allowsMultiple: Bool = true,
    directory: URL? = nil,
    completion: @escaping ([URL]) -> Void
) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = canChooseDirectories
    panel.allowsMultipleSelection = allowsMultiple
    if let contentTypes { panel.allowedContentTypes = contentTypes }
    if let directory { panel.directoryURL = directory }
    if let window = NSApp.keyWindow {
        panel.beginSheetModal(for: window) { response in
            if response == .OK { completion(panel.urls) }
        }
    } else {
        panel.begin { response in
            if response == .OK { completion(panel.urls) }
        }
    }
}
