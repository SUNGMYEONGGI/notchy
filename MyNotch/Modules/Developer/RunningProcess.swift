import Darwin
import Foundation

/// 끝나기를 기다릴 수 있는 내 프로세스. 인자에는 비밀 값이 있을 수 있어 이름과 PID만 읽는다.
nonisolated struct RunningProcess: Identifiable, Hashable, Sendable {
    var identity: ProcessIdentity
    var name: String

    var id: ProcessIdentity { identity }
    var pid: pid_t { identity.pid }
    var startedAt: Date { Date(timeIntervalSince1970: Double(identity.startedAt) / 1_000_000) }

    /// 최근에 시작한 것부터.
    @concurrent static func mine() async -> [RunningProcess] {
        let size = Int32(MemoryLayout<pid_t>.size)
        // 목록을 받는 사이 늘어날 수 있어 넉넉히 잡는다.
        var pids = [pid_t](repeating: 0, count: Int(proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0) / size) + 64)
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count) * size)
        return pids.prefix(Int(max(bytes, 0) / size)).compactMap { pid in
            guard let identity = ProcessIdentity(pid), identity.canTerminate, let name = ProcessIdentity.name(pid) else { return nil }
            return RunningProcess(identity: identity, name: name)
        }.sorted { $0.identity.startedAt > $1.identity.startedAt }
    }

    /// 프로세스가 끝나면 부른다. 자식이 아니므로 종료 코드는 알 수 없다. 돌려준 클로저로 그만둔다.
    static func watchExit(of identity: ProcessIdentity, _ onExit: @escaping @MainActor @Sendable () -> Void) -> () -> Void {
        let source = DispatchSource.makeProcessSource(identifier: identity.pid, eventMask: .exit, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated(onExit) }
        source.setRegistrationHandler {
            // 등록하는 사이 끝났으면 신호가 오지 않거나, 같은 PID를 물려받은 다른 프로세스를 보고 있을 수 있다.
            if ProcessIdentity(identity.pid) != identity { MainActor.assumeIsolated(onExit) }
        }
        source.activate()
        return { source.cancel() }
    }
}
