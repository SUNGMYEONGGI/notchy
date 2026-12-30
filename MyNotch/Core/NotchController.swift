import AppKit
import SwiftUI

/// 화면, 포인터, 드래그, 설정의 변화를 받아 패널의 상태와 위치를 정한다.
@Observable
final class NotchController: NSResponder {
    private(set) var state = NotchState.idle
    /// 설정에서 고른 화면이 없으면 `nil`.
    private(set) var geometry: NotchGeometry?
    private(set) var wings: [Wing] = []
    /// 노치를 그릴 영역. 애니메이션 중에는 실제 창이 이보다 클 수 있다.
    private(set) var frame = CGRect.zero
    private(set) var windowFrame = CGRect.zero
    private(set) var animation: Animation?
    /// 끌고 있는 파일의 위치. 창의 좌상단이 원점이다.
    private(set) var dragLocation: CGPoint?
    /// 메뉴에서 직접 숨긴 상태. 앱을 다시 실행하면 보인다.
    var isHidden = false { didSet { update(animated: false) } }

    /// 표시할 화면이 없을 때, 직접 숨긴 상태, 숨기기로 한 전체화면에서는 `false`.
    var isVisible: Bool { frame != .zero }
    private var isScreenAwake = true
    /// 노치를 볼 수 있는 동안만 `true`. 장식 애니메이션이 화면이 꺼진 동안 앱을 깨우지 않게 한다.
    var isSeen: Bool { isVisible && isScreenAwake }

    let registry: ModuleRegistry
    let settings: AppSettings
    let notices: NoticeCenter

    /// 펼칠 때 활성 앱에 맞는 탭을 고른다.
    @ObservationIgnored var context: ContextSwitcher?

