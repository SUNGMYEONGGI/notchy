import SwiftUI
import UniformTypeIdentifiers

struct LifeSettingsView: View {
    let module: LifeModule
    @State private var budgetText = ""
    /// 추가하거나 고치는 중인 구독.
    @State private var draft: Subscription?
    @State private var amountText = ""
    @State private var isDraftInvalid = false
    @State private var deleting: Subscription?
    @State private var confirmsErase = false
    @State private var exportResult: String?

    var body: some View {
        Form {
            if let problem = module.problem {
                HStack {
                    Text(verbatim: problem.text).foregroundStyle(.orange)
                    Spacer()
                    Button(problem.button, action: problem.action)
                }
            }
            Group {
                budget
                subscriptions
                records
            }
            .disabled(module.isLocked)
        }
        .formStyle(.grouped)
        .onChange(of: module.data.budget, initial: true) { _, budget in
            if Won.parse(budgetText) != budget { budgetText = budget.map(Won.number) ?? "" }
        }
    }

    // MARK: 예산

    private var budget: some View {
        Section {
            TextField(L10n.tr("한 달 예산(원)"), text: $budgetText, prompt: Text(L10n.tr("정하지 않음")))
                .onChange(of: budgetText) {
                    if isBudgetEmpty { module.setBudget(nil) } else if let budget = Won.parse(budgetText) { module.setBudget(budget) }
                }
            if !isBudgetEmpty, Won.parse(budgetText) == nil {
                Text(L10n.tr("금액을 숫자로 적어 주세요. 예: 800,000")).font(.caption).foregroundStyle(.orange)
            }
        } header: {
            Text(L10n.tr("예산"))
        } footer: {
            note(L10n.tr("모든 달에 같은 예산을 씁니다. 비우면 예산을 쓰지 않습니다."))
        }
    }

    private var isBudgetEmpty: Bool { budgetText.allSatisfy(\.isWhitespace) }

    // MARK: 구독

    private var subscriptions: some View {
        Section {
            ForEach(module.data.subscriptions) { subscription in
                if draft?.id == subscription.id {
                    editor
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: subscription.name).lineLimit(1)
                            Text(verbatim: "\(Won.text(subscription.amount)) · \(subscription.cycleText)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L10n.tr("%@ 수정", subscription.name), systemImage: "pencil") { edit(subscription) }
                        Button(L10n.tr("%@ 삭제", subscription.name), systemImage: "trash") { deleting = subscription }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }
            if let draft, !module.data.subscriptions.contains(where: { $0.id == draft.id }) {
                editor
            } else if draft == nil {
                Button(L10n.tr("구독 추가")) { edit(module.newSubscription()) }
            }
        } header: {
            Text(L10n.tr("구독"))
        } footer: {
            note(L10n.tr("결제일에 노치로 하루 한 번 알립니다. 29~31일이 없는 달은 말일로 계산합니다. 결제는 저절로 지출에 들어가지 않으며, 결제일이 되면 지출 화면에서 기록할 수 있습니다."))
        }
        .confirmationDialog(
            L10n.tr("‘%@’ 구독을 삭제할까요?", deleting?.name ?? ""), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { subscription in
            Button(L10n.tr("삭제"), role: .destructive) { module.deleteSubscription(subscription.id) }
            Button(L10n.tr("취소"), role: .cancel) {}
        } message: { _ in
            Text(L10n.tr("이미 지출로 기록한 결제는 남습니다."))
        }
    }

    @ViewBuilder
    private var editor: some View {
        if let current = draft {
            let subscription = Binding(get: { draft ?? current }, set: { if draft != nil { draft = $0 } })
            TextField(L10n.tr("이름"), text: subscription.name)
            TextField(L10n.tr("금액(원)"), text: $amountText)
            Picker(L10n.tr("주기"), selection: subscription.cycle) {
                ForEach(Subscription.Cycle.allCases, id: \.self) { Text(verbatim: $0.title) }
            }
            if current.cycle == .yearly {
                Picker(L10n.tr("결제하는 달"), selection: subscription.month) {
                    ForEach(1...12, id: \.self) { Text(verbatim: LifeDates.monthName($0)) }
                }
            }
            Picker(L10n.tr("결제일"), selection: subscription.day) {
                ForEach(1...31, id: \.self) { Text(verbatim: L10n.tr("%lld일", en: "Day %lld", $0)) }
            }
            HStack {
                if isDraftInvalid {
                    Text(L10n.tr("이름과 금액을 확인해 주세요. 예: 17,000")).font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                Button(L10n.tr("취소")) { draft = nil }
                Button(L10n.tr("저장")) {
                    lifeFinishComposing()
                    guard var draft else { return }
                    draft.amount = Won.parse(amountText) ?? 0
                    isDraftInvalid = !module.commitSubscription(draft)
                    if !isDraftInvalid { self.draft = nil }
                }
            }
        }
    }

    private func edit(_ subscription: Subscription) {
        (draft, isDraftInvalid) = (subscription, false)
        amountText = subscription.amount == 0 ? "" : Won.number(subscription.amount)
    }

    // MARK: 기록

    private var records: some View {
        Section {
            Button(L10n.tr("지출을 CSV로 내보내기…"), action: export).disabled(module.data.expenses.isEmpty)
            if let exportResult { Text(verbatim: exportResult).font(.caption).foregroundStyle(.secondary) }
            Button(L10n.tr("지출 기록 지우기…"), role: .destructive) { confirmsErase = true }
                .disabled(module.data.expenses.isEmpty && module.data.subscriptions.isEmpty && module.data.budget == nil)
                .confirmationDialog(L10n.tr("지출 기록을 모두 지울까요?"), isPresented: $confirmsErase) {
                    Button(L10n.tr("지출만 지우기"), role: .destructive) { module.eraseSpending(includingSubscriptions: false) }
                    Button(L10n.tr("구독과 예산도 지우기"), role: .destructive) { module.eraseSpending(includingSubscriptions: true) }
                    Button(L10n.tr("취소"), role: .cancel) {}
                } message: {
                    Text(L10n.tr("모든 달의 지출을 지우며 되돌릴 수 없습니다. 습관은 남습니다."))
                }
        } header: {
            Text(L10n.tr("지출 기록"))
        } footer: {
            note(L10n.tr("기록은 이 Mac에만 저장하며, 직접 지우기 전까지 남습니다."))
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = L10n.tr("MyNotch 지출.csv")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await module.exportExpenses(to: url)
                    exportResult = L10n.tr("내보냈습니다")
                } catch {
                    exportResult = L10n.tr("내보내지 못했습니다: %@", error.localizedDescription)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.secondary)
    }
}
