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
            HStack(spacing: 10) {
                totals(summary).frame(width: 156)
                if module.period == .week, !summary.apps.isEmpty { WeekChart(module: module, days: days).frame(minWidth: 180, maxWidth: 230) }
                apps(summary)
            }
        }
        .onChange(of: days) { confirmsDelete = false }
    }

    // MARK: 위쪽 막대

    private func toolbar(_ summary: ActivityLog.Summary) -> some View {
        let isEmpty = summary.focus == 0 && summary.tasks == 0 && summary.apps.isEmpty
        return HStack(spacing: 6) {
            Segments(label: "기간", options: [(.day, "일간"), (.week, "주간")], selection: $module.period)
            Spacer(minLength: 0)
            icon("이전", "chevron.left", quiet: true) { module.go(-1) }.disabled(!module.canGoBack)
            Text(verbatim: UsageText.title(days, today: module.today))
                .font(.system(size: 12.5, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            icon("다음", "chevron.right", quiet: true) { module.go(1) }.disabled(!module.canGoForward)
            Spacer(minLength: 0)
            if module.isRecording || module.log.hasApps {
                icon(module.isRecording ? "앱 기록 일시 중지" : "앱 기록 다시 시작", module.isRecording ? "pause.fill" : "play.fill",
                     prominent: !module.isRecording) { module.isRecording.toggle() }
            }
            icon("CSV로 내보내기", "square.and.arrow.up") { export() }.disabled(isEmpty)
            icon(module.period == .day ? "이날 기록 지우기" : "기록은 일간 화면에서 하루씩 지울 수 있습니다", "trash") { confirmsDelete = true }
                .disabled(isEmpty || module.period == .week)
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
            Text(verbatim: "\(UsageText.date(days[0])) 기록을 모두 지울까요? 되돌릴 수 없습니다").font(.notchBody)
            Spacer(minLength: 0)
            Button("취소") { confirmsDelete = false }.buttonStyle(PillButtonStyle())
            Button("지우기") {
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
            Button("확인", action: module.log.dismissProblem).buttonStyle(PillButtonStyle())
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
        panel.nameFieldStringValue = "사용 기록 \(UsageText.fileName(days)).csv"
        NSApp.activate()
        panel.begin { [module] response in
            guard response == .OK, let url = panel.url else { return }
            Task { await module.export(days, to: url) }
        }
    }

    // MARK: 합계

    private func totals(_ summary: ActivityLog.Summary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            total("집중 시간", symbol: "timer") { UsageDuration(seconds: summary.focus, size: 27) }
            Spacer(minLength: 6)
            total("완료한 할 일", symbol: "checkmark.circle") { UsageNumber(parts: [("\(summary.tasks)", "개")], size: 27) }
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
            TitledCard(title: "앱 사용", symbol: "macwindow") {
                // 주간에는 막대그래프 위에 합계가 있다.
                Text(verbatim: module.period == .day ? UsageText.duration(summary.appTime) : "\(apps.count)개")
                    .font(.notchNumber)
                    .foregroundStyle(Theme.secondary)
            } content: {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(apps, id: \.id) { AppRow(app: $0.id, seconds: $0.seconds, share: $0.seconds / longest) }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }

    @ViewBuilder
    private var emptyApps: some View {
        if !days.contains(module.today) {
            ModuleMessage(title: "앱 사용 기록이 없습니다", detail: "이 기간에는 앱 사용 시간을 기록하지 않았습니다")
        } else if module.isRecording {
            ModuleMessage(title: "앱 사용 시간을 기록하고 있습니다", detail: "앱을 쓰면 여기에 쌓입니다")
        } else if module.log.hasApps {
            ModuleMessage(title: "앱 기록을 멈췄습니다", detail: "지금 쓰는 앱은 기록하지 않습니다") {
                Button("기록 다시 시작") { module.isRecording = true }
            }
        } else {
            ModuleMessage(
                title: "앱별 사용 시간을 기록할까요?",
                detail: "앱 식별자와 시간만 이 Mac에 저장합니다\n창 제목, 화면 내용, 입력한 글자는 읽지 않습니다"
            ) {
                Button("기록 시작") { module.isRecording = true }
            }
        }
    }
}

/// 앱 이름, 시간, 가장 오래 쓴 앱과 견준 막대. 홈 카드도 함께 쓴다.
struct AppRow: View {
    let app: String
    let seconds: TimeInterval
    let share: Double

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: AppName.of(app)).font(.notchBody).frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: UsageText.duration(seconds)).font(.notchNumber).foregroundStyle(Theme.secondary).fixedSize()
            }
            .lineLimit(1)
            Meter(progress: share)
        }
        .help(app)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppName.of(app))
        .accessibilityValue(UsageText.duration(seconds))
    }
}

