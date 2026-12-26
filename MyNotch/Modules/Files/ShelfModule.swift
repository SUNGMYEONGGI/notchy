import AppKit
import SwiftUI

/// 보관함의 항목 하나. 파일 내용이 아니라 원본을 가리키는 북마크만 갖는다.
nonisolated struct ShelfItem: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    private(set) var bookmark: Data
    /// 마지막으로 확인한 위치.
    private(set) var path: String
    private(set) var isMissing = false
    /// `PDF · 2.4MB`처럼 종류와 크기를 적은 글. 디스크를 읽은 뒤에만 있고 저장하지 않는다.
    private(set) var detail = ""

    private enum CodingKeys: CodingKey { case id, bookmark, path }

    /// 파일이 없거나 읽을 수 없으면 `nil`.
    init?(_ url: URL) {
        guard url.isFileURL, let path = url.canonicalPath, let bookmark = try? url.bookmarkData() else { return nil }
        id = UUID()
        self.bookmark = bookmark
        self.path = path
        detail = url.shelfDetail
    }

    /// 힌트를 생략하면 폴더인지 알아내려고 디스크를 읽는다.
    var url: URL { URL(filePath: path, directoryHint: .notDirectory) }
    var name: String { url.lastPathComponent }
    var folder: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }

    /// 이름이나 위치가 바뀐 원본을 다시 찾는다. 디스크를 읽으므로 메인 스레드에서 부르지 않는다.
    func refreshed() -> ShelfItem {
        var item = self
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale),
            let path = url.canonicalPath,
            // 북마크는 휴지통까지 따라간다. 되돌리면 다시 찾을 수 있도록 북마크는 그대로 둔다.
            !url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" })
        else {
            item.isMissing = true
            return item
        }
        if isStale || path != item.path, let fresh = try? url.bookmarkData() { item.bookmark = fresh }
        item.path = path
        item.isMissing = false
        item.detail = url.shelfDetail
        return item
    }
}

private extension URL {
    nonisolated var canonicalPath: String? { try? resourceValues(forKeys: [.canonicalPathKey]).canonicalPath }

    nonisolated var shelfDetail: String {
        let values = try? resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        let kind = !pathExtension.isEmpty ? pathExtension.uppercased() : values?.isDirectory == true ? L10n.tr("폴더", en: "Folder") : L10n.tr("파일")
        guard let size = values?.fileSize else { return kind }
        return "\(kind) · \(size.formatted(.byteCount(style: .file, spellsOutZero: false)))"
    }
}

/// 놓은 파일의 목록. 원본은 복사하거나 옮기거나 지우지 않는다.
@Observable
final class ShelfModule: FileDropModule {
    /// 선택한 파일로 하는 작업 화면. 보관함은 그 내용을 모른다.
    typealias Tools = (view: (ShelfModule) -> AnyView, stop: () -> Void)

    enum Part: CaseIterable {
        case files, screenshots, tidy

        var title: String {
            switch self {
            case .files: L10n.tr("보관함", en: "Shelf")
            case .screenshots: L10n.tr("스크린샷", en: "Screenshots")
            case .tidy: L10n.tr("정리", en: "Tidy")
            }
        }
    }

    static let maxItems = 200

    let id = "shelf"
    var title: String { L10n.tr("파일 보관함") }
    let symbol = "tray"

    private(set) var items: [ShelfItem] = []
    private(set) var selection: Set<UUID> = []
    private(set) var message: String?
    /// 저장된 목록이 있지만 권한이나 디스크 문제로 읽지 못한 상태. 덮어쓰지 않도록 읽을 때까지 목록을 바꾸지 않는다.
    private(set) var isUnreadable = false
    var isShowingTools = false
    var part = Part.files { didSet { message = nil } }

    @ObservationIgnored let screenshots: Screenshots
    /// 자동화의 폴더 정리도 이 기록과 설정을 함께 쓴다.
    @ObservationIgnored let tidy: FolderTidy
    @ObservationIgnored let tools: Tools?
    @ObservationIgnored private let store: JSONStore<[ShelfItem]>
    @ObservationIgnored private let openFile: (URL) async throws -> Void
    @ObservationIgnored private let revealFiles: ([URL]) -> Void
    @ObservationIgnored private let copyFiles: ([URL]) -> Bool
    @ObservationIgnored private let recheck: @Sendable (ShelfItem) -> ShelfItem
    /// 연결이 끊긴 네트워크 볼륨에서는 오래 막힐 수 있어 전용 큐를 쓴다. 있던 항목이 막혀도 새 항목은 추가되도록 나눈다.
    @ObservationIgnored private let checking = DispatchQueue(label: "MyNotch.Shelf.check", qos: .userInitiated)
    @ObservationIgnored private let adding = DispatchQueue(label: "MyNotch.Shelf.add", qos: .userInitiated)
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var anchor: UUID?

