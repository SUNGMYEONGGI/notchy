import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 다른 앱을 비활성화하지 않는 테두리 없는 패널.
final class NotchPanel: NSPanel {
    var acceptsKey = false
    var onDismiss: () -> Void = {}
    var onResignKey: () -> Void = {}
    /// 값은 누른 곳이 글자 입력처럼 키보드가 필요한 곳인지 여부.
    var onMouseDown: (Bool) -> Void = { _ in }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [
            .canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle,
        ]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        canHide = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true
    }

    override var canBecomeKey: Bool { acceptsKey }

    override func resignKey() {
        super.resignKey()
        onResignKey()
    }

    override func sendEvent(_ event: NSEvent) {
        // 입력 칸이 첫 클릭부터 포커스를 받도록, 이벤트를 넘기기 전에 알린다.
        if event.type == .leftMouseDown {
            // SwiftUI의 바탕 뷰도 needsPanelToBecomeKey가 true라, 실제 입력 칸인지 함께 본다.
            let target = contentView?.hitTest(event.locationInWindow)
            onMouseDown((target is NSControl || target is NSText) && target?.needsPanelToBecomeKey == true)
        }
        // 입력 칸은 Esc를 자동 완성에 쓰므로 먼저 받는다. 한글 조합 중이면 조합을 취소하도록 넘긴다.
        let isComposing = (firstResponder as? NSTextInputClient)?.hasMarkedText() == true
        if event.type == .keyDown, event.keyCode == UInt16(kVK_Escape), !isComposing { return onDismiss() }
        super.sendEvent(event)
    }
}

final class NotchHostingView: NSHostingView<NotchView> {
    // hover 상태의 패널은 key가 아니므로, 없으면 첫 클릭이 버튼에 전달되지 않는다.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 파일 드롭을 받는 바탕. NSHostingView는 드래그 등록을 스스로 바꾸므로 그 바깥에서 받는다.
final class NotchDropView: NSView {
    private let controller: NotchController

    init(controller: NotchController, content: NSView) {
        self.controller = controller
        super.init(frame: content.frame)
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        // 이 앱에서 끌기 시작한 항목이면 draggingSource가 있다. 꺼낸 파일을 다시 넣지 않는다.
        guard sender.draggingSource == nil, operation(sender) != [],
              sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: Self.filesOnly),
              controller.dragEntered() else { return [] }
        return operation(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard controller.state.isDropping else { return [] }
        controller.dragMoved(to: sender.draggingLocation)
        return operation(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { controller.dragCancelled() }
    override func draggingEnded(_ sender: any NSDraggingInfo) { controller.dragCancelled() }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: Self.filesOnly) as? [URL]
        return controller.drop(urls ?? [])
    }

    private static let filesOnly: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

    /// 원본을 옮기지 않으므로 이동은 절대 제안하지 않는다.
    private func operation(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let mask = sender.draggingSourceOperationMask
        return mask.contains(.copy) ? .copy : mask.contains(.link) ? .link : []
    }
}
