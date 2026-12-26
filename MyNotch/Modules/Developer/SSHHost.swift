import Foundation

/// 등록한 SSH 접속. 비밀번호는 담지 않고 `~/.ssh`도 읽지 않는다.
nonisolated struct SSHHost: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var user: String?
    /// 서버 주소이거나 `~/.ssh/config`에 적어 둔 별칭.
    var host: String
    var port: Int?

    /// `사용자@호스트:포트`. 사용자와 포트는 없어도 된다. 형식에 맞지 않으면 `nil`.
    init?(address: String, name: String = "") {
        var rest = address.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        if let at = rest.firstIndex(of: "@") {
            user = String(rest[..<at])
            rest = rest[rest.index(after: at)...]
        }
        if let colon = rest.firstIndex(of: ":") {
            guard let port = Int(rest[rest.index(after: colon)...]) else { return nil }
            self.port = port
            rest = rest[..<colon]
        }
        host = String(rest)
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.isEmpty ? host : name
        guard url != nil else { return nil }
    }

    var address: String { (user.map { "\($0)@" } ?? "") + host + (port.map { ":\($0)" } ?? "") }

    /// 터미널 앱은 이 주소로 `ssh` 명령을 만든다. 저장 파일이 바뀌었을 수 있어 열 때마다 다시 검사한다.
    var url: URL? {
        func isSafe(_ text: String) -> Bool { text.count <= 253 && text.wholeMatch(of: #/[A-Za-z0-9_][A-Za-z0-9._\-]*/#) != nil }
        guard isSafe(host), user.map(isSafe) ?? true, port.map((1...65535).contains) ?? true else { return nil }
        return URL(string: "ssh://" + address)
    }
}

/// 폴더와 SSH 주소를 열 수 있는 터미널 앱.
enum TerminalApp: String, CaseIterable, Identifiable {
    case terminal = "com.apple.Terminal", iTerm = "com.googlecode.iterm2"
    var id: Self { self }
    var name: String { self == .terminal ? L10n.tr("터미널") : "iTerm" }
}