    init(
        directory: URL = .myNotchData,
        open: @escaping (URL) async throws -> Void = { _ = try await NSWorkspace.shared.open($0, configuration: .init()) },
        reveal: @escaping ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) },
        copy: @escaping ([URL]) -> Bool = {
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.writeObjects($0 as [NSURL])
        },
        recheck: @escaping @Sendable (ShelfItem) -> ShelfItem = { $0.refreshed() },
        screenshots: Screenshots = Screenshots(),
        tidy: FolderTidy? = nil,
        tools: Tools? = nil
    ) {
        store = JSONStore("shelf", directory: directory)
        openFile = open
        revealFiles = reveal
        copyFiles = copy
        self.recheck = recheck
        self.screenshots = screenshots
        self.tidy = tidy ?? FolderTidy(directory: directory)
        self.tools = tools
    }

    var expandedView: AnyView { AnyView(ShelfView(shelf: self)) }

    /// 목록 순서대로.
    var selectedItems: [ShelfItem] { items.filter { selection.contains($0.id) } }
    /// 지금 쓸 수 있는 선택 항목의 위치.
    var selectedURLs: [URL] { selectedItems.filter { !$0.isMissing }.map(\.url) }

    func start() { load() }

    func stop() {
        tools?.stop()
        screenshots.stop()
        tidy.stop()
        isShowingTools = false
        selection = []
        message = nil
    }

    /// 데스크탑이나 다운로드 폴더는 처음 읽을 때 시스템이 권한을 물을 수 있어 `start()`에서는 확인하지 않는다.
    func didOpen() { refresh() }

    func receive(_ urls: [URL]) {
        isShowingTools = false
        part = .files
        refresh(adding: urls, selectsNew: true)
    }

    /// 원본의 현재 위치를 다시 확인하고, `urls`를 목록 끝에 더한다.
    func refresh(adding urls: [URL] = [], selectsNew: Bool = false) {
        load()
        guard !isUnreadable else {
            if !urls.isEmpty { message = L10n.tr("저장된 목록을 읽을 수 없어 %lld개를 추가하지 않았습니다", urls.count) }
            return
        }
        let known = items
        if !known.isEmpty {
            checking.async { [recheck] in
                let refreshed = known.map { item in autoreleasepool { recheck(item) } }
                Task { @MainActor in self.apply(refreshed) }
            }
        }
        if !urls.isEmpty {
            adding.async {
                let added = urls.map { url in autoreleasepool { ShelfItem(url) } }
                Task { @MainActor in self.add(added, selectsNew: selectsNew) }
            }
        }
    }

    private func apply(_ refreshed: [ShelfItem]) {
        // 확인하는 동안 사용자가 항목을 지우거나 옮겼을 수 있으므로 지금 목록을 기준으로 합친다.
        let latest = Dictionary(uniqueKeysWithValues: refreshed.map { ($0.id, $0) })
        // 이름이 바뀐 파일을 확인하기 전에 다시 추가했다면 이제 같은 파일이 둘이다. 앞의 것만 남기고 선택은 옮긴다.
        var kept: [String: UUID] = [:]
        var merged = 0
        let next = items.map { latest[$0.id] ?? $0 }.filter { item in
            guard !item.isMissing else { return true }
            guard let first = kept[item.path] else {
                kept[item.path] = item.id
                return true
            }
            if selection.contains(item.id) { selection.insert(first) }
            merged += 1
            return false
        }
        if merged > 0 { message = L10n.tr("%lld개는 이미 있어 하나로 합침", merged) }
        setItems(next)
    }

    private func add(_ added: [ShelfItem?], selectsNew: Bool) {
        var paths = Set(items.filter { !$0.isMissing }.map(\.path))
        var new: [ShelfItem] = []
        var duplicates = 0, overflow = 0
        for item in added.compactMap(\.self) {
            if paths.contains(item.path) {
                duplicates += 1
            } else if items.count + new.count >= Self.maxItems {
                overflow += 1
            } else {
                paths.insert(item.path)
                new.append(item)
            }
        }
        let failed = added.count { $0 == nil }
        message = [
            new.isEmpty ? nil : L10n.tr("%lld개 추가", new.count),
            duplicates == 0 ? nil : L10n.tr("%lld개는 이미 있음", duplicates),
            overflow == 0 ? nil : L10n.tr("%lld개는 최대 %lld개를 넘어 추가하지 않음", overflow, Self.maxItems),
            failed == 0 ? nil : L10n.tr("%lld개는 찾거나 읽을 수 없어 추가하지 못함", failed),
        ].compactMap(\.self).joined(separator: " · ")
        if selectsNew, !new.isEmpty { selection = Set(new.map(\.id)) }
        setItems(items + new)
    }

    // MARK: 목록

    func click(_ id: UUID, modifiers: NSEvent.ModifierFlags = []) {
        if modifiers.contains(.shift), let from = items.firstIndex(where: { $0.id == anchor }),
           let to = items.firstIndex(where: { $0.id == id }) {
            selection = Set(items[min(from, to)...max(from, to)].map(\.id))
            return
        }
        if modifiers.contains(.command) {
            selection.formSymmetricDifference([id])
        } else {
            selection = [id]
        }
        anchor = id
    }

    func selectAll() { selection = Set(items.map(\.id)) }

    func deselect() { selection = [] }

    /// 여러 PDF를 합치는 순서를 바꿀 때 쓴다.
    func moveSelectionUp() {
        var next = items
        for index in next.indices.dropFirst()
        where selection.contains(next[index].id) && !selection.contains(next[index - 1].id) {
            next.swapAt(index, index - 1)
        }
        message = nil
        setItems(next)
    }

    func removeSelection() {
        message = L10n.tr("목록에서만 뺐습니다. 파일은 그대로 있습니다")
        setItems(items.filter { !selection.contains($0.id) })
    }

    func clear() {
        message = L10n.tr("목록만 비웠습니다. 파일은 그대로 있습니다")
        setItems([])
    }

    /// 드래그를 시작한 항목이 선택되어 있으면 선택한 파일을 모두 끈다.
    func dragURLs(from id: UUID) -> [URL] {
        selection.contains(id) ? selectedURLs : items.filter { $0.id == id && !$0.isMissing }.map(\.url)
    }

    // MARK: 파일 열기

    func open(_ urls: [URL]) {
        message = nil
        for url in urls {
            Task {
                do {
                    try await openFile(url)
                } catch {
                    message = L10n.tr("열지 못했습니다: %@", url.lastPathComponent)
                    refresh()
                }
            }
        }
    }

    func reveal(_ urls: [URL]) {
        message = nil
        revealFiles(urls)
    }

    func copy(_ urls: [URL]) {
        message = copyFiles(urls) ? L10n.tr("%lld개를 복사했습니다", urls.count) : L10n.tr("복사하지 못했습니다")
    }

    // MARK: 저장

    private func load() {
        guard !isLoaded else { return }
        let hadFile = storeExists
        let saved = store.load()
        // 깨진 파일은 `load()`가 옆으로 옮긴다. 그대로 남아 있다면 읽지 못한 것이다.
        guard saved != nil || !storeExists else {
            isUnreadable = true
            return
        }
        if isUnreadable { message = nil }
        isUnreadable = false
        isLoaded = true
        if let saved {
            items = saved
        } else if hadFile {
            message = L10n.tr("저장된 목록을 읽지 못했습니다. 이전 목록은 따로 보관했습니다")
        }
    }

    /// 폴더를 열 권한이 없어 확인할 수 없을 때도 있다고 본다.
    private var storeExists: Bool {
        var info = stat()
        return lstat(store.url.path, &info) == 0 || ![ENOENT, ENOTDIR].contains(errno)
    }

    private func setItems(_ next: [ShelfItem]) {
        guard next != items else { return }
        items = next
        selection.formIntersection(next.map(\.id))
        do {
            try store.save(next)
        } catch {
            message = L10n.tr("목록을 저장하지 못했습니다. 앱을 다시 켜면 이전 목록이 보입니다")
        }
    }
}
