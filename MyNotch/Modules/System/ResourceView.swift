import SwiftUI

extension ResourceMonitor {
    /// 첫 측정을 마치기 전에 값이 없는 것은 오류가 아니다.
    var missing: String { hasRates ? L10n.tr("읽지 못함") : L10n.tr("측정 중") }
    var memoryUsage: Double? { usedMemory.map { Double($0) / Double(ProcessInfo.processInfo.physicalMemory) } }
}

struct ResourceView: View {
    let resources: ResourceMonitor

    private static let totalMemory = ProcessInfo.processInfo.physicalMemory

    var body: some View {
        HStack(spacing: 10) {
            gauge(
                "CPU", symbol: "cpu", progress: resources.rates.cpu, history: resources.history.compactMap(\.rates.cpu),
                value: resources.rates.cpu.map { (String(Int(($0 * 100).rounded())), "%") }, missing: resources.missing)
            gauge(
                L10n.tr("메모리"), detail: " / \(Self.memory(Self.totalMemory, digits: 0))GB", symbol: "memorychip",
                progress: resources.memoryUsage,
                history: resources.history.compactMap(\.usedMemory).map { Double($0) / Double(Self.totalMemory) },
                value: resources.usedMemory.map { (Self.memory($0, digits: 1), "GB") }, missing: L10n.tr("읽지 못함"))
                .help(L10n.tr("앱 메모리, 와이어드, 압축된 메모리를 더한 값입니다. 파일 캐시는 뺐습니다"))
            VStack(alignment: .leading, spacing: 0) {
                SpeedRow(title: L10n.tr("받는 속도"), symbol: "arrow.down", bytes: resources.rates.received, missing: resources.missing)
                Sparkline(values: traffic, capacity: ResourceMonitor.historyLength).frame(maxHeight: 40).padding(.vertical, 6)
                    .frame(maxHeight: .infinity)
                SpeedRow(title: L10n.tr("보내는 속도"), symbol: "arrow.up", bytes: resources.rates.sent, missing: resources.missing)
            }
            .tile()
        }
        // 화면이 사라지면 취소되고, 간격을 바꾸면 다시 시작한다.
        .task(id: resources.interval) { await resources.run() }
    }

    /// 주고받은 양을 더해, 보이는 구간에서 가장 빨랐던 때를 꼭대기로 그린다.
    private var traffic: [Double] {
        let totals = resources.history.map { ($0.rates.received ?? 0) + ($0.rates.sent ?? 0) }
        // 거의 쓰지 않을 때의 잔 신호가 큰 봉우리로 보이지 않게 한다.
        let peak = max(totals.max() ?? 0, 100_000)
        return totals.map { $0 / peak }
    }

    private func gauge(
        _ title: String, detail: String = "", symbol: String, progress: Double?, history: [Double],
        value: (number: String, unit: String)?, missing: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Ring(progress: progress ?? 0, lineWidth: 5)
                    .overlay {
                        Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.secondary)
                    }
                    .aspectRatio(1, contentMode: .fit)
                    // 둥근 선 끝 때문에 0일 때도 점이 남지 않게 한다.
                    .tinted(.clear, when: progress ?? 0 < 0.005)
                Sparkline(values: history, capacity: ResourceMonitor.historyLength).padding(.vertical, 4)
            }
            .frame(minHeight: 34, maxHeight: 44)
            Spacer(minLength: 4)
            ResourceNumber(value: value, missing: missing, size: 24)
            Text(verbatim: title + (value == nil ? "" : detail)).font(.notchLabel).foregroundStyle(Theme.secondary)
        }
        .tile()
    }

    private static func memory(_ bytes: UInt64, digits: Int) -> String {
        (Double(bytes) / 1_073_741_824).formatted(.number.precision(.fractionLength(digits)))
    }
}

/// 큰 숫자와 작은 단위. 값이 없으면 그 이유를 적는다.
private struct ResourceNumber: View {
    let value: (number: String, unit: String)?
    let missing: String
    let size: CGFloat

    var body: some View {
        if let value {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(verbatim: value.number).font(.hero(size))
                Text(verbatim: value.unit).font(.system(size: max(size * 0.45, 10.5), weight: .semibold)).foregroundStyle(Theme.secondary)
            }
        } else {
            Text(verbatim: missing).font(.system(size: 14, weight: .semibold)).padding(.bottom, 2)
        }
    }
}

struct SpeedRow: View {
    let title: String
    let symbol: String
    let bytes: Double?
    let missing: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26)
                .background(Theme.raised, in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                ResourceNumber(value: bytes.map(Self.format), missing: missing, size: 17)
                Text(verbatim: title).font(.notchLabel).foregroundStyle(Theme.secondary)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    static func format(_ bytes: Double) -> (number: String, unit: String) {
        var value = bytes / 1000, units = ["KB/s", "MB/s", "GB/s"]
        // 반올림해서 1000이 되는 값은 다음 단위로 넘긴다.
        while value >= 999.5, units.count > 1 {
            value /= 1000
            units.removeFirst()
        }
        let digits = units[0] == "KB/s" || value >= 99.95 ? 0 : 1
        return (value.formatted(.number.precision(.fractionLength(digits)).grouping(.never)), units[0])
    }
}

private extension View {
    func tile() -> some View {
        lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .card()
            .accessibilityElement(children: .combine)
    }
}

struct ResourceSettings: View {
    @Bindable var resources: ResourceMonitor

    var body: some View {
        Picker(L10n.tr("CPU, 메모리, 네트워크 측정 간격"), selection: $resources.interval) {
            ForEach(ResourceMonitor.intervals, id: \.self) { Text(L10n.tr("%lld초", $0)).tag($0) }
        }
    }
}
