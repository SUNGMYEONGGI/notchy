import SwiftUI

/// Claude Code와 Codex가 쓴 토큰. 기간은 사용 기록 화면과 함께 쓴다.
struct TokenView: View {
    let module: UsageModule

    private struct Request: Equatable {
        var day: CalendarDay
        var isOn: Bool
    }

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
                totals(models.reduce(TokenUse()) { $0 + $1.use }).frame(width: 156)
                if module.period == .week, !models.isEmpty {
                    WeekChart(module: module, days: days, title: L10n.tr("하루 토큰", en: "By day"),
                              values: days.map { Double(tokens.models([$0]).reduce(0) { $0 + $1.use.total }) }, text: { TokenText.count(Int($0)) })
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

    private func totals(_ use: TokenUse) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary).accessibilityHidden(true)
                Text(verbatim: L10n.tr("토큰", en: "Tokens")).font(.system(size: 12.5, weight: .semibold))
            }
            UsageNumber(parts: [TokenText.parts(use.total)], size: 27)
            Spacer(minLength: 6)
            VStack(spacing: 4) {
                row(L10n.tr("입력", en: "Input"), use.input)
                row(L10n.tr("출력", en: "Output"), use.output)
                row(L10n.tr("캐시 읽기", en: "Cache reads"), use.cached)
                    .help(L10n.tr("이미 보낸 내용을 다시 읽은 양이라 합계에 넣지 않습니다", en: "Repeated input read from the cache, not part of the total"))
            }
        }
        .lineLimit(1)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card()
    }

    private func row(_ title: String, _ count: Int) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: title).font(.notchLabel).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
            Text(verbatim: TokenText.count(count)).font(.notchNumber)
        }
        .accessibilityElement(children: .combine)
    }

    private func limits(_ limits: [TokenLimit]) -> some View {
        HStack(spacing: 14) {
            ForEach(limits, id: \.minutes) { limit in
                MeterRow(title: "Codex " + TokenText.window(limit.minutes), value: TokenText.used(limit.used), share: limit.used)
                    .help(L10n.tr("마지막으로 Codex를 쓴 때의 값, %@에 다시 채워짐", en: "As of your last Codex use, resets %@", TokenText.time(limit.resetsAt)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .card()
    }

    @ViewBuilder
    private func list(_ models: [(model: TokenModel, use: TokenUse)]) -> some View {
        if let most = models.first {
            TitledCard(L10n.tr("모델별", en: "By model"), symbol: "cpu") {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(models, id: \.model) { item in
                            MeterRow(title: item.model.name, value: TokenText.count(item.use.total), share: Double(item.use.total) / Double(max(most.use.total, 1)))
                                .help(item.model.tool.name)
                        }
                    }
                }
                .scrollIndicators(.never)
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

    static func used(_ share: Double) -> String { L10n.tr("%lld%% 사용", en: "%lld%% used", Int((share * 100).rounded())) }

    /// 한도가 다시 채워지는 간격.
    static func window(_ minutes: Int) -> String {
        if minutes == 10_080 { return L10n.tr("주간 한도", en: "weekly limit") }
        return minutes % 60 == 0 ? L10n.tr("%lld시간 한도", en: "%lld-hour limit", minutes / 60) : L10n.tr("%lld분 한도", en: "%lld-minute limit", minutes)
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: L10n.isEnglish ? "en_US" : "ko_KR")))
    }
}
