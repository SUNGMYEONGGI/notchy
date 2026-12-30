import SwiftUI

/// Claude Code와 Codex가 쓴 토큰. 기간은 사용 기록 화면과 함께 쓴다.
struct TokenView: View {
    let module: UsageModule

    private struct Request: Equatable {
        var day: CalendarDay
        var isOn: Bool
    }

    private typealias Models = [(model: TokenModel, use: TokenUse)]

    private var days: [CalendarDay] { module.shownDays }

    var body: some View {
        content.task(id: Request(day: days[0], isOn: module.readsTokens)) {
            while !Task.isCancelled, module.readsTokens {
                await module.loadTokens()
                try? await Task.sleep(for: .seconds(UsageModule.tokenInterval), tolerance: .seconds(5))
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !module.readsTokens {
            ModuleMessage(
                title: L10n.tr("AI 토큰 사용량을 볼까요?", en: "Show AI token usage?"),
                detail: L10n.tr("Claude Code와 Codex가 이 Mac에 남긴 기록에서 토큰 수만 셉니다\n대화 내용은 저장하거나 보내지 않습니다", en: "Counts tokens in the files Claude Code and Codex keep on this Mac\nYour conversations are never stored or sent")
            ) {
                Button(L10n.tr("보기 시작", en: "Turn On")) { module.readsTokens = true }
            }
            .card()
        } else if let tokens = module.tokens, let since = tokens.since, since <= days[0] {
            let models = tokens.models(days)
            // 한도는 지금 남은 양이라 오늘 화면에만 보인다.
            let limits = days == [module.today] ? module.tokenLimits : []
            HStack(spacing: 10) {
                totals(models).frame(width: 156)
                if module.period == .week, !models.isEmpty {
                    let daily = days.map { tokens.models([$0]) }
                    // 합계는 왼쪽 카드에 크게 있어 여기에는 하루 평균을 보여 준다.
                    let average = TokenText.average(total(models), days, today: module.today)
                    WeekChart(module: module, days: days, title: L10n.tr("하루 토큰", en: "By day"),
                              values: daily.map { Double(total($0)) }, text: { TokenText.count(Int($0)) },
                              header: L10n.tr("평균 %@", en: "avg %@", TokenText.count(average)), codex: daily.map { Double(total($0, .codex)) })
                        .frame(minWidth: 180, maxWidth: 230)
                }
                VStack(spacing: 10) {
                    if !limits.isEmpty { self.limits(limits) }
                    list(models)
                }
            }
        } else {
            ModuleMessage(title: L10n.tr("AI 기록을 읽고 있습니다", en: "Reading AI usage"), detail: nil) {}.card()
        }
    }

    /// `tool`이 없으면 두 도구를 더한다.
    private func total(_ models: Models, _ tool: AITool? = nil) -> Int {
        models.reduce(0) { tool == nil || $1.model.tool == tool ? $0 + $1.use.total : $0 }
    }

    private func totals(_ models: Models) -> some View {
        let usesBoth = AITool.allCases.allSatisfy { total(models, $0) > 0 }
        // 높이가 모자라면 도구별 합계를 뺀다.
        return ViewThatFits(in: .vertical) {
            totals(models, tools: usesBoth ? AITool.allCases : [])
            totals(models, tools: [])
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card()
    }

    private func totals(_ models: Models, tools: [AITool]) -> some View {
        let use = models.reduce(TokenUse()) { $0 + $1.use }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary).accessibilityHidden(true)
                Text(verbatim: L10n.tr("토큰", en: "Tokens")).font(.system(size: 12.5, weight: .semibold))
            }
            UsageNumber(parts: [TokenText.parts(use.total)], size: 27)
            if !tools.isEmpty {
                VStack(spacing: 4) {
                    ForEach(tools, id: \.self) { row($0.name, total(models, $0), dot: $0 == .codex ? AnyShapeStyle(AITool.codexColor) : AnyShapeStyle(.tint)) }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 6)
            VStack(spacing: 4) {
                row(L10n.tr("입력", en: "Input"), use.input)
                row(L10n.tr("출력", en: "Output"), use.output)
                row(L10n.tr("캐시 읽기", en: "Cache reads"), use.cached)
                    .help(L10n.tr("이미 보낸 내용을 다시 읽은 양이라 합계에 넣지 않습니다", en: "Repeated input read from the cache, not part of the total"))
            }
        }
        .lineLimit(1)
    }

    private func row(_ title: String, _ count: Int, dot: AnyShapeStyle? = nil) -> some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(verbatim: title).font(.notchLabel).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
            Text(verbatim: TokenText.count(count)).font(.notchNumber)
        }
        .accessibilityElement(children: .combine)
    }

    private func limits(_ limits: [TokenLimit]) -> some View {
        HStack(spacing: 14) {
            ForEach(limits, id: \.minutes) { limit in
                LimitRow(limit: limit, reset: TokenText.reset(limit.resetsAt, today: module.today, in: module.log.timeZone()))
                    .help(L10n.tr("마지막으로 Codex를 쓴 때의 값, %@에 다시 채워짐", en: "As of your last Codex use, resets %@", TokenText.time(limit.resetsAt)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .card()
    }

    @ViewBuilder
    private func list(_ models: Models) -> some View {
        if let most = models.first {
            TitledCard(L10n.tr("모델별", en: "By model"), symbol: "cpu") {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(models, id: \.model) { item in
                            MeterRow(title: TokenText.model(item.model.name), value: TokenText.count(item.use.total),
                                     share: Double(item.use.total) / Double(max(most.use.total, 1)), tool: item.model.tool)
                                .help("\(item.model.tool.name), \(item.model.name)")
                        }
                    }
                }
                .scrollIndicators(.never)
                .fadesCutEdges()
            }
        } else {
            ModuleMessage(
                title: L10n.tr("AI 사용 기록이 없습니다", en: "No AI usage"),
                detail: L10n.tr("이 기간에 이 Mac에서 쓴 Claude Code와 Codex 기록이 없습니다", en: "Claude Code and Codex left no records on this Mac for this period")
            ) {}
            .padding(.horizontal, 12)
            .card()
        }
    }
}

extension AITool {
    /// 모듈 색은 하나뿐이라 Claude Code가 그 색을 쓰고 Codex는 회색으로 구분한다. 강조 색을 흰색으로 골라도 구분되는 밝기다.
    static let codexColor = Color.white.opacity(0.5)
}

/// Codex 한도 하나. 80%부터는 경고로 표시한다.
private struct LimitRow: View {
    let limit: TokenLimit
    let reset: String

    var body: some View {
        VStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                line("\(limit.percent)%", reset: reset)
                line(TokenText.used(limit.percent), reset: nil)
            }
            // 주황은 Claude Code 막대로 보일 수 있어 빨강을 쓴다.
            Meter(progress: limit.used).tint(limit.isHigh ? .red : AITool.codexColor)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Codex " + TokenText.window(limit.minutes))
        .accessibilityValue([TokenText.used(limit.percent), reset, limit.isHigh ? L10n.tr("한도에 가까움", en: "close to the limit") : nil].compactMap(\.self).joined(separator: ", "))
    }

    private func line(_ value: String, reset: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: "Codex " + TokenText.shortWindow(limit.minutes)).font(.notchBody).frame(maxWidth: .infinity, alignment: .leading)
            if let reset { Text(verbatim: reset).font(.notchLabel).foregroundStyle(Theme.secondary) }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if limit.isHigh { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.red) }
                Text(verbatim: value).font(.notchNumber).foregroundStyle(Theme.secondary).fixedSize()
            }
        }
        .lineLimit(1)
    }
}

