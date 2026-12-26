import AppKit
import SwiftUI

struct WorkspaceView: View {
    @Bindable var module: WorkspaceModule
    @State private var confirmsClearHistory = false

    var body: some View {
        VStack(spacing: 8) {
            toolbar
            if module.part == .launcher, !module.showsHistory, let script = module.pending {
                PendingScriptBanner(script: script) { runs in
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    module.answerPending(runs)
                }
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            banners
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: module.part) { _, newPart in
            if newPart != .launcher { confirmsClearHistory = false }
        }
        .onChange(of: module.showsHistory) { _, shows in
            if !shows { confirmsClearHistory = false }
        }
        .onKeyPress(.downArrow) {
            guard canNavigateLauncher else { return .ignored }
            module.moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard canNavigateLauncher else { return .ignored }
            module.moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.return) {
            guard canNavigateLauncher, !isComposingText else { return .ignored }
            module.launchSelected()
            return .handled
        }
    }

    private var canNavigateLauncher: Bool {
        module.part == .launcher && !module.showsHistory && module.pending == nil
    }

    /// 한글 조합 중에는 return을 조합 확정에 양보한다.
    private var isComposingText: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
    }

    // MARK: 위쪽 막대

    private var toolbar: some View {
        HStack(spacing: 8) {
            Segments(
                label: L10n.tr("보기"),
                options: [(WorkspaceModule.Part.profiles, L10n.tr("프로필")), (.launcher, L10n.tr("실행기")), (.apps, L10n.tr("앱별", en: "By App"))],
                selection: $module.part)
            switch module.part {
            case .profiles:
                profilesToolbar
            case .launcher:
                launcherToolbar
            case .apps:
                AppSheetPicker(module: module)
            }
        }
        .frame(height: 28)
    }

    @ViewBuilder
    private var profilesToolbar: some View {
        Spacer(minLength: 0)
        if module.openingProfile != nil {
            Text(L10n.tr("여는 중…"))
                .font(.notchLabel)
                .foregroundStyle(Theme.secondary)
            Button(L10n.tr("취소")) { module.cancelOpening() }
                .buttonStyle(PillButtonStyle())
                .accessibilityLabel(L10n.tr("프로필 열기 취소"))
        } else if !module.profiles.isEmpty {
            Text(verbatim: L10n.tr("%lld개", module.profiles.count))
                .font(.notchNumber)
                .foregroundStyle(Theme.secondary)
                .padding(.trailing, 4)
                .accessibilityLabel(L10n.tr("프로필 %lld개", module.profiles.count))
        }
    }

