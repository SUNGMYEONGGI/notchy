import SwiftUI
import UniformTypeIdentifiers

struct UsageView: View {
    @Bindable var module: UsageModule
    @State var confirmsDelete = false

    private var days: [CalendarDay] { module.shownDays }

    var body: some View {
        let summary = module.log.summary(days)
        VStack(spacing: 8) {
            if confirmsDelete, module.period == .day { deleteConfirmation } else { toolbar(summary) }
            if let problem = module.log.problem { warning(problem) }
            if module.subject == .ai {
                TokenView(module: module)
            } else {
                HStack(spacing: 10) {
                    totals(summary).frame(width: 156)
                    if module.period == .week, !summary.apps.isEmpty { week.frame(minWidth: 180, maxWidth: 230) }
                    apps(summary)
                }
            }
        }
        .onChange(of: days) { confirmsDelete = false }
        .onChange(of: module.subject) { confirmsDelete = false }
    }

    private var week: some View {
        WeekChart(module: module, days: days, title: L10n.tr("하루 사용"), values: days.map { module.log.summary([$0]).appTime }, text: UsageText.duration)
    }

    // MARK: 위쪽 막대

    private func toolbar(_ summary: ActivityLog.Summary) -> some View {
        let isEmpty = summary.focus == 0 && summary.tasks == 0 && summary.apps.isEmpty
        return HStack(spacing: 6) {
            Segments(label: L10n.tr("볼 기록", en: "Show"), options: [(.apps, L10n.tr("앱", en: "Apps")), (.ai, "AI")], selection: $module.subject)
            Segments(label: L10n.tr("기간"), options: [(.day, L10n.tr("일간")), (.week, L10n.tr("주간"))], selection: $module.period)
            Spacer(minLength: 0)
            icon(L10n.tr("이전"), "chevron.left", quiet: true) { module.go(-1) }.disabled(!module.canGoBack)
            Text(verbatim: UsageText.title(days, today: module.today))
                .font(.system(size: 12.5, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            icon(L10n.tr("다음"), "chevron.right", quiet: true) { module.go(1) }.disabled(!module.canGoForward)
            Spacer(minLength: 0)
            // 내보내기와 지우기는 MyNotch가 저장한 기록에만 쓴다.
            if module.subject == .apps {
                if module.isRecording || module.log.hasApps {
                    icon(module.isRecording ? L10n.tr("앱 기록 일시 중지") : L10n.tr("앱 기록 다시 시작"), module.isRecording ? "pause.fill" : "play.fill",
                         prominent: !module.isRecording) { module.isRecording.toggle() }
                }
                icon(L10n.tr("CSV로 내보내기"), "square.and.arrow.up") { export() }.disabled(isEmpty)
                icon(module.period == .day ? L10n.tr("이날 기록 지우기") : L10n.tr("기록은 일간 화면에서 하루씩 지울 수 있습니다"), "trash") { confirmsDelete = true }
                    .disabled(isEmpty || module.period == .week)
            }
        }
        .frame(height: 28)
    }

    private func icon(
        _ label: String, _ symbol: String, prominent: Bool = false, quiet: Bool = false, _ action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(IconButtonStyle(prominent: prominent, quiet: quiet))
            .help(label)
            .accessibilityLabel(label)
    }

    private var deleteConfirmation: some View {
        HStack(spacing: 8) {
            Text(verbatim: L10n.tr("%@ 기록을 모두 지울까요? 되돌릴 수 없습니다", UsageText.date(days[0]))).font(.notchBody)
            Spacer(minLength: 0)
            Button(L10n.tr("취소")) { confirmsDelete = false }.buttonStyle(PillButtonStyle())
            Button(L10n.tr("지우기", en: "Clear")) {
                module.delete(days[0])
                confirmsDelete = false
            }
            .buttonStyle(PillButtonStyle(prominent: true))
        }
        .lineLimit(1)
        .padding(.leading, 6)
        .frame(height: 28)
    }

    private func warning(_ problem: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.tint).accessibilityHidden(true)
            Text(verbatim: problem)
            Spacer(minLength: 0)
            Button(L10n.tr("확인"), action: module.log.dismissProblem).buttonStyle(PillButtonStyle())
        }
        .font(.system(size: 11.5, weight: .medium))
        .lineLimit(1)
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .frame(height: 30)
        .background(.tint.opacity(0.14), in: .capsule)
    }

