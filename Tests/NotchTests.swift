import SwiftUI
import Testing
@testable import MyNotch

/// MacBook Pro(Mac17,2) 기본 해상도에서 실측한 값.
private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
private let sideArea = CGRect(x: 0, y: 950, width: 663.5, height: 32)

private func makeGeometry(_ frame: CGRect = screen) -> NotchGeometry? {
    NotchGeometry(screenFrame: frame, safeAreaTop: 32, leftArea: sideArea, rightArea: sideArea)
}

struct GeometryTests {
    @Test func measuredNotchIsRoundedOutward() throws {
        let geometry = try #require(makeGeometry())
        #expect(geometry.idleFrame == CGRect(x: 663, y: 950, width: 186, height: 32))
    }

    @Test func expandedFrameIsCenteredAndTouchesTop() throws {
        let geometry = try #require(makeGeometry())
        let frame = geometry.expandedFrame(.standard)
        #expect(frame.size == NotchLayout.expandedSize)
        #expect(frame.midX == geometry.idleFrame.midX)
        #expect(frame.maxY == screen.maxY)
        #expect(frame.contains(geometry.idleFrame))
    }

    @Test func wingsExtendOnlyTheirOwnSide() throws {
        let geometry = try #require(makeGeometry())
        #expect(geometry.collapsedFrame(left: 0, right: 0) == geometry.idleFrame)
        #expect(geometry.collapsedFrame(left: 60, right: 40) == CGRect(x: 603, y: 950, width: 286, height: 32))
    }

    @Test func screenWithOffsetOrigin() throws {
        let geometry = try #require(makeGeometry(screen.offsetBy(dx: -1512, dy: 200)))
        #expect(geometry.idleFrame == CGRect(x: -849, y: 1150, width: 186, height: 32))
    }

    @Test func screenWithoutNotch() {
        #expect(NotchGeometry(screenFrame: screen, safeAreaTop: 0, leftArea: nil, rightArea: nil) == nil)
    }

    /// 레벨과 크기는 macOS 27.3의 데스크탑과 전체화면에서 실측한 값.
    @Test func fullScreenIsToldApartFromAMaximizedWindow() throws {
        let geometry = try #require(makeGeometry())
        let menuBar = (layer: 24, bounds: CGRect(x: 0, y: 950, width: 1512, height: 32))
        let belowNotch = (layer: 0, bounds: CGRect(x: 0, y: 0, width: 1512, height: 950))
        let icons = (layer: -2_147_483_603, bounds: screen)
        let backdrop = (layer: -2_147_483_622, bounds: screen)
        let iconsElsewhere = (layer: -2_147_483_603, bounds: screen.offsetBy(dx: 1512, dy: 0))
        #expect(geometry.isFullScreen(windows: [menuBar, belowNotch, backdrop, iconsElsewhere]))
        #expect(geometry.isFullScreen(windows: [menuBar, backdrop]), "두 앱을 나눠 쓰는 Split View")
        #expect(!geometry.isFullScreen(windows: [menuBar, belowNotch, icons]))
        #expect(!geometry.isFullScreen(windows: [menuBar]))
    }

    // MARK: 노치가 없는 화면

    private static let external = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
    private let notched = ScreenInfo(
        frame: screen, visibleFrame: CGRect(x: 0, y: 60, width: 1512, height: 890), safeAreaTop: 32, leftArea: sideArea, rightArea: sideArea)
    private let plain = ScreenInfo(frame: external, visibleFrame: CGRect(x: -1920, y: -200, width: 1920, height: 1055))

    @Test func pillSitsBelowTheMenuBarOfASecondaryScreen() {
        let pill = NotchGeometry(pillOn: plain)
        #expect(pill.isPill)
        #expect(pill.idleFrame.maxY == 855 && pill.idleFrame.midX == -960)
        let expanded = pill.expandedFrame(.large)
        #expect(expanded.maxY == 855 && expanded.midX == -960)
        #expect(Self.external.contains(expanded))

        var hidden = plain
        hidden.visibleFrame = plain.frame
        #expect(NotchGeometry(pillOn: hidden).idleFrame.maxY == Self.external.maxY, "메뉴 막대를 자동으로 숨기면 화면 맨 위")
    }

    @Test func pillGrowsFromItsCenterOnlyWhenTheContentNeedsIt() {
        let pill = NotchGeometry(pillOn: plain)
        #expect(pill.collapsedFrame(left: 0, right: 0) == pill.idleFrame)
        #expect(pill.collapsedFrame(left: 40, right: 0) == pill.idleFrame)
        let wide = pill.collapsedFrame(left: 100, right: 60)
        #expect(wide.width == 160 && wide.midX == pill.idleFrame.midX && wide.maxY == pill.idleFrame.maxY)
    }

    @Test func screenFollowsTheChoice() throws {
        func frame(_ choice: ScreenChoice, _ screens: [ScreenInfo], _ point: CGPoint = .zero) -> CGRect? {
            NotchGeometry.choose(choice, among: screens, near: point)?.screenFrame
        }
        #expect(frame(.notch, [plain, notched]) == screen)
        #expect(frame(.notch, [plain]) == nil)
        #expect(frame(.main, [plain, notched]) == Self.external)
        #expect(frame(.main, []) == nil)
        #expect(frame(.pointer, [notched, plain], CGPoint(x: -10, y: 0)) == Self.external)
        #expect(frame(.pointer, [notched, plain], CGPoint(x: -10, y: Self.external.maxY)) == Self.external, "화면 맨 위 픽셀")
        #expect(frame(.pointer, [notched, plain], CGPoint(x: 9999, y: 9999)) == screen, "어느 화면에도 없으면 주 화면")
        #expect(NotchGeometry.choose(.main, among: [notched], near: .zero) == makeGeometry(), "노치가 있는 화면에서는 노치 모양")
        #expect(NotchGeometry.choose(.main, among: [plain], near: .zero)?.isPill == true)
    }