    @ViewBuilder
    private var launcherToolbar: some View {
        if module.showsHistory {
            historyToolbar
        } else {
            LauncherSearchField(module: module, prompt: L10n.tr("앱, 스크립트 검색 또는 계산", en: "Search apps and scripts, or calculate"))
        }
        if !module.scripts.history.isEmpty || module.showsHistory {
            let hasRunning = module.scripts.history.contains { $0.status == .running }
            Button {
                module.showsHistory.toggle()
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "clock.arrow.circlepath")
                    if hasRunning && !module.showsHistory {
                        Circle()
                            .fill(.tint)
                            .frame(width: 6, height: 6)
                            .offset(x: 4, y: -3)
                    }
                }
            }
            .buttonStyle(IconButtonStyle(prominent: module.showsHistory))
            .accessibilityLabel(module.showsHistory ? L10n.tr("실행기로 돌아가기") : L10n.tr("실행 기록", en: "History"))
            .accessibilityAddTraits(module.showsHistory ? .isSelected : [])
            .help(module.showsHistory ? L10n.tr("실행기로 돌아가기") : L10n.tr("실행 기록", en: "History"))
        }
    }

    @ViewBuilder
    private var historyToolbar: some View {
        if confirmsClearHistory {
            Text(L10n.tr("기록을 지울까요?"))
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(L10n.tr("취소")) { confirmsClearHistory = false }
                .buttonStyle(PillButtonStyle())
            Button(L10n.tr("지우기", en: "Clear"), role: .destructive) {
                module.scripts.clearHistory()
                confirmsClearHistory = false
            }
            .buttonStyle(PillButtonStyle(prominent: true))
        } else {
            Text(verbatim: L10n.tr("실행 기록 %lld", module.scripts.history.count))
                .font(.notchLabel)
                .monospacedDigit()
                .foregroundStyle(Theme.secondary)
                .padding(.leading, 4)
            Spacer(minLength: 0)
            let canClear = module.scripts.history.contains { $0.status != .running }
            Button { confirmsClearHistory = true } label: { Image(systemName: "trash") }
                .buttonStyle(IconButtonStyle())
                .disabled(!canClear)
                .accessibilityLabel(L10n.tr("실행 기록 비우기"))
                .help(L10n.tr("실행 기록 비우기"))
        }
    }

    // MARK: 본문

    @ViewBuilder
    private var content: some View {
        switch module.part {
        case .profiles:
            profilesContent
        case .launcher:
            launcherContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
                .card()
        case .apps:
            AppSheetView(module: module)
        }
    }

    @ViewBuilder
    private var profilesContent: some View {
        if module.profiles.isEmpty {
            ModuleMessage(
                symbol: "square.stack.3d.up.fill",
                title: L10n.tr("작업 공간 프로필이 없습니다"),
                detail: L10n.tr("설정 > 작업 공간에서 앱, 폴더, 주소를 묶어 두세요"))
            .card()
        } else {
            let columns = module.profiles.count == 1
                ? [GridItem(.flexible())]
                : [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(module.profiles) { profile in
                        ProfileCard(profile: profile, module: module)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var launcherContent: some View {
        if module.showsHistory {
            historyList
        } else {
            launcherResults
        }
    }

    @ViewBuilder
    private var launcherResults: some View {
        let results = module.results
        let selectedID = module.pending == nil ? module.selected(in: results)?.id : nil
        if results.isEmpty {
            if module.isScanning {
                ModuleMessage(symbol: "app.dashed", title: L10n.tr("앱 목록을 찾는 중입니다"))
            } else if !module.query.isEmpty {
                ModuleMessage(symbol: "magnifyingglass", title: L10n.tr("검색 결과가 없습니다"), detail: L10n.tr("다른 이름이나 초성으로 찾아보세요"))
            } else {
                ModuleMessage(
                    symbol: "command",
                    title: L10n.tr("실행할 항목이 없습니다"),
                    detail: L10n.tr("설정 > 작업 공간에서 프로필, 바로가기, 스크립트를 추가하세요"))
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(results) { entry in
                            LauncherRow(
                                entry: entry,
                                isSelected: entry.id == selectedID,
                                module: module)
                            .id(entry.id)
                        }
                    }
                    .padding(5)
                }
                .opacity(module.pending == nil ? 1 : 0.65)
                .allowsHitTesting(module.pending == nil)
                .onChange(of: module.selection) { _, selection in
                    if let selection {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(selection, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if module.scripts.history.isEmpty {
            ModuleMessage(
                symbol: "clock.arrow.circlepath",
                title: L10n.tr("실행 기록이 없습니다"),
                detail: L10n.tr("실행한 스크립트 결과가 여기에 남습니다"))
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(module.scripts.history) { run in
                        ScriptHistoryRow(run: run, module: module)
                    }
                }
                .padding(6)
            }
        }
    }

    // MARK: 하단 안내

    @ViewBuilder
    private var banners: some View {
        if let problem = module.storeProblem {
            StatusStrip(symbol: "exclamationmark.triangle.fill", text: problem, tint: .orange) {
                Button(L10n.tr("다시 확인")) { module.dismissStoreProblem() }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel(L10n.tr("작업 공간 파일 문제 다시 확인"))
            }
        }
        if let problem = module.scripts.problem {
            StatusStrip(symbol: "exclamationmark.triangle.fill", text: problem, tint: .orange) {
                Button(L10n.tr("확인")) { module.scripts.dismissProblem() }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel(L10n.tr("스크립트 문제 확인"))
            }
        }
        if let feedback = module.feedback {
            StatusStrip(
                symbol: feedback.isFailure ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                text: feedback.text,
                tint: feedback.isFailure ? .orange : nil
            ) {
                Button { module.dismissFeedback() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle(size: 22, quiet: true))
                    .padding(.trailing, 3)
                    .accessibilityLabel(L10n.tr("안내 닫기"))
            }
        } else if let run = module.lastRun {
            LastRunStrip(run: run, canOpenHistory: !module.scripts.history.isEmpty) {
                module.showsHistory = true
                module.part = .launcher
            } dismiss: {
                module.dismissFeedback()
            }
        }
    }
}

// MARK: 프로필 카드

private struct ProfileCard: View {
    let profile: WorkspaceProfile
    let module: WorkspaceModule

    private var isOpening: Bool { module.openingProfile == profile.id }
    private var isBlocked: Bool { module.openingProfile != nil && !isOpening }
    private var appCount: Int { profile.targets.count { $0.kind == .app } }
    private var pathCount: Int { profile.targets.count { $0.kind == .path } }
    private var urlCount: Int { profile.targets.count { $0.kind == .url } }
    private var savedWindowCount: Int { profile.windows.reduce(0) { $0 + $1.frames.count } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: isOpening ? "arrow.trianglehead.2.clockwise" : "square.stack.3d.up.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isOpening ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                    .frame(width: 30, height: 30)
                    .background(isOpening ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Theme.raised), in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: profile.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Text(verbatim: summary)
                        .font(.notchLabel)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isOpening {
                    Button(L10n.tr("중단")) { module.cancelOpening() }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .accessibilityLabel(L10n.tr("%@ 열기 중단", profile.name))
                } else {
                    Button { module.run(profile) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.tint)
                            Text(L10n.tr("열기"))
                        }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(isBlocked || profile.targets.isEmpty)
                    .accessibilityLabel(L10n.tr("%@ 열기", profile.name))
                }
            }
            HStack(spacing: 8) {
                counts
                Spacer(minLength: 4)
                if profile.placesWindows {
                    windowBadge
                    if module.isTrusted {
                        Button {
                            Task { await module.saveWindows(of: profile) }
                        } label: {
                            Image(systemName: "macwindow.badge.plus")
                        }
                        .buttonStyle(IconButtonStyle(size: 22, quiet: true))
                        .disabled(module.openingProfile != nil || appCount == 0)
                        .help(L10n.tr("현재 창 위치 저장"))
                        .accessibilityLabel(L10n.tr("%@ 현재 창 위치 저장", profile.name))
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
        .background(
            isOpening ? AnyShapeStyle(.tint.opacity(0.10)) : AnyShapeStyle(Theme.surface),
            in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(isOpening ? AnyShapeStyle(.tint.opacity(0.45)) : AnyShapeStyle(Theme.hairline))
                .allowsHitTesting(false)
        }
    }

    private var summary: String {
        guard !profile.targets.isEmpty else { return L10n.tr("항목 없음") }
        let names = profile.targets.prefix(3).map(\.name).joined(separator: ", ")
        let extra = profile.targets.count > 3 ? L10n.tr(" 외 %lld", profile.targets.count - 3) : ""
        return L10n.tr("항목 %lld개 · %@%@", profile.targets.count, names, extra)
    }

    private var counts: some View {
        HStack(spacing: 8) {
            if appCount > 0 { countLabel("app", appCount, L10n.tr("앱")) }
            if pathCount > 0 { countLabel("folder.fill", pathCount, L10n.tr("폴더·파일")) }
            if urlCount > 0 { countLabel("globe", urlCount, L10n.tr("웹 주소")) }
        }
        .font(.notchLabel)
        .foregroundStyle(Theme.secondary)
    }

    private func countLabel(_ symbol: String, _ count: Int, _ label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .accessibilityHidden(true)
            Text(verbatim: "\(count)").monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.tr("%@ %lld개", label, count))
    }

    private var windowBadge: some View {
        let needsTrust = !module.isTrusted
        let text = needsTrust ? L10n.tr("권한 필요") : (savedWindowCount > 0 ? L10n.tr("창 %lld", savedWindowCount) : L10n.tr("창 배치"))
        return HStack(spacing: 3) {
            Image(systemName: needsTrust ? "lock.fill" : "macwindow")
                .font(.system(size: 9))
                .accessibilityHidden(true)
            Text(verbatim: text)
                .monospacedDigit()
        }
        .font(.notchLabel)
        .foregroundStyle(needsTrust ? Color.orange : Theme.secondary)
        .lineLimit(1)
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(needsTrust ? Color.orange.opacity(0.14) : Theme.raised, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(needsTrust ? L10n.tr("창 위치 복원에 손쉬운 사용 권한 필요") : L10n.tr("저장된 창 %lld개", savedWindowCount))
    }
}

// MARK: 실행기

private struct LauncherSearchField: View {
    @Bindable var module: WorkspaceModule
    let prompt: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $module.query, prompt: Text(verbatim: prompt).foregroundStyle(Theme.secondary))
                .focused($isFocused)
                .accessibilityLabel(prompt)
            if !module.query.isEmpty {
                Button { module.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.tr("검색어 지우기"))
            }
        }
        .notchField()
        .onAppear { focusIfRequested() }
        .onChange(of: module.wantsFocus) { focusIfRequested() }
    }

    private func focusIfRequested() {
        // 패널이 display: true로 펼쳐질 때 onAppear가 didOpen()보다 먼저 불린다.
        // 다음 턴에 소비해야 didOpen()이 포커스 요청을 보고 검색어를 비우지 않는다.
        guard module.wantsFocus else { return }
        Task { @MainActor in
            if module.takeFocusRequest() { isFocused = true }
        }
    }
}

private struct LauncherRow: View {
    let entry: LauncherEntry
    let isSelected: Bool
    let module: WorkspaceModule
    @State private var isHovering = false

    private var runningScriptID: UUID? {
        if case .script(let id) = entry.action, module.scripts.isRunning(id) { return id }
        return nil
    }

    private var isOpeningProfile: Bool {
        if case .profile(let id) = entry.action { return module.openingProfile == id }
        return false
    }

    private var isAnswer: Bool { if case .copy = entry.action { true } else { false } }

    private var isActive: Bool { runningScriptID != nil || isOpeningProfile }

    var body: some View {
        HStack(spacing: 10) {
            Button { module.launch(entry) } label: {
                HStack(spacing: 10) {
                    icon
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: entry.name)
                            .font(.notchBody)
                            .fontWeight(isSelected ? .medium : .regular)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(verbatim: entry.detail)
                            .font(.notchLabel)
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isActive)
            .accessibilityLabel(entry.name)
            .accessibilityValue(isActive ? L10n.tr("실행 중") : entry.detail)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(isAnswer ? L10n.tr("답을 복사합니다", en: "Copies the answer") : "")
            trailing
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
        .background(
            isSelected ? Theme.selected : isHovering ? Theme.surface : .clear,
            in: .rect(cornerRadius: 11, style: .continuous))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(.tint.opacity(0.4))
                    .allowsHitTesting(false)
            }
        }
        .onHover { isHovering = $0 }
    }

    private var icon: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isActive || isSelected ? .black : .white)
            .frame(width: 30, height: 30)
            .background(isActive || isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.raised), in: .circle)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch entry.action {
        case .profile:
            "square.stack.3d.up.fill"
        case .script:
            "terminal.fill"
        case .copy:
            "equal"
        case .info:
            "info"
        case .open(let target):
            switch target.kind {
            case .app: "app"
            case .url: "globe"
            case .path:
                URL(filePath: target.value).pathExtension.isEmpty ? "folder.fill" : "doc.fill"
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let scriptID = runningScriptID {
            HStack(spacing: 6) {
                Text(L10n.tr("실행 중"))
                    .font(.notchLabel)
                    .foregroundStyle(.tint)
                Button { module.scripts.cancel(scriptID) } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(IconButtonStyle(size: 24))
                    .accessibilityLabel(L10n.tr("%@ 실행 취소", en: "Cancel %@", entry.name))
                    .help(L10n.tr("실행 취소"))
            }
        } else if isOpeningProfile {
            HStack(spacing: 6) {
                Text(L10n.tr("여는 중"))
                    .font(.notchLabel)
                    .foregroundStyle(.tint)
                Button { module.cancelOpening() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle(size: 24))
                    .accessibilityLabel(L10n.tr("%@ 열기 취소", entry.name))
                    .help(L10n.tr("열기 취소"))
            }
        } else if entry.action == .info {
            EmptyView()
        } else if isSelected || isHovering {
            if isAnswer {
                Text(L10n.tr("복사")).font(.notchLabel).foregroundStyle(Theme.secondary).accessibilityHidden(true)
            }
            Image(systemName: "return")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.secondary)
                .padding(.trailing, 6)
                .accessibilityHidden(true)
        } else {
            Text(verbatim: kindLabel)
                .font(.notchLabel)
                .foregroundStyle(Theme.tertiary)
                .padding(.trailing, 6)
                .accessibilityHidden(true)
        }
    }

    private var kindLabel: String {
        switch entry.action {
        case .profile: L10n.tr("프로필")
        case .script: L10n.tr("스크립트", en: "Script")
        case .copy, .info: L10n.tr("답", en: "Answer")
        case .open(let target):
            switch target.kind {
            case .app: L10n.tr("앱")
            case .path: L10n.tr("경로")
            case .url: L10n.tr("주소")
            }
        }
    }
}

