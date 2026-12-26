import AppKit
import UniformTypeIdentifiers

nonisolated enum TidyCategory: String, Codable, CaseIterable, Sendable {
    case images, videos, music, documents, archives, installers, code

    private var names: (ko: String, en: String) {
        switch self {
        case .images: ("이미지", "Images")
        case .videos: ("영상", "Videos")
        case .music: ("음악", "Music")
        case .documents: ("문서", "Documents")
        case .archives: ("압축 파일", "Archives")
        case .installers: ("설치 파일", "Installers")
        case .code: ("코드", "Code")
        }
    }

    /// 화면에 보이는 이름이면서 만들 폴더의 이름.
    var title: String { L10n.tr(names.ko, en: names.en) }

    /// 언어를 바꾸기 전에 만든 폴더도 알아보도록 두 언어를 모두 담는다.
    static let folderNames = Set(allCases.flatMap { [$0.names.ko, $0.names.en] })

    /// 어디에 넣을지 분명하지 않으면 `nil`이고, 그 파일은 옮기지 않는다.
    init?(fileExtension: String) {
        let ext = fileExtension.lowercased()
        // `ts`는 영상과 TypeScript가 함께 쓴다.
        guard !ext.isEmpty, ext != "ts" else { return nil }
        // 한글 문서는 한컴오피스가 없으면 시스템이 종류를 모른다.
        if ["hwp", "hwpx"].contains(ext) { self = .documents; return }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        // 디스크 이미지는 압축 파일에, SVG는 XML에, 소스 코드는 글에 속하므로 좁은 종류부터 본다.
        let rules: [(TidyCategory, [UTType])] = [
            (.installers, [.diskImage] + ["pkg", "mpkg"].compactMap { UTType(filenameExtension: $0) }),
            (.images, [.image]),
            (.music, [.audio]),
            (.videos, [.audiovisualContent]),
            (.code, [.sourceCode, .script, .json, .yaml, .xml, .propertyList]),
            (.documents, [.text, .pdf, .compositeContent, .spreadsheet, .presentation, .epub]),
            (.archives, [.archive]),
        ]
        guard let match = rules.first(where: { $0.1.contains { type.conforms(to: $0) } }) else { return nil }
        self = match.0
    }
}

/// 미리보기 때 본 파일이 그대로인지 확인하는 값. 일반 파일이 아니면 만들지 않는다.
nonisolated struct TidyStamp: Codable, Hashable, Sendable {
    let inode: UInt64
    let size: Int64
    let modified: Double

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        self.init(info)
    }

    init(_ info: stat) {
        inode = info.st_ino
        size = info.st_size
        modified = info.st_mtimespec.seconds
    }

    /// 옮긴 뒤 고친 파일도 같은 파일로 본다. 외장 디스크는 다시 연결하면 inode가 바뀔 수 있다.
    func isSameFile(as other: TidyStamp) -> Bool {
        inode == other.inode || (size == other.size && modified == other.modified)
    }
}

private extension timespec {
    nonisolated var seconds: Double { Double(tv_sec) + Double(tv_nsec) / 1e9 }
}

nonisolated struct TidyFile: Equatable, Identifiable, Sendable {
    let name: String
    let category: TidyCategory
    let stamp: TidyStamp
    var id: String { name }
}

nonisolated struct TidyPlan: Equatable, Sendable {
    let folder: URL
    var files: [TidyFile] = []
    /// 방금 바뀌어서 이번에는 뺀 파일의 종류.
    var recent: Set<TidyCategory> = []
}

/// 되돌릴 수 있도록 저장하는 실행 기록.
nonisolated struct TidyRun: Codable, Equatable, Sendable {
    nonisolated struct Entry: Codable, Equatable, Sendable {
        let name: String
        /// `이미지/사진 2.png`처럼 폴더 안에서의 위치.
        var target: String
        let stamp: TidyStamp
    }

    let folder: ShelfItem
    let date: Date
    var entries: [Entry]
}