/// 하루 앱 사용 시간을 한 주 동안 견준다. 막대를 누르면 그날로 간다.
private struct WeekChart: View {
    let module: UsageModule
    let days: [CalendarDay]

    var body: some View {
        let times = days.map { module.log.summary([$0]).appTime }
        let longest = max(times.max() ?? 0, 1)
        TitledCard(title: "하루 사용", symbol: "calendar") {
            Text(verbatim: UsageText.duration(times.reduce(0, +))).font(.notchNumber).foregroundStyle(Theme.secondary)
        } content: {
            HStack(spacing: 4) {
                ForEach(Array(zip(days, times)), id: \.0) { day, time in
                    bar(day, time: time, share: time / longest)
                }
            }
        }
    }

    private func bar(_ day: CalendarDay, time: TimeInterval, share: Double) -> some View {
        let isToday = day == module.today
        return Button { module.show(day) } label: {
            VStack(spacing: 5) {
                GeometryReader { geometry in
                    UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous)
                        .fill(.tint)
                        .frame(width: 14, height: time > 0 ? max(2, geometry.size.height * share) : 0)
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
        .help("\(UsageText.date(day)) · \(UsageText.duration(time))")
        .accessibilityLabel(UsageText.date(day) + (isToday ? ", 오늘" : ""))
        .accessibilityValue(UsageText.duration(time))
        .accessibilityHint("그날 기록 보기")
    }
}

/// 큰 숫자와 작은 단위.
private struct UsageNumber: View {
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
    static func parts(_ seconds: TimeInterval) -> [(number: String, unit: String)] {
        let minutes = Int(seconds / 60)
        if seconds > 0, minutes == 0 { return [("1", "분 미만")] }
        if minutes < 60 { return [("\(minutes)", "분")] }
        return [("\(minutes / 60)", "시간")] + (minutes % 60 == 0 ? [] : [("\(minutes % 60)", "분")])
    }

    static func duration(_ seconds: TimeInterval) -> String {
        parts(seconds).map { $0.number + $0.unit }.joined(separator: " ")
    }

    static func weekday(_ day: CalendarDay) -> String { ["일", "월", "화", "수", "목", "금", "토"][day.weekday - 1] }
    static func date(_ day: CalendarDay) -> String { "\(day.month)월 \(day.day)일 \(weekday(day))요일" }

    static func title(_ days: [CalendarDay], today: CalendarDay) -> String {
        let first = days[0], last = days.last!
        let year = first.year == today.year || last.year == today.year ? "" : "\(first.year)년 "
        if days.count == 1 {
            let distance = first.days(until: today)
            return (distance == 0 ? "오늘 · " : distance == 1 ? "어제 · " : year) + date(first)
        }
        let range = "\(first.month)월 \(first.day)일 – " + (first.month == last.month ? "" : "\(last.month)월 ") + "\(last.day)일"
        return (days.contains(today) ? "이번 주 · " : year) + range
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
            Text(verbatim: "오늘 집중").font(.notchLabel).foregroundStyle(Theme.secondary)
            UsageDuration(seconds: summary.focus, size: 24)
            Spacer(minLength: 4)
            if module.log.problem != nil {
                Label("저장 문제가 있습니다", systemImage: "exclamationmark.triangle.fill").font(.notchLabel)
            } else if let top = summary.topApps.first {
                AppRow(app: top.id, seconds: top.seconds, share: top.seconds / summary.appTime)
            } else {
                Text(verbatim: module.isRecording ? "앱 사용 시간을 기록하는 중" : "앱 기록을 멈췄습니다")
                    .font(.notchLabel).foregroundStyle(Theme.secondary)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
