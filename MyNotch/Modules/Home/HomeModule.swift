import SwiftUI

/// 켜진 모듈의 요약 카드를 한 화면에 모은다. 내용은 각 모듈이 그리고 여기서는 배치만 한다.
final class HomeModule: NotchModule {
    let id = "home"
    var title: String { L10n.tr("홈") }
    let symbol = "house.fill"
    var expandedView: AnyView { AnyView(HomeView()) }
    func start() {}
    func stop() {}

    /// 모듈 순서대로 왼쪽 칸부터 채운다. 칸은 최대 3개, 카드는 최대 5개다.
    static func columns(_ modules: [any NotchModule]) -> [[any NotchModule]] {
        let cards = modules.filter { $0.homeCard != nil }.prefix(5)
        let heights = switch cards.count {
        case 4: [1, 1, 2]
        case 5: [1, 2, 2]
        default: Array(repeating: 1, count: cards.count)
        }
        var rest = cards[...]
        return heights.map { count in
            defer { rest = rest.dropFirst(count) }
            return Array(rest.prefix(count))
        }
    }
}

private struct HomeView: View {
    @Environment(NotchController.self) private var notch

    var body: some View {
        let columns = HomeModule.columns(notch.registry.enabled)
        if columns.isEmpty {
            ModuleMessage(
                symbol: "house.fill", title: L10n.tr("홈에 보여 줄 모듈이 없습니다"),
                detail: L10n.tr("설정 > 모듈에서 음악, 타이머, 일정, 할 일, 시스템, 사용 기록, 생활 중 하나를 켜 주세요"))
        } else {
            HStack(spacing: 10) {
                ForEach(columns, id: \.first!.id) { column in
                    VStack(spacing: 10) {
                        ForEach(column, id: \.id) { card($0) }
                    }
                }
            }
            .onAppear { columns.joined().forEach { $0.willShowHomeCard() } }
        }
    }

    private func card(_ module: any NotchModule) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button { notch.select(module.id) } label: {
                HStack(spacing: 6) {
                    Image(systemName: module.symbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                    Text(verbatim: module.title).font(.system(size: 12.5, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                }
                .lineLimit(1)
                .frame(height: 20)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("%@ 열기", module.title))
            module.homeCard
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        }
        .padding(10)
        .card()
        .tint(notch.settings.accent.color(for: module.id))
        .accessibilityElement(children: .contain)
    }
}