private struct PendingScriptBanner: View {
    let script: RegisteredScript
    let answer: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: L10n.tr("‘%@’ 실행할까요?", script.name))
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Text(verbatim: (script.path as NSString).abbreviatingWithTildeInPath)
                    .font(.notchLabel)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !script.arguments.isEmpty {
                    Text(verbatim: L10n.tr("인자: %@", script.arguments.joined(separator: " ")))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Button(L10n.tr("취소")) { answer(false) }
                    .buttonStyle(PillButtonStyle())
                Button(L10n.tr("실행", en: "Run")) { answer(true) }
                    .buttonStyle(PillButtonStyle(prominent: true))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.tint.opacity(0.14), in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(.tint.opacity(0.35))
                .allowsHitTesting(false)
        }
    }
}

// MARK: 스크립트 실행 기록

private struct ScriptHistoryRow: View {
    let run: ScriptRun
    let module: WorkspaceModule

    private var isSuccess: Bool { run.status == .success }
    private var isRunning: Bool { run.status == .running }
    private var isFailure: Bool {
        switch run.status {
        case .timedOut, .exited, .failed, .interrupted: true
        case .running, .success, .cancelled: false
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            statusIcon
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: run.name)
                        .font(.notchBody)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Text(verbatim: run.source)
                        .font(.notchLabel)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: run.status.text)
                        .font(.notchLabel)
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                        .fixedSize()
                }
                HStack(spacing: 6) {
                    if !preview.isEmpty {
                        Text(verbatim: preview)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        Text(verbatim: timeText)
                            .font(.notchLabel)
                            .foregroundStyle(Theme.secondary)
                    }
                    Spacer(minLength: 4)
                    if !preview.isEmpty {
                        Text(verbatim: timeText)
                            .font(.notchLabel)
                            .foregroundStyle(Theme.tertiary)
                            .monospacedDigit()
                            .fixedSize()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isRunning {
                Button { module.scripts.cancel(run.scriptID) } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(IconButtonStyle(size: 26))
                    .accessibilityLabel(L10n.tr("%@ 실행 취소", en: "Cancel %@", run.name))
                    .help(L10n.tr("실행 취소"))
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(minHeight: 40)
    }

    private var statusIcon: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isRunning ? AnyShapeStyle(.black) : isSuccess ? AnyShapeStyle(.tint) : isFailure ? AnyShapeStyle(.orange) : AnyShapeStyle(.white))
            .frame(width: 30, height: 30)
            .background(
                isRunning ? AnyShapeStyle(.tint)
                    : isSuccess ? AnyShapeStyle(.tint.opacity(0.18))
                    : isFailure ? AnyShapeStyle(Color.orange.opacity(0.18))
                    : AnyShapeStyle(Theme.raised),
                in: .circle)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch run.status {
        case .running: "play.fill"
        case .success: "checkmark"
        case .timedOut: "clock.badge.exclamationmark"
        case .cancelled: "xmark"
        case .exited, .failed, .interrupted: "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        if isRunning || isSuccess { return .white }
        return isFailure ? .orange : Theme.secondary
    }

    private var preview: String {
        let single = run.output
            .split(whereSeparator: \.isNewline)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(single.prefix(120))
    }

    private var timeText: String {
        run.start.formatted(.dateTime.month().day().hour().minute().locale(L10n.locale))
    }
}

