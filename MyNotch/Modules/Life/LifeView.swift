import SwiftUI

struct LifeView: View {
    @Bindable var module: LifeModule

    var body: some View {
        VStack(spacing: 10) {
            if let problem = module.problem {
                PlanNotice(problem.text) { Button(problem.button, action: problem.action) }
            }
            HStack(spacing: 10) {
                Segments(label: "생활 화면", options: LifeModule.Part.allCases.map { ($0, $0.rawValue) }, selection: $module.part)
                Spacer(minLength: 0)
                accessory
            }
            .frame(height: 26)
            if module.isLocked, module.part != .workout {
                ModuleMessage(symbol: "lock.fill", title: "기록을 열 수 없습니다", detail: "원래 파일은 그대로 두었습니다")
            } else {
                switch module.part {
                case .habits: HabitsView(module: module)
                case .spending: SpendingView(module: module)
                case .workout: WorkoutView(module: module, timer: module.workout)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var accessory: some View {
        switch module.part {
        case .habits where !module.data.habits.isEmpty:
            let week = module.week
            LifePager(
                title: module.weeksBack == 0 ? "이번 주" : "\(LifeDates.text(week[0])) – \(LifeDates.text(week[6]))", unit: "주",
                back: { module.weeksBack += 1 }, forward: module.weeksBack > 0 ? { module.weeksBack -= 1 } : nil)
        case .spending where !module.isLocked:
            if let problem = module.expenseProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.notchLabel).foregroundStyle(.orange).lineLimit(1)
            }
            let month = module.month
            LifePager(
                title: (month.year == module.today.year ? "" : "\(month.year)년 ") + "\(month.month)월", unit: "달",
                back: { module.monthsBack += 1 }, forward: module.canShowNextMonth ? { module.monthsBack -= 1 } : nil)
        case .workout where module.workout.step == nil:
            if let finish = module.workout.lastFinish {
                Label(finish, systemImage: "checkmark.circle.fill")
                    .font(.notchLabel).foregroundStyle(Theme.secondary).lineLimit(1).padding(.trailing, 4)
            }
        default: EmptyView()
        }
    }
}

/// 이전과 다음으로 넘기는 버튼. `forward`가 없으면 더 갈 곳이 없다.
private struct LifePager: View {
    let title: String
    let unit: String
    let back: () -> Void
    let forward: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Button(action: back) { Image(systemName: "chevron.left") }.accessibilityLabel("이전 \(unit)")
            Text(verbatim: title).font(.notchNumber).lineLimit(1).fixedSize().frame(minWidth: 52)
            Button { forward?() } label: { Image(systemName: "chevron.right") }
                .disabled(forward == nil)
                .accessibilityLabel("다음 \(unit)")
        }
        .buttonStyle(IconButtonStyle(size: 24))
    }
}

/// 마우스를 올리거나 키보드로 옮겨 오면 줄 끝의 값 자리에 수정과 삭제가 나온다.
struct LifeRow<Leading: View, Trailing: View>: View {
    let name: String
    let edit: () -> Void
    let delete: () -> Void
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @State private var isHovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let showsActions = isHovering || focused
        HStack(spacing: 8) {
            leading
            trailing
                .opacity(showsActions ? 0 : 1)
                .frame(minWidth: 52, alignment: .trailing)
                .overlay(alignment: .trailing) {
                    HStack(spacing: 0) {
                        Button(action: edit) { Image(systemName: "pencil") }.accessibilityLabel("\(name) 수정")
                        Button(action: delete) { Image(systemName: "trash") }.accessibilityLabel("\(name) 삭제")
                    }
                    .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                    .focused($focused)
                    // 0이면 VoiceOver와 키보드로 갈 수 없다.
                    .opacity(showsActions ? 1 : 0.01)
                }
        }
        .lineLimit(1)
        .frame(minHeight: 34)
        .contentShape(.rect)
        .onHover { isHovering = $0 }
    }
}

/// 되돌릴 수 없는 삭제를 줄 안에서 한 번 더 묻는다.
struct LifeDeleteConfirmation: View {
    let question: String
    let delete: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: question).font(.notchBody).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(question)
            Button("삭제", action: delete).buttonStyle(PillButtonStyle(prominent: true))
            Button("취소", action: cancel).buttonStyle(PillButtonStyle())
        }
        .frame(minHeight: 34)
    }
}

