import SwiftUI

/// 홈 화면 카드의 내용. 카드 바탕과 제목은 홈이 그린다.
struct TasksHomeCard: View {
    let module: TasksModule

    private static let headHeight: CGFloat = 32
    private static let rowHeight: CGFloat = 24

    private var problem: String? {
        module.isUnsaved ? L10n.tr("저장하지 못했습니다") : module.loadProblem ?? module.actionProblem
    }

    var body: some View {
        let deadline = module.active(in: .deadlines).first
        let entries = module.active(in: .checklist)
        let hasHead = problem != nil || deadline != nil
        GeometryReader { geometry in
            let count = max(0, Int((geometry.size.height - (hasHead ? Self.headHeight : 0)) / Self.rowHeight))
            VStack(alignment: .leading, spacing: 0) {
                if let problem {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                        Text(verbatim: problem)
                    }
                    .font(.notchLabel)
                    .frame(height: Self.headHeight)
                    .help(problem)
                } else if let deadline, let due = deadline.due {
                    head(deadline, due: due)
                }
                ForEach(entries.prefix(count)) { entry in
                    row(entry.title, due: entry.due, label: L10n.tr("%@ 완료", entry.title)) { module.setCompleted(entry, true, in: .checklist) }
                }
                ForEach(module.reminders.prefix(max(0, count - entries.count))) { reminder in
                    row(reminder.title, due: module.dueDay(reminder), label: L10n.tr("%@ 미리 알림 완료", reminder.title)) { module.complete(reminder) }
                        .disabled(module.completing.contains(reminder.id))
                }
                if entries.isEmpty, module.reminders.isEmpty {
                    Text(verbatim: deadline == nil ? L10n.tr("할 일이 없습니다") : L10n.tr("체크리스트가 비어 있습니다"))
                        .font(.notchBody).foregroundStyle(Theme.secondary).frame(height: Self.rowHeight)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func head(_ deadline: TaskEntry, due: CalendarDay) -> some View {
        let isOverdue = due < module.today
        return HStack(spacing: 8) {
            Text(verbatim: due.dDay(from: module.today))
                .font(.hero(22))
                .foregroundStyle(isOverdue ? AnyShapeStyle(.orange) : due == module.today ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                .fixedSize()
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: deadline.title).font(.system(size: 12, weight: .semibold))
                let date = due.dateText(relativeTo: module.today)
                Text(verbatim: isOverdue ? "\(date) · \(due.dueText(from: module.today))" : date)
                    .font(.notchLabel).foregroundStyle(Theme.secondary)
            }
        }
        .frame(height: Self.headHeight, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private func row(_ title: String, due: CalendarDay?, label: String, check: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Button(action: check) {
                Image(systemName: "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 18, height: Self.rowHeight)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            Text(verbatim: title).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
            if let due, due <= module.today {
                Text(verbatim: due.dueText(from: module.today))
                    .font(.notchLabel)
                    .foregroundStyle(due < module.today ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
                    .fixedSize()
            }
        }
        .frame(height: Self.rowHeight)
    }
}
