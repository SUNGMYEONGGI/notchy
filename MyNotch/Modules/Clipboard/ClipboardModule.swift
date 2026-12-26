import AppKit
import SwiftUI

struct ClipboardItem: Codable, Equatable, Identifiable {
    var id = UUID()
    /// 이미지면 크기를 적은 설명.
    var text: String
    /// 이미지 파일 이름.
    var image: String?
    /// 마지막으로 복사한 시각.
    var date: Date
    var pinned = false
    /// 복사할 때 맨 앞에 있던 앱의 Bundle ID.
    var sourceApp: String?
}

@Observable
final class ClipboardModule: NSObject, NotchModule {
    enum Access {
        case unknown, allowed, denied
        /// 아직 권한을 물은 적이 없어서 사용자가 시작하기를 기다리는 상태.
        case needsConsent
        /// 읽을 때마다 macOS가 묻는 설정이라 읽지 않는 상태.
        case asksEveryTime
    }

    static let defaultExcludedApps = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.Dashlane", "org.keepassxc.keepassxc",
        "in.sinew.Enpass-Desktop", "com.markmcguill.strongbox.mac", "me.proton.pass.electron",
    ]
    /// 고정하지 않은 텍스트 전체의 한도. 바뀔 때마다 파일을 통째로 다시 쓰므로 작게 유지한다.
    static let totalTextBytes = 5_000_000

    let id = "clipboard"
    var title: String { L10n.tr("클립보드") }
    let symbol = "doc.on.clipboard"

    /// 최근에 복사한 순서.
    private(set) var items: [ClipboardItem] = []
    private(set) var access = Access.unknown
    /// 화면에 보여 줄 마지막 문제. 복사한 내용은 넣지 않는다.
    private(set) var problem: String?
    private(set) var copiedID: UUID?
    /// 권한을 묻는 중. 그동안 다시 눌러도 한 번만 묻는다.
    private(set) var isAskingAccess = false
    /// 목록에는 없지만 디스크에 남아 있는, 읽지 못한 이전 기록이 있는지.
    private(set) var hasUnreadableFiles = false

    var isPaused: Bool {
        didSet {
            defaults.set(isPaused, forKey: "clipboard.paused")
            // 멈춘 동안 복사한 내용은 다시 켠 뒤에도 기록하지 않는다.
            if loop != nil { startLoop() }
        }
    }
    var excludedApps: [String] { didSet { defaults.set(excludedApps, forKey: "clipboard.excludedApps") } }
    var retentionDays: Int { didSet { limitChanged(retentionDays, "clipboard.retentionDays") } }
    var maxCount: Int { didSet { limitChanged(maxCount, "clipboard.maxCount") } }
    var maxTextBytes: Int { didSet { defaults.set(maxTextBytes, forKey: "clipboard.maxTextBytes") } }
    var skipsSecrets: Bool { didSet { defaults.set(skipsSecrets, forKey: "clipboard.skipsSecrets") } }
    var recordsImages: Bool { didSet { defaults.set(recordsImages, forKey: "clipboard.recordsImages") } }
    var maxImageCount: Int { didSet { limitChanged(maxImageCount, "clipboard.maxImageCount") } }
    var maxImageBytes: Int { didSet { defaults.set(maxImageBytes, forKey: "clipboard.maxImageBytes") } }

    @ObservationIgnored let images: ImageFolder
    @ObservationIgnored private(set) lazy var snippets = SnippetStore(directory: directory) { [weak self] in
        if let text = $0 { self?.fail(text) } else { self?.problem = nil }
    }

    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let store: JSONStore<[ClipboardItem]>
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let pasteboard: PasteboardClient
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private let frontmostApp: () -> String?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let interval: Duration
    @ObservationIgnored private let settleDelay: Duration

    @ObservationIgnored private var loop: Task<Void, Never>?
    /// 파일이 있는데 읽지 못했으면 `false`. 그동안에는 덮어쓰거나 이미지를 정리하지 않는다.
    @ObservationIgnored private var isLoaded = false
    /// 마지막으로 확인한 changeCount. `nil`이면 아직 기준을 잡지 않은 상태.
    @ObservationIgnored private(set) var lastCount: Int?
    /// 새 내용을 읽어 기록하는 중인 `poll`의 수.
    @ObservationIgnored private var readsInProgress = 0
    /// 지난 확인 뒤에 맨 앞에 있었던 앱들.
    @ObservationIgnored private var recentApps: Set<String> = []

    init(
        notices: NoticeCenter, directory: URL = .myNotchData, defaults: UserDefaults = .standard,
        pasteboard: PasteboardClient = PasteboardClient(), center: NotificationCenter = .default,
        frontmostApp: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
        now: @escaping () -> Date = Date.init,
        interval: Duration = .milliseconds(750), settleDelay: Duration = .milliseconds(100)
    ) {
        self.notices = notices
        self.directory = directory
        store = JSONStore("clipboard", directory: directory)
        images = ImageFolder(url: directory.appending(path: "clipboard-images", directoryHint: .isDirectory))
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.center = center
        self.frontmostApp = frontmostApp
        self.now = now
        self.interval = interval
        self.settleDelay = settleDelay
        isPaused = defaults.bool(forKey: "clipboard.paused")
        excludedApps = defaults.stringArray(forKey: "clipboard.excludedApps") ?? Self.defaultExcludedApps
        retentionDays = defaults.object(forKey: "clipboard.retentionDays") as? Int ?? 7
        maxCount = defaults.object(forKey: "clipboard.maxCount") as? Int ?? 200
        maxTextBytes = defaults.object(forKey: "clipboard.maxTextBytes") as? Int ?? 100_000
        skipsSecrets = defaults.object(forKey: "clipboard.skipsSecrets") as? Bool ?? true
        recordsImages = defaults.bool(forKey: "clipboard.recordsImages")
        maxImageCount = defaults.object(forKey: "clipboard.maxImageCount") as? Int ?? 20
        maxImageBytes = defaults.object(forKey: "clipboard.maxImageBytes") as? Int ?? 5_000_000
    }

    var expandedView: AnyView { AnyView(ClipboardView(module: self)) }
    var settingsView: AnyView? { AnyView(ClipboardSettingsView(module: self)) }

    // MARK: 생명주기

    func start() {
        guard loop == nil else { return }
        items = []
        isLoaded = false
        _ = load()
        expireAll()
        snippets.load()

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(dayChanged), name: .NSCalendarDayChanged, object: nil)
        startLoop()
    }

    func stop() {
        snippets.keepDraft()
        center.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        loop?.cancel()
        loop = nil
        notices.cancel(id: id)
    }

    func didOpen() {
        copiedID = nil
        snippets.retryLoading()
        _ = load()
        // 시스템 설정에서 권한을 바꾸고 돌아왔을 수 있다.
        Task { await refreshAccess() }
    }

    private func startLoop() {
        loop?.cancel()
        lastCount = nil
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = await self?.tick() else { return }
                try? await Task.sleep(for: wait, tolerance: wait / 3)
            }
        }
    }

    @objc private func appActivated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let id = app?.bundleIdentifier { recentApps.insert(id) }
        // 시스템 설정에서 권한을 바꾸고 다른 앱으로 넘어갔을 수 있다.
        if access != .allowed { Task { await refreshAccess() } }
    }

    /// 이 알림은 메인 스레드가 아닌 곳에서도 온다.
    @objc private nonisolated func dayChanged() {
        Task { @MainActor in
            if loop != nil { expireAll() }
        }
    }

    // MARK: 기록

    /// 다음 확인까지 기다릴 시간을 돌려준다. 기록할 수 없는 동안에는 기간이 지난 항목만 가끔 정리한다.
    private func tick() async -> Duration {
        expire()
        if !isPaused {
            if lastCount == nil || access == .allowed { await poll() } else { await refreshAccess() }
        }
        return isPaused || access != .allowed ? .seconds(60) : interval
    }

    /// 클립보드에는 변경 알림이 없어서 번호만 주기적으로 비교한다.
    func poll() async {
        let count = await pasteboard.changeCount
        guard !Task.isCancelled else { return }

        // 복사하고 바로 다른 앱으로 넘어갔을 수 있으므로 그 사이에 앞에 있던 앱을 모두 본다.
        let frontmost = frontmostApp()
        let apps = recentApps.union([frontmost].compactMap(\.self))
        recentApps = Set([frontmost].compactMap(\.self))

        // 켜기 전부터 있던 내용은 어느 앱에서 왔는지 모르므로 기록하지 않는다.
        guard let lastCount else {
            await refreshAccess()
            if !Task.isCancelled { lastCount = count }
            return
        }
        guard count != lastCount else { return }
        self.lastCount = count
        readsInProgress += 1
        defer { readsInProgress -= 1 }

        await refreshAccess()
        guard !Task.isCancelled, access == .allowed, !isExcluded(apps) else { return }
        // 클립보드를 비운 뒤 내용과 표식을 차례로 넣는 앱이 있어 잠시 기다린다.
        try? await Task.sleep(for: settleDelay)
        guard !Task.isCancelled else { return }
        let content = await pasteboard.read(count: count, limits: PasteboardLimits(
            textBytes: maxTextBytes, imageBytes: recordsImages ? maxImageBytes : nil, skipsSecrets: skipsSecrets))
        guard !Task.isCancelled else { return }

        switch content {
        case .ignored: break
        case .tooLarge: problem = L10n.tr("크기 제한을 넘는 내용은 기록하지 않았습니다")
        case .secret: problem = L10n.tr("민감 정보로 보이는 내용은 기록하지 않았습니다")
        case .text(let text):
            problem = nil
            var item = items.first { $0.image == nil && $0.text == text } ?? ClipboardItem(text: text, date: now())
            item.sourceApp = frontmost
            moveToTop(item)
        case .image(let image):
            await record(image, from: frontmost)
        }
    }

    private func record(_ image: PasteboardImage, from app: String?) async {
        let name = image.fileName
        if !items.contains(where: { $0.image == name }) {
            do {
                try await images.save(image.png, name: name)
            } catch {
                fail(L10n.tr("이미지를 저장하지 못했습니다. 디스크 공간을 확인해 주세요"))
                return
            }
            // 저장하는 사이에 기록을 멈췄으면 남기지 않는다.
            if Task.isCancelled {
                removeOrphanImages()
                return
            }
        }
        problem = nil
        var item = items.first { $0.image == name }
            ?? ClipboardItem(text: L10n.tr("이미지 %lld × %lld", image.width, image.height), image: name, date: now())
        item.sourceApp = app
        moveToTop(item)
    }

    private func isExcluded(_ apps: Set<String>) -> Bool {
        let excluded = Set(excludedApps.map { $0.lowercased() })
        return apps.contains { excluded.contains($0.lowercased()) }
    }

    // MARK: 권한

    /// 권한 상태만 읽으며 창을 띄우지 않는다.
    private func refreshAccess() async {
        let behavior = await pasteboard.accessBehavior, old = access
        access = switch behavior {
        case .alwaysAllow: .allowed
        case .alwaysDeny: .denied
        // 이 상태에서 읽으면 권한 창이 한 번 뜨고 .ask로 바뀐다. 그래서 사용자가 시작한 뒤에만 읽는다.
        case .default: defaults.bool(forKey: "clipboard.consented") ? .allowed : .needsConsent
        case .ask: .asksEveryTime
        @unknown default: .asksEveryTime
        }
        // 허용되면 바로 자주 확인한다. 기준을 새로 잡으므로 허용하기 전에 복사한 내용은 기록하지 않는다.
        if access == .allowed, old != .allowed, old != .unknown, loop != nil { startLoop() }
    }

    /// 사용자가 "기록 시작"을 눌렀을 때 한 번 읽어서, 필요하면 지금 권한 창이 뜨게 한다. 읽은 내용은 버린다.
    func consent() async {
        guard !isAskingAccess else { return }
        isAskingAccess = true
        defer { isAskingAccess = false }
        defaults.set(true, forKey: "clipboard.consented")
        await pasteboard.requestAccess()
        await refreshAccess()
    }

    // MARK: 사용자 동작

    func copy(_ item: ClipboardItem) async {
        if let image = item.image {
            guard let data = await images.load(image) else {
                fail(L10n.tr("이미지 파일을 찾지 못했습니다"))
                return
            }
            guard await write(data, as: .png, id: item.id) else { return }
        } else {
            guard await write(Data(item.text.utf8), as: .string, id: item.id) else { return }
        }
        if let current = items.first(where: { $0.id == item.id }) { moveToTop(current) }
    }

    func copy(_ snippet: Snippet) async {
        _ = await write(Data(snippet.text.utf8), as: .string, id: snippet.id)
    }

    /// 항목을 다른 형식으로 바꾼 글자를 복사한다. 기록은 원래 내용 그대로 둔다.
    func copy(_ text: String, from item: ClipboardItem) async {
        _ = await write(Data(text.utf8), as: .string, id: item.id)
    }

    func copyQR(_ image: CGImage) async -> Bool {
        guard let png = await QRCode.png(image) else {
            fail(L10n.tr("클립보드에 복사하지 못했습니다"))
            return false
        }
        return await write(png, as: .png, id: UUID())
    }

    func handle(_ action: HotKeys.Action) {
        if action == .plainText { Task { await stripFormatting() } }
    }

    /// 지금 클립보드를 글자만 남긴다. 사용자가 직접 요청한 동작이라 기록을 멈췄어도 한다.
    func stripFormatting() async {
        await refreshAccess()
        guard access == .allowed else {
            tell(access == .needsConsent
                ? L10n.tr("기록 시작을 먼저 눌러 주세요", en: "Start recording first")
                : L10n.tr("클립보드 접근을 허용해 주세요", en: "Allow clipboard access"), symbol: "lock.fill")
            return
        }
        // 직접 쓴 내용은 기록하지 않으므로, 방금 복사한 원문을 먼저 기록해야 빠지지 않는다.
        if loop != nil, !isPaused { await poll() }
        while readsInProgress > 0, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }

        switch await pasteboard.stripFormatting() {
        case .stripped: tell(L10n.tr("서식을 지웠습니다", en: "Formatting removed"))
        case .alreadyPlain: tell(L10n.tr("이미 서식이 없습니다", en: "Already plain text"))
        case .noText: tell(L10n.tr("복사한 글자가 없습니다", en: "No text to clean up"))
        case .file: tell(L10n.tr("파일은 그대로 두었습니다", en: "Files left as is"))
        case .marked: tell(L10n.tr("비밀 내용은 그대로 두었습니다", en: "Private item left as is"))
        case .changed: tell(L10n.tr("새 내용은 그대로 두었습니다", en: "New copy left as is"))
        case .failed: fail(L10n.tr("클립보드에 복사하지 못했습니다"))
        }
    }

    /// 접힌 노치 옆에 다 보이도록 짧게 쓴다.
    private func tell(_ text: String, symbol: String = "textformat") {
        notices.post(Notice(id: id, symbol: symbol, text: text))
    }

    private func write(_ data: Data, as type: NSPasteboard.PasteboardType, id: UUID) async -> Bool {
        guard await pasteboard.write(data, as: type) else {
            fail(L10n.tr("클립보드에 복사하지 못했습니다"))
            return false
        }
        problem = nil
        copiedID = id
        return true
    }

    func togglePin(_ item: ClipboardItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        var changed = items
        changed[index].pinned.toggle()
        commit(changed)
    }

    func delete(_ item: ClipboardItem) {
        commit(items.filter { $0.id != item.id })
    }

    var canClear: Bool { !items.isEmpty || hasUnreadableFiles }

    func clear(keepingPinned: Bool) {
        guard keepingPinned else { return eraseAll() }
        commit(items.filter(\.pinned))
        removeBackups(before: .distantFuture)
    }

    /// 읽지 못한 파일과 이미지까지 모두 지운다. 모듈이 꺼져 있어도 된다. 스니펫은 남긴다.
    func eraseAll() {
        problem = nil
        items = []
        do {
            try FileManager.default.removeItem(at: store.url)
            isLoaded = true
        } catch CocoaError.fileNoSuchFile {
            isLoaded = true
        } catch {
            fail(L10n.tr("클립보드 기록 파일을 지우지 못했습니다"))
        }
        removeBackups(before: .distantFuture)
        reportImageRemoval(images.removeAll(except: []))
        updateUnreadableFiles()
    }

    // MARK: 저장

    /// 읽지 못한 파일이 그대로 있으면 `false`. 저장하거나 화면을 열 때마다 다시 시도한다.
    private func load() -> Bool {
        guard !isLoaded else { return true }
        let saved = store.load()
        defer { updateUnreadableFiles() }
        if store.problem == .unreadable {
            fail(L10n.tr("이전 클립보드 기록을 읽지 못했습니다. 지금 복사하는 내용은 저장되지 않습니다"))
            return false
        }
        if hasUnreadableFiles { problem = nil }
        if store.problem == .corrupt { fail(L10n.tr("이전 클립보드 기록을 읽지 못해 따로 보관했습니다")) }
        // 읽지 못하는 동안 다시 복사한 항목은 합치고 고정 상태를 이어받는다.
        for item in saved ?? [] {
            if let same = items.firstIndex(where: { $0.text == item.text && $0.image == item.image }) {
                items[same].pinned = items[same].pinned || item.pinned
            } else {
                items.append(item)
            }
        }
        isLoaded = true
        removeOrphanImages()
        return true
    }

    private var cutoff: Date { now().addingTimeInterval(-Double(retentionDays) * 86_400) }

    private func moveToTop(_ item: ClipboardItem) {
        var item = item
        item.date = now()
        commit([item] + items.filter { $0.id != item.id })
    }

    /// 고정한 항목은 기간과 개수 제한에서 빠진다.
    private func withinLimits(_ items: [ClipboardItem]) -> [ClipboardItem] {
        var count = 0, bytes = 0, imageCount = 0
        return items.filter { item in
            if item.pinned { return true }
            guard item.date >= cutoff else { return false }
            if item.image != nil {
                imageCount += 1
                return imageCount <= maxImageCount
            }
            count += 1
            bytes += item.text.utf8.count
            return count <= maxCount && bytes <= Self.totalTextBytes
        }
    }

    private func expire() {
        if withinLimits(items).count != items.count { commit(items) }
    }

    private func expireAll() {
        expire()
        removeBackups(before: cutoff)
    }

    private func limitChanged(_ value: Int, _ key: String) {
        defaults.set(value, forKey: key)
        // 꺼져 있을 때는 목록이 비어 있을 수 있으므로 켤 때 적용한다.
        if loop != nil { expireAll() }
    }

    private func commit(_ changed: [ClipboardItem]) {
        var oldImages = Set(items.compactMap(\.image))
        items = changed
        let canSave = load()
        oldImages.formUnion(items.compactMap(\.image))
        items = withinLimits(items)
        guard canSave else { return }
        do {
            try store.save(items)
        } catch {
            fail(L10n.tr("클립보드 기록을 저장하지 못했습니다. 디스크 공간을 확인해 주세요"))
        }
        reportImageRemoval(images.remove(oldImages.subtracting(items.compactMap(\.image))))
    }

    private func reportImageRemoval(_ succeeded: Bool) {
        if !succeeded { fail(L10n.tr("기록에서 지운 이미지 파일을 삭제하지 못했습니다")) }
    }

    /// 읽지 못한 기록이 가리키는 이미지는 그 파일이 남아 있는 동안 지우지 않는다.
    private func removeOrphanImages() {
        guard isLoaded, backups.isEmpty else { return }
        reportImageRemoval(images.removeAll(except: Set(items.compactMap(\.image))))
    }

    private static let backupPrefix = "clipboard.corrupt-"

    /// JSONStore가 옆으로 옮겨 둔 읽을 수 없는 파일. 여기에도 복사한 내용이 남아 있다.
    private var backups: [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: store.url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(Self.backupPrefix) }
    }

    /// 보관한 때는 파일 이름에 있다. 수정한 날짜는 마지막으로 복사한 때라서, 보관하자마자 지울 수 있다.
    private func removeBackups(before date: Date) {
        let old = backups.filter {
            let time = Double($0.lastPathComponent.dropFirst(Self.backupPrefix.count).prefix(while: \.isNumber)) ?? 0
            return Date(timeIntervalSince1970: time) < date
        }
        guard !old.isEmpty else { return }
        for url in old {
            do { try FileManager.default.removeItem(at: url) } catch { fail(L10n.tr("읽을 수 없는 이전 기록 파일을 지우지 못했습니다")) }
        }
        removeOrphanImages()
        updateUnreadableFiles()
    }

    private func updateUnreadableFiles() { hasUnreadableFiles = !isLoaded || !backups.isEmpty }

    private func fail(_ text: String) {
        problem = text
        notices.post(Notice(id: id, symbol: "exclamationmark.triangle", text: text, priority: .alert))
    }
}
