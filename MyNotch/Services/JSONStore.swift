import Foundation

/// 값 하나를 JSON 파일 하나로 저장한다.
/// 있는 파일을 열 수 없으면 `load()`가 다시 성공하거나 그 파일이 없어질 때까지 `save(_:)`가 실패한다(ADR-004).
/// ponytail: 바뀔 때마다 파일 전체를 다시 쓴다. 항목이 수천 개로 늘면 SQLite로 바꾼다.
final class JSONStore<Value: Codable> {
    enum Problem {
        /// 파일이 있지만 읽지도 옮기지도 못했다. 저장하면 오류를 던진다.
        case unreadable
        /// 깨진 파일을 `<이름>.corrupt-<시각>.json`으로 옮겨 두었다. 새로 저장할 수 있다.
        case corrupt
    }

    let url: URL
    /// 마지막 `load()`에서 생긴 문제. 파일이 없는 것은 문제가 아니다.
    private(set) var problem: Problem?
    private var isChecked = false

    /// `directory`를 생략하면 앱 데이터 폴더를 쓴다. 테스트는 반드시 임시 폴더를 넘긴다.
    init(_ name: String, directory: URL = .myNotchData) {
        url = directory.appending(path: "\(name).json")
    }

    /// 읽을 값이 없으면 `nil`. 파일이 없어서인지 문제가 있어서인지는 `problem`으로 구분한다.
    func load() -> Value? {
        isChecked = true
        problem = nil
        guard let data = try? Data(contentsOf: url) else {
            if fileExists { problem = .unreadable }
            return nil
        }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return value }
        problem = setAside() ? .corrupt : .unreadable
        return nil
    }

    /// 열 수 없는 파일이 있으면 덮어쓰지 않고 오류를 던진다. 다시 저장하려면 먼저 `load()`로 읽어 합친다.
    func save(_ value: Value) throws {
        if !isChecked { _ = load() }
        if problem == .unreadable {
            guard !fileExists else { throw CocoaError(.fileWriteNoPermission) }
            problem = nil
        }
        let files = FileManager.default
        // 클립보드와 메모가 들어가므로 다른 사용자가 읽지 못하게 한다.
        try files.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// `FileManager.fileExists`는 폴더를 볼 권한이 없을 때도 `false`라서 쓰지 않는다.
    private var fileExists: Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 || ![ENOENT, ENOTDIR].contains(errno)
    }

    private func setAside() -> Bool {
        var time = Int(Date().timeIntervalSince1970)
        while true {
            let backup = url.deletingPathExtension().appendingPathExtension("corrupt-\(time).json")
            do {
                try FileManager.default.moveItem(at: url, to: backup)
                NSLog("%@", "MyNotch: \(url.lastPathComponent)을 읽지 못해 \(backup.lastPathComponent)로 보관함")
                return true
            } catch CocoaError.fileWriteFileExists {
                // 같은 초에 보관한 파일이 있다.
                time += 1
            } catch {
                return false
            }
        }
    }
}

extension URL {
    static var myNotchData: URL { .applicationSupportDirectory.appending(path: "MyNotch", directoryHint: .isDirectory) }
}
