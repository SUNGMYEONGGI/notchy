import SwiftUI

struct SpendingView: View {
    let module: LifeModule
    @State private var deleting: Expense.ID?

    var body: some View {
        let expenses = module.expenses
        VStack(spacing: 10) {
            ExpenseForm(module: module)
            HStack(spacing: 10) {
                summary(expenses).frame(width: 176)
                list(expenses).frame(maxWidth: .infinity)
                subscriptions.frame(width: 190)
            }
        }
    }

    // MARK: 합계

    private func summary(_ expenses: [Expense]) -> some View {
        let total = expenses.reduce(0) { $0 + $1.amount }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                if L10n.isEnglish {
                    Text("₩").font(.notchBody).foregroundStyle(Theme.secondary)
                    Text(verbatim: Won.number(total)).font(.hero(26))
                } else {
                    Text(verbatim: Won.number(total)).font(.hero(26))
                    Text(L10n.tr("원")).font(.notchBody).foregroundStyle(Theme.secondary)
                }
            }
            .minimumScaleFactor(0.5)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.tr("%@ 지출 %@", LifeDates.monthName(module.month.month), Won.text(total)))
            if let budget = module.data.budget {
                let left = budget - total
                if left < 0 { Meter(progress: 1).tint(.orange) } else { Meter(progress: Double(total) / Double(budget)) }
                HStack(spacing: 4) {
                    if left < 0 { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true) }
                    Text(verbatim: left < 0 ? L10n.tr("예산 %@ 초과", Won.text(-left)) : L10n.tr("예산 %@ 남음", Won.text(left)))
                }
                .font(.notchLabel)
                .foregroundStyle(left < 0 ? .white : Theme.secondary)
                .minimumScaleFactor(0.8)
                .help(L10n.tr("한 달 예산 %@", Won.text(budget)))
            } else {
                Text(L10n.tr("예산은 MyNotch 설정의 생활에서")).font(.notchLabel).foregroundStyle(Theme.secondary).minimumScaleFactor(0.8)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(LifeModule.byCategory(expenses), id: \.category) { item in
                        HStack(spacing: 6) {
                            Image(systemName: Expense.symbol(item.category)).font(.system(size: 9.5)).foregroundStyle(Theme.secondary)
                                .frame(width: 14).accessibilityHidden(true)
                            Text(verbatim: Expense.displayName(item.category)).font(.system(size: 11.5))
                            Spacer(minLength: 4)
                            Text(verbatim: Won.number(item.amount)).font(.system(size: 11.5, weight: .medium, design: .rounded)).monospacedDigit()
                        }
                        .frame(height: 20)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(Expense.displayName(item.category)) \(Won.text(item.amount))")
                    }
                }
            }
            .fadesCutEdges()
            .padding(.top, 2)
        }
        .lineLimit(1)
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    // MARK: 목록

    private func list(_ expenses: [Expense]) -> some View {
        Group {
            if expenses.isEmpty {
                ModuleMessage(title: L10n.tr("%@ 지출이 없습니다", LifeDates.monthName(module.month.month)), detail: L10n.tr("위에 금액을 적고 return 키를 누르세요"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) { ForEach(expenses, content: row) }
                }
                .fadesCutEdges()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .card()
    }

    @ViewBuilder
    private func row(_ expense: Expense) -> some View {
        let title = expense.note.isEmpty ? Expense.displayName(expense.category) : expense.note
        if deleting == expense.id {
            LifeDeleteConfirmation(
                question: L10n.tr("%@을 삭제할까요?", Won.text(expense.amount)),
                delete: { module.deleteExpense(expense.id); deleting = nil }, cancel: { deleting = nil })
        } else {
            LifeRow(name: "\(title) \(Won.text(expense.amount))", edit: { module.editExpense(expense) }, delete: { deleting = expense.id }) {
                Image(systemName: Expense.symbol(expense.category))
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 28, height: 28)
                    .background(Theme.raised, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.notchBody).help(title)
                    Text(verbatim: "\(LifeDates.text(expense.day))" + (expense.note.isEmpty ? "" : " · \(Expense.displayName(expense.category))"))
                        .font(.notchLabel).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } trailing: {
                Text(verbatim: Won.number(expense.amount)).font(.notchNumber).fixedSize()
            }
            .background(module.editingExpense?.id == expense.id ? Theme.selected : .clear, in: .rect(cornerRadius: Theme.controlRadius))
        }
    }

    // MARK: 구독

    private var subscriptions: some View {
        TitledCard(title: L10n.tr("구독"), symbol: "arrow.triangle.2.circlepath") {
            if !module.data.subscriptions.isEmpty {
                Text(verbatim: L10n.tr("월 %@", Won.text(Subscription.monthlyTotal(module.data.subscriptions))))
                    .font(.notchLabel).monospacedDigit().foregroundStyle(Theme.secondary)
                    .help(L10n.tr("매년 결제는 12로 나눠 더했습니다"))
            }
        } content: {
            if module.data.subscriptions.isEmpty {
                ModuleMessage(title: L10n.tr("구독이 없습니다"), detail: L10n.tr("MyNotch 설정의 생활에서\n추가할 수 있습니다"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) { ForEach(module.upcoming, id: \.subscription.id) { subscription($0.subscription, due: $0.due) } }
                }
                .fadesCutEdges()
            }
        }
    }

    private func subscription(_ subscription: Subscription, due: CalendarDay) -> some View {
        let pending = module.pendingPayment(subscription)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(verbatim: subscription.name).font(.notchBody).help(subscription.name)
                Spacer(minLength: 0)
                Text(verbatim: Won.number(subscription.amount)).font(.notchNumber).fixedSize()
            }
            HStack(spacing: 4) {
                if let pending {
                    Text(verbatim: L10n.tr("%@ 결제", pending == module.today ? L10n.tr("오늘") : LifeDates.text(pending))).foregroundStyle(Theme.secondary)
                    Spacer(minLength: 0)
                    Button(L10n.tr("지출로 기록")) { module.recordPayment(subscription, due: pending) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(.tint.opacity(0.16), in: .capsule)
                        .contentShape(.capsule)
                        .accessibilityLabel(L10n.tr("%@ %@ 결제를 지출로 기록", subscription.name, LifeDates.text(pending)))
                } else {
                    Text(verbatim: due.dDay(from: module.today)).fontWeight(.semibold).monospacedDigit()
                        .foregroundStyle(due == module.today ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                    Text(verbatim: LifeDates.text(due) + (subscription.cycle == .yearly ? " · " + subscription.cycle.title : "")).foregroundStyle(Theme.secondary)
                }
            }
            .font(.notchLabel)
            .frame(height: 20)
        }
        .lineLimit(1)
    }
}