    @Test(arguments: [false, true]) func fullScreenIsDetectedWithoutANotch(hidesMenuBar: Bool) {
        var screen = plain
        if hidesMenuBar { screen.visibleFrame = plain.frame }
        let pill = NotchGeometry(pillOn: screen)
        let icons = (layer: -2_147_483_603, bounds: Self.external)
        let iconsElsewhere = (layer: -2_147_483_603, bounds: CGRect(x: 0, y: 0, width: 1512, height: 982))
        let filled = (layer: 0, bounds: Self.external)
        let belowMenuBar = (layer: 0, bounds: CGRect(x: -1920, y: -200, width: 1920, height: 1055))
        #expect(pill.isFullScreen(windows: [filled, iconsElsewhere]))
        #expect(pill.isFullScreen(windows: [belowMenuBar, iconsElsewhere]), "전체화면에서도 메뉴 막대를 보이게 한 설정")
        #expect(!pill.isFullScreen(windows: [belowMenuBar, icons]))
        #expect(!pill.isFullScreen(windows: [(layer: 0, bounds: CGRect(x: -1920, y: -200, width: 1920, height: 900))]))
    }

    @Test func screenChoiceIsKept() {
        let defaults = MemoryDefaults()
        let settings = AppSettings(defaults: defaults)
        #expect(settings.screenChoice == .notch)
        settings.screenChoice = .pointer
        #expect(AppSettings(defaults: defaults).screenChoice == .pointer)
        defaults.set("없는 값", forKey: "screenChoice")
        #expect(AppSettings(defaults: defaults).screenChoice == .notch)
    }
}

struct StateTests {
    @Test(arguments: [
        (NotchState.idle, NotchEvent.pointerEntered, NotchState.hovering),
        (.idle, .click, .pinned),
        (.idle, .covered, .suppressed),
        (.idle, .dismiss(pointerOverNotch: true), .idle),
        (.hovering, .pointerExited, .idle),
        (.hovering, .click, .pinned),
        (.pinned, .pointerExited, .pinned),
        (.pinned, .dismiss(pointerOverNotch: false), .idle),
        (.pinned, .dismiss(pointerOverNotch: true), .suppressed),
        (.suppressed, .pointerEntered, .suppressed),
        (.suppressed, .pointerExited, .idle),
        (.suppressed, .click, .pinned),
        (.idle, .dragEntered, .dropping(from: .idle)),
        (.pinned, .dragEntered, .dropping(from: .pinned)),
        (.dropping(from: .idle), .dragEntered, .dropping(from: .idle)),
        (.dropping(from: .idle), .pointerExited, .dropping(from: .idle)),
        (.dropping(from: .idle), .click, .dropping(from: .idle)),
        (.dropping(from: .idle), .dragCancelled, .idle),
        (.dropping(from: .suppressed), .dragCancelled, .suppressed),
        (.dropping(from: .hovering), .dragCancelled, .hovering),
        (.dropping(from: .pinned), .dragCancelled, .pinned),
        (.dropping(from: .idle), .dropped, .hovering),
        (.dropping(from: .pinned), .dropped, .pinned),
        (.idle, .dropped, .idle),
    ])
    func transition(from: NotchState, event: NotchEvent, to: NotchState) {
        #expect(from.next(event) == to)
    }
}

struct WingTests {
    let music = CompactContent(symbol: "music.note", text: "곡")
    let timer = CompactContent(symbol: "timer", text: "24:59")

    @Test func noticeAloneBeatsModulesAndOnlyTwoModulesFit() {
        #expect(Wing.choose(notice: nil, modules: []).isEmpty)
        #expect(Wing.choose(notice: nil, modules: [music, timer, music]).map(\.content) == [music, timer])
        let notice = Notice(id: "n", symbol: "bolt", text: "충전 시작")
        #expect(Wing.choose(notice: notice, modules: [music, timer]).map(\.content)
            == [CompactContent(symbol: "bolt", text: "충전 시작")])
    }

    @Test func widthFollowsTextUpToALimit() {
        let short = Wing(music, maxWidth: 110)
        let long = Wing(CompactContent(symbol: "music.note", text: String(repeating: "긴 제목 ", count: 20)), maxWidth: 110)
        #expect(short.width < long.width)
        #expect(long.width == 110)
        let volume = Notice(id: "v", symbol: "speaker.fill", text: "60%", level: 0.6)
        #expect(Wing.choose(notice: volume, modules: []).first.map { $0.content.level == 0.6 && $0.width > Wing(CompactContent(symbol: "speaker.fill", text: "60%"), maxWidth: 170).width } == true)
        // 숫자가 바뀔 때마다 창 크기가 흔들리지 않아야 한다.
        #expect(Wing(timer, maxWidth: 110).width == Wing(CompactContent(symbol: "timer", text: "11:11"), maxWidth: 110).width)
    }
}

