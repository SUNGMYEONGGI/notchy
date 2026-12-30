import SwiftUI

struct CalendarView: View {
    let module: CalendarModule

    var body: some View {
        VStack(spacing: 10) {
            if let problem = module.problem { PlanNotice(problem) }
            HStack(spacing: 10) {
                today.frame(width: 176).frame(maxHeight: .infinity, alignment: .top).card()
                Group {
                    switch module.access {
                    case nil: ModuleMessage(symbol: "calendar", title: L10n.tr("일정 확인 중"))
                    case .granted: agenda
                    case let access?: CalendarAccessMessage(module: module, access: access).padding(.horizontal, 12)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .card()
            }
        }
    }

    // MARK: 오늘

    private var today: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: text(module.now) { $0.weekday(.wide) }).font(.notchTitle).foregroundStyle(.tint)
            Text(verbatim: "\(module.calendar().component(.day, from: module.now))").font(.hero(60)).padding(.vertical, -6)
            Text(verbatim: text(module.now) { $0.year().month(.wide) }).font(.notchBody).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
            if module.access == .granted { strip }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    /// 앞으로 며칠에 일정이 있는지. 점은 일정 하나이고 세 개까지만 그린다.
    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(module.dayStrip, id: \.day) { day, events in
                VStack(spacing: 2) {
                    Text(verbatim: text(day) { $0.weekday(.abbreviated) }).font(.notchLabel).foregroundStyle(Theme.secondary)
                    Text(verbatim: "\(module.calendar().component(.day, from: day))").font(.notchNumber)
                    HStack(spacing: 2) {
                        ForEach(events.prefix(3)) { Circle().fill($0.color).frame(width: 4, height: 4) }
                    }
                    .frame(height: 4)
                }
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(module.calendar().isDate(day, inSameDayAs: module.now) ? Theme.raised : .clear, in: .rect(cornerRadius: 9, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(events.count == 1 ? L10n.tr("%@ 일정 1개", dayName(day)) : L10n.tr("%@ 일정 %lld개", dayName(day), events.count))
            }
        }
    }

    // MARK: 일정 목록

    @ViewBuilder
    private var agenda: some View {
        let days = module.days, today = module.today
        if module.calendars.isEmpty {
            ModuleMessage(symbol: "calendar", title: L10n.tr("캘린더가 없습니다"), detail: L10n.tr("캘린더 앱에 계정이나 캘린더를 추가하면 여기에 표시됩니다"))
        } else if module.calendars.allSatisfy({ module.hiddenCalendars.contains($0.id) }) {
            ModuleMessage(symbol: "eye.slash", title: L10n.tr("표시할 캘린더를 고르지 않았습니다"), detail: L10n.tr("MyNotch 설정의 일정에서 캘린더를 켜 주세요"))
        } else {
            // 펼쳐 둔 동안에만 1분마다 남은 시간과 진행 막대를 다시 그린다.
            TimelineView(.everyMinute) { _ in
                let now = module.clock()
                VStack(spacing: 0) {
                    if !today.isEmpty { dayBar(today, now: now).padding([.horizontal, .top], 12).padding(.bottom, 4) }
                    if days.isEmpty {
                        ModuleMessage(symbol: "checkmark", title: L10n.tr("예정된 일정이 없습니다"), detail: L10n.tr("오늘부터 %lld일 동안의 일정을 표시합니다", CalendarModule.visibleDays))
                    } else {
                        timeline(days, now: now)
                    }
                }
                .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
            }
        }
    }

    /// 오늘 하루와 지금 시각. 목록에서 빠진 끝난 일정도 흐리게 남는다.
    private func dayBar(_ events: [CalendarEvent], now: Date) -> some View {
        let day = DayTimeline(events, now: now, calendar: module.calendar())
        let top: CGFloat = 16, height: CGFloat = 24, gap: CGFloat = 2, labelWidth: CGFloat = 32
        let lane = (height - gap * CGFloat(day.laneCount - 1)) / CGFloat(day.laneCount)
        return GeometryReader { geometry in
            let width = geometry.size.width
            ForEach(day.marks, id: \.self) { mark in
                Text(verbatim: module.timeText(mark))
                    .font(.notchLabel.monospacedDigit())
                    .foregroundStyle(Theme.secondary)
                    .fixedSize()
                    .frame(width: labelWidth)
                    // 양 끝의 글자가 잘리지 않게 안쪽으로 민다.
                    .offset(x: min(max(day.fraction(mark) * width - labelWidth / 2, 0), width - labelWidth))
            }
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.surface).frame(height: height).offset(y: top)
            ForEach(day.blocks, id: \.event.id) { event, index in
                let frame = day.frame(event, in: width)
                block(event, showsTitle: day.laneCount == 1 && frame.width >= 44)
                    .frame(width: frame.width, height: lane)
                    .clipShape(.rect(cornerRadius: 3, style: .continuous))
                    .opacity(event.end <= now && event.start < now ? 0.55 : 1)
                    .help("\(timeRange(event)) \(event.title)")
                    .offset(x: frame.x, y: top + CGFloat(index) * (lane + gap))
            }
            nowLine.frame(width: 8, height: height + 3).offset(x: day.fraction(now) * width - 4, y: top - 3)
        }
        .frame(height: top + height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("오늘 타임라인", en: "Today's timeline"))
        .accessibilityValue(events.map { "\(timeRange($0)) \($0.title)" }.joined(separator: ", "))
    }