// MARK: 하단 상태 띠

private struct StatusStrip<Trailing: View>: View {
    let symbol: String
    let text: String
    var tint: Color?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.tint))
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(text)
            Spacer(minLength: 4)
            trailing
        }
        .padding(.leading, 11)
        .padding(.trailing, 3)
        .frame(height: 28)
        .card(tint.map { $0.opacity(0.14) } ?? Theme.surface, radius: 14)
    }
}

private struct LastRunStrip: View {
    let run: ScriptRun
    let canOpenHistory: Bool
    let openHistory: () -> Void
    let dismiss: () -> Void

    private var isFailure: Bool {
        switch run.status {
        case .timedOut, .exited, .failed, .interrupted: true
        case .running, .success, .cancelled: false
        }
    }

    private var summary: String {
        let line = run.output
            .split(whereSeparator: \.isNewline)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "\(run.name) · \(run.status.text)"
        guard !line.isEmpty else { return prefix }
        return "\(prefix) — \(line.prefix(80))"
    }

    var body: some View {
        StatusStrip(
            symbol: isFailure ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
            text: summary,
            tint: isFailure ? .orange : nil
        ) {
            if canOpenHistory {
                Button(L10n.tr("기록", en: "History")) { openHistory() }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel(L10n.tr("스크립트 실행 기록 보기"))
            }
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle(size: 22, quiet: true))
                .padding(.trailing, 3)
                .accessibilityLabel(L10n.tr("실행 결과 닫기"))
        }
    }
}
