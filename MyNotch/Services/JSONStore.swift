import Foundation

/// 값 하나를 JSON 파일 하나로 저장한다.
/// ponytail: 바뀔 때마다 파일 전체를 다시 쓴다. 항목이 수천 개로 늘면 SQLite로 바꾼다.
struct JSONStore<Value: Codable> {
    let url: URL

    /// `directory`를 생략하면 앱 데이터 폴더를 쓴다. 테스트는 반드시 임시 폴더를 넘긴다.
    init(_ name: String, directory: URL = .myNotchData) {
        url = directory.appending(path: "\(name).json")
    }

    /// 파일이 없으면 `nil`. 읽을 수 없는 파일은 덮어쓰지 않도록 옆으로 옮겨 둔다.
    func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return value }
        let backup = url.deletingPathExtension().appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: backup)
        NSLog("MyNotch: \(url.lastPathComponent)을 읽지 못해 \(backup.lastPathComponent)로 보관함")
        return nil
    }

    func save(_ value: Value) throws {
        let files = FileManager.default
        // 클립보드와 메모가 들어가므로 다른 사용자가 읽지 못하게 한다.
        try files.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

extension URL {
    static var myNotchData: URL { .applicationSupportDirectory.appending(path: "MyNotch", directoryHint: .isDirectory) }
}
