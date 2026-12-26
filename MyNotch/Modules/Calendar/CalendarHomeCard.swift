import SwiftUI

/// 홈 화면 카드의 내용. 카드 바탕과 제목은 홈이 그린다.
struct CalendarHomeCard: View {
    let module: CalendarModule

    private static let headHeight: CGFloat = 52
    private static let rowHeight: CGFloat = 24

    var body: some View {
        Group {
            switch module.access {
            case nil: line(L10n.tr("일정 확인 중"))
            case .granted:
                if module.calendars.allSatisfy({ module.hiddenCalendars.contains($0.id) }) {
                    line(L10n.tr("표시할 캘린더가 없습니다"))
                } else {
                    // 홈이 보이는 동안에만 1분마다 다시 그린다.
                    TimelineView(.everyMinute) { _ in agenda(now: module.clock()) }
                }
            case .notDetermined: line(L10n.tr("캘린더 연결 전"), L10n.tr("일정 탭에서 연결해 주세요"))
            default: line(L10n.tr("캘린더 권한이 없습니다"), L10n.tr("일정 탭에서 확인해 주세요"))
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func line(_ title: String, _ detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title).font(.system(size: 12.5, weight: .semibold))
            if let detail { Text(verbatim: detail).font(.notchLabel).foregroundStyle(Theme.secondary) }
        }
    }

    private func agenda(now: Date) -> some View {
        let upcoming = module.upcoming
        let today = upcoming.filter { !$0.isAllDay && ($0.start <= now || module.calendar().isDate($0.start, inSameDayAs: now)) }
        // 겹친 일정 가운데서는 가장 최근에 시작한 것을 지금 일정으로 본다.
        let main = today.last { $0.start <= now } ?? today.first
        let others = upcoming.filter { $0.id != main?.id }
        return GeometryReader { geometry in
            let count = max(0, Int((geometry.size.height - Self.headHeight - 4) / Self.rowHeight))
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if let main {
                        head(main, now: now)
                    } else {
                        line(L10n.tr("오늘 남은 일정이 없습니다"), others.isEmpty ? L10n.tr("앞으로 %lld일도 비어 있습니다", CalendarModule.visibleDays - 1) : nil)
                    }
                }
                .frame(height: main == nil && !others.isEmpty ? 24 : Self.headHeight, alignment: .topLeading)
                .padding(.bottom, 4)
                // 오늘 일정이 없으면 비는 자리에 한 줄을 더 넣는다.
                ForEach(others.prefix(main == nil ? count + 1 : count)) { row($0, now: now) }
            }
        }
    }

    private func head(_ event: CalendarEvent, now: Date) -> some View {
        let isCurrent = event.start <= now
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Capsule().fill(event.color).frame(width: 3, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: event.title).font(.system(size: 13, weight: .semibold))
                    Group {
                        if let problem = module.problem {
                            Text(verbatim: problem).foregroundStyle(.orange)
                        } else if isCurrent {
                            Text(verbatim: L10n.tr("%@ 남음", CalendarModule.span(event.end.timeIntervalSince(now)))).foregroundStyle(.tint)
                        } else {
                            Text(verbatim: L10n.tr("%@ · %@ 후", module.timeText(event.start), CalendarModule.span(event.start.timeIntervalSince(now)))).foregroundStyle(.tint)
                        }
                    }
                    .font(.notchLabel.monospacedDigit())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if event.meetingURL != nil {
                    Button(L10n.tr("참여")) { module.join(event) }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .fixedSize()
                        .accessibilityLabel(L10n.tr("%@ 회의 참여", event.title))
                }
            }
            if isCurrent {
                Meter(progress: now.timeIntervalSince(event.start) / max(event.end.timeIntervalSince(event.start), 1))
            } else if let place = event.place {
                Text(verbatim: place).font(.notchLabel).foregroundStyle(Theme.secondary).padding(.leading, 11).padding(.top, -6)
            }
        }
    }

    private func row(_ event: CalendarEvent, now: Date) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(event.color).frame(width: 3, height: 12)
            Text(verbatim: time(event, now: now)).font(.notchLabel.monospacedDigit()).foregroundStyle(Theme.secondary).fixedSize()
            Text(verbatim: event.title).font(.system(size: 12))
        }
        .frame(height: Self.rowHeight)
        .accessibilityElement(children: .combine)
    }

    private func time(_ event: CalendarEvent, now: Date) -> String {
        let calendar = module.calendar()
        let time = event.isAllDay ? L10n.tr("종일") : event.start <= now ? L10n.tr("진행 중") : module.timeText(event.start)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: event.start)).day ?? 0
        if days <= 0 { return time }
        if days == 1 { return L10n.tr("내일 %@", time) }
        if L10n.isEnglish {
            let day = event.start.formatted(Date.FormatStyle(locale: L10n.locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day())
            return "\(day) \(time)"
        }
        return L10n.tr("%lld일 %@", calendar.component(.day, from: event.start), time)
    }
}
