import SwiftUI

struct ResourceView: View {
    let resources: ResourceMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                item("CPU", rate(resources.rates.cpu) { $0.formatted(.percent.precision(.fractionLength(0))) })
                item("사용 중 메모리", resources.usedMemory.map(memory) ?? "읽지 못함",
                     detail: "/ \(memory(ProcessInfo.processInfo.physicalMemory))")
                item("받는 속도", rate(resources.rates.received, speed))
                item("보내는 속도", rate(resources.rates.sent, speed))
            }
            Text("메모리는 앱 + 와이어드 + 압축됨이고 파일 캐시는 뺀 값입니다")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        // 화면이 사라지면 취소되고, 간격을 바꾸면 다시 시작한다.
        .task(id: resources.interval) { await resources.run() }
    }

    private func item(_ title: String, _ value: String, detail: String = "") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.headline).monospacedDigit()
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func rate(_ value: Double?, _ format: (Double) -> String) -> String {
        value.map(format) ?? (resources.hasRates ? "읽지 못함" : "측정 중")
    }

    private func speed(_ bytes: Double) -> String {
        Int64(bytes).formatted(.byteCount(style: .decimal, allowedUnits: [.kb, .mb, .gb], spellsOutZero: false)) + "/s"
    }

    private func memory(_ bytes: UInt64) -> String {
        Int64(bytes).formatted(.byteCount(style: .memory, allowedUnits: .gb))
    }
}

struct ResourceSettings: View {
    @Bindable var resources: ResourceMonitor

    var body: some View {
        Picker("CPU, 메모리, 네트워크 측정 간격", selection: $resources.interval) {
            ForEach(ResourceMonitor.intervals, id: \.self) { Text("\($0)초").tag($0) }
        }
    }
}