nonisolated struct TidyReport: Equatable, Sendable {
    var moved: [TidyRun.Entry] = []
    /// 미리보기 뒤에 바뀌었거나 사라진 파일.
    var changed: [String] = []
    var failed: [String] = []
    var isCancelled = false

    var text: String {
        [
            L10n.tr("%lld개 옮김", en: "Moved %lld", moved.count),
            changed.isEmpty ? nil : L10n.tr("바뀌었거나 사라져 건너뜀: %@", en: "Changed or gone, skipped: %@", Self.names(changed)),
            failed.isEmpty ? nil : L10n.tr("옮기지 못함: %@", en: "Couldn't move: %@", Self.names(failed)),
            isCancelled ? L10n.tr("중간에 멈춤", en: "Stopped early") : nil,
        ].compactMap(\.self).joined(separator: " · ")
    }

    static func names(_ names: [String]) -> String {
        names.count > 1 ? L10n.tr("%@ 외 %lld개", en: "%@ and %lld more", names[0], names.count - 1) : names.first ?? ""
    }
}

nonisolated enum TidyError: LocalizedError, Equatable {
    case denied, missing, busy, unsaved

    var errorDescription: String? {
        switch self {
        case .denied: L10n.tr("폴더를 볼 권한이 없습니다", en: "No access to the folder")
        case .missing: L10n.tr("폴더를 찾지 못했습니다")
        case .busy: L10n.tr("다른 정리를 하고 있습니다", en: "Another tidy-up is running")
        case .unsaved: L10n.tr("되돌리기 기록을 저장하지 못해 옮기지 않았습니다", en: "Nothing moved: the undo record couldn't be saved")
        }
    }
}

/// 폴더 바로 아래의 파일을 같은 폴더 안의 분류 폴더로 옮긴다. 지우거나 덮어쓰지 않고, 마지막 실행은 되돌릴 수 있다.
@Observable
final class FolderTidy {
    nonisolated struct Settings: Codable, Equatable {
        /// 없으면 다운로드 폴더.
        var folder: ShelfItem?
        var skipped: Set<TidyCategory> = []
        var minDays = 0
        var last: TidyRun?
        /// 사용자가 되돌린 파일. 자동화가 다시 옮기지 않는다.
        var restored: [TidyStamp] = []
    }

    /// 이 시간 안에 바뀐 파일은 아직 받거나 쓰는 중일 수 있어 건드리지 않는다.
    nonisolated static let settleTime: TimeInterval = 300

    private(set) var settings = Settings()
    private(set) var plan: TidyPlan?
    private(set) var problem: TidyError?
    private(set) var message: String?
    private(set) var isWorking = false

    @ObservationIgnored private let store: JSONStore<Settings>
    @ObservationIgnored private let downloads: URL
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var scanning: Task<Void, Never>?

    init(directory: URL = .myNotchData, downloads: URL = .downloadsDirectory, now: @escaping () -> Date = Date.init) {
        store = JSONStore("folder-tidy", directory: directory)
        self.downloads = downloads
        self.now = now
    }

    /// 켜 둔 분류의 파일.
    var files: [TidyFile] { plan.map(enabled) ?? [] }
    var folderName: String { settings.folder?.name ?? L10n.tr("다운로드", en: "Downloads") }

    private func enabled(_ plan: TidyPlan) -> [TidyFile] { plan.files.filter { !settings.skipped.contains($0.category) } }

    // MARK: 화면

    /// 미리보기를 새로 만든다.
    func refresh() {
        load()
        scanning?.cancel()
        scanning = Task {
            do {
                let folder = try await Self.locate(settings.folder, else: downloads)
                let found = try await Self.scan(folder, minDays: settings.minDays, now: now())
                guard !Task.isCancelled else { return }
                (plan, problem) = (found, nil)
            } catch {
                guard !Task.isCancelled else { return }
                (plan, problem) = (nil, error as? TidyError ?? .missing)
            }
        }
    }

    func stop() {
        scanning?.cancel()
        scanning = nil
        (plan, problem, message) = (nil, nil, nil)
    }

    func toggle(_ category: TidyCategory) {
        settings.skipped.formSymmetricDifference([category])
        saveSettings()
    }

    func setMinDays(_ days: Int) {
        settings.minDays = days
        saveSettings()
        refresh()
    }

    /// `nil`이면 다운로드 폴더로 돌아간다.
    func setFolder(_ url: URL?) async {
        let folder = await Task.detached { url.flatMap { ShelfItem($0) } }.value
        guard url == nil || folder != nil else { return message = TidyError.missing.localizedDescription }
        settings.folder = folder
        (plan, message) = (nil, nil)
        saveSettings()
        refresh()
    }

