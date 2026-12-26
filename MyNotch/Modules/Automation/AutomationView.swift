import SwiftUI

struct AutomationView: View {
    enum Tab: Hashable {
        case rules, scripts, logs
    }

    let module: AutomationModule
    @State private var tab: Tab
    @State private var dryRunBanner: (ruleName: String, result: DryRunResult)?

    init(module: AutomationModule, tab: Tab = .rules) {
        self.module = module
        _tab = State(initialValue: tab)
    }

    var body: some View {
        VStack(spacing: 10) {
            topBar

            if let pending = module.pending.first {
                confirmationBanner(
                    title: pending.ruleName,
                    detail: module.pending.count > 1
                        ? L10n.tr("외 %lld건 · %@", module.pending.count - 1, pending.detail)
                        : "\(pending.triggerSummary) · \(pending.detail)",
                    confirmTitle: L10n.tr("실행", en: "Run"),
                    dismissTitle: L10n.tr("무시"),
                    onConfirm: { module.approvePending(pending.id) },
                    onDismiss: { module.dismissPending(pending.id) }
                )
            } else if tab == .scripts, let script = module.pendingScript {
                confirmationBanner(
                    title: L10n.tr("%@ 실행 확인", script.name),
                    detail: L10n.tr("위험 작업으로 표시된 스크립트입니다"),
                    confirmTitle: L10n.tr("실행", en: "Run"),
                    dismissTitle: L10n.tr("취소"),
                    onConfirm: { module.confirmPendingScript() },
                    onDismiss: { module.cancelPendingScript() }
                )
            } else if let dryRunBanner {
                dryRunFeedback(dryRunBanner.ruleName, dryRunBanner.result)
            }

            contentCard

            if let problem = module.problem {
                problemBanner(problem) { module.dismissProblem() }
            }
            if let scriptProblem = module.scripts.problem {
                problemBanner(scriptProblem) { module.scripts.dismissProblem() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 상단 막대

    private var topBar: some View {
        HStack(spacing: 8) {
            Segments(
                label: L10n.tr("자동화 보기"),
                options: [(.rules, L10n.tr("규칙")), (.scripts, L10n.tr("스크립트", en: "Scripts")), (.logs, L10n.tr("기록", en: "Logs"))],
                selection: $tab
            )
            Spacer(minLength: 0)
            if !module.runningRules.isEmpty {
                HStack(spacing: 4) {
                    Circle().fill(.tint).frame(width: 6, height: 6)
                    Text(verbatim: L10n.tr("실행 %lld", module.runningRules.count))
                        .font(.notchNumber)
                        .foregroundStyle(Theme.secondary)
                }
                .padding(.trailing, 4)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(L10n.tr("실행 중인 규칙 %lld개", module.runningRules.count))
            }
            killSwitchButton
        }
        .frame(height: 28)
    }

    private var killSwitchButton: some View {
        let enabled = module.isAutomationEnabled
        return Button {
            module.isAutomationEnabled.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: enabled ? "bolt.fill" : "bolt.slash.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(enabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.orange))
                Text(verbatim: enabled ? L10n.tr("켜짐") : L10n.tr("중지됨"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(enabled ? .white : Theme.secondary)
            }
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(enabled ? Theme.surface : Theme.raised, in: .capsule)
            .overlay {
                Capsule()
                    .strokeBorder(enabled ? AnyShapeStyle(.tint.opacity(0.35)) : AnyShapeStyle(.orange.opacity(0.45)))
                    .allowsHitTesting(false)
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help(enabled ? L10n.tr("전체 자동화를 즉시 중지합니다") : L10n.tr("전체 자동화를 다시 켭니다"))
        .accessibilityLabel(L10n.tr("자동화 전체 전환"))
        .accessibilityValue(enabled ? L10n.tr("켜짐") : L10n.tr("중지됨"))
    }

    // MARK: 배너

    private func confirmationBanner(
        title: String,
        detail: String,
        confirmTitle: String,
        dismissTitle: String,
        onConfirm: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(verbatim: detail)
                    .font(.notchLabel)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(dismissTitle, action: onDismiss)
                .buttonStyle(PillButtonStyle())
            Button(confirmTitle, action: onConfirm)
                .buttonStyle(PillButtonStyle(prominent: true))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .card(Theme.raised, radius: 12)
    }

    private func dryRunFeedback(_ ruleName: String, _ result: DryRunResult) -> some View {
        HStack(spacing: 8) {
            Image(systemName: result.isReady ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(result.isReady ? AnyShapeStyle(.tint) : AnyShapeStyle(.orange))
                .accessibilityHidden(true)
            Text(verbatim: "\(ruleName) · \(result.summary)")
                .font(.notchLabel)
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { dryRunBanner = nil } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(size: 20, quiet: true))
            .accessibilityLabel(L10n.tr("테스트 결과 닫기"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .card(Theme.raised, radius: 10)
    }

    private func problemBanner(_ message: String, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(verbatim: message)
                .font(.notchLabel)
                .foregroundStyle(Theme.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L10n.tr("확인"), action: dismiss)
                .buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .card(Theme.raised, radius: 10)
    }

    // MARK: 본문 카드

    private var contentCard: some View {
        Group {
            switch tab {
            case .rules: rulesContent
            case .scripts: scriptsContent
            case .logs: logsContent
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    // MARK: 규칙 탭

    @ViewBuilder
    private var rulesContent: some View {
        if module.rules.isEmpty {
            ModuleMessage(
                symbol: "bolt.slash",
                title: L10n.tr("등록된 규칙이 없습니다"),
                detail: L10n.tr("설정 > 자동화에서 규칙을 추가할 수 있습니다")
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(module.rules) { rule in
                        ruleRow(rule)
                    }
                }
            }
            .opacity(module.isAutomationEnabled ? 1 : 0.68)
        }
    }

    private func ruleRow(_ rule: AutomationRule) -> some View {
        let isRunning = module.runningRules.contains(rule.id)
        let detail = "\(rule.trigger.shortSummary) · \(rule.action.summary(scripts: module.scripts.scripts)) · \(L10n.tr("쿨다운 %@", rule.cooldownText))"
        return HStack(spacing: 10) {
            rowIcon(
                symbol: rule.trigger.symbol,
                active: isRunning,
                warning: rule.isAutoPaused,
                dimmed: !rule.isEnabled
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: rule.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(rule.isEnabled ? .white : Theme.secondary)
                        .lineLimit(1)
                    if isRunning {
                        statusChip(L10n.tr("실행 중"), symbol: "bolt.fill", style: AnyShapeStyle(.tint))
                    } else if rule.isAutoPaused {
                        statusChip(L10n.tr("자동 중지"), symbol: "pause.circle.fill", style: AnyShapeStyle(.orange))
                    } else if rule.requiresConfirmation || scriptRequiresConfirmation(rule.action) {
                        statusChip(L10n.tr("확인 필요"), symbol: "lock.shield", style: AnyShapeStyle(Theme.secondary))
                    }
                }
                Text(verbatim: detail)
                    .font(.notchLabel)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button(L10n.tr("테스트")) {
                    let result = module.dryRun(rule)
                    dryRunBanner = (rule.name, result)
                }
                .buttonStyle(CompactActionPillStyle())
                .help(L10n.tr("부작용 없이 조건과 대상을 점검합니다"))
                .accessibilityLabel(L10n.tr("%@ 테스트", rule.name))

                if isRunning {
                    Button(L10n.tr("중지")) { module.cancel(rule.id) }
                        .buttonStyle(CompactActionPillStyle(warning: true))
                        .accessibilityLabel(L10n.tr("%@ 중지", rule.name))
                } else {
                    Button(L10n.tr("실행", en: "Run")) { module.runNow(rule.id) }
                        .buttonStyle(CompactActionPillStyle())
                        .disabled(!module.isAutomationEnabled)
                        .accessibilityLabel(L10n.tr("%@ 즉시 실행", rule.name))
                }

                RulePillToggle(
                    isOn: Binding(
                        get: { rule.isEnabled },
                        set: { module.setRuleEnabled(rule.id, $0) }
                    ),
                    label: L10n.tr("%@ 켜기/끄기", rule.name),
                    dimmed: !module.isAutomationEnabled
                )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(isRunning ? Theme.selected : .clear, in: .rect(cornerRadius: 11, style: .continuous))
    }

    // MARK: 스크립트 탭

    @ViewBuilder
    private var scriptsContent: some View {
        if module.scripts.scripts.isEmpty {
            ModuleMessage(
                symbol: "terminal",
                title: L10n.tr("등록된 스크립트가 없습니다"),
                detail: L10n.tr("설정 > 자동화에서 실행 파일을 등록하세요")
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(module.scripts.scripts) { script in
                        scriptRow(script)
                    }
                }
            }
            .opacity(module.isAutomationEnabled ? 1 : 0.65)
        }
    }

    private func scriptRow(_ script: RegisteredScript) -> some View {
        let isRunning = module.scripts.isRunning(script.id)
        let displayPath = Redactor.redact(script.path)
        return HStack(spacing: 10) {
            rowIcon(symbol: "terminal.fill", active: isRunning, warning: false, dimmed: false)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: script.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if isRunning {
                        statusChip(L10n.tr("실행 중"), symbol: "bolt.fill", style: AnyShapeStyle(.tint))
                    } else if script.confirms {
                        statusChip(L10n.tr("확인 필요"), symbol: "exclamationmark.triangle.fill", style: AnyShapeStyle(.orange))
                    }
                }
                Text(verbatim: "\(displayPath) · \(L10n.tr("제한 %lld초", script.timeout))")
                    .font(.notchLabel)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isRunning {
                Button(L10n.tr("중지")) { module.cancelScript(script.id) }
                    .buttonStyle(CompactActionPillStyle(warning: true))
                    .accessibilityLabel(L10n.tr("%@ 중지", script.name))
            } else {
                Button(L10n.tr("실행", en: "Run")) { module.requestRunScript(script) }
                    .buttonStyle(CompactActionPillStyle())
                    .disabled(!module.isAutomationEnabled)
                    .accessibilityLabel(L10n.tr("%@ 실행", script.name))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(isRunning ? Theme.selected : .clear, in: .rect(cornerRadius: 11, style: .continuous))
    }

    // MARK: 기록 탭

    @ViewBuilder
    private var logsContent: some View {
        if module.logs.isEmpty {
            ModuleMessage(
                symbol: "clock.arrow.circlepath",
                title: L10n.tr("실행 기록이 없습니다"),
                detail: L10n.tr("규칙을 테스트하거나 실행하면 여기에 남습니다")
            )
        } else {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Text(verbatim: L10n.tr("최근 기록 %lld건", module.logs.count))
                        .font(.notchLabel)
                        .foregroundStyle(Theme.secondary)
                    Spacer(minLength: 0)
                    Button(L10n.tr("지우기", en: "Clear")) { module.clearLogs() }
                        .buttonStyle(CompactActionPillStyle())
                        .accessibilityLabel(L10n.tr("실행 기록 모두 지우기"))
                }
                .padding(.horizontal, 6)

                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(module.logs) { entry in
                            logRow(entry)
                        }
                    }
                }
            }
        }
    }

    private func logRow(_ entry: AutomationLog) -> some View {
        let color = logColor(entry.status)
        return HStack(spacing: 10) {
            Image(systemName: entry.status.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(Theme.raised, in: .circle)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: entry.ruleName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(verbatim: entry.status.title)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Theme.raised, in: .capsule)
                        .fixedSize()
                    Spacer(minLength: 4)
                    Text(verbatim: Self.timeText(entry.startedAt))
                        .font(.system(size: 10.5, design: .monospaced).monospacedDigit())
                        .foregroundStyle(Theme.secondary)
                        .fixedSize()
                }
                Text(verbatim: "\(entry.triggerSummary) · \(entry.detail)")
                    .font(.notchLabel)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
    }

    // MARK: 보조 뷰

    private func rowIcon(symbol: String, active: Bool, warning: Bool, dimmed: Bool) -> some View {
        let fg: AnyShapeStyle = active
            ? AnyShapeStyle(.tint)
            : warning
                ? AnyShapeStyle(.orange)
                : dimmed
                    ? AnyShapeStyle(Theme.tertiary)
                    : AnyShapeStyle(.white)
        let bg: AnyShapeStyle = active ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Theme.raised)
        return Image(systemName: symbol)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(fg)
            .frame(width: 30, height: 30)
            .background(bg, in: .circle)
            .accessibilityHidden(true)
    }

    private func statusChip(_ title: String, symbol: String, style: AnyShapeStyle) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 8.5, weight: .bold))
            Text(verbatim: title).font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(style)
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(Theme.raised, in: .capsule)
        .fixedSize()
    }

    private func logColor(_ status: AutomationLog.Status) -> Color {
        switch status {
        case .success, .dryRun: Theme.hue("automation")
        case .waitingConfirmation, .skippedCooldown, .autoPaused: .orange
        case .failed: .red
        case .skippedDuplicate, .cancelled: Theme.secondary
        }
    }

    private func scriptRequiresConfirmation(_ action: AutomationAction) -> Bool {
        guard case .runScript(let scriptID) = action else { return false }
        return module.scripts.scripts.first(where: { $0.id == scriptID })?.confirms == true
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static func timeText(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }
}

/// 노치 어두운 배경과 비활성 창에서도 상태 색이 선명한 작은 알약 토글.
private struct RulePillToggle: View {
    @Binding var isOn: Bool
    let label: String
    var dimmed = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        Button {
            if reducesMotion {
                isOn.toggle()
            } else {
                withAnimation(.spring(duration: 0.2)) { isOn.toggle() }
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.raised))
                    .overlay {
                        Capsule()
                            .strokeBorder(isOn ? AnyShapeStyle(.clear) : AnyShapeStyle(Theme.hairline))
                            .allowsHitTesting(false)
                    }
                Circle()
                    .fill(isOn ? Color.black.opacity(0.88) : Theme.secondary)
                    .frame(width: 12, height: 12)
                    .padding(2)
            }
            .frame(width: 28, height: 16)
            .opacity(dimmed && isOn ? 0.55 : 1)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? L10n.tr("켜짐") : L10n.tr("꺼짐"))
        .accessibilityAddTraits(.isToggle)
    }
}

/// 줄 안에서 쓰는 작은 알약 버튼. 긴 한글 제목이 잘리지 않도록 폭을 절약한다.
private struct CompactActionPillStyle: ButtonStyle {
    var warning = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(warning ? .orange : .white)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Theme.raised, in: .capsule)
            .brightness(configuration.isPressed ? -0.12 : 0)
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(.capsule)
    }
}