/// 다른 앱(또는 이 앱)에서 끌고 온 드래그.
final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: .init("MyNotchTests.\(UUID().uuidString)"))
    let draggingSource: Any?
    var draggingSourceOperationMask: NSDragOperation = [.copy, .move, .generic]

    init(_ items: [any NSPasteboardWriting], source: Any? = nil) {
        draggingSource = source
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(items)
    }

    isolated deinit { draggingPasteboard.releaseGlobally() }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSequenceNumber: Int { 0 }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

/// 실제 NSPanel에 이벤트를 넣어 창 크기와 키보드 포커스를 확인한다.
@Suite(.serialized)
final class PanelTests {
    final class Environment {
        var pointer = CGPoint.zero
        var isMouseDown = false
        var reducesMotion = false
        var geometry: NotchGeometry?
        var windows: [(layer: Int, bounds: CGRect)] = []
    }

    let storage = TemporaryDefaults()
    let environment = Environment()
    let geometry: NotchGeometry
    let settings: AppSettings
    let notices = NoticeCenter()
    let first = FakeModule("first")
    let files = FakeDropModule("files")
    let registry: ModuleRegistry
    let controller: NotchController

    private var panel: NotchPanel { controller.panel }
    private var overNotch: CGPoint { CGPoint(x: geometry.idleFrame.midX, y: geometry.idleFrame.midY) }
    private var expandedFrame: CGRect { geometry.expandedFrame(.standard) }

    init() throws {
        geometry = try #require(NotchGeometry.current(), "노치가 있는 Mac에서만 실행 가능")
        settings = AppSettings(defaults: storage.defaults)
        settings.openDelay = 0
        settings.closeDelay = 0
        settings.animationSpeed = .off
        registry = ModuleRegistry(modules: [first, files], defaults: storage.defaults)
        controller = NotchController(registry: registry, settings: settings, notices: notices)
        environment.geometry = geometry
        controller.findGeometry = { [environment] in environment.geometry }
        controller.pointerLocation = { [environment] in environment.pointer }
        controller.isMouseDown = { [environment] in environment.isMouseDown }
        controller.windowsOnScreen = { [environment] in environment.windows }
        controller.reducesMotion = { [environment] in environment.reducesMotion }
        controller.start()
    }

    isolated deinit { controller.stop() }

    /// 고정한 채 화면이 꺼지면 카메라와 측정이 계속 돌 수 있다.
    @Test func closesAndStopsMovingWhileTheDisplaySleeps() {
        controller.click()
        #expect(controller.state == .pinned && controller.isSeen)
        controller.screenSlept()
        #expect(controller.state == .idle && !controller.isSeen)
        controller.screenWoke()
        #expect(controller.isSeen)
    }

    /// 메뉴가 열려 있어 바로 닫지 못해도, 화면이 꺼져 있는 동안에는 끝나는 대로 닫는다.
    @Test func displaySleepClosesAfterAnOpenMenuEnds() async throws {
        hover()
        let menu = NSMenu()
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        controller.screenSlept()
        #expect(controller.state == .hovering)
        controller.screenWoke()
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        try await Task.sleep(for: .milliseconds(250))
        #expect(controller.state == .hovering, "그 사이 화면이 켜졌으면 닫지 않음")

        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        controller.screenSlept()
        #expect(controller.state == .hovering)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        try await waitUntil { !controller.state.isExpanded }
    }

