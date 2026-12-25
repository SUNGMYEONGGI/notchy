import AppKit
import SwiftUI

/// 다른 앱을 비활성화하지 않는 테두리 없는 패널.
final class NotchPanel: NSPanel {
    var acceptsKey = false
    var onDismiss: () -> Void = {}

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { acceptsKey }

    override func cancelOperation(_ sender: Any?) { onDismiss() }

    override func resignKey() {
        super.resignKey()
        onDismiss()
    }
}

private final class NotchHostingView: NSHostingView<NotchView> {
    // hover 상태의 패널은 key가 아니므로, 없으면 첫 클릭이 버튼에 전달되지 않는다.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@Observable
final class NotchController: NSResponder {
    private(set) var state = NotchState.idle

    @ObservationIgnored let panel: NotchPanel
    @ObservationIgnored let player: SpotifyPlayer
    @ObservationIgnored var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }
    @ObservationIgnored private let geometry: NotchGeometry

    init(geometry: NotchGeometry, player: SpotifyPlayer) {
        self.geometry = geometry
        self.player = player
        panel = NotchPanel(frame: geometry.idleFrame)
        super.init()

        let content = NotchHostingView(rootView: NotchView(controller: self, notchHeight: geometry.idleFrame.height))
        content.sizingOptions = []
        content.safeAreaRegions = []
        // SwiftUI onHover 대신 사용. 앱이 비활성 상태여도 항상 이벤트를 받는다.
        content.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        panel.contentView = content
        panel.onDismiss = { [weak self] in self?.dismiss() }
        panel.setFrame(geometry.idleFrame, display: true)
        panel.orderFrontRegardless()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { pointerEntered() }
    override func mouseExited(with event: NSEvent) { pointerExited() }

    func pointerEntered() { send(.pointerEntered) }

    func pointerExited() {
        // 창 크기가 바뀔 때도 exit가 올 수 있어 실제 위치를 확인한다.
        guard !isPointer(in: panel.frame) else { return }
        send(.pointerExited)
    }

    func click() { send(.click) }

    func dismiss() { send(.dismiss(pointerOverNotch: isPointer(in: geometry.idleFrame))) }

    private func isPointer(in frame: CGRect) -> Bool {
        // CGRect.contains는 위쪽 경계를 제외하므로 화면 맨 위 픽셀까지 포함하도록 넓힌다.
        frame.insetBy(dx: -1, dy: -1).contains(pointerLocation())
    }

    private func send(_ event: NotchEvent) {
        let next = state.next(event)
        guard next != state else { return }
        if next.isExpanded, !state.isExpanded { player.refresh(askUser: true) }
        state = next

        panel.acceptsKey = next == .pinned
        panel.setFrame(next.isExpanded ? geometry.expandedFrame : geometry.idleFrame, display: true)
        if next == .pinned {
            panel.makeKey()
        } else if panel.isKeyWindow {
            // 패널을 내렸다 올려 키보드 포커스를 원래 앱에 돌려준다.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }
}
