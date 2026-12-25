import Foundation

nonisolated struct ToolError: Error, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
}

/// 임시 폴더에 다 만든 결과. 이름은 `이름 (회전).pdf`처럼 붙고, `ext`가 비어 있으면 폴더다.
nonisolated struct ToolOutput {
    let temporary: URL
    let original: URL
    let suffix: String
    let ext: String

    /// 결과를 모두 원본 옆에 놓는다. 하나라도 실패하거나 취소되면 이미 놓은 결과도 거둔다.
    /// 원본 폴더에 쓸 수 없으면 `fallback`에 놓는다.
    static func publish(_ outputs: [ToolOutput], fallback: URL) throws -> [URL] {
        var published: [URL] = []
        do {
            for output in outputs {
                try Task.checkCancellation()
                do {
                    published.append(try output.place(in: output.original.deletingLastPathComponent()))
                } catch let error as POSIXError where [.EACCES, .EPERM, .EROFS].contains(error.code) {
                    published.append(try output.place(in: fallback))
                }
            }
            try Task.checkCancellation()
            return published
        } catch {
            for url in published { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    /// `folder`에 비어 있는 이름을 찾아 옮긴다. 원본 이름은 `limit` 글자까지만 쓴다.
    func place(in folder: URL, limit: Int = 255) throws -> URL {
        var name = String(original.deletingPathExtension().lastPathComponent.prefix(limit))
        var number = 1
        while true {
            try Task.checkCancellation()
            let file = name + suffix + (number == 1 ? "" : " \(number)") + (ext.isEmpty ? "" : ".\(ext)")
            let url = folder.appending(path: file, directoryHint: ext.isEmpty ? .isDirectory : .notDirectory)
            switch Self.moveExclusively(temporary, to: url) {
            case 0: return url
            case EEXIST: number += 1
            case ENAMETOOLONG where name.count > 1: name.removeLast()
            case let code: throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
        }
    }

    /// 확인과 이동 사이에 같은 이름이 생겨도 덮어쓰지 않도록, 대상이 있으면 커널이 거절하게 한다.
    static func moveExclusively(_ source: URL, to destination: URL) -> Int32 {
        if renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 { return 0 }
        let code = errno
        // 다른 볼륨이거나 배타적 이동을 지원하지 않는 파일 시스템이다.
        return [EXDEV, ENOTSUP, EINVAL].contains(code) ? copyExclusively(source, to: destination) : code
    }

    static func copyExclusively(_ source: URL, to destination: URL) -> Int32 {
        let files = FileManager.default
        if let children = try? files.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
            guard mkdir(destination.path, 0o755) == 0 else { return errno }
            for child in children {
                let code = copyExclusively(child, to: destination.appending(path: child.lastPathComponent))
                guard code == 0 else {
                    try? files.removeItem(at: destination)
                    return code
                }
            }
            return 0
        }
        let input = open(source.path, O_RDONLY)
        guard input >= 0 else { return errno }
        defer { close(input) }
        let output = open(destination.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard output >= 0 else { return errno }
        var code = fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 ? 0 : errno
        // 네트워크 볼륨은 닫을 때 쓰기 오류를 알려 주기도 한다.
        if close(output) != 0, code == 0 { code = errno }
        if code != 0 { unlink(destination.path) }
        return code
    }
}
