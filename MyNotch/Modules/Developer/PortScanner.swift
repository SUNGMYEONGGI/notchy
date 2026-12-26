import Darwin
import Foundation

/// PID는 다시 쓰이므로 시작 시각까지 같아야 같은 프로세스로 본다.
nonisolated struct ProcessIdentity: Hashable, Sendable {
    let pid: pid_t
    let uid: uid_t
    /// 1970년부터 센 마이크로초.
    let startedAt: UInt64

    init(pid: pid_t, uid: uid_t, startedAt: UInt64) { (self.pid, self.uid, self.startedAt) = (pid, uid, startedAt) }

    /// 끝났거나 볼 수 없는 프로세스면 `nil`.
    init?(_ pid: pid_t) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != UInt32(SZOMB) else { return nil }
        self.init(pid: pid, uid: info.pbi_uid, startedAt: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
    }

    /// 사용자 자신의 프로세스만 끝낸다. 이 앱은 끝내지 않는다.
    var canTerminate: Bool { pid > 1 && pid != getpid() && uid == getuid() }

    static func name(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? (String(decoding: buffer.prefix(Int(length)), as: UTF8.self) as NSString).lastPathComponent : nil
    }
}

nonisolated struct ListeningPort: Identifiable, Hashable, Sendable {
    struct ID: Hashable { var port: Int, pid: pid_t, startedAt: UInt64? }

    var port: Int
    var pid: pid_t
    var name: String
    var addresses: [String]
    /// 누구인지 확인하지 못했으면 `nil`. 이때는 끝낼 수 없다.
    var process: ProcessIdentity?

    var id: ID { ID(port: port, pid: pid, startedAt: process?.startedAt) }
    var canTerminate: Bool { process?.canTerminate == true }
    /// 다른 기기에서도 접속할 수 있는 주소에서 기다리는지.
    var isExposed: Bool { addresses.contains { !$0.hasPrefix("127.") && $0 != "[::1]" && $0 != "[fe80::1%lo0]" } }
}

nonisolated enum PortScanner {
    private static let lsof = "/usr/sbin/lsof"

    @concurrent static func scan() async throws -> [ListeningPort] {
        let began = UInt64(Date().timeIntervalSince1970 * 1_000_000)
        let output = try await ProcessRunner(allowed: [lsof]).run(
            lsof, ["-nP", "-w", "+c", "0", "-a", "-u", "\(getuid())", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"])
        // 찾은 것이 없어도 1로 끝난다.
        guard output.status == 0 || (output.text.isEmpty && output.errorText.isEmpty) else {
            throw DeveloperProblem(output: output, fallback: L10n.tr("포트를 읽지 못했습니다"))
        }
        return parse(output.text).map { item in
            var item = item
            // 조회를 시작한 뒤 생긴 프로세스는 같은 PID를 물려받은 다른 것일 수 있다.
            if let process = ProcessIdentity(item.pid), process.startedAt <= began {
                item.process = process
                if let name = ProcessIdentity.name(item.pid) { item.name = name }
            }
            return item
        }
    }

    /// `lsof -F pcn`의 출력. 줄의 첫 글자가 내용의 종류다.
    static func parse(_ text: String) -> [ListeningPort] {
        var result: [ListeningPort] = []
        var pid: pid_t?
        var name = ""
        for line in text.split(separator: "\n") {
            let value = line.dropFirst()
            switch line.first {
            case "p": (pid, name) = (pid_t(value), "")
            case "c": name = String(value)
            case "n":
                guard let pid, let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]) else { continue }
                let address = String(value[..<colon])
                if let index = result.firstIndex(where: { $0.pid == pid && $0.port == port }) {
                    if !result[index].addresses.contains(address) { result[index].addresses.append(address) }
                } else {
                    result.append(ListeningPort(port: port, pid: pid, name: name, addresses: [address]))
                }
            default: break
            }
        }
        return result.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }
}