    private func export() {
        let days = days, panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = L10n.tr("사용 기록 %@.csv", UsageText.fileName(days))
        NSApp.activate()
        panel.begin { [module] response in
            guard response == .OK, let url = panel.url else { return }
            Task { await module.export(days, to: url) }
        }
    }

    // MARK: 합계

    private func totals(_ summary: ActivityLog.Summary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            total(L10n.tr("집중 시간"), symbol: "timer") { UsageDuration(seconds: summary.focus, size: 27) }
            Spacer(minLength: 6)
            total(L10n.tr("완료한 할 일"), symbol: "checkmark.circle") { UsageNumber(parts: [("\(summary.tasks)", L10n.tr("개"))], size: 27) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card()
    }

    private func total(_ title: String, symbol: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
                Text(verbatim: title).font(.system(size: 12.5, weight: .semibold))
            }
            value()
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    // MARK: 앱

    @ViewBuilder
    private func apps(_ summary: ActivityLog.Summary) -> some View {
        if summary.apps.isEmpty {
            emptyApps.padding(.horizontal, 12).card()
        } else {
            let apps = summary.topApps, longest = apps[0].seconds
            TitledCard(title: L10n.tr("앱 사용"), symbol: "macwindow") {
                // 주간에는 막대그래프 위에 합계가 있다.
                Text(verbatim: module.period == .day ? UsageText.duration(summary.appTime) : L10n.isEnglish ? (apps.count == 1 ? "1 app" : "\(apps.count) apps") : L10n.tr("%lld개", apps.count))
                    .font(.notchNumber)
                    .foregroundStyle(Theme.secondary)
            } content: {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(apps, id: \.id) { AppRow(app: $0.id, seconds: $0.seconds, share: $0.seconds / longest) }
                    }
                }
                .scrollIndicators(.never)
                .fadesCutEdges()
            }
        }
    }

    @ViewBuilder
    private var emptyApps: some View {
        if !days.contains(module.today) {
            ModuleMessage(title: L10n.tr("앱 사용 기록이 없습니다"), detail: L10n.tr("이 기간에는 앱 사용 시간을 기록하지 않았습니다"))
        } else if module.isRecording {
            ModuleMessage(title: L10n.tr("앱 사용 시간을 기록하고 있습니다"), detail: L10n.tr("앱을 쓰면 여기에 쌓입니다"))
        } else if module.log.hasApps {
            ModuleMessage(title: L10n.tr("앱 기록을 멈췄습니다"), detail: L10n.tr("지금 쓰는 앱은 기록하지 않습니다")) {
                Button(L10n.tr("기록 다시 시작")) { module.isRecording = true }
            }
        } else {
            ModuleMessage(
                title: L10n.tr("앱별 사용 시간을 기록할까요?"),
                detail: L10n.tr("앱 식별자와 시간만 이 Mac에 저장합니다\n창 제목, 화면 내용, 입력한 글자는 읽지 않습니다")
            ) {
                Button(L10n.tr("기록 시작")) { module.isRecording = true }
            }
        }
    }
}

/// 앱 이름, 시간, 가장 오래 쓴 앱과 견준 막대. 홈 카드도 함께 쓴다.
struct AppRow: View {
    let app: String
    let seconds: TimeInterval
    let share: Double

    var body: some View { MeterRow(title: AppName.of(app), value: UsageText.duration(seconds), share: share).help(app) }
}