    /// 공유 메뉴를 띄워 둔 채 화면이 꺼지면 메뉴와 함께 노치도 닫는다.
    @Test func displaySleepClosesTheShareMenu() async throws {
        controller.click()
        SharePicker.shared.show([URL(filePath: "/System/Library/CoreServices/SystemVersion.plist")], from: try #require(panel.contentView))
        #expect(SharePicker.shared.isOpen)
        controller.screenSlept()
        #expect(!SharePicker.shared.isOpen)
        try await waitUntil { controller.state == .idle }
    }

    // MARK: 앱별 탭과 단축키

    @Test func openingFollowsTheActiveAppAndTheHotKeyOnlyBorrowsATab() {
        var app = "x"
        let context = ContextSwitcher(defaults: storage.defaults, frontmostApp: { app })
        context.set("files", for: "x")
        controller.context = context
        hover()
        #expect(registry.selected?.id == "files" && files.calls.last == "open")
        controller.dismiss()

        app = "y"
        environment.pointer = .zero
        controller.pointerExited()
        controller.open("files")
        #expect(controller.state == .pinned && registry.selected?.id == "files")
        controller.toggle()
        #expect(controller.state == .idle)
        controller.toggle()
        #expect(controller.state == .pinned && registry.selected?.id == "first")
        // 이미 펼친 채로 열면 탭만 바꾼다.
        controller.open("files")
        #expect(controller.state == .pinned && registry.selected?.id == "files")
        controller.dismiss()
    }

    /// 화면이 `didOpen()`보다 먼저 나타나면 지난번 상태를 보여 주거나 포커스 요청을 잃는다.
    @Test func moduleOpensBeforeItsViewAppears() async throws {
        for module in [first, files] {
            module.view = AnyView(Color.clear.onAppear { module.calls.append("appear") })
        }
        hover()
        try await waitUntil { first.calls.contains("appear") }
        #expect(first.calls == ["open", "appear"])
        controller.select("files")
        try await waitUntil { files.calls.contains("appear") }
        #expect(files.calls == ["open", "appear"])

        // 펼친 채로 단축키로 다른 탭을 열 때.
        controller.open("first")
        try await waitUntil { first.calls.count == 4 }
        #expect(first.calls == ["open", "appear", "open", "appear"])
        environment.pointer = .zero
        controller.dismiss()

        // 접힌 채로 단축키로 열 때와 파일을 놓을 때.
        controller.open("files")
        try await waitUntil { files.calls.count == 4 }
        controller.dismiss()
        try await waitUntil { controller.state == .idle }
        #expect(controller.dragEntered())
        controller.dragMoved(to: CGPoint(x: 40, y: 10))
        #expect(controller.dragLocation == CGPoint(x: 40, y: controller.windowFrame.height - 10), "좌상단 원점으로 바꾼다")
        #expect(controller.drop([file]))
        #expect(controller.dragLocation == nil)
        try await waitUntil { files.calls.count == 7 }
        #expect(files.calls == ["open", "appear", "open", "appear", "receive", "open", "appear"])
    }

    /// 전체화면이 된 것을 모르는 채로 펼쳐져 있을 때 단축키로 다른 탭을 여는 경우.
    @Test func hotKeyDoesNotOpenAModuleThatEndsUpHidden() {
        hover()
        settings.hidesInFullScreen = true
        environment.windows = [(layer: 0, bounds: geometry.screenFrame)]
        controller.open("files")
        #expect(!controller.isVisible && controller.state == .idle)
        #expect(files.calls.isEmpty)
    }

    /// 앱의 실행기 단축키와 같은 순서로 부른다.
    @Test(arguments: [false, true]) func launcherHotKeyFocusesTheSearchField(isOpen: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let workspace = WorkspaceModule(
            notices: notices, scripts: ScriptLibrary(directory: folder), directory: folder, open: { _ in },
            windowClient: WindowClient(isTrusted: { false }, requestTrust: {}, frames: { _ in [] }, place: { _, _ in .done }),
            screens: { [] }, scan: { [] })
        let registry = ModuleRegistry(modules: [first, workspace], defaults: MemoryDefaults())
        let controller = NotchController(registry: registry, settings: settings, notices: notices)
        controller.findGeometry = { [geometry] in geometry }
        controller.pointerLocation = { [environment] in environment.pointer }
        controller.windowsOnScreen = { [] }
        self.controller.stop()
        controller.start()
        defer { controller.stop() }
        if isOpen { controller.click() }

        workspace.focusLauncher()
        controller.open("workspace")
        #expect(controller.state == .pinned)
        try await waitUntil { controller.panel.firstResponder is NSTextView }
        #expect(controller.panel.isKeyWindow && !workspace.wantsFocus)
        let editor = try #require(controller.panel.firstResponder as? NSTextView)
        editor.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitUntil { workspace.query == "a" }

        // 직접 연 것이 아니면 지난 검색어를 비우고 포커스를 요청하지 않는다.
        controller.dismiss()
        controller.open("workspace")
        #expect(workspace.query.isEmpty && !workspace.wantsFocus)
    }

    // MARK: 위치

    @Test func idlePanelMatchesNotchAboveMenuBar() {
        #expect(panel.frame == geometry.idleFrame)
        #expect(panel.level > .mainMenu)
        #expect(panel.isVisible)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
    }

    @Test func followsTheNotchedScreen() throws {
        hover()
        environment.geometry = nil
        screenChanged()
        #expect(!panel.isVisible)
        #expect(controller.state == .idle)
        notices.post(Notice(id: "n", symbol: "bolt", text: "충전"))
        #expect(!panel.isVisible)
        notices.cancel(id: "n")

        environment.pointer = .zero
        let moved = try #require(NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1280, height: 800), safeAreaTop: 30,
            leftArea: CGRect(x: 0, y: 0, width: 550, height: 30), rightArea: CGRect(x: 0, y: 0, width: 550, height: 30)))
        environment.geometry = moved
        screenChanged()
        #expect(panel.isVisible)
        #expect(panel.frame == moved.idleFrame)