    func move() async {
        guard let plan else { return }
        do {
            message = try await run(files, in: plan.folder).text
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    func undo() async {
        load()
        guard var run = settings.last, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let result = await Self.undo(run, in: try await Self.locate(run.folder, else: downloads))
            run.entries = result.blocked
            settings.last = run.entries.isEmpty ? nil : run
            settings.restored = (settings.restored + result.restored).suffix(2_000)
            message = [
                L10n.tr("%lld개 되돌림", en: "Restored %lld", result.restored.count),
                result.blocked.isEmpty ? nil : L10n.tr(
                    "원래 자리에 다른 파일이 있거나 옮길 수 없음: %@", en: "Original spot taken or not movable: %@",
                    TidyReport.names(result.blocked.map(\.name))),
                result.gone.isEmpty ? nil : L10n.tr("찾을 수 없음: %@", en: "Not found: %@", TidyReport.names(result.gone)),
            ].compactMap(\.self).joined(separator: " · ")
            saveSettings()
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    // MARK: 자동화

    /// 화면에서 고른 분류와 기간을 그대로 따르고, 사용자가 되돌린 파일은 뺀다.
    func plan(_ path: String) async throws -> TidyPlan {
        load()
        var plan = try await Self.scan(URL(filePath: path, directoryHint: .isDirectory), minDays: settings.minDays, now: now())
        let restored = Set(settings.restored)
        plan.files = enabled(plan).filter { !restored.contains($0.stamp) }
        plan.recent.subtract(settings.skipped)
        return plan
    }

    func tidy(_ path: String) async throws -> TidyReport {
        let plan = try await plan(path)
        return try await run(plan.files, in: plan.folder)
    }

    // MARK: 실행

    private func run(_ files: [TidyFile], in folder: URL) async throws -> TidyReport {
        load()
        guard !isWorking else { throw TidyError.busy }
        guard !files.isEmpty else { return TidyReport() }
        isWorking = true
        defer { isWorking = false }
        guard var run = await Self.reserve(files, in: folder, date: now()) else { throw TidyError.missing }
        let previous = settings.last
        // 옮기는 도중에 앱이 끝나도 되돌릴 수 있도록 먼저 적는다. 아직 옮기지 않은 항목은 되돌릴 때 걸러진다.
        settings.last = run
        do {
            try store.save(settings)
        } catch {
            settings.last = previous
            throw TidyError.unsaved
        }
        let report = await Self.move(run.entries, in: folder)
        run.entries = report.moved
        settings.last = report.moved.isEmpty ? previous : run
        saveSettings()
        return report
    }

    private func load() {
        guard !isLoaded else { return }
        if let saved = store.load() { settings = saved }
        isLoaded = store.problem != .unreadable
    }

    private func saveSettings() {
        do {
            try store.save(settings)
        } catch {
            message = L10n.tr("정리 설정을 저장하지 못했습니다", en: "Couldn't save the tidy-up settings")
        }
    }

    // MARK: 파일

    @concurrent private nonisolated static func locate(_ item: ShelfItem?, else downloads: URL) async throws -> URL {
        guard let item = item?.refreshed() else { return downloads }
        guard !item.isMissing else { throw TidyError.missing }
        return item.url
    }

    private nonisolated static let partialExtensions: Set<String> = ["crdownload", "download", "part", "partial", "opdownload", "aria2", "tmp"]

    @concurrent nonisolated static func scan(_ folder: URL, minDays: Int, now: Date) async throws -> TidyPlan {
        let folder = folder.resolvingSymlinksInPath()
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey], options: .skipsHiddenFiles)
        } catch CocoaError.fileReadNoPermission {
            throw TidyError.denied
        } catch {
            throw TidyError.missing
        }
        let names = Set(urls.map(\.lastPathComponent))
        var plan = TidyPlan(folder: folder)
        for url in urls {
            let name = url.lastPathComponent
            var info = stat()
            // 폴더와 심볼릭 링크는 여기서 빠진다. 빈 파일은 브라우저가 받는 동안 이름만 잡아 둔 것일 수 있다.
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0,
                  !partialExtensions.contains(url.pathExtension.lowercased()),
                  !partialExtensions.contains(where: { names.contains("\(name).\($0)") }),
                  let category = TidyCategory(fileExtension: url.pathExtension) else { continue }
            let modified = info.st_mtimespec.seconds
            // 서버의 수정 시각을 그대로 붙이는 앱이 있어 폴더에 들어온 때도 함께 본다.
            let added = (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate?.timeIntervalSince1970 ?? modified
            guard now.timeIntervalSince1970 - max(modified, added) >= Double(minDays) * 86_400 else { continue }
            guard now.timeIntervalSince1970 - max(modified, added, info.st_ctimespec.seconds) >= settleTime else {
                plan.recent.insert(category)
                continue
            }
            plan.files.append(TidyFile(name: name, category: category, stamp: TidyStamp(info)))
        }
        plan.files.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return plan
    }

    /// 옮길 자리를 정한다. 폴더를 가리키는 북마크를 만들 수 없으면 `nil`.
    @concurrent private nonisolated static func reserve(_ files: [TidyFile], in folder: URL, date: Date) async -> TidyRun? {
        guard let item = ShelfItem(folder) else { return nil }
        var taken = Set<String>()
        return TidyRun(folder: item, date: date, entries: files.map { file in
            let target = freeTarget(file.name, category: file.category.title, in: folder, taken: taken)
            taken.insert(target.lowercased())
            return .init(name: file.name, target: target, stamp: file.stamp)
        })
    }

    private nonisolated static func freeTarget(_ name: String, category: String, in folder: URL, taken: Set<String> = []) -> String {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var target = "\(category)/\(name)", number = 1
        var info = stat()
        while taken.contains(target.lowercased()) || lstat(folder.appending(path: target).path, &info) == 0 {
            number += 1
            target = "\(category)/\(base) \(number)\(ext.isEmpty ? "" : ".\(ext)")"
        }
        return target
    }

    @concurrent private nonisolated static func move(_ entries: [TidyRun.Entry], in folder: URL) async -> TidyReport {
        var report = TidyReport()
        for var entry in entries {
            if Task.isCancelled {
                report.isCancelled = true
                break
            }
            let source = folder.appending(path: entry.name, directoryHint: .notDirectory)
            guard TidyStamp(source) == entry.stamp else {
                report.changed.append(entry.name)
                continue
            }
            let category = (entry.target as NSString).deletingLastPathComponent
            guard isFolder(folder.appending(path: category, directoryHint: .isDirectory)) else {
                report.failed.append(entry.name)
                continue
            }
            var code = rename(source, to: folder.appending(path: entry.target, directoryHint: .notDirectory))
            while code == EEXIST {
                entry.target = freeTarget(entry.name, category: category, in: folder)
                code = rename(source, to: folder.appending(path: entry.target, directoryHint: .notDirectory))
            }
            switch code {
            case 0: report.moved.append(entry)
            case ENOENT: report.changed.append(entry.name)
            default: report.failed.append(entry.name)
            }
        }
        return report
    }

    /// 없으면 만든다. 같은 이름의 파일이나, 다른 곳을 가리킬 수 있는 링크면 `false`.
    private nonisolated static func isFolder(_ url: URL) -> Bool {
        mkdir(url.path, 0o755)
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    /// 대상이 있으면 커널이 거절한다. 다른 볼륨이거나 이 기능이 없는 디스크에서는 복사로 대신하지 않고 실패한다.
    private nonisolated static func rename(_ source: URL, to destination: URL) -> Int32 {
        renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
    }

    @concurrent private nonisolated static func undo(
        _ run: TidyRun, in folder: URL
    ) async -> (restored: [TidyStamp], blocked: [TidyRun.Entry], gone: [String]) {
        var restored: [TidyStamp] = [], blocked: [TidyRun.Entry] = [], gone: [String] = []
        for entry in run.entries {
            let original = folder.appending(path: entry.name, directoryHint: .notDirectory)
            let moved = folder.appending(path: entry.target, directoryHint: .notDirectory)
            guard let stamp = TidyStamp(moved), stamp.isSameFile(as: entry.stamp) else {
                // 옮기기 전에 앱이 끝난 항목은 원래 자리에 그대로 있다.
                if TidyStamp(original)?.isSameFile(as: entry.stamp) == true { continue }
                // 옮긴 뒤 새 파일로 바꿔 저장했을 수 있다. 다른 파일일 수도 있어 옮기지 않고 기록을 남긴다.
                if TidyStamp(moved) != nil { blocked.append(entry) } else { gone.append(entry.name) }
                continue
            }
            if rename(moved, to: original) == 0 { restored.append(stamp) } else { blocked.append(entry) }
        }
        return (restored, blocked, gone)
    }
}