/// 이름, 값, 가장 큰 것과 견준 막대.
struct MeterRow: View {
    let title: String
    let value: String
    let share: Double
    /// AI 토큰에만 쓴다. Codex 막대는 회색이고, VoiceOver는 도구 이름도 읽는다.
    var tool: AITool? = nil

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: title).font(.notchBody).frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: value).font(.notchNumber).foregroundStyle(Theme.secondary).fixedSize()
            }
            .lineLimit(1)
            if tool == .codex { Meter(progress: share).tint(AITool.codexColor) } else { Meter(progress: share) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([tool?.name, title].compactMap(\.self).joined(separator: ", "))
        .accessibilityValue(value)
    }
}

/// 하루 합계를 한 주 동안 견준다. 막대를 누르면 그날로 간다.
struct WeekChart: View {
    let module: UsageModule
    let days: [CalendarDay]
    let title: String
    let values: [Double]
    let text: (Double) -> String
    /// 오른쪽 위에 합계 대신 보여 줄 글자.
    var header: String? = nil
    /// `values` 가운데 Codex가 쓴 양. 막대 위쪽에 회색으로 쌓는다.
    var codex: [Double] = []
    /// 포인터를 올린 날. 오른쪽 위에 그날 값을 보여 준다.
    @State private var hovered: CalendarDay?

    var body: some View {
        let longest = max(values.max() ?? 0, 1)
        TitledCard(title: title, symbol: "calendar") {
            let shown = hovered.flatMap(days.firstIndex)
            Text(verbatim: shown.map { "\(UsageText.weekday(days[$0])) \(text(values[$0]))" } ?? header ?? text(values.reduce(0, +)))
                .font(.notchNumber)
                .foregroundStyle(shown == nil ? Theme.secondary : .white)
        } content: {
            HStack(spacing: 4) {
                ForEach(Array(days.enumerated()), id: \.element) { index, day in
                    bar(day, value: values[index], codex: codex.isEmpty ? 0 : codex[index], share: values[index] / longest)
                }
            }
        }
    }

    private func bar(_ day: CalendarDay, value: Double, codex: Double, share: Double) -> some View {
        let isToday = day == module.today
        let opacity = hovered == nil || hovered == day ? 1 : 0.45
        // 색을 구분하지 못해도 도구별 양을 알 수 있게 글자로도 적는다.
        let detail = text(value) + (codex > 0 ? " (Codex \(text(codex)))" : "")
        return Button { module.show(day) } label: {
            VStack(spacing: 5) {
                GeometryReader { geometry in
                    let height: CGFloat = value > 0 ? max(2, geometry.size.height * share) : 0
                    VStack(spacing: 0) {
                        if codex > 0 { Rectangle().fill(AITool.codexColor.opacity(opacity)).frame(height: height * (codex / value)) }
                        Rectangle().fill(.tint.opacity(opacity))
                    }
                    .frame(width: 18, height: height)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.raised).frame(height: 1).offset(y: 1) }
                Text(verbatim: UsageText.weekday(day))
                    .font(.system(size: 10.5, weight: isToday ? .bold : .medium))
                    .foregroundStyle(isToday ? .white : Theme.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(day > module.today)
        .onHover { if $0 { hovered = day } else if hovered == day { hovered = nil } }
        .help("\(UsageText.date(day)) · \(detail)")
        .accessibilityLabel(UsageText.date(day) + (isToday ? L10n.tr(", 오늘") : ""))
        .accessibilityValue(detail)
        .accessibilityHint(L10n.tr("그날 기록 보기"))
    }
}

/// 큰 숫자와 작은 단위.
struct UsageNumber: View {
    let parts: [(number: String, unit: String)]
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            ForEach(parts, id: \.unit) { part in
                Text(verbatim: part.number).font(.hero(size))
                Text(verbatim: part.unit).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(Theme.secondary)
                    .padding(.trailing, 3)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.map { $0.number + $0.unit }.joined(separator: " "))
    }
}

private struct UsageDuration: View {
    let seconds: TimeInterval
    let size: CGFloat
    var body: some View { UsageNumber(parts: UsageText.parts(seconds), size: size) }
}

enum UsageText {
    private static let englishMonths = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let englishWeekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    static func parts(_ seconds: TimeInterval) -> [(number: String, unit: String)] {
        let minutes = Int(seconds / 60)
        if seconds > 0, minutes == 0 {
            return L10n.isEnglish ? [("<1", "m")] : [("1", L10n.tr("분 미만"))]
        }
        if minutes < 60 { return [("\(minutes)", L10n.tr("분", en: "m"))] }
        return [("\(minutes / 60)", L10n.tr("시간"))] + (minutes % 60 == 0 ? [] : [("\(minutes % 60)", L10n.tr("분", en: "m"))])
    }