    private func block(_ event: CalendarEvent, showsTitle: Bool) -> some View {
        event.color.opacity(0.4)
            .overlay(alignment: .leading) {
                if showsTitle { Text(verbatim: event.title).font(.notchLabel).lineLimit(1).padding(.leading, 6).padding(.trailing, 3) }
            }
            .overlay(alignment: .leading) { event.color.frame(width: 2) }
    }

    /// 비슷한 색의 일정 위에서도 보이도록 어두운 테두리를 두른다.
    private var nowLine: some View {
        ZStack(alignment: .top) {
            Group {
                Rectangle().frame(width: 4)
                Circle().frame(width: 8, height: 8).offset(y: -1)
            }
            .foregroundStyle(.black.opacity(0.75))
            Rectangle().fill(.tint).frame(width: 2)
            Circle().fill(.tint).frame(width: 6, height: 6)
        }
        .allowsHitTesting(false)
    }

    private func timeline(_ days: [(day: Date, events: [CalendarEvent])], now: Date) -> some View {
        let timed = days.flatMap(\.events).filter { !$0.isAllDay }
        let next = timed.first { $0.start > now }
        // 색을 채운 참여 버튼은 지금 들어갈 회의 하나에만 쓴다.
        let joinable = timed.first { $0.start <= now && $0.meetingURL != nil } ?? timed.first { $0.meetingURL != nil }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(days, id: \.day) { day, events in
                    Text(verbatim: dayName(day))
                        .font(.notchLabel)
                        .foregroundStyle(Theme.secondary)
                        .padding(.top, day == days.first?.day ? 0 : 4)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(events) { row($0, now: now, isNext: $0.id == next?.id, isJoinable: $0.id == joinable?.id) }
                }
            }
            .padding(12)
        }
        .fadesCutEdges()
    }

    private func row(_ event: CalendarEvent, now: Date, isNext: Bool, isJoinable: Bool) -> some View {
        let isCurrent = !event.isAllDay && event.start <= now
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: times(event).start).font(.notchNumber)
                if let end = times(event).end { Text(verbatim: end).font(.notchLabel.monospacedDigit()).foregroundStyle(Theme.secondary) }
            }
            .frame(width: 38, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(timeRange(event))
            .help(timeRange(event))
            Capsule().fill(event.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: event.title)
                    .font(.system(size: isCurrent || isNext ? 13.5 : 12.5, weight: isCurrent || isNext ? .semibold : .regular))
                if isCurrent || event.place != nil || isNext {
                    HStack(spacing: 5) {
                        if isCurrent {
                            Text(verbatim: L10n.tr("%@ 남음", CalendarModule.span(event.end.timeIntervalSince(now)))).foregroundStyle(.tint).fixedSize()
                        } else if isNext, module.calendar().isDate(event.start, inSameDayAs: now) {
                            Text(verbatim: L10n.tr("%@ 후", CalendarModule.span(event.start.timeIntervalSince(now)))).foregroundStyle(.tint).fixedSize()
                        }
                        if let place = event.place { Text(verbatim: place).foregroundStyle(Theme.secondary) }
                    }
                    .font(.notchLabel)
                }
                if isCurrent {
                    Meter(progress: now.timeIntervalSince(event.start) / max(event.end.timeIntervalSince(event.start), 1)).padding(.top, 3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if event.meetingURL != nil {
                Button { module.join(event) } label: { Label(L10n.tr("참여"), systemImage: "video.fill") }
                    .buttonStyle(PillButtonStyle(prominent: isJoinable))
                    .accessibilityLabel(L10n.tr("%@ 회의 참여", event.title))
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: 글자

    /// 좁은 시간 칸에 두 줄로 넣는 값. 정확한 범위는 `timeRange`가 말한다.
    private func times(_ event: CalendarEvent) -> (start: String, end: String?) {
        let (last, endsLater) = lastDay(event)
        let until = endsLater ? "~\(last)" : nil
        if event.isAllDay { return (L10n.tr("종일"), until) }
        let start = event.start < module.calendar().startOfDay(for: module.now) ? L10n.tr("계속") : module.timeText(event.start)
        return (start, event.start == event.end ? nil : until ?? module.timeText(event.end))
    }

    private func lastDay(_ event: CalendarEvent) -> (text: String, isLater: Bool) {
        let calendar = module.calendar()
        // 종일 일정의 끝은 다음 날 0시일 수 있어 1초를 뺀다.
        let last = max(event.start, event.end.addingTimeInterval(-1))
        let day = calendar.dateComponents([.month, .day], from: last)
        return ("\(day.month ?? 0)/\(day.day ?? 0)", !calendar.isDate(last, inSameDayAs: max(event.start, module.now)))
    }

    private func timeRange(_ event: CalendarEvent) -> String {
        let (last, endsLater) = lastDay(event)
        if event.isAllDay { return endsLater ? L10n.tr("종일 ~%@", last) : L10n.tr("종일") }
        // 어제 이전에 시작한 일정의 시작 시각은 오늘 것으로 오해할 수 있어 뺀다.
        let start = event.start < module.calendar().startOfDay(for: module.now) ? "" : module.timeText(event.start)
        if event.start == event.end { return start }
        return "\(start)–\(endsLater ? "\(last) " : "")\(module.timeText(event.end))"
    }

    private func dayName(_ day: Date) -> String {
        let calendar = module.calendar()
        let date = text(day) { $0.month(.wide).day().weekday(.wide) }
        return switch CalendarDay(module.now, in: calendar.timeZone).days(until: CalendarDay(day, in: calendar.timeZone)) {
        case 0: L10n.tr("오늘 · %@", date)
        case 1: L10n.tr("내일 · %@", date)
        default: date
        }
    }

    private func text(_ date: Date, _ fields: (Date.FormatStyle) -> Date.FormatStyle) -> String {
        let calendar = module.calendar()
        return date.formatted(fields(Date.FormatStyle(locale: L10n.locale, calendar: calendar, timeZone: calendar.timeZone)))
    }
}

/// 화면 위쪽에 문제를 알리는 한 줄. 타이머, 일정, 할 일이 함께 쓴다.
struct PlanNotice<Action: View>: View {
    let text: String
    let symbol: String
    let action: Action

    init(_ text: String, symbol: String = "exclamationmark.triangle.fill", @ViewBuilder action: () -> Action = { EmptyView() }) {
        (self.text, self.symbol, self.action) = (text, symbol, action())
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.orange).accessibilityHidden(true)
            Text(verbatim: text).font(.notchBody).lineLimit(1)
            Spacer(minLength: 8)
            action.buttonStyle(PillButtonStyle())
        }
        .padding(.leading, 12)
        .padding(.trailing, 3)
        .frame(height: 32)
        .card(radius: 16)
    }
}

/// 권한이 없는 이유별 안내. 펼친 화면과 설정에서 함께 쓴다.
struct CalendarAccessMessage: View {
    let module: CalendarModule
    let access: EventAccess

    var body: some View {
        ModuleMessage(symbol: "calendar.badge.lock", title: text.title, detail: text.detail) { button }
    }

    @ViewBuilder
    var button: some View {
        if access == .notDetermined {
            Button(L10n.tr("권한 요청")) { module.requestAccess() }
        } else {
            Button(L10n.tr("캘린더 권한 설정 열기")) { module.openPrivacySettings() }
        }
    }

    var text: (title: String, detail: String) {
        switch access {
        case .notDetermined: (L10n.tr("캘린더 권한이 필요합니다"), L10n.tr("일정을 읽어 표시만 하고, 만들거나 바꾸지 않습니다"))
        case .writeOnly: (L10n.tr("일정을 읽을 권한이 없습니다"), L10n.tr("지금은 일정 추가만 허용되어 있습니다. 전체 접근으로 바꿔 주세요"))
        case .restricted: (L10n.tr("캘린더 접근이 제한되어 있습니다"), L10n.tr("이 Mac의 관리 정책이나 스크린 타임이 접근을 막고 있습니다"))
        case .denied, .granted: (L10n.tr("캘린더 권한이 꺼져 있습니다"), L10n.tr("개인정보 보호 설정에서 MyNotch의 캘린더 접근을 켜 주세요"))
        }
    }
}

struct CalendarSettings: View {
    @Bindable var module: CalendarModule

    var body: some View {
        Form {
            Section {
                Picker(L10n.tr("시작 전 알림"), selection: $module.leadMinutes) {
                    ForEach(CalendarModule.leadChoices, id: \.self) { Text(L10n.tr("%lld분 전", $0)).tag($0) }
                }
                if module.isRunning, module.notificationsAllowed != true {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.tr("알림을 노치에만 표시합니다"))
                        Text(L10n.tr("시스템 알림이 허용되지 않아, 노치가 보이지 않을 때는 알림을 놓칠 수 있습니다"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if module.notificationsAllowed == nil {
                        Button(L10n.tr("시스템 알림 허용 요청")) { module.requestNotifications() }
                    } else {
                        Button(L10n.tr("시스템 알림 설정 열기")) { module.openNotificationSettings() }
                    }
                }
            }
            Section(L10n.tr("표시할 캘린더")) {
                if !module.isRunning {
                    Text(L10n.tr("일정 모듈을 켜면 캘린더를 고를 수 있습니다")).foregroundStyle(.secondary)
                } else if let access = module.access, access != .granted {
                    let message = CalendarAccessMessage(module: module, access: access)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: message.text.title)
                        Text(verbatim: message.text.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                    message.button
                } else if module.calendars.isEmpty {
                    Text(L10n.tr("캘린더가 없습니다")).foregroundStyle(.secondary)
                } else {
                    ForEach(module.calendars) { calendar in
                        Toggle(isOn: Binding(
                            get: { !module.hiddenCalendars.contains(calendar.id) },
                            set: { module.setCalendar(calendar.id, visible: $0) }
                        )) {
                            HStack(spacing: 6) {
                                Circle().fill(calendar.color).frame(width: 8, height: 8)
                                Text(verbatim: calendar.title)
                                Text(verbatim: calendar.account).foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                        }
                    }
                }
            }
            if let problem = module.problem { Text(verbatim: problem).foregroundStyle(.orange) }
        }
        .formStyle(.grouped)
    }
}