/// 한 줄로 적는 지출. 고칠 때도 같은 자리를 쓰고, 쓰던 새 지출은 따로 남아 있다.
private struct ExpenseForm: View {
    @Bindable var module: LifeModule
    @FocusState private var isAmountFocused: Bool

    private var isEditing: Bool { module.editingExpense != nil }

    private var draft: Binding<ExpenseDraft> {
        // 저장한 뒤 사라지는 입력 칸이 값을 한 번 더 써도 다른 초안을 덮지 않게 한다.
        guard let id = module.editingExpense?.id else { return $module.newExpense }
        return Binding(
            get: { module.editingExpense ?? ExpenseDraft() },
            set: { if module.editingExpense?.id == id { module.editingExpense = $0 } })
    }

    var body: some View {
        let timeZone = module.calendar().timeZone
        HStack(spacing: 6) {
            TextField(L10n.tr("금액"), text: draft.amount, prompt: Text(L10n.tr("금액")).foregroundStyle(Theme.tertiary))
                .notchField()
                .frame(width: 104)
                .focused($isAmountFocused)
                .onSubmit(submit)
            LifeMenu(label: L10n.tr("분류"), value: Expense.displayName(draft.wrappedValue.category)) {
                Picker(L10n.tr("분류"), selection: draft.category) {
                    ForEach(Expense.categories, id: \.self) { Text(verbatim: Expense.displayName($0)).tag($0) }
                }
            }
            TextField(L10n.tr("메모", en: "Note"), text: draft.note, prompt: Text(L10n.tr("메모 (선택)")).foregroundStyle(Theme.tertiary))
                .notchField()
                .onSubmit(submit)
            // 팝오버를 쓰는 모양은 패널의 키보드 포커스를 빼앗아 노치를 닫는다.
            DatePicker(L10n.tr("날짜"), selection: Binding(
                get: { (draft.wrappedValue.day ?? module.today).noon(in: timeZone) },
                set: { draft.wrappedValue.day = CalendarDay($0, in: timeZone) }
            ), displayedComponents: .date)
            .datePickerStyle(.stepperField)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            Button { lifeFinishComposing(); submit() } label: { Image(systemName: isEditing ? "checkmark" : "plus") }
                .buttonStyle(IconButtonStyle(prominent: isEditing))
                .accessibilityLabel(isEditing ? L10n.tr("저장") : L10n.tr("지출 추가"))
                .help(isEditing ? L10n.tr("저장") : L10n.tr("지출 추가"))
            if isEditing {
                Button { module.editingExpense = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle(quiet: true))
                    .accessibilityLabel(L10n.tr("수정 취소"))
                    .help(L10n.tr("수정 취소"))
            }
        }
        // 고치기 시작하면 새 입력 칸으로 바꿔, 쓰던 글이 섞이지 않게 한다.
        .id(module.editingExpense?.id)
    }

    private func submit() {
        if let editing = module.editingExpense {
            if module.commitExpense(editing) { module.editingExpense = nil }
        } else if module.commitExpense(module.newExpense) {
            module.newExpense = ExpenseDraft()
            isAmountFocused = true
        }
    }
}