    @ObservationIgnored let panel = NotchPanel()
    @ObservationIgnored lazy var findGeometry: () -> NotchGeometry? = { [unowned self] in .current(settings.screenChoice, near: anchor) }
    @ObservationIgnored var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }
    @ObservationIgnored var isMouseDown: () -> Bool = { NSEvent.pressedMouseButtons != 0 }
    @ObservationIgnored var windowsOnScreen: () -> [(layer: Int, bounds: CGRect)] = { NotchGeometry.windowsOnScreen() }
    @ObservationIgnored var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    @ObservationIgnored private var isRunning = false
    /// 지금 `geometry`를 고른 기준. 설정이 바뀌면 화면을 다시 고른다.
    @ObservationIgnored private var shownChoice: ScreenChoice?
    /// hover로 펼치기 전이나 `dismissWhenFree()`로 닫기 전의 대기.
    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    /// hover 상태에서 mouseExited 누락에 대비해 포인터 위치를 감시하는 작업.
    @ObservationIgnored private var hoverWatchTask: Task<Void, Never>?
    @ObservationIgnored private var outsideSince: ContinuousClock.Instant?
    @ObservationIgnored private var globalClickMonitor: Any?
    @ObservationIgnored private var localClickMonitor: Any?
    @ObservationIgnored private var releaseTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var spaceTask: Task<Void, Never>?
    @ObservationIgnored private weak var openMenu: NSMenu?
    /// 패널 안에서 누른 버튼을 아직 떼지 않은 상태. 파일을 끌어내는 중이거나 슬라이더를 움직이는 중이다.
    @ObservationIgnored private var isPressing = false

    init(registry: ModuleRegistry, settings: AppSettings, notices: NoticeCenter) {
        self.registry = registry
        self.settings = settings
        self.notices = notices
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: 시작과 종료

    func start() {
        guard !isRunning else { return }
        isRunning = true

        let content = NotchHostingView(rootView: NotchView(controller: self))
        content.sizingOptions = []
        content.safeAreaRegions = []
        // SwiftUI onHover 대신 사용. 앱이 비활성 상태여도 항상 이벤트를 받는다.
        content.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        panel.contentView = NotchDropView(controller: self, content: content)
        panel.onDismiss = { [weak self] in self?.dismiss() }
        panel.onResignKey = { [weak self] in self?.keyLost() }
        panel.onMouseDown = { [weak self] in self?.mouseDown(needsKeyboard: $0) }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(menuOpened), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(menuClosed), name: NSMenu.didEndTrackingNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screenChanged), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screenSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screenWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        observeInputs()
        screenChanged()
    }

    func stop() {
        isRunning = false
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for task in [hoverTask, hoverWatchTask, releaseTask, settleTask, spaceTask] { task?.cancel() }
        stopHoverWatch()
        // contentView가 이 객체를 붙잡고 있으므로 함께 놓아준다.
        panel.contentView = nil
        panel.close()
    }

    /// 고정한 채 화면이 꺼지면 카메라와 측정이 계속 돌 수 있어 닫는다.
    @objc func screenSlept() {
        isScreenAwake = false
        guard state.isExpanded else { return }
        openMenu?.cancelTracking()
        // 그 밖의 창에는 쓰던 내용이 있을 수 있어 닫지 않는다. 카메라는 `CameraPreview`가 따로 끈다.
        SharePicker.shared.close()
        dismissWhenFree()
    }

    @objc func screenWoke() { isScreenAwake = true }

    @objc private func screenChanged() {
        shownChoice = settings.screenChoice
        geometry = findGeometry()
        update(animated: false)
    }

    /// 화면을 고를 때 포인터 대신 쓰는 위치. 펼친 동안에는 보던 화면을 떠나지 않는다.
    var anchor: CGPoint {
        guard state.isExpanded, let geometry else { return pointerLocation() }
        return CGPoint(x: geometry.idleFrame.midX, y: geometry.idleFrame.midY)
    }

    /// 포인터는 감시하지 않고 다른 변화가 있을 때만 다시 본다. 노치가 있는 화면은 화면 구성이 바뀔 때만 달라진다.
    private func followScreen() {
        if settings.screenChoice == .notch { update(animated: false) } else { screenChanged() }
    }

    @objc private func appActivated() {
        // 다른 화면을 눌러 앱을 바꿨을 때 펼친 패널이 닫힌 뒤에도 따라가도록, 잠시 뒤의 확인까지 함께 쓴다.
        if settings.screenChoice == .pointer { spaceChanged() }
    }

    @objc private func spaceChanged() {
        followScreen()
        // 전환 애니메이션 중에는 창 목록에 이전 Space가 남아 있을 수 있어 끝난 뒤 다시 확인한다.
        spaceTask?.cancel()
        spaceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.followScreen() }
        }
    }

    // 메뉴가 아닌 곳에서 보낸 같은 이름의 알림은 무시한다.
    @objc private func menuOpened(_ notification: Notification) {
        if let menu = notification.object as? NSMenu { openMenu = menu }
    }

    @objc private func menuClosed(_ notification: Notification) {
        guard notification.object is NSMenu, openMenu != nil else { return }
        openMenu = nil
        if state == .hovering { startHoverWatch() }
    }

    // MARK: 포인터

    override func mouseEntered(with event: NSEvent) { pointerEntered() }
    override func mouseExited(with event: NSEvent) { pointerExited() }

    func pointerEntered() {
        // 닫히는 애니메이션 중에는 창이 노치보다 커서 바깥에서도 이벤트가 온다.
        guard isPointer(in: frame), state == .idle || state == .hovering else { return }
        if state == .hovering {
            outsideSince = nil
            return
        }
        hoverTask?.cancel()
        guard settings.openDelay > 0 else { return openByHover() }
        hoverTask = Task { [weak self, delay = settings.openDelay] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, isPointer(in: frame) else { return }
            openByHover()
        }
    }

    private func openByHover() {
        context?.apply(to: registry)
        send(.pointerEntered)
    }

    func pointerExited() {
        // 창 크기가 바뀔 때도 exit가 올 수 있어 실제 위치를 확인한다.
        // 고정 상태에서는 hoverTask가 `dismissWhenFree()`의 닫기 대기일 수 있으므로 취소하지 않는다.
        guard state != .pinned, !isPointer(in: frame) else { return }
        if state == .hovering {
            if !isBusy, settings.closeDelay <= 0 { return send(.pointerExited) }
            outsideSince = outsideSince ?? .now
            startHoverWatch()
        } else {
            hoverTask?.cancel()
            send(.pointerExited)
        }
    }

    /// 드래그, 드롭, 메뉴, 툴팁을 거치면 mouseExited가 오지 않을 수 있어 hover 동안에만 감시한다.
    private func startHoverWatch() {
        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor [weak self] in self?.outsideClick() }
            }
        }
        if localClickMonitor == nil {
            localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                if let self, event.window !== panel, event.window?.parent !== panel {
                    Task { @MainActor [weak self] in self?.outsideClick() }
                }
                return event
            }
        }
        guard hoverWatchTask == nil else { return }
        hoverWatchTask = Task { [weak self] in
            while let self, state == .hovering, !Task.isCancelled {
                if isPointer(in: frame) || isBusy {
                    outsideSince = nil
                } else {
                    let since = outsideSince ?? .now
                    outsideSince = since
                    if settings.closeDelay <= 0 || ContinuousClock.now - since >= .seconds(settings.closeDelay) {
                        send(.pointerExited)
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.hoverWatchTask = nil
        }
    }

    private func stopHoverWatch() {
        hoverWatchTask?.cancel()
        hoverWatchTask = nil
        outsideSince = nil
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        if let monitor = localClickMonitor {
            NSEvent.removeMonitor(monitor)
            localClickMonitor = nil
        }
    }

    func outsideClick() {
        guard state == .hovering, !isBusy, !isPointer(in: frame) else { return }
        dismiss()
    }

    /// 끌어내기, 열린 메뉴, 확인 창처럼 포인터나 포커스가 패널을 떠나도 닫으면 안 되는 동안.
    private var isBusy: Bool {
        isPressing || openMenu != nil || SharePicker.shared.isOpen || panel.attachedSheet != nil
            || panel.childWindows?.contains(where: { $0.isVisible && !$0.ignoresMouseEvents }) == true
    }

    private func mouseDown(needsKeyboard: Bool) {
        if state == .hovering, needsKeyboard { click() }
        isPressing = isMouseDown()
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            while let self, isMouseDown() {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            isPressing = false
            if state == .hovering { startHoverWatch() }
        }
    }

    func click() {
        hoverTask?.cancel()
        guard state != .pinned else { return panel.makeKey() }
        if !state.showsModule { context?.apply(to: registry) }
        expandByClick()
    }

    func toggle() {
        if state == .pinned { dismiss() } else { click() }
    }

    /// 단축키로 정한 탭을 바로 연다. 사용자가 고른 탭은 다음에 펼칠 때 돌아온다.
    func open(_ id: String) {
        guard registry.isEnabled(id) else { return click() }
        let changes = registry.selected?.id != id
        registry.override(id)
        context?.reset()
        hoverTask?.cancel()
        guard state == .pinned else { return expandByClick(opens: changes) }
        if changes { registry.selected?.didOpen() }
        panel.makeKey()
    }

    /// 단축키나 메뉴로 열 때는 포인터가 다른 화면에 있을 수 있다.
    private func expandByClick(opens: Bool = false) {
        if !state.isExpanded, settings.screenChoice != .notch { screenChanged() }
        send(.click, opens: opens)
    }

    func dismiss() {
        hoverTask?.cancel()
        // 화면이 사라진 뒤에는 조합 중이던 한글을 확정할 수 없다.
        panel.makeFirstResponder(nil)
        send(.dismiss(pointerOverNotch: isPointer(in: collapsedFrame ?? .zero)))
    }

    private func keyLost() {
        if state == .pinned { dismissWhenFree() }
    }

    /// 메뉴나 확인 창이 떠 있으면 끝난 뒤에 닫는다. 그 사이 화면이 다시 켜졌거나 포커스가 돌아왔으면 그대로 둔다.
    private func dismissWhenFree() {
        guard isBusy else { return dismiss() }
        hoverTask?.cancel()
        hoverTask = Task { [weak self] in
            while let self, isBusy {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
            if let self, !isScreenAwake || (state == .pinned && !panel.isKeyWindow) { dismiss() }
        }
    }

    private func isPointer(in frame: CGRect) -> Bool {
        // CGRect.contains는 위쪽 경계를 제외하므로 화면 맨 위 픽셀까지 포함하도록 넓힌다.
        frame.insetBy(dx: -1, dy: -1).contains(pointerLocation())
    }

    // MARK: 모듈과 드롭

    func select(_ id: String) {
        guard registry.selected?.id != id else { return }
        registry.select(id)
        if state.showsModule { registry.selected?.didOpen() }
    }

    /// 파일을 받을 모듈이 없으면 `false`.
    func dragEntered() -> Bool {
        guard registry.fileDropModule != nil else { return false }
        hoverTask?.cancel()
        send(.dragEntered)
        return true
    }

    /// `point`는 창 좌표(좌하단 원점). 멈춰 있어도 계속 불리므로 바뀐 때만 알린다.
    func dragMoved(to point: CGPoint) {
        guard state.isDropping else { return }
        let location = CGPoint(x: point.x, y: windowFrame.height - point.y)
        if dragLocation != location { dragLocation = location }
    }

    func dragCancelled() {
        guard state.isDropping else { return }
        send(.dragCancelled)
        if state == .hovering { startHoverWatch() }
    }

    func drop(_ urls: [URL]) -> Bool {
        guard state.isDropping, !urls.isEmpty, let module = registry.fileDropModule else { return false }
        module.receive(urls)
        registry.select(module.id)
        send(.dropped)
        if state == .hovering { startHoverWatch() }
        return true
    }

    // MARK: 상태 반영

    /// `opens`는 이미 펼친 채로 탭까지 바뀌어, 상태와 상관없이 모듈이 새로 열리는 경우다.
    private func send(_ event: NotchEvent, opens: Bool = false) {
        let previous = state
        let next = previous.next(event)
        guard next != previous else { return }
        state = next
        if !next.isDropping { dragLocation = nil }
        if next == .hovering { startHoverWatch() } else { stopHoverWatch() }
        panel.acceptsKey = next == .pinned || next == .dropping(from: .pinned)
        // 드래그가 취소돼 원래 보던 화면으로 돌아온 것은 새로 연 것이 아니다.
        update(animated: true, opens: next.showsModule && (opens || !previous.showsModule) && event != .dragCancelled)
        // 숨겨야 하는 상황이면 상태가 idle로 돌아갔다.
        guard isVisible else { return }
        if next == .pinned {
            panel.makeKey()
        } else if !panel.acceptsKey, panel.isKeyWindow {
            // 패널을 내렸다 올려 키보드 포커스를 원래 앱에 돌려준다.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    /// 표시 내용이나 설정이 바뀌면 한 번 불리고, 그때마다 다시 등록한다.
    private func observeInputs() {
        withObservationTracking {
            _ = currentWings
            _ = (settings.hidesFromCapture, settings.hidesInFullScreen, settings.panelSize, settings.screenChoice)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.observeInputs()
                // 다른 화면으로 옮길 때는 두 화면을 가로지르는 애니메이션을 하지 않는다.
                if self.settings.screenChoice != self.shownChoice { self.screenChanged() } else { self.update(animated: true) }
            }
        }
    }

    private var currentWings: [Wing] {
        // 알림은 놓치면 안 되므로 정보 표시를 꺼도 보여 준다.
        Wing.choose(
            notice: notices.current, modules: settings.showsCompact ? registry.enabled.compactMap(\.compact) : [],
            showsCharacter: settings.showsCharacter)
    }

    private var collapsedFrame: CGRect? {
        geometry?.collapsedFrame(left: wings.first?.width ?? 0, right: wings.dropFirst().first?.width ?? 0)
    }

    private func update(animated: Bool, opens: Bool = false) {
        guard isRunning else { return }
        panel.sharingType = settings.hidesFromCapture ? .none : .readOnly
        let newWings = currentWings
        if wings != newWings { wings = newWings }

        guard let geometry, let collapsedFrame, !isHidden,
              !(settings.hidesInFullScreen && geometry.isFullScreen(windows: windowsOnScreen())) else { return hide() }

        // 창을 키우는 순간 화면이 그려지므로 그 전에 알린다. 숨겼을 때 열면 권한 창만 뜨므로 위에서 돌아간 뒤에 부른다.
        if opens { registry.selected?.didOpen() }
        let target = state.isExpanded ? geometry.expandedFrame(settings.panelSize) : collapsedFrame
        if !state.isExpanded {
            // 알림이 포인터 밑으로 넓어진 것은 hover가 아니다. 포인터가 나갔다 와야 펼친다.
            if isPointer(in: target), !isPointer(in: frame) {
                state = state.next(.covered)
            } else if !isPointer(in: target) {
                state = state.next(.pointerExited)
            }
        }
        move(to: target, animated: animated && panel.isVisible)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func hide() {
        hoverTask?.cancel()
        stopHoverWatch()
        settleTask?.cancel()
        state = .idle
        dragLocation = nil
        panel.acceptsKey = false
        panel.orderOut(nil)
        frame = .zero
        windowFrame = .zero
    }

    /// 창은 즉시 옮기고 그 안의 검은 도형만 움직인다. 줄어들 때는 도형이 다 줄어든 뒤에 창을 줄인다.
    private func move(to target: CGRect, animated: Bool) {
        guard target != frame || panel.frame != windowFrame else { return }
        let duration = animated && !reducesMotion() ? settings.animationSpeed.duration : 0
        settleTask?.cancel()
        animation = duration > 0 ? .easeOut(duration: duration) : nil
        frame = target
        guard duration > 0 else { return resizeWindow(to: target) }
        resizeWindow(to: windowFrame.union(target))
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            resizeWindow(to: frame)
            // 줄어드는 동안 포인터가 노치로 돌아왔다면 enter 이벤트가 이미 지나갔다.
            if state == .idle { pointerEntered() }
        }
    }

    private func resizeWindow(to newFrame: CGRect) {
        if windowFrame != newFrame { windowFrame = newFrame }
        panel.setFrame(newFrame, display: true)
    }
}