    static func duration(_ seconds: TimeInterval) -> String {
        parts(seconds).map { $0.number + $0.unit }.joined(separator: " ")
    }

    static func weekday(_ day: CalendarDay) -> String {
        [L10n.tr("일", en: "Su"), L10n.tr("월", en: "Mo"), L10n.tr("화", en: "Tu"), L10n.tr("수", en: "We"), L10n.tr("목", en: "Th"), L10n.tr("금", en: "Fr"), L10n.tr("토", en: "Sa")][day.weekday - 1]
    }
    static func date(_ day: CalendarDay) -> String {
        if L10n.isEnglish {
            return "\(englishWeekdays[day.weekday - 1]), \(englishMonths[day.month - 1]) \(day.day)"
        }
        return L10n.tr("%lld월 %lld일 %@요일", day.month, day.day, weekday(day))
    }

    static func title(_ days: [CalendarDay], today: CalendarDay) -> String {
        let first = days[0], last = days.last!
        let year = first.year == today.year || last.year == today.year ? "" : L10n.tr("%lld년 ", first.year)
        if days.count == 1 {
            let distance = first.days(until: today)
            return (distance == 0 ? L10n.tr("오늘 · ") : distance == 1 ? L10n.tr("어제 · ") : year) + date(first)
        }
        let range: String
        if L10n.isEnglish {
            let firstMonth = englishMonths[first.month - 1]
            let lastMonth = englishMonths[last.month - 1]
            range = first.month == last.month
                ? "\(firstMonth) \(first.day)–\(last.day)"
                : "\(firstMonth) \(first.day) – \(lastMonth) \(last.day)"
        } else {
            range = first.month == last.month
                ? L10n.tr("%lld월 %lld일 – %lld일", first.month, first.day, last.day)
                : L10n.tr("%lld월 %lld일 – %lld월 %lld일", first.month, first.day, last.month, last.day)
        }
        return (days.contains(today) ? L10n.tr("이번 주 · ") : year) + range
    }

    static func fileName(_ days: [CalendarDay]) -> String {
        let names = [days[0], days.last!].map { String(format: "%04d-%02d-%02d", $0.year, $0.month, $0.day) }
        return days.count == 1 ? names[0] : names.joined(separator: "~")
    }
}

/// 홈 화면 카드의 내용. 카드 바탕과 제목은 홈이 그린다.
struct UsageHomeCard: View {
    let module: UsageModule

    var body: some View {
        let summary = module.log.summary([module.today])
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: L10n.tr("오늘 집중")).font(.notchLabel).foregroundStyle(Theme.secondary)
            UsageDuration(seconds: summary.focus, size: 24)
            Spacer(minLength: 4)
            if module.log.problem != nil {
                Label(L10n.tr("저장 문제가 있습니다"), systemImage: "exclamationmark.triangle.fill").font(.notchLabel)
            } else if let top = summary.topApps.first {
                AppRow(app: top.id, seconds: top.seconds, share: top.seconds / summary.appTime)
            } else {
                Text(verbatim: module.isRecording ? L10n.tr("앱 사용 시간을 기록하는 중") : L10n.tr("앱 기록을 멈췄습니다"))
                    .font(.notchLabel).foregroundStyle(Theme.secondary)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
