import Foundation

/// 앱 데이터 폴더와 설정을 폴더 하나로 내보내고 되돌린다.
/// 실행 중인 모듈이 옛 데이터를 다시 쓰지 않도록, 복원은 준비만 해 두고 다음 실행 때 모듈보다 먼저 적용한다.
struct Backup {
    enum Failure: LocalizedError, Equatable {
        case notABackup, alreadyExists
        var errorDescription: String? {
            switch self {
            case .notABackup: L10n.tr("MyNotch 백업 폴더가 아닙니다")
            case .alreadyExists: L10n.tr("같은 이름의 백업이 이미 있습니다")
            }
        }
    }

    var data: URL = .myNotchData
    private var staged: URL { data.deletingLastPathComponent().appending(path: "\(data.lastPathComponent).restore", directoryHint: .isDirectory) }
    private static let settingsName = "settings.plist"
    private static let dataName = "Data"
    private let files = FileManager.default

    /// `parent` 안에 날짜가 붙은 새 폴더를 만든다. 있던 파일은 건드리지 않는다.
    func export(to parent: URL, settings: [String: Any], now: Date = Date()) throws -> URL {
        let folder = parent.appending(path: L10n.tr("MyNotch 백업 %@", Self.stamp(now)), directoryHint: .isDirectory)
        guard !files.fileExists(atPath: folder.path) else { throw Failure.alreadyExists }
        do {
            // 클립보드와 메모가 들어가므로 다른 사용자가 읽지 못하게 한다.
            try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let copy = folder.appending(path: Self.dataName, directoryHint: .isDirectory)
            if files.fileExists(atPath: data.path) {
                try files.copyItem(at: data, to: copy)
            } else {
                try files.createDirectory(at: copy, withIntermediateDirectories: false)
            }
            // macOS가 창 위치 등을 저장한 값은 빼고 앱이 정한 값만 담는다.
            let own = Self.filterSettings(settings)
            try PropertyListSerialization.data(fromPropertyList: own, format: .xml, options: 0)
                .write(to: folder.appending(path: Self.settingsName), options: .atomic)
        } catch {
            // 방금 만든 폴더라 지워도 사용자의 파일은 없다.
            try? files.removeItem(at: folder)
            throw error
        }
        return folder
    }

    /// 백업을 확인하고 옆에 복사해 둔다. 지금 데이터는 그대로다.
    func stage(_ backup: URL) throws {
        try validateBackup(backup)
        guard try settings(in: backup) != nil else { throw Failure.notABackup }
        try cancelStaged()
        let partial = staged.appendingPathExtension("partial")
        try? files.removeItem(at: partial)
        try files.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: backup, to: partial)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: partial.path)
        try files.moveItem(at: partial, to: staged)
    }

    var isStaged: Bool { files.fileExists(atPath: staged.path) }

    func cancelStaged() throws {
        if isStaged { try files.removeItem(at: staged) }
    }

    /// 준비된 복원이 있으면 적용하고 설정을 돌려준다. 지금 데이터는 지우지 않고 이름을 바꿔 남긴다.
    func applyStaged(now: Date = Date()) throws -> [String: Any]? {
        guard isStaged else { return nil }
        try validateBackup(staged)
        guard let settings = try settings(in: staged) else { throw Failure.notABackup }
        let old = data.deletingLastPathComponent().appending(path: "\(data.lastPathComponent) 복원 전 \(Self.stamp(now))")
        let hadData = files.fileExists(atPath: data.path)
        if hadData { try files.moveItem(at: data, to: old) }
        do {
            try files.moveItem(at: staged.appending(path: Self.dataName), to: data)
            try tightenPermissions(at: data)
        } catch {
            if hadData, !files.fileExists(atPath: data.path) { try? files.moveItem(at: old, to: data) }
            throw error
        }
        try? files.removeItem(at: staged)
        return settings
    }

    private func settings(in folder: URL) throws -> [String: Any]? {
        let url = folder.appending(path: Self.settingsName)
        guard Self.isRealFile(url.path) else { return nil }
        guard let raw = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any] else { return nil }
        return Self.filterSettings(raw)
    }

    private static func filterSettings(_ settings: [String: Any]) -> [String: Any] {
        settings.filter { !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("com.apple.") }
    }

    private func validateBackup(_ folder: URL) throws {
        guard Self.isRealDirectory(folder.path),
              Self.isRealFile(folder.appending(path: Self.settingsName).path),
              Self.isRealDirectory(folder.appending(path: Self.dataName).path)
        else { throw Failure.notABackup }
        try validateTree(at: folder.appending(path: Self.dataName))
    }

    private func validateTree(at directory: URL) throws {
        let children: [String]
        do {
            children = try files.contentsOfDirectory(atPath: directory.path)
        } catch {
            throw Failure.notABackup
        }
        for name in children {
            let child = directory.appending(path: name)
            var info = stat()
            guard lstat(child.path, &info) == 0 else { throw Failure.notABackup }
            switch info.st_mode & S_IFMT {
            case S_IFREG:
                continue
            case S_IFDIR:
                try validateTree(at: child)
            default:
                throw Failure.notABackup
            }
        }
    }

    private func tightenPermissions(at directory: URL) throws {
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        for name in try files.contentsOfDirectory(atPath: directory.path) {
            let child = directory.appending(path: name)
            var info = stat()
            guard lstat(child.path, &info) == 0 else { throw Failure.notABackup }
            switch info.st_mode & S_IFMT {
            case S_IFREG:
                try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: child.path)
            case S_IFDIR:
                try tightenPermissions(at: child)
            default:
                throw Failure.notABackup
            }
        }
    }

    private static func isRealDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    private static func isRealFile(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    private static func stamp(_ date: Date) -> String {
        date.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
            timeZone: .current, calendar: .init(identifier: .gregorian)))
    }
}
