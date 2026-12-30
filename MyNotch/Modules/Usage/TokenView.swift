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
    /// 한도는 지금 남은 양이라 오늘 화면에만 보인다.
    private var showsLimits: Bool { module.readsTokens && days == [module.today] }

    var body: some View {
        content.task(id: Request(day: days[0], isOn: module.readsLimits && showsLimits)) {
            while !Task.isCancelled, module.readsLimits, showsLimits {
                await module.loadLimits()
                try? await Task.sleep(for: .seconds(UsageModule.tokenInterval), tolerance: .seconds(5))
            }
        }
        .task(id: Request(day: days[0], isOn: module.readsTokens)) {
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
                title: L10n.tr("AI 사용량을 볼까요?", en: "Show AI usage?"),
                detail: L10n.tr("설치된 Claude Code와 Codex가 인터넷으로 계정의 남은 한도를 알아보고,\n토큰은 이 Mac에 남은 기록에서 수만 셉니다", en: "The installed Claude Code and Codex look up your account limits online,\nand tokens are counted in the files they keep on this Mac")
            ) {
                Button(L10n.tr("보기 시작", en: "Turn On")) { (module.readsTokens, module.readsLimits) = (true, true) }
            }
            .card()
        } else if let tokens = module.tokens, let since = tokens.since, since <= days[0] {
            let models = tokens.models(days)
            if showsLimits, module.readsLimits, !module.hasTriedLimits || !module.accounts.isEmpty {
                VStack(spacing: 10) {
                    LimitCards(module: module).fixedSize(horizontal: false, vertical: true)
                    local(models)
                }
            } else {
                VStack(spacing: 10) {
                    if showsLimits { if module.readsLimits { notInstalled } else { offer } }
                    details(models, tokens)
                }
            }
        } else {
            ModuleMessage(title: L10n.tr("AI 기록을 읽고 있습니다", en: "Reading AI usage"), detail: nil) {}.card()
        }
    }

    /// 토큰만 보던 사람에게 한도도 볼지 묻는다.
    private var offer: some View {
        HStack(spacing: 8) {
            Text(verbatim: L10n.tr("Claude와 Codex 계정의 남은 한도도 볼 수 있습니다", en: "You can also see what is left on your Claude and Codex accounts"))
                .font(.notchBody).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Button(L10n.tr("한도 보기", en: "Show Limits")) { module.readsLimits = true }
                .help(L10n.tr("설치된 Claude Code와 Codex를 잠깐 실행해 물어봅니다", en: "Briefly runs the installed Claude Code and Codex to ask"))
        }
        .padding(.leading, 12)
        .padding(6)
        .card()
    }

    private var notInstalled: some View {
        Text(verbatim: L10n.tr("이 Mac에서 claude나 codex 명령을 찾지 못해 남은 한도를 볼 수 없습니다", en: "Limits need the claude or codex command, which was not found on this Mac"))
            .font(.notchBody).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .card()
    }

    private func details(_ models: Models, _ tokens: TokenSummary) -> some View {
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
            list(models)
        }
    }

    /// 한도 아래에 두는, 이 Mac에서 쓴 토큰. 한도와 섞여 보이지 않게 어디서 쓴 양인지 적는다.
    @ViewBuilder
    private func local(_ models: Models) -> some View {
        if let most = models.first {
            let use = models.reduce(TokenUse()) { $0 + $1.use }
            TitledCard(title: L10n.tr("이 Mac에서 쓴 토큰", en: "Tokens used on this Mac"), symbol: "laptopcomputer") {
                Text(verbatim: TokenText.count(use.total)).font(.notchNumber)
                    .help(L10n.tr("입력 %@, 출력 %@, 캐시 읽기 %@", en: "Input %@, output %@, cache reads %@",
                                  TokenText.count(use.input), TokenText.count(use.output), TokenText.count(use.cached)))
            } content: {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20), count: 2), spacing: 9) {
                        ForEach(models, id: \.model) { row($0, most: most.use.total) }
                    }
                }
                .scrollIndicators(.never)
                .fadesCutEdges()
            }
        } else {
            list(models)
        }
    }

    private func row(_ item: Models.Element, most: Int) -> some View {
        MeterRow(title: TokenText.model(item.model.name), value: TokenText.count(item.use.total),
                 share: Double(item.use.total) / Double(max(most, 1)), tool: item.model.tool)
            .help("\(item.model.tool.name), \(item.model.name)")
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

    @ViewBuilder
    private func list(_ models: Models) -> some View {
        if let most = models.first {
            TitledCard(L10n.tr("모델별", en: "By model"), symbol: "cpu") {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(models, id: \.model) { row($0, most: most.use.total) }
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
    /// 한도는 Claude Code만이 아니라 웹과 앱에서도 함께 쓴다.
    var accountName: String { self == .claude ? "Claude" : name }
}

/// 도구마다 카드 하나에 계정의 남은 한도를 보여 준다.
private struct LimitCards: View {
    let module: UsageModule

    var body: some View {
        HStack(spacing: 10) {
            // 처음 읽는 동안에도 자리를 잡아 두어 아래 목록이 움직이지 않게 한다.
            ForEach(AITool.allCases.filter { !module.hasTriedLimits || module.accounts[$0] != nil }, id: \.self) { card($0) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ tool: AITool) -> some View {
        let account = module.accounts[tool], limits = module.limits(tool)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(tool == .codex ? AnyShapeStyle(AITool.codexColor) : AnyShapeStyle(.tint)).frame(width: 6, height: 6)
                Text(verbatim: tool.accountName).font(.system(size: 12.5, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let readAt = account?.readAt, !limits.isEmpty {
                    if account?.isFailed == true { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Theme.secondary) }
                    Text(verbatim: L10n.tr("%@ 기준", en: "as of %@", TokenText.moment(readAt, today: module.today, in: module.log.timeZone()))).font(.notchLabel).foregroundStyle(Theme.secondary)
                }
            }
            if limits.isEmpty {
                message(account)
            } else {
                HStack(spacing: 14) {
                    ForEach(Array(limits.prefix(3).enumerated()), id: \.offset) { _, limit in
                        LimitGauge(limit: limit, tool: tool, reset: limit.resetsAt.map { TokenText.reset($0, today: module.today, in: module.log.timeZone()) })
                    }
                }
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
        .help(account?.isFailed == true ? L10n.tr("터미널에서 %@에 로그인되어 있고 최신 버전인지 확인하세요", en: "Check in Terminal that %@ is signed in and up to date", tool.name)
              : L10n.tr("다른 기기에서 쓴 양까지 더한 계정의 한도", en: "Limits for your whole account, including other devices"))
    }

    private func message(_ account: UsageModule.Account?) -> some View {
        Text(verbatim: account?.isFailed == true ? L10n.tr("한도를 읽지 못했습니다", en: "Could not read the limits") : L10n.tr("한도를 읽고 있습니다", en: "Reading the limits"))
            .font(.notchBody).foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
    }
}

/// 남은 한도 하나. 막대는 배터리처럼 남은 만큼 차 있고, 20%부터는 경고로 표시한다.
private struct LimitGauge: View {
    let limit: AccountLimit
    let tool: AITool
    let reset: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: "\(limit.percentLeft)%").font(.hero(20))
                Text(verbatim: L10n.tr("남음", en: "left")).font(.notchLabel).foregroundStyle(Theme.secondary)
                if limit.isLow { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.red) }
            }
            // 주황은 Claude 막대로 보일 수 있어 빨강을 쓴다.
            let meter = Meter(progress: Double(limit.percentLeft) / 100)
            // `.tint(.tint)`은 자기 자신을 끝없이 불러 앱이 죽으므로 모듈 색은 그대로 물려받는다.
            if limit.isLow { meter.tint(.red) } else if tool == .codex { meter.tint(AITool.codexColor) } else { meter }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Text(verbatim: name)
                    Spacer(minLength: 0)
                    if let reset { Text(verbatim: reset).foregroundStyle(Theme.secondary) }
                }
                Text(verbatim: name)
            }
            .font(.notchLabel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // 한도가 셋이면 좁아서 초기화 시각이 빠지므로 여기서 볼 수 있게 한다.
        .help([name, reset].compactMap(\.self).joined(separator: ", "))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([tool.accountName, limit.model, TokenText.window(limit.minutes)].compactMap(\.self).joined(separator: " "))
        .accessibilityValue([L10n.tr("%lld%% 남음", en: "%lld%% left", limit.percentLeft), reset, limit.isLow ? L10n.tr("한도에 가까움", en: "close to the limit") : nil]
            .compactMap(\.self).joined(separator: ", "))
    }

    private var name: String { [limit.model, TokenText.shortWindow(limit.minutes)].compactMap(\.self).joined(separator: " ") }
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

    /// 한도가 다시 채워지는 때.
    static func reset(_ date: Date, today: CalendarDay, in zone: TimeZone) -> String {
        L10n.tr("%@ 초기화", en: "resets %@", moment(date, today: today, in: zone))
    }

    /// 오늘이면 시각만, 다른 날이면 날짜만 적는다.
    static func moment(_ date: Date, today: CalendarDay, in zone: TimeZone) -> String {
        let day = CalendarDay(date, in: zone)
        // 며칠 안의 날짜라 해가 바뀌어도 연도는 적지 않는다.
        guard day == today else { return day.dateText(relativeTo: day) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return String(format: "%02lld:%02lld", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }
}
