import Foundation

nonisolated struct ToolError: Error, Equatable {
    let message: String
    /// 여러 파일 중 하나라면 이 파일만 건너뛰어도 되는 이유.
    let isSkippable: Bool

    init(_ message: String, isSkippable: Bool = false) {
        self.message = message
        self.isSkippable = isSkippable
    }
}

/// 임시 폴더에 다 만든 결과. 이름은 `이름 (회전).pdf`처럼 붙고, `ext`가 비어 있으면 폴더다.
nonisolated struct ToolOutput {
    let temporary: URL
    let original: URL
    let suffix: String
    let ext: String

    /// 이름 순서가 쪽 순서와 같도록 0을 채운 번호. `index`는 0부터다.
    static func number(_ index: Int, of count: Int) -> String {
        let number = String(index + 1)
        return String(repeating: "0", count: String(count).count - number.count) + number
    }

    /// 결과를 모두 원본 옆에 놓는다. 하나라도 실패하거나 취소되면 이미 놓은 결과도 거둔다.
    /// 원본 폴더에 쓸 수 없으면 `fallback`에 놓는다.
    static func publish(_ outputs: [ToolOutput], fallback: URL) throws -> [URL] {
        var published: [URL] = []
        var cleaned: Set<URL> = []
        func place(_ output: ToolOutput, in folder: URL) throws -> URL {
            if cleaned.insert(folder).inserted { removeLeftovers(in: folder) }
            return try output.place(in: folder)
        }
        do {
            for output in outputs {
                try Task.checkCancellation()
                do {
                    published.append(try place(output, in: output.original.deletingLastPathComponent()))
                } catch let error as POSIXError where [.EACCES, .EPERM, .EROFS].contains(error.code) {
                    published.append(try place(output, in: fallback))
                }
            }
            try Task.checkCancellation()
            return published
        } catch {
            for url in published { remove(url) }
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
            case ECANCELED: throw CancellationError()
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

    private static let leftoverPrefix = ".MyNotch-"

    /// 강제 종료로 남은 복사본을 치운다. 이 앱이 만드는 이름과 정확히 같고 하루가 지난 내 일반 파일만 지운다.
    /// 폴더는 사용자가 넣은 파일이 있을 수 있어 그대로 둔다. 하루를 기다리는 것은 다른 복사가 아직 쓰고 있을 수 있기 때문이다.
    static func removeLeftovers(in folder: URL, now: Date = .now, owner: uid_t = getuid()) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(leftoverPrefix) {
            let id = String(name.dropFirst(leftoverPrefix.count)), path = folder.appending(path: name).path
            var info = stat()
            guard UUID(uuidString: id)?.uuidString == id, lstat(path, &info) == 0,
                  info.st_mode & S_IFMT == S_IFREG, info.st_uid == owner,
                  now.timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec) > 86_400 else { continue }
            unlink(path)
        }
    }

    /// 다 복사한 뒤에만 `destination`이라는 이름이 생긴다. 복사 중에 앱이 끝나도 잘린 결과가 완성본처럼 보이지 않는다.
    /// 복사 중에 앱이 강제로 종료되면 숨김 파일이 남는다. 다음에 같은 폴더에 저장할 때 `removeLeftovers`가 치운다.
    static func copyExclusively(_ source: URL, to destination: URL) -> Int32 {
        // 이미 있는 이름이나 쓸 수 없는 이름이면 복사하기 전에 알 수 있다.
        var info = stat()
        if lstat(destination.path, &info) == 0 { return EEXIST }
        guard errno == ENOENT else { return errno }
        let temporary = destination.deletingLastPathComponent().appending(path: leftoverPrefix + UUID().uuidString)
        var code = copy(source, to: temporary)
        if code == 0 { code = rename(temporary, toUnused: destination) }
        if code != 0 { remove(temporary) }
        return code
    }

    private static func rename(_ source: URL, toUnused destination: URL) -> Int32 {
        if renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 { return 0 }
        guard [ENOTSUP, EINVAL].contains(errno) else { return errno }
        // 배타적 이동이 없는 파일 시스템에서는 빈 폴더나 빈 파일로 이름을 먼저 차지하고, 그것만 바꿔치기한다.
        var info = stat()
        guard lstat(source.path, &info) == 0 else { return errno }
        if info.st_mode & S_IFMT == S_IFDIR {
            guard mkdir(destination.path, 0o755) == 0 else { return errno }
            // 그 사이에 누가 채운 폴더는 rename이 거절하므로 사라지지 않는다.
            rmdir(destination.path)
        } else {
            let placeholder = open(destination.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            guard placeholder >= 0 else { return errno }
            close(placeholder)
        }
        if Darwin.rename(source.path, destination.path) == 0 { return 0 }
        let code = errno
        if info.st_mode & S_IFMT != S_IFDIR { unlink(destination.path) }
        return code
    }

    /// 이 앱이 만든 결과를 지운다. 압축한 파일에는 쓰기가 막힌 폴더나 잠긴 파일이 있을 수 있어, 안 되면 풀고 다시 지운다.
    static func remove(_ url: URL) {
        let files = FileManager.default
        guard (try? files.removeItem(at: url)) == nil, files.fileExists(atPath: url.path) else { return }
        func unlock(_ path: String) {
            lchflags(path, 0)
            lchmod(path, 0o700)
        }
        unlock(url.path)
        // 폴더의 내용은 그 폴더를 풀어 준 뒤에 읽는다.
        let items = files.enumerator(atPath: url.path)
        while let path = items?.nextObject() as? String { unlock(url.appending(path: path).path) }
        try? files.removeItem(at: url)
    }

    private static func copy(_ source: URL, to destination: URL) -> Int32 {
        guard !Task.isCancelled else { return ECANCELED }
        var info = stat()
        guard lstat(source.path, &info) == 0 else { return errno }
        switch info.st_mode & S_IFMT {
        case S_IFLNK:
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: source.path) else { return EIO }
            return symlink(target, destination.path) == 0 ? 0 : errno
        case S_IFDIR:
            guard let children = try? FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) else { return EACCES }
            guard mkdir(destination.path, 0o755) == 0 else { return errno }
            for child in children {
                let code = copy(child, to: destination.appending(path: child.lastPathComponent))
                guard code == 0 else { return code }
            }
        default:
            let code = copyContents(source, to: destination)
            guard code == 0 else { return code }
        }
        // 압축을 푼 앱이 실행되고 격리 표시(quarantine)도 이어지도록 한다. 지원하지 않는 볼륨에서는 내용만 옮긴다.
        copyfile(source.path, destination.path, nil, copyfile_flags_t(COPYFILE_XATTR | COPYFILE_NOFOLLOW))
        chmod(destination.path, info.st_mode & 0o777)
        return 0
    }

    private static func copyContents(_ source: URL, to destination: URL) -> Int32 {
        let input = open(source.path, O_RDONLY)
        guard input >= 0 else { return errno }
        defer { close(input) }
        let output = open(destination.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard output >= 0 else { return errno }
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        // 느린 볼륨에 큰 결과를 쓰는 중에도 바로 취소한다. 이때 errno는 ECANCELED다.
        let callback: copyfile_callback_t = { _, _, _, _, _, _ in Task.isCancelled ? COPYFILE_QUIT : COPYFILE_CONTINUE }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        var code = fcopyfile(input, output, state, copyfile_flags_t(COPYFILE_DATA)) == 0 ? 0 : errno
        // 네트워크 볼륨은 닫을 때 쓰기 오류를 알려 주기도 한다.
        if close(output) != 0, code == 0 { code = errno }
        return code
    }
}
