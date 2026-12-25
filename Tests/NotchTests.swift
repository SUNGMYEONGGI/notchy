import AppKit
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
        #expect(geometry.expandedFrame.midX == geometry.idleFrame.midX)
        #expect(geometry.expandedFrame.maxY == screen.maxY)
        #expect(geometry.expandedFrame.contains(geometry.idleFrame))
    }

    @Test func screenWithOffsetOrigin() throws {
        let geometry = try #require(makeGeometry(screen.offsetBy(dx: -1512, dy: 200)))
        #expect(geometry.idleFrame == CGRect(x: -849, y: 1150, width: 186, height: 32))
    }

    @Test func screenWithoutNotch() {
        #expect(NotchGeometry(screenFrame: screen, safeAreaTop: 0, leftArea: nil, rightArea: nil) == nil)
    }
}

struct StateTests {
    @Test(arguments: [
        (NotchState.idle, NotchEvent.pointerEntered, NotchState.hovering),
        (.idle, .click, .pinned),
        (.hovering, .pointerExited, .idle),
        (.hovering, .click, .pinned),
        (.pinned, .pointerExited, .pinned),
        (.pinned, .dismiss(pointerOverNotch: false), .idle),
        (.pinned, .dismiss(pointerOverNotch: true), .suppressed),
        (.suppressed, .pointerEntered, .suppressed),
        (.suppressed, .pointerExited, .idle),
        (.suppressed, .click, .pinned),
        (.idle, .dismiss(pointerOverNotch: true), .idle),
    ])
    func transition(from: NotchState, event: NotchEvent, to: NotchState) {
        #expect(from.next(event) == to)
    }
}

/// 실제 NSPanel에 이벤트를 넣어 창 크기와 키보드 포커스를 확인한다.
@Suite(.serialized)
struct PanelTests {
    let geometry: NotchGeometry
    let controller: NotchController
    let spotify = FakeSpotify()

    init() throws {
        geometry = try #require(NSScreen.screens.lazy.compactMap(NotchGeometry.init(screen:)).first, "노치가 있는 Mac에서만 실행 가능")
        controller = NotchController(geometry: geometry, player: SpotifyPlayer(transport: spotify.transport))
    }

    @Test func idlePanelMatchesNotchAboveMenuBar() {
        defer { controller.panel.close() }
        #expect(controller.panel.frame == geometry.idleFrame)
        #expect(controller.panel.level > .mainMenu)
        #expect(controller.panel.isVisible)
    }

    @Test func hoverExpandsWithoutTakingFocus() {
        defer { controller.panel.close() }
        controller.pointerLocation = { CGPoint(x: geometry.idleFrame.midX, y: geometry.idleFrame.midY) }
        controller.pointerEntered()
        #expect(controller.panel.frame == geometry.expandedFrame)
        #expect(!controller.panel.canBecomeKey)
        #expect(!controller.panel.isKeyWindow)

        controller.pointerExited()
        #expect(controller.state == .hovering, "창 크기 변경으로 생긴 가짜 exit는 무시")

        controller.pointerLocation = { .zero }
        controller.pointerExited()
        #expect(controller.panel.frame == geometry.idleFrame)
    }

    @Test func clickTakesKeyFocusAndEscapeCloses() async throws {
        defer { controller.panel.close() }
        // 테스트 호스트는 활성 상태로 시작하므로 먼저 비활성화한다.
        NSApp.deactivate()
        for _ in 0..<40 where isFrontmost { try await Task.sleep(for: .milliseconds(50)) }
        try #require(!isFrontmost)

        controller.pointerLocation = { .zero }
        try click(CGPoint(x: 5, y: 5))
        try await waitUntil { controller.state == .pinned }
        #expect(controller.panel.isKeyWindow)
        // NSApp.isActive는 패널이 키 포커스만 받아도 true가 되므로 전면 앱 여부로 판단한다.
        try await Task.sleep(for: .milliseconds(300))
        #expect(!isFrontmost, "기존 앱이 전면에 남아야 함")

        controller.panel.sendEvent(try escape())
        #expect(controller.state == .idle)
        #expect(!controller.panel.isKeyWindow)
        #expect(controller.panel.frame == geometry.idleFrame)
        #expect(controller.panel.isVisible)
    }

    @Test func losingKeyFocusCloses() async throws {
        defer { controller.panel.close() }
        controller.pointerLocation = { .zero }
        try click(CGPoint(x: 5, y: 5))
        try await waitUntil { controller.state == .pinned }
        controller.panel.resignKey()
        #expect(controller.state == .idle)
    }

    @Test func expansionAsksForPermissionOnce() async throws {
        defer { controller.panel.close() }
        #expect(spotify.asked.isEmpty, "펼치기 전에는 권한을 확인하지 않음")
        controller.pointerEntered()
        try await waitUntil { controller.player.status == .track(title: "곡", artist: "가수", isPlaying: true) }
        controller.click()
        try await Task.sleep(for: .milliseconds(50))
        #expect(spotify.asked == [true], "hover에서 고정으로 바뀔 때는 다시 읽지 않음")
    }

    /// 버튼 위치를 고정하지 않으려고 가운데 세로선을 훑으며 누른다.
    @Test func buttonClickWhileHoveringDoesNotPin() async throws {
        defer { controller.panel.close() }
        controller.pointerLocation = { .zero }
        controller.pointerEntered()
        try await waitUntil { controller.player.status == .track(title: "곡", artist: "가수", isPlaying: true) }
        #expect(controller.panel.contentView?.acceptsFirstMouse(for: nil) == true)

        var pinnedCount = 0
        var buttonCount = 0
        for y in stride(from: 4, to: geometry.expandedFrame.height, by: 8) {
            controller.pointerEntered()
            try await Task.sleep(for: .milliseconds(30))
            try #require(controller.state == .hovering)
            let before = spotify.count("PlPs")
            try click(CGPoint(x: geometry.expandedFrame.width / 2, y: y))
            try await waitUntil { controller.state == .pinned || spotify.count("PlPs") > before }
            if spotify.count("PlPs") > before {
                buttonCount += 1
                #expect(controller.state == .hovering)
                #expect(!controller.panel.isKeyWindow)
            } else {
                pinnedCount += 1
                #expect(controller.panel.isKeyWindow)
                controller.dismiss()
            }
        }
        #expect(buttonCount >= 3)
        #expect(pinnedCount >= 3)
    }

    private var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    private func click(_ location: CGPoint) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            controller.panel.sendEvent(try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: controller.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
    }

    private func escape() throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: controller.panel.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    }
}