// MARK: 습관

private struct HabitsView: View {
    let module: LifeModule
    @State private var deleting: Habit.ID?

    private static let dayWidth: CGFloat = 30

    var body: some View {
        HStack(spacing: 10) {
            if !module.data.habits.isEmpty { summary }
            VStack(spacing: 6) {
                HabitForm(draft: newHabit, submitTitle: "추가", submitSymbol: "plus") {
                    if module.commitHabit(newHabit.wrappedValue) { module.newHabit = nil }
                }
                if module.data.habits.isEmpty {
                    ModuleMessage(symbol: "leaf.fill", title: "습관이 없습니다", detail: "위에 적고 일주일에 며칠 할지 고르세요")
                } else {
                    weekHeader
                    ScrollView {
                        LazyVStack(spacing: 2) { ForEach(module.data.habits, content: row) }
                    }
                }
            }
            .padding(10)
            .card()
        }
    }

    private var newHabit: Binding<Habit> {
        let empty = Habit(since: module.today)
        return Binding(get: { module.newHabit ?? empty }, set: { module.newHabit = $0 })
    }

    private var summary: some View {
        let progress = module.weekProgress
        let rate = progress.target == 0 ? 0 : Double(progress.done) / Double(progress.target)
        let doneToday = module.data.habits.count { $0.checks.contains(module.today) }
        return VStack(spacing: 8) {
            ZStack {
                Ring(progress: rate, lineWidth: 8)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(verbatim: "\(Int((rate * 100).rounded(.down)))").font(.hero(28))
                    Text("%").font(.notchBody).foregroundStyle(Theme.secondary)
                }
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxHeight: 112)
            VStack(spacing: 2) {
                Text(verbatim: "목표 \(progress.target)일 중 \(progress.done)일").font(.system(size: 12, weight: .semibold))
                Text(verbatim: "오늘 \(doneToday)/\(module.data.habits.count)").font(.notchLabel).foregroundStyle(Theme.secondary)
            }
        }
        .lineLimit(1)
        .padding(10)
        .frame(width: 138)
        .frame(maxHeight: .infinity)
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("주간 달성률 \(Int(rate * 100))퍼센트, 목표 \(progress.target)일 중 \(progress.done)일, 오늘 습관 \(module.data.habits.count)개 중 \(doneToday)개 완료")
    }

    private var weekHeader: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach(module.week, id: \.self) { day in
                    VStack(spacing: 0) {
                        Text(verbatim: LifeDates.weekdays[LifeDates.weekday(day)])
                        Text(verbatim: "\(day.day)").monospacedDigit()
                    }
                    .foregroundStyle(day == module.today ? .white : Theme.secondary)
                    .fontWeight(day == module.today ? .bold : .medium)
                    .frame(width: Self.dayWidth)
                }
            }
            Color.clear.frame(width: 52, height: 1)
        }
        .font(.system(size: 10))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func row(_ habit: Habit) -> some View {
        if let editing = module.editingHabit, editing.id == habit.id {
            HabitForm(
                // 저장한 뒤 사라지는 입력 칸이 값을 한 번 더 쓰므로, 끝난 편집을 되살리지 않게 한다.
                draft: Binding(get: { module.editingHabit ?? editing }, set: { if module.editingHabit?.id == $0.id { module.editingHabit = $0 } }),
                submitTitle: "저장", submitSymbol: "checkmark", cancel: { module.editingHabit = nil }
            ) {
                if let draft = module.editingHabit, module.commitHabit(draft) { module.editingHabit = nil }
            }
            .frame(minHeight: 34)
        } else if deleting == habit.id {
            LifeDeleteConfirmation(
                question: "‘\(habit.name)’ 습관과 \(habit.checks.count)일의 기록을 삭제할까요?",
                delete: { module.deleteHabit(habit.id); deleting = nil }, cancel: { deleting = nil })
        } else {
            let week = module.week, count = habit.count(in: week)
            LifeRow(name: habit.name, edit: { module.editingHabit = habit }, delete: { deleting = habit.id }) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: habit.name).font(.notchBody).help(habit.name)
                    Text(verbatim: [habit.targetText, habit.streakText(today: module.today, firstWeekday: module.firstWeekday)]
                        .compactMap(\.self).joined(separator: " · "))
                        .font(.notchLabel).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 0) { ForEach(week, id: \.self) { dayButton(habit, $0) } }
            } trailing: {
                HStack(spacing: 3) {
                    if count >= habit.target { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.tint) }
                    Text(verbatim: "\(count)/\(habit.target)").font(.notchNumber)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("목표 \(habit.target)일 중 \(count)일")
            }
        }
    }

    private func dayButton(_ habit: Habit, _ day: CalendarDay) -> some View {
        let isChecked = habit.checks.contains(day), isFuture = day > module.today
        return Button { module.toggle(habit, on: day) } label: {
            ZStack {
                Circle().fill(isChecked ? AnyShapeStyle(.tint) : AnyShapeStyle(isFuture ? .clear : Theme.raised))
                if isChecked {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                } else {
                    Circle().strokeBorder(day == module.today ? Color.white.opacity(0.8) : Theme.hairline, lineWidth: day == module.today ? 1.5 : 1)
                }
            }
            .frame(width: 22, height: 22)
            .frame(width: Self.dayWidth, height: 30)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .accessibilityLabel("\(habit.name) \(LifeDates.text(day)) \(LifeDates.weekdays[LifeDates.weekday(day)])요일")
        .accessibilityValue(isChecked ? "완료" : isFuture ? "아직 오지 않음" : "안 함")
    }
}