enum TokenText {
    static func parts(_ count: Int) -> (number: String, unit: String) {
        let units: [(Int, String)] = L10n.isEnglish
            ? [(1_000_000_000, "B"), (1_000_000, "M"), (1000, "K")]
            : [(100_000_000, "억"), (10_000, "만")]
        guard let (size, unit) = units.first(where: { count >= $0.0 }) else { return (count.formatted(.number.grouping(.never)), "") }
        // 반올림하면 9,999만이 10,000만처럼 보일 수 있어 버린다.
        let tenths = count / (size / 10)
        return (tenths >= 1000 || tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)", unit)
    }

    static func count(_ count: Int) -> String {
        let parts = parts(count)
        return parts.number + parts.unit
    }

    /// 하루 평균. 아직 오지 않은 날은 세지 않는다.
    static func average(_ total: Int, _ days: [CalendarDay], today: CalendarDay) -> Int {
        total / max(days.filter { $0 <= today }.count, 1)
    }

    /// 읽기 쉬운 모델 이름. 아는 모양이 아니면 그대로 둔다.
    static func model(_ name: String) -> String {
        if let match = name.wholeMatch(of: /claude-([a-z]+)-(\d{1,2})(?:-(\d{1,2}))?(?:-\d{8})?/) {
            return "\(match.1.capitalized) \(match.2)" + (match.3.map { ".\($0)" } ?? "")
        }
        // 예전 모델은 버전을 이름보다 먼저 적는다.
        if let match = name.wholeMatch(of: /claude-(\d{1,2})(?:-(\d{1,2}))?-([a-z]+)(?:-\d{8})?/) {
            return "\(match.3.capitalized) \(match.1)" + (match.2.map { ".\($0)" } ?? "")
        }
        if let match = name.wholeMatch(of: /gpt-(\d+(?:\.\d+)?)((?:-[a-z]+)*)/) {
            return "GPT-\(match.1)" + match.2.split(separator: "-").map { " \($0.capitalized)" }.joined()
        }
        return name
    }

    static func used(_ percent: Int) -> String { L10n.tr("%lld%% 사용", en: "%lld%% used", percent) }

    /// 한도가 다시 채워지는 간격.
    static func window(_ minutes: Int) -> String {
        if minutes == 10_080 { return L10n.tr("주간 한도", en: "weekly limit") }
        return minutes % 60 == 0 ? L10n.tr("%lld시간 한도", en: "%lld-hour limit", minutes / 60) : L10n.tr("%lld분 한도", en: "%lld-minute limit", minutes)
    }

    /// 좁은 카드에 쓰는 짧은 간격.
    static func shortWindow(_ minutes: Int) -> String {
        if minutes == 10_080 { return L10n.tr("주간", en: "weekly") }
        return minutes % 60 == 0 ? L10n.tr("%lld시간", en: "%lldh", minutes / 60) : L10n.tr("%lld분", en: "%lldm", minutes)
    }

    /// 한도가 다시 채워지는 때. 오늘이면 시각만, 다른 날이면 날짜만 적는다.
    static func reset(_ date: Date, today: CalendarDay, in zone: TimeZone) -> String {
        let day = CalendarDay(date, in: zone)
        // 며칠 안의 날짜라 해가 바뀌어도 연도는 적지 않는다.
        var text = day.dateText(relativeTo: day)
        if day == today {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            text = String(format: "%02lld:%02lld", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
        }
        return L10n.tr("%@ 초기화", en: "resets %@", text)
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: L10n.isEnglish ? "en_US" : "ko_KR")))
    }
}