        // 절전에서 깨어날 때 다른 프로세스가 창을 옮겨 놓은 경우.
        panel.setFrame(CGRect(x: 10, y: 10, width: 50, height: 50), display: false)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(panel.frame == moved.idleFrame)
    }

    /// 화면 밖 좌표의 두 화면을 쓴다. 포인터만 움직였을 때는 옮기지 않고, 펼친 동안에도 옮기지 않는다.
    @Test func pillFollowsThePointerOnlyWhenSomethingElseChanges() async throws {
        let left = CGRect(x: -9000, y: -9000, width: 1600, height: 900), right = left.offsetBy(dx: 1600, dy: 0)
        let screens = [left, right].map { ScreenInfo(frame: $0, visibleFrame: $0.insetBy(dx: 0, dy: 12).offsetBy(dx: 0, dy: -12)) }
        let pills = screens.map { NotchGeometry(pillOn: $0) }
        controller.findGeometry = { [unowned controller, settings] in .choose(settings.screenChoice, among: screens, near: controller.anchor) }
        environment.pointer = CGPoint(x: left.midX, y: left.midY)
        screenChanged()
        #expect(!panel.isVisible, "노치가 있는 화면만 쓰는 기본값")

        settings.screenChoice = .pointer
        try await waitUntil { panel.frame == pills[0].idleFrame }
        #expect(panel.isVisible)

        environment.pointer = CGPoint(x: right.midX, y: right.midY)
        notices.post(Notice(id: "n", symbol: "bolt", text: "충전 중인 배터리"))
        try await waitUntil { panel.frame.width > pills[0].idleFrame.width }
        #expect(abs(panel.frame.midX - pills[0].idleFrame.midX) < 1)
        notices.cancel(id: "n")
        try await waitUntil { panel.frame == pills[0].idleFrame }

        appActivated()
        #expect(panel.frame == pills[1].idleFrame)

        // 단축키로 열면 포인터가 있는 화면에서 열리고, 앱이나 화면 구성이 바뀌어도 그 자리에 있다.
        environment.pointer = CGPoint(x: left.midX, y: left.midY)
        controller.open("files")
        #expect(controller.state == .pinned && panel.frame == pills[0].expandedFrame(.standard))
        environment.pointer = CGPoint(x: right.midX, y: right.midY)
        appActivated()
        spaceChanged()
        screenChanged()
        #expect(controller.state == .pinned && panel.frame == pills[0].expandedFrame(.standard))
        controller.dismiss()
        #expect(panel.frame == pills[0].idleFrame)
        // 다른 화면의 앱을 눌러 닫힌 경우에는 잠시 뒤 따라간다.
        try await waitUntil { panel.frame == pills[1].idleFrame }

        settings.screenChoice = .main
        try await waitUntil { panel.frame == pills[0].idleFrame }
    }

    @Test func manualHideStaysHiddenUntilShown() {
        controller.isHidden = true
        #expect(!panel.isVisible)
        screenChanged()
        #expect(!panel.isVisible)
        controller.isHidden = false
        #expect(panel.isVisible)
        #expect(panel.frame == geometry.idleFrame)
    }

    @Test func fullScreenHidesOnlyWhenAsked() async throws {
        environment.windows = [(layer: 0, bounds: geometry.screenFrame)]
        spaceChanged()
        #expect(panel.isVisible)
        settings.hidesInFullScreen = true
        try await waitUntil { !panel.isVisible }
        environment.windows = []
        spaceChanged()
        #expect(panel.isVisible)
    }

    /// 보이지 않는 모듈이 열리면 권한 창만 갑자기 뜬다.
    @Test func openingFromTheMenuDoesNothingWhileHiddenInFullScreen() {
        settings.hidesInFullScreen = true
        environment.windows = [(layer: 0, bounds: geometry.screenFrame)]
        // 전체화면이 된 것을 아직 모를 때도, 알고 난 뒤에도 같다.
        controller.click()
        #expect(!controller.isVisible)
        controller.click()
        #expect(controller.state == .idle)
        #expect(!panel.isVisible)
        #expect(!panel.isKeyWindow)
        #expect(first.calls.isEmpty)

        environment.windows = []
        spaceChanged()
        #expect(controller.isVisible)
        controller.click()
        #expect(controller.state == .pinned)
        #expect(first.calls == ["open"])
    }

    // MARK: hover

    @Test func hoverExpandsWithoutTakingFocus() async throws {
        hover()
        #expect(panel.frame == expandedFrame)
        #expect(!panel.canBecomeKey)
        #expect(!panel.isKeyWindow)
        #expect(first.calls == ["open"])

        controller.pointerExited()
        #expect(controller.state == .hovering, "창 크기 변경으로 생긴 가짜 exit는 무시")

        environment.pointer = .zero
        controller.pointerExited()
        try await waitUntil { controller.state == .idle }
        #expect(panel.frame == geometry.idleFrame)
    }

    @Test func passingOverTheNotchDoesNotOpenIt() async throws {
        settings.openDelay = 0.1
        environment.pointer = overNotch
        controller.pointerEntered()
        #expect(controller.state == .idle)
        environment.pointer = .zero
        controller.pointerExited()
        try await Task.sleep(for: .milliseconds(200))
        #expect(controller.state == .idle)

        environment.pointer = overNotch
        controller.pointerEntered()
        try await waitUntil { controller.state == .hovering }
    }

    @Test func comingBackWithinTheGracePeriodKeepsItOpen() async throws {
        settings.closeDelay = 0.15
        hover()
        environment.pointer = .zero
        controller.pointerExited()
        #expect(controller.state == .hovering)
        environment.pointer = overNotch
        controller.pointerEntered()
        try await Task.sleep(for: .milliseconds(300))
        #expect(controller.state == .hovering)

        environment.pointer = .zero
        controller.pointerExited()
        try await waitUntil { controller.state == .idle }
    }

    @Test func dismissingUnderThePointerWaitsForItToLeave() {
        hover()
        controller.dismiss()
        #expect(controller.state == .suppressed)
        controller.pointerEntered()
        #expect(controller.state == .suppressed)
        environment.pointer = .zero
        controller.pointerExited()
        hover()
        #expect(controller.state == .hovering)
    }

    @Test func openMenuKeepsThePanelOpen() async throws {
        hover()
        let menu = NSMenu()
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        environment.pointer = .zero
        controller.pointerExited()
        try await Task.sleep(for: .milliseconds(150))
        #expect(controller.state == .hovering)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        try await waitUntil { controller.state == .idle }
    }

    // MARK: 포커스와 클릭

    @Test func clickTakesKeyFocusAndEscapeCloses() async throws {
        try await deactivate()
        try click(CGPoint(x: 5, y: 5))
        try await waitUntil { controller.state == .pinned }
        #expect(panel.isKeyWindow)
        // NSApp.isActive는 패널이 키 포커스만 받아도 true가 되므로 전면 앱 여부로 판단한다.
        try await Task.sleep(for: .milliseconds(300))
        #expect(!isFrontmost, "기존 앱이 전면에 남아야 함")

        panel.sendEvent(try key("\u{1b}", code: 53))
        #expect(controller.state == .idle)
        #expect(!panel.isKeyWindow)
        #expect(panel.frame == geometry.idleFrame)
        #expect(panel.isVisible)
    }

    @Test func losingKeyFocusCloses() async throws {
        try click(CGPoint(x: 5, y: 5))
        try await waitUntil { controller.state == .pinned }
        panel.resignKey()
        #expect(controller.state == .idle)
    }

    @Test func controlsWorkWithoutPinning() async throws {
        let model = ControlModel()
        first.view = AnyView(ControlsView(model: model))
        hover()
        try await Task.sleep(for: .milliseconds(100))
        #expect(panel.contentView?.subviews.first?.acceptsFirstMouse(for: nil) == true)

        try click(module: ControlsView.button)
        try await waitUntil { model.presses == 1 }
        try click(module: ControlsView.toggle)
        try await waitUntil { model.isOn }
        try click(module: ControlsView.slider)
        try await waitUntil { model.value != 0 }
        #expect(controller.state == .hovering)
        #expect(!panel.isKeyWindow)

        try click(module: ControlsView.empty)
        try await waitUntil { controller.state == .pinned }
        #expect(panel.isKeyWindow)
        #expect(first.calls == ["open"], "hover에서 고정으로 바뀔 때는 다시 연 것이 아님")
    }

    @Test(arguments: [ControlsView.field, ControlsView.editor])
    func clickingATextFieldPinsAndTypes(position: CGPoint) async throws {
        try await deactivate()
        let model = ControlModel()
        first.view = AnyView(ControlsView(model: model))
        hover()
        try await Task.sleep(for: .milliseconds(100))
        NSApp.postEvent(try mouse(.leftMouseUp, at: window(position)), atStart: false)
        panel.sendEvent(try mouse(.leftMouseDown, at: window(position)))
        #expect(controller.state == .pinned)
        #expect(panel.isKeyWindow)
        #expect(!isFrontmost)

        // 키 이벤트로 넣으면 한글 입력기가 켜져 있을 때 결과가 달라진다.
        let editor = try #require(panel.firstResponder as? NSTextView)
        editor.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitUntil { model.text + model.body == "a" }

        environment.pointer = .zero
        panel.sendEvent(try key("\u{1b}", code: 53))
        try await waitUntil { controller.state == .idle }
        #expect(!panel.isKeyWindow)
    }

    /// 화면이 사라질 때 저장하는 메모가 조합 중이던 마지막 글자를 잃지 않아야 한다.
    @Test func closingKeepsTheSyllableBeingComposed() async throws {
        let model = ControlModel()
        first.view = AnyView(ControlsView(model: model))
        hover()
        try await Task.sleep(for: .milliseconds(100))
        NSApp.postEvent(try mouse(.leftMouseUp, at: window(ControlsView.field)), atStart: false)
        panel.sendEvent(try mouse(.leftMouseDown, at: window(ControlsView.field)))
        let editor = try #require(panel.firstResponder as? NSTextView)
        let end = NSRange(location: NSNotFound, length: 0)
        editor.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: end)
        #expect(editor.hasMarkedText())
        controller.dismiss()
        #expect(model.text == "한")
    }

    /// 모듈이 띄운 확인 창이 포커스를 가져가도 노치가 닫히면 안 된다.
    @Test func confirmationSheetKeepsThePanelPinned() async throws {
        controller.click()
        environment.pointer = .zero
        let sheet = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        panel.beginSheet(sheet) { _ in }
        try await waitUntil { panel.attachedSheet != nil }
        try await Task.sleep(for: .milliseconds(200))
        #expect(controller.state == .pinned)
        panel.endSheet(sheet)
        sheet.orderOut(nil)
        try await waitUntil { panel.isKeyWindow || controller.state == .idle }
    }

    @Test func hoverClosesEvenWhenMouseExitedIsMissed() async throws {
        hover()
        #expect(controller.state == .hovering)
        // Simulate an early/dropped mouseExited while pointer is still inside (e.g. tooltip or overlapping window).
        controller.pointerExited()
        #expect(controller.state == .hovering)
        environment.pointer = .zero
        try await waitUntil { controller.state == .idle }
    }

    @Test func clickingOutsideWhileHoveringDismissesImmediately() async throws {
        settings.closeDelay = 1.0
        hover()
        #expect(controller.state == .hovering)
        let menu = NSMenu()
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        environment.pointer = .zero
        controller.outsideClick()
        #expect(controller.state == .hovering)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        controller.outsideClick()
        #expect(controller.state == .idle)
    }

    @Test func nonInteractiveTooltipChildWindowDoesNotBlockHoverClose() async throws {
        hover()
        let tooltip = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 120, height: 24), styleMask: .borderless, backing: .buffered, defer: false)
        tooltip.isReleasedWhenClosed = false
        tooltip.ignoresMouseEvents = true
        panel.addChildWindow(tooltip, ordered: .above)
        tooltip.orderFrontRegardless()
        defer {
            panel.removeChildWindow(tooltip)
            tooltip.orderOut(nil)
        }
        environment.pointer = .zero
        try await waitUntil { controller.state == .idle }
    }

    // MARK: 탭

    @Test func commandNumberSwitchesTabsAndOnlyThatModuleOpens() async throws {
        controller.click()
        #expect(first.calls == ["open"])
        try await Task.sleep(for: .milliseconds(100))
        #expect(panel.performKeyEquivalent(with: try key("2", code: 19, modifiers: .command)))
        try await waitUntil { files.calls == ["open"] }
        #expect(registry.selected?.id == "files")

        controller.select("files")
        #expect(files.calls == ["open"], "이미 보이는 탭을 다시 누르면 아무 일도 없음")
        environment.pointer = .zero
        controller.dismiss()
        controller.select("first")
        #expect(first.calls == ["open"], "접혀 있을 때는 열린 것이 아님")
    }

    // MARK: 접힌 상태의 정보

    @Test func wingsAppearShrinkAndCanBeTurnedOff() async throws {
        first.compact = CompactContent(symbol: "timer", text: "24:59")
        try await waitUntil { panel.frame.width > geometry.idleFrame.width }
        let left = Wing(CompactContent(symbol: "timer", text: "24:59"), maxWidth: 110).width
        #expect(panel.frame == geometry.collapsedFrame(left: left, right: 0))

        files.compact = CompactContent(symbol: "tray", text: "3")
        try await waitUntil { panel.frame.maxX > geometry.idleFrame.maxX }
        registry.setEnabled("first", false)
        try await waitUntil { panel.frame.maxX == geometry.idleFrame.maxX }

        settings.showsCompact = false
        try await waitUntil { panel.frame == geometry.idleFrame }
    }

    @Test func noticesReplaceWingsButNeverExpand() async throws {
        first.compact = CompactContent(symbol: "timer", text: "24:59")
        notices.post(Notice(id: "a", symbol: "bell", text: "타이머 완료", priority: .alert))
        try await waitUntil { controller.wings.first?.content.symbol == "bell" }
        #expect(controller.wings.count == 1)
        #expect(controller.state == .idle)
        #expect(panel.frame.height == geometry.idleFrame.height)
        #expect(first.calls.isEmpty)
        notices.cancel(id: "a")
        try await waitUntil { controller.wings.first?.content.symbol == "timer" }
    }

    @Test func noticesStillAppearWithCompactContentTurnedOff() async throws {
        settings.showsCompact = false
        first.compact = CompactContent(symbol: "timer", text: "24:59")
        notices.post(Notice(id: "a", symbol: "battery.25percent", text: "배터리 부족", priority: .alert))
        try await waitUntil { controller.wings.map(\.content.symbol) == ["battery.25percent"] }
        #expect(panel.frame.width > geometry.idleFrame.width)
        notices.cancel(id: "a")
        try await waitUntil { panel.frame == geometry.idleFrame }
        #expect(controller.wings.isEmpty)
    }

    /// 포인터가 노치 옆 메뉴 막대에 가만히 있을 때 알림이 나타나 포인터를 덮는 경우.
    @Test func noticeGrowingUnderThePointerDoesNotOpen() async throws {
        environment.pointer = CGPoint(x: geometry.idleFrame.minX - 10, y: overNotch.y)
        notices.post(Notice(id: "a", symbol: "bell", text: "타이머 완료"))
        try await waitUntil { panel.frame.contains(environment.pointer) }
        controller.pointerEntered()
        #expect(controller.state == .suppressed)
        notices.cancel(id: "a")
        try await waitUntil { controller.state == .idle }
        hover()
        #expect(controller.state == .hovering)
    }

    @Test func hoveringAWingOpensToo() async throws {
        first.compact = CompactContent(symbol: "timer", text: "24:59")
        try await waitUntil { panel.frame.width > geometry.idleFrame.width }
        environment.pointer = CGPoint(x: panel.frame.minX + 5, y: overNotch.y)
        controller.pointerEntered()
        #expect(controller.state == .hovering)
    }

    // MARK: 드롭

    private let file = URL(filePath: "/tmp/mynotch-test.pdf")
    private var dropView: NSView { panel.contentView! }

    @Test func droppingAFileOpensTheReceivingModule() async throws {
        let drag = FakeDrag([file as NSURL])
        #expect(dropView.draggingEntered(drag) == .copy, "이동은 제안하지 않음")
        #expect(controller.state == .dropping(from: .idle))
        #expect(panel.frame == expandedFrame)
        #expect(!panel.isKeyWindow)
        #expect(files.calls.isEmpty)

        environment.pointer = overNotch
        #expect(dropView.performDragOperation(drag))
        dropView.draggingEnded(drag)
        #expect(files.received == [[file]])
        #expect(files.calls == ["receive", "open"])
        #expect(registry.selected?.id == "files")
        #expect(controller.state == .hovering)

        // 드래그로 들어온 포인터에는 mouseExited가 오지 않는다.
        environment.pointer = .zero
        try await waitUntil { controller.state == .idle }
    }

    @Test func leavingWithTheFileRestoresThePreviousState() async throws {
        let drag = FakeDrag([file as NSURL])
        _ = dropView.draggingEntered(drag)
        dropView.draggingExited(drag)
        #expect(controller.state == .idle)
        #expect(panel.frame == geometry.idleFrame)

        controller.click()
        _ = dropView.draggingEntered(drag)
        #expect(controller.state == .dropping(from: .pinned))
        dropView.draggingEnded(drag)
        #expect(controller.state == .pinned)
        #expect(panel.isKeyWindow)
        #expect(first.calls == ["open"])
        #expect(files.received.isEmpty)
    }

    @Test func unsupportedDragsAreRefused() {
        #expect(dropView.draggingEntered(FakeDrag(["글자" as NSString])) == [])
        #expect(dropView.draggingEntered(FakeDrag([NSURL(string: "https://example.com")!])) == [])
        #expect(dropView.draggingEntered(FakeDrag([file as NSURL], source: self)) == [], "이 앱에서 꺼낸 파일")
        let moveOnly = FakeDrag([file as NSURL])
        moveOnly.draggingSourceOperationMask = .move
        #expect(dropView.draggingEntered(moveOnly) == [])
        registry.setEnabled("files", false)
        #expect(dropView.draggingEntered(FakeDrag([file as NSURL])) == [])
        #expect(controller.state == .idle)
    }

    @Test func draggingOutDoesNotCloseUntilReleased() async throws {
        hover()
        environment.isMouseDown = true
        panel.sendEvent(try mouse(.leftMouseDown, at: CGPoint(x: 5, y: 5)))
        environment.pointer = .zero
        controller.pointerExited()
        try await Task.sleep(for: .milliseconds(200))
        #expect(controller.state == .hovering)
        environment.isMouseDown = false
        try await waitUntil { controller.state == .idle }
    }

    @Test func losingFocusWhileDraggingOutClosesAfterRelease() async throws {
        controller.click()
        environment.isMouseDown = true
        panel.sendEvent(try mouse(.leftMouseDown, at: CGPoint(x: 5, y: 5)))
        panel.orderOut(nil)
        #expect(controller.state == .pinned)
        // 닫기 대기가 시작된 뒤 패널 바깥에서 놓으면 exit가 함께 온다.
        try await Task.sleep(for: .milliseconds(150))
        environment.pointer = .zero
        environment.isMouseDown = false
        controller.pointerExited()
        try await waitUntil { controller.state == .idle }
    }

    // MARK: 외형

    @Test func appearanceSettingsApplyImmediately() async throws {
        hover()
        settings.panelSize = .large
        try await waitUntil { panel.frame == geometry.expandedFrame(.large) }
        #expect(panel.sharingType == .readOnly)
        settings.hidesFromCapture = true
        try await waitUntil { panel.sharingType == .none }
    }

    @Test func animationShrinksTheWindowLastAndRespectsReduceMotion() async throws {
        settings.animationSpeed = .fast
        hover()
        #expect(panel.frame == expandedFrame, "커질 때는 창이 먼저 커짐")
        #expect(controller.animation != nil)
        environment.pointer = .zero
        controller.dismiss()
        #expect(controller.frame == geometry.idleFrame)
        #expect(panel.frame == expandedFrame, "줄어드는 도형이 잘리지 않아야 함")

        // 줄어드는 창 위지만 노치 바깥이면 다시 열리지 않는다.
        environment.pointer = CGPoint(x: expandedFrame.minX + 10, y: expandedFrame.minY + 10)
        controller.pointerEntered()
        #expect(controller.state == .idle)
        try await waitUntil { panel.frame == geometry.idleFrame }

        environment.reducesMotion = true
        hover()
        #expect(controller.animation == nil)
        controller.dismiss()
        #expect(panel.frame == geometry.idleFrame)
    }

    // MARK: 도우미

    private func hover() {
        environment.pointer = overNotch
        controller.pointerEntered()
    }

    private func screenChanged() {
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func appActivated() {
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    private func spaceChanged() {
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    private var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    /// 테스트 호스트는 활성 상태로 시작하므로 먼저 비활성화한다.
    private func deactivate() async throws {
        // deactivate()는 다른 테스트가 앱을 활성화한 뒤에는 듣지 않아 앱을 숨긴다. 패널은 숨겨지지 않는다.
        NSApp.hide(nil)
        for _ in 0..<40 where isFrontmost { try await Task.sleep(for: .milliseconds(50)) }
        try #require(!isFrontmost)
    }

    private func click(module position: CGPoint) throws { try click(window(position)) }

    /// 모듈 화면 좌표(좌상단 원점)를 창 좌표(좌하단 원점)로 바꾼다.
    private func window(_ position: CGPoint) -> CGPoint {
        let content = NotchLayout.content(in: panel.frame.size, notchHeight: geometry.idleFrame.height)
        return CGPoint(x: content.minX + position.x, y: panel.frame.height - content.minY - position.y)
    }

    private func click(_ location: CGPoint) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { panel.sendEvent(try mouse(type, at: location)) }
    }

    private func mouse(_ type: NSEvent.EventType, at location: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func key(_ character: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: character,
            charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
    }
}

@Observable
final class ControlModel {
    var presses = 0
    var isOn = false
    var value = 0.0
    var text = ""
    var body = ""
}

struct ControlsView: View {
    nonisolated static let button = CGPoint(x: 60, y: 30)
    nonisolated static let toggle = CGPoint(x: 160, y: 30)
    nonisolated static let slider = CGPoint(x: 300, y: 30)
    nonisolated static let field = CGPoint(x: 100, y: 90)
    nonisolated static let editor = CGPoint(x: 300, y: 90)
    nonisolated static let empty = CGPoint(x: 500, y: 190)

    @Bindable var model: ControlModel

    var body: some View {
        ZStack {
            Button("버튼") { model.presses += 1 }.position(Self.button)
            Toggle("", isOn: $model.isOn).toggleStyle(.switch).labelsHidden().position(Self.toggle)
            Slider(value: $model.value).frame(width: 120).position(Self.slider)
            TextField("", text: $model.text).frame(width: 120).position(Self.field)
            TextEditor(text: $model.body).frame(width: 120, height: 60).position(Self.editor)
        }
    }
}
