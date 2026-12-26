import SwiftUI

/// 홈 화면의 카드 안쪽. 제목과 카드 바탕은 홈이 그린다. 높이가 넉넉하면 네트워크도 보여 준다.
struct SystemHomeCard: View {
    let battery: BatteryMonitor
    let resources: ResourceMonitor

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    ring("CPU", resources.rates.cpu, missing: resources.missing)
                    ring(L10n.tr("메모리"), resources.memoryUsage, missing: L10n.tr("읽지 못함"))
                    // 배터리가 없는 Mac에서는 두 칸으로 채운다.
                    if let state = battery.state {
                        ring(battery.isLow ? L10n.tr("부족") : L10n.tr("배터리"), Double(state.level) / 100, missing: "", name: battery.isLow ? L10n.tr("배터리 부족") : L10n.tr("배터리"))
                            .tinted(BatteryView.lowTint, when: battery.isLow)
                    }
                }
                if geometry.size.height >= 170 {
                    Spacer(minLength: 10)
                    VStack(alignment: .leading, spacing: 12) {
                        SpeedRow(title: L10n.tr("받는 속도"), symbol: "arrow.down", bytes: resources.rates.received, missing: resources.missing)
                        SpeedRow(title: L10n.tr("보내는 속도"), symbol: "arrow.up", bytes: resources.rates.sent, missing: resources.missing)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .task(id: resources.interval) { await resources.run() }
    }

    private func ring(_ title: String, _ value: Double?, missing: String, name: String? = nil) -> some View {
        let percent = value.map { Int(($0 * 100).rounded()) }
        return VStack(spacing: 4) {
            Ring(progress: value ?? 0, lineWidth: 5)
                .tinted(.clear, when: value ?? 0 < 0.005)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 70, maxHeight: 70)
                .overlay {
                    GeometryReader { geometry in
                        let side = geometry.size.height
                        // 세 자리는 작은 고리에 단위까지 들어가지 않는다.
                        let unit = Text(verbatim: percent ?? 100 >= 100 ? "" : "%").font(.system(size: side * 0.17, weight: .semibold))
                        Text("\(Text(verbatim: percent.map(String.init) ?? "–"))\(unit.foregroundStyle(Theme.secondary))")
                            .font(.hero(side * 0.3))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(.horizontal, side * 0.2)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            Text(verbatim: title).font(.notchLabel).foregroundStyle(Theme.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name ?? title)
        .accessibilityValue(percent.map { "\($0)%" } ?? missing)
    }
}
