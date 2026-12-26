import Foundation

/// 한 시점에 읽은 누적 카운터. 속도는 두 시점의 차이로 구한다.
nonisolated struct ResourceSnapshot {
    struct CPU { var busy: UInt32, idle: UInt32 }
    struct Traffic { var received: UInt64, sent: UInt64 }

    /// 절전 중에는 멈추고 시계 변경의 영향을 받지 않는 초.
    var time: TimeInterval
    /// 읽지 못하면 `nil`.
    var cpu: CPU?
    var usedMemory: UInt64?
    /// 물리 인터페이스 이름별 누적 바이트. 읽지 못하면 `nil`.
    var traffic: [String: Traffic]?
}

nonisolated struct ResourceRates: Equatable {
    /// 0...1
    var cpu: Double?
    /// 초당 바이트.
    var received: Double?
    var sent: Double?

    init() {}

    init(from old: ResourceSnapshot, to new: ResourceSnapshot) {
        let elapsed = new.time - old.time
        guard elapsed > 0 else { return }
        if let old = old.cpu, let new = new.cpu {
            // 틱은 32비트라 넘칠 수 있으므로 넘침을 허용하는 뺄셈으로 구한다.
            let busy = Double(new.busy &- old.busy), idle = Double(new.idle &- old.idle)
            if busy + idle > 0 { cpu = busy / (busy + idle) }
        }
        if let old = old.traffic, let new = new.traffic {
            // 새로 생긴 인터페이스는 기준값이 없으므로 다음 측정부터 센다.
            let pairs = new.compactMap { name, now in old[name].map { ($0, now) } }
            // 초기화는 두 카운터를 함께 0으로 되돌린다. 넘침이 한 간격 안에 양쪽에서 동시에 일어나는 일은 사실상 없다.
            let kept = pairs.filter { !($1.received < $0.received && $1.sent < $0.sent) }
            received = kept.reduce(0) { $0 + Self.delta($1.0.received, $1.1.received) } / elapsed
            sent = kept.reduce(0) { $0 + Self.delta($1.0.sent, $1.1.sent) } / elapsed
        }
    }

    /// 일반 앱에는 64비트 카운터도 4GB에서 0으로 돌아갈 수 있다.
    /// ponytail: 줄어든 값이 2GB 이상 차이면 넘침이 아니라 인터페이스 초기화로 보고 0으로 센다.
    /// 샘플 간격(최대 5초) 안에 2GB를 넘기는 10GbE에서 넘칠 때만 그 샘플 하나가 0이 된다.
    static func delta(_ old: UInt64, _ new: UInt64) -> Double {
        if new >= old { return Double(new - old) }
        let wrapped = UInt32(truncatingIfNeeded: new) &- UInt32(truncatingIfNeeded: old)
        return old <= UInt32.max && wrapped < 1 << 31 ? Double(wrapped) : 0
    }
}

/// CPU, 메모리, 네트워크 사용량. 화면이 보이는 동안 `run()`이 도는 때에만 읽는다.
@Observable
final class ResourceMonitor {
    static let intervals = [1, 2, 5]
    static let historyLength = 40

    struct Sample: Equatable {
        var rates: ResourceRates
        var usedMemory: UInt64?
    }

    private(set) var rates = ResourceRates()
    private(set) var usedMemory: UInt64?
    /// 화면이 열린 뒤의 최근 측정값. 닫혀 있는 동안은 재지 않으므로 다시 열면 처음부터 모은다.
    private(set) var history: [Sample] = []
    /// 첫 측정을 마쳤는지. 그 전에 값이 없는 것은 오류가 아니다.
    private(set) var hasRates = false
    /// 측정 간격(초).
    var interval: Int {
        didSet { defaults.set(interval, forKey: Self.intervalKey) }
    }

    private static let intervalKey = "system.sampleInterval"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let read: () -> ResourceSnapshot
    @ObservationIgnored private let sleep: (Duration) async throws -> Void
    /// 지금 보이는 화면들. 첫 번째만 실제로 읽는다.
    @ObservationIgnored private var runs: [UUID] = []
    @ObservationIgnored private var last = ResourceSnapshot(time: 0)

    static func pause(_ time: Duration) async throws { try await Task.sleep(for: time, tolerance: time / 10) }

    init(
        defaults: UserDefaults, read: @escaping () -> ResourceSnapshot,
        sleep: @escaping (Duration) async throws -> Void = ResourceMonitor.pause
    ) {
        self.defaults = defaults
        self.read = read
        self.sleep = sleep
        let saved = defaults.integer(forKey: Self.intervalKey)
        interval = Self.intervals.contains(saved) ? saved : 2
    }

