import AppKit
import SwiftUI

/// 스크롤을 0에서 1 사이 값의 변화로 읽는다. 손가락이나 휠을 위 또는 오른쪽으로 움직이면 커진다.
///
/// 목록을 스크롤하다 막대가 포인터 밑으로 들어왔을 때 소리가 갑자기 바뀌지 않도록, 막대 위에서 시작한 스크롤만 받는다.
nonisolated struct ScrollAdjustment {
    struct Input {
        var phase: NSEvent.Phase = []
        var momentum: NSEvent.Phase = []
        var delta = CGSize.zero
        /// 트랙패드처럼 포인트 단위로 오는지. 아니면 휠 한 칸이다.
        var isPrecise = true
        /// "자연스러운 스크롤"이 켜져 있으면 값의 부호가 손의 방향과 반대로 온다.
        var isInverted = false
        var time: TimeInterval = 0
    }

    enum Step: Equatable {
        /// 우리 것이 아니므로 뒤의 목록이 스크롤하게 둔다.
        case pass
        case swallow, begin, end
        /// 손을 떼기 전까지 이어지는 변화.
        case move(Double)
        /// 시작과 끝이 없는 휠. 쉬었다 굴린 첫 칸이면 `isFirst`다.
        case tick(Double, isFirst: Bool)
    }

    /// 끝까지 올리는 데 드는 손가락 거리(pt).
    static let travel = 400.0
    static let tick = 0.05
    /// 휠에는 시작 신호가 없어, 이만큼 쉬었다 굴리면 새로 시작한 것으로 본다.
    static let wheelPause = 0.2

    private var isOurs = false
    private var isWheelOurs = false
    private var lastWheel: TimeInterval

    init(hoveredAt time: TimeInterval) { lastWheel = time }

    mutating func read(_ input: Input) -> Step {
        // 손을 뗀 뒤의 관성으로는 바꾸지 않는다.
        if !input.momentum.isEmpty { return isOurs ? .swallow : .pass }
        if input.phase.isEmpty { return wheel(input) }
        if input.phase.contains(.began) {
            isOurs = true
            return .begin
        }
        guard isOurs else { return .pass }
        if !input.phase.isDisjoint(with: [.ended, .cancelled]) { return .end }
        let distance = Self.distance(input)
        return distance == 0 ? .swallow : .move(distance / Self.travel)
    }

    private mutating func wheel(_ input: Input) -> Step {
        let isFirst = input.time - lastWheel >= Self.wheelPause
        if isFirst { isWheelOurs = true }
        lastWheel = input.time
        guard isWheelOurs else { return .pass }
        let distance = Self.distance(input)
        let step = input.isPrecise ? distance / Self.travel : distance > 0 ? Self.tick : distance < 0 ? -Self.tick : 0
        return .tick(step, isFirst: isFirst)
    }

    /// 더 많이 움직인 축만 쓴다. 대각선으로 움직여도 두 축이 서로 지우지 않는다.
    private static func distance(_ input: Input) -> Double {
        let sign: Double = input.isInverted ? 1 : -1
        return abs(input.delta.width) > abs(input.delta.height) ? input.delta.width * sign : -input.delta.height * sign
    }
}

extension View {
    /// 포인터를 올린 채 스크롤하면 값을 바꾼다. `get`이 `nil`이면 아무것도 하지 않는다.
    /// `onEditing`은 트랙패드에 손을 대고 움직이기 시작할 때와 뗄 때 불린다.
    func scrollAdjusts(
        get: @escaping () -> Double?, set: @escaping (Double) -> Void, onEditing: @escaping (Bool) -> Void = { _ in }
    ) -> some View {
        modifier(ScrollAdjust(get: get, set: set, onEditing: onEditing))
    }
}

private struct ScrollAdjust: ViewModifier {
    let get: () -> Double?
    let set: (Double) -> Void
    let onEditing: (Bool) -> Void
    @State private var watcher = ScrollWatcher()

    func body(content: Content) -> some View {
        content
            .onHover { if $0 { watcher.start(get: get, set: set, onEditing: onEditing) } else { watcher.stop() } }
            .onDisappear { watcher.stop() }
    }
}

/// SwiftUI에는 스크롤 제스처가 없어, 포인터가 막대 위에 있는 동안에만 이 앱의 스크롤 이벤트를 먼저 받는다.
final class ScrollWatcher {
    private var monitor: Any?
    private var endEditing: (() -> Void)?

    func start(get: @escaping () -> Double?, set: @escaping (Double) -> Void, onEditing: @escaping (Bool) -> Void) {
        stop()
        var adjustment = ScrollAdjustment(hoveredAt: ProcessInfo.processInfo.systemUptime)
        // 조금씩 움직인 거리가 반올림이나 장치의 볼륨 단계에 지워지지 않도록 손을 떼거나 휠을 쉴 때까지 따로 더한다.
        var target: Double?
        func add(_ change: Double) {
            guard let value = target else { return }
            let next = min(max(value + change, 0), 1)
            target = next
            if change != 0 { set(next) }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            // 포인터가 나간 것을 놓쳐도 설정 창의 스크롤이 볼륨을 바꾸지 않게 한다.
            guard event.window is NotchPanel else { return event }
            switch adjustment.read(.init(event)) {
            case .pass: return event
            case .swallow: break
            case .begin:
                target = get()
                onEditing(true)
                self?.endEditing = { onEditing(false) }
            case .move(let change): add(change)
            case .tick(let change, let isFirst):
                if isFirst { target = get() }
                add(change)
            case .end: self?.finish()
            }
            return nil
        }
    }

    func stop() {
        finish()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func finish() {
        endEditing?()
        endEditing = nil
    }

    isolated deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}

private extension ScrollAdjustment.Input {
    init(_ event: NSEvent) {
        self.init(
            phase: event.phase, momentum: event.momentumPhase,
            delta: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY),
            isPrecise: event.hasPreciseScrollingDeltas, isInverted: event.isDirectionInvertedFromDevice, time: event.timestamp)
    }
}
