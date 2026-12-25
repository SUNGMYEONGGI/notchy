import SwiftUI

struct CalendarView: View {
    let module: CalendarModule

    var body: some View {
        VStack(spacing: 6) {
            if let problem = module.problem {
                Text(verbatim: problem).font(.caption).foregroundStyle(.orange).lineLimit(1)
            }
            switch module.access {
            case nil: ModuleMessage(title: "일정 확인 중")
            case .granted: schedule
            case let access?: CalendarAccessMessage(module: module, access: access)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var schedule: some View {
        let days = module.days
        if module.calendars.isEmpty {
            ModuleMessage(title: "캘린더가 없습니다", detail: "캘린더 앱에 계정이나 캘린더를 추가하면 여기에 표시됩니다")
        } else if module.calendars.allSatisfy({ module.hiddenCalendars.contains($0.id) }) {
            ModuleMessage(title: "표시할 캘린더를 고르지 않았습니다", detail: "MyNotch 설정의 일정에서 캘린더를 켜 주세요")
        } else if days.isEmpty {
            ModuleMessage(title: "예정된 일정이 없습니다", detail: "오늘부터 \(CalendarModule.visibleDays)일 동안의 일정을 표시합니다")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(days, id: \.day) { day, events in
                        Text(verbatim: dayTitle(day))
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.top, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(events, content: row)
                    }
                }
            }
        }
    }

    private func row(_ event: CalendarEvent) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5).fill(event.color).frame(width: 3, height: 16)
            Text(verbatim: timeRange(event))
                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 112, alignment: .leading)
            Text(verbatim: event.title).truncationMode(.tail)
            Spacer(minLength: 8)
            if !event.isAllDay, event.start <= module.now {
                Text("진행 중").font(.caption).foregroundStyle(.secondary)
            }
            if event.meetingURL != nil {
                Button("회의 참여") { module.join(event) }
                    .controlSize(.small)
                    .accessibilityLabel("\(event.title) 회의 참여")
            }
        }
        .lineLimit(1)
        .frame(height: 22)
    }

    private func timeRange(_ event: CalendarEvent) -> String {
        let calendar = module.calendar()
        // 종일 일정의 끝은 다음 날 0시일 수 있어 1초를 뺀다.
        let last = max(event.start, event.end.addingTimeInterval(-1))
        let endsLater = !calendar.isDate(last, inSameDayAs: max(event.start, module.now))
        let lastDay = calendar.dateComponents([.month, .day], from: last)
        let until = "\(lastDay.month ?? 0)/\(lastDay.day ?? 0)"
        if event.isAllDay { return endsLater ? "종일 ~\(until)" : "종일" }
        // 어제 이전에 시작한 일정의 시작 시각은 오늘 것으로 오해할 수 있어 뺀다.
        let start = event.start < calendar.startOfDay(for: module.now) ? "" : module.timeText(event.start)
        if event.start == event.end { return start }
        return "\(start)–\(endsLater ? "\(until) " : "")\(module.timeText(event.end))"
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = module.calendar()
        let today = calendar.startOfDay(for: module.now)
        var style = Date.FormatStyle(locale: Locale(identifier: "ko_KR"), calendar: calendar, timeZone: calendar.timeZone)
        style = style.month(.wide).day().weekday(.wide)
        let date = day.formatted(style)
        return switch calendar.dateComponents([.day], from: today, to: day).day {
        case 0: "오늘 · \(date)"
        case 1: "내일 · \(date)"
        default: date
        }
    }
}

/// 권한이 없는 이유별 안내. 펼친 화면과 설정에서 함께 쓴다.
struct CalendarAccessMessage: View {
    let module: CalendarModule
    let access: EventAccess

    var body: some View {
        let (title, detail) = text
        ModuleMessage(title: title, detail: detail) {
            if access == .notDetermined {
                Button("권한 요청") { module.requestAccess() }
            } else {
                Button("캘린더 권한 설정 열기") { module.openPrivacySettings() }
            }
        }
    }

    private var text: (String, String) {
        switch access {
        case .notDetermined: ("캘린더 권한이 필요합니다", "일정을 읽어 표시만 하고, 만들거나 바꾸지 않습니다")
        case .writeOnly: ("일정을 읽을 권한이 없습니다", "지금은 일정 추가만 허용되어 있습니다. 전체 접근으로 바꿔 주세요")
        case .restricted: ("캘린더 접근이 제한되어 있습니다", "이 Mac의 관리 정책이나 스크린 타임이 접근을 막고 있습니다")
        case .denied, .granted: ("캘린더 권한이 꺼져 있습니다", "개인정보 보호 설정에서 MyNotch의 캘린더 접근을 켜 주세요")
        }
    }
}

struct CalendarSettings: View {
    @Bindable var module: CalendarModule

    var body: some View {
        Form {
            Picker("시작 전 알림", selection: $module.leadMinutes) {
                ForEach(CalendarModule.leadChoices, id: \.self) { Text("\($0)분 전").tag($0) }
            }
            Section("표시할 캘린더") {
                if !module.isRunning {
                    Text("일정 모듈을 켜면 캘린더를 고를 수 있습니다").foregroundStyle(.secondary)
                } else if let access = module.access, access != .granted {
                    CalendarAccessMessage(module: module, access: access)
                } else if module.calendars.isEmpty {
                    Text("캘린더가 없습니다").foregroundStyle(.secondary)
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