    /// 화면이 사라져 작업이 취소되거나 `stop()`이 불릴 때까지 측정한다.
    /// 홈 카드와 시스템 화면이 겹쳐 있어도 먼저 온 쪽만 읽고, 그쪽이 끝나면 남은 쪽이 이어받는다.
    func run() async {
        let run = UUID()
        runs.append(run)
        defer { runs.removeAll { $0 == run } }
        if runs == [run] {
            // 닫혀 있던 동안의 평균을 현재 속도로 보이지 않도록 새로 시작한다.
            rates = ResourceRates()
            history = []
            hasRates = false
            last = read()
            usedMemory = last.usedMemory
        }
        // 간격이 길어도 처음 값은 1초 뒤에 보여 준다.
        var wait = 1
        while (try? await sleep(.seconds(wait))) != nil, runs.contains(run), !Task.isCancelled {
            wait = interval
            guard runs.first == run else { continue }
            let next = read()
            var current = ResourceRates(from: last, to: next)
            // macOS가 같은 CPU 카운터를 다시 돌려주면 계산할 수 없으므로 앞의 값을 유지한다.
            if current.cpu == nil, next.cpu != nil { current.cpu = rates.cpu }
            rates = current
            usedMemory = next.usedMemory
            history = (history + [Sample(rates: current, usedMemory: usedMemory)]).suffix(Self.historyLength)
            // 처음부터 같은 CPU 카운터만 받았다면 아직 측정 중이다.
            hasRates = current.cpu != nil || next.cpu == nil
            last = next
        }
    }

    func stop() { runs = [] }
}

nonisolated extension ResourceSnapshot {
    static func live() -> ResourceSnapshot {
        ResourceSnapshot(
            time: ProcessInfo.processInfo.systemUptime,
            cpu: readCPU(), usedMemory: readUsedMemory(), traffic: readTraffic())
    }

    /// `mach_host_self()`는 부를 때마다 포트 참조를 늘리므로 한 번만 부른다.
    private static let host = mach_host_self()

    private static func readCPU() -> CPU? {
        var info = host_cpu_load_info()
        guard hostStatistics(&info, { host_statistics(host, HOST_CPU_LOAD_INFO, $0, $1) }) else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        return CPU(busy: user &+ system &+ nice, idle: idle)
    }

    /// 활성 상태 보기의 '사용된 메모리'와 같은 구성: 앱 메모리 + 와이어드 + 압축됨.
    private static func readUsedMemory() -> UInt64? {
        var info = vm_statistics64()
        guard hostStatistics(&info, { host_statistics64(host, HOST_VM_INFO64, $0, $1) }) else { return nil }
        let app = UInt64(info.internal_page_count) - min(UInt64(info.purgeable_count), UInt64(info.internal_page_count))
        return (app + UInt64(info.wire_count) + UInt64(info.compressor_page_count)) * UInt64(getpagesize())
    }

    private static func hostStatistics<Info>(
        _ info: inout Info, _ call: (host_info_t, UnsafeMutablePointer<mach_msg_type_number_t>) -> kern_return_t
    ) -> Bool {
        let size = MemoryLayout<Info>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(size)
        return withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: size) { call($0, &count) }
        } == KERN_SUCCESS
    }

    private static func readTraffic() -> [String: Traffic]? {
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0 else { return nil }
        // 두 호출 사이에 인터페이스가 늘어날 수 있으므로 여유를 둔다.
        size += 4096
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &size, nil, 0) == 0 else { return nil }

        return buffer.withUnsafeBytes { bytes in
            var result: [String: Traffic] = [:]
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= size {
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if header.ifm_type == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                    let message = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    let name = withUnsafeTemporaryAllocation(of: CChar.self, capacity: Int(IF_NAMESIZE)) {
                        if_indextoname(UInt32(message.ifm_index), $0.baseAddress).map { String(cString: $0) }
                    }
                    if let name, isPhysical(name) {
                        result[name] = Traffic(received: message.ifm_data.ifi_ibytes, sent: message.ifm_data.ifi_obytes)
                    }
                }
                offset += Int(header.ifm_msglen)
            }
            return result
        }
    }

    /// Wi-Fi, 이더넷, USB 테더링은 모두 `en숫자`다. VPN(utun), 루프백(lo), 브리지(bridge)는
    /// 같은 데이터를 한 번 더 세거나 밖으로 나가지 않으므로 뺀다.
    static func isPhysical(_ name: String) -> Bool {
        name.hasPrefix("en") && name.count > 2 && name.dropFirst(2).allSatisfy(\.isNumber)
    }
}