private struct HabitForm: View {
    @Binding var draft: Habit
    let submitTitle: String
    let submitSymbol: String
    var cancel: (() -> Void)?
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            let prompt = cancel == nil ? "습관 추가" : "이름"
            TextField(prompt, text: $draft.name, prompt: Text(verbatim: prompt).foregroundStyle(Theme.tertiary))
                .notchField()
                .onSubmit(submit)
            LifeMenu(label: "목표", value: draft.targetText) {
                Picker("목표", selection: $draft.target) {
                    ForEach((1...7).reversed(), id: \.self) { Text(verbatim: Habit.targetText($0)).tag($0) }
                }
            }
            // 조합 중인 글자는 아직 draft에 없을 수 있어, 이름이 비어 보여도 버튼을 막지 않는다.
            Button { lifeFinishComposing(); submit() } label: { Image(systemName: submitSymbol) }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel(submitTitle)
                .help(submitTitle)
            if let cancel {
                Button(action: cancel) { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle(quiet: true))
                    .accessibilityLabel("취소")
                    .help("취소")
            }
        }
    }
}

/// 버튼을 눌러도 입력 칸의 포커스는 남아 한글 조합이 끝나지 않는다. 먼저 조합을 확정한다.
func lifeFinishComposing() { NSApp.keyWindow?.makeFirstResponder(nil) }

/// 입력 칸과 같은 모양의 메뉴.
struct LifeMenu<Content: View>: View {
    let label: String
    let value: String
    @ViewBuilder var content: Content

    var body: some View {
        Menu { content.pickerStyle(.inline).labelsHidden() } label: {
            HStack(spacing: 5) {
                Text(verbatim: value).font(.notchBody)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Theme.surface, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("\(label) \(value)")
    }
}

/// 홈 화면 카드의 내용. 카드 바탕과 제목은 홈이 그린다.
struct LifeHomeCard: View {
    let module: LifeModule

    var body: some View {
        let habits = module.data.habits
        let done = habits.count { $0.checks.contains(module.today) }
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(verbatim: "\(done)/\(habits.count)").font(.hero(20))
                Text("오늘 습관").font(.notchLabel).foregroundStyle(Theme.secondary)
                Spacer(minLength: 0)
                if let problem = module.problem {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange)
                        .help(problem.text).accessibilityLabel(problem.text)
                }
            }
            .accessibilityElement(children: .combine)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(habits) { habit in
                        let isDone = habit.checks.contains(module.today)
                        Button { module.toggle(habit, on: module.today) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 14))
                                    .foregroundStyle(isDone ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                                Text(verbatim: habit.name).font(.system(size: 12)).foregroundStyle(isDone ? Theme.secondary : .white)
                                Spacer(minLength: 0)
                            }
                            .frame(height: 24)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(isDone ? "완료" : "안 함")
                    }
                }
            }
        }
        .lineLimit(1)
    }
}
