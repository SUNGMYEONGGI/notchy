import SwiftUI

/// 재생 중임을 알리는 막대 세 개. 소리를 분석하지 않는 장식이다.
/// 접힌 노치에 계속 떠 있으므로 SwiftUI로 다시 그리지 않고 Core Animation에 맡긴다. 움직이는 동안 앱은 할 일이 없다.
struct Equalizer: View {
    static let size = CGSize(width: 11, height: 10)
    var color = Color.white
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// 노치 밖에서 그릴 때는 없다.
    @Environment(NotchController.self) private var controller: NotchController?

    var body: some View {
        EqualizerBars(color: color, isMoving: !reducesMotion && controller?.settings.animationSpeed != .off)
            .frame(width: Self.size.width, height: Self.size.height)
            .accessibilityHidden(true)
    }
}

private struct EqualizerBars: NSViewRepresentable {
    let color: Color
    let isMoving: Bool

    func makeNSView(context: Context) -> EqualizerView { EqualizerView() }

    func updateNSView(_ view: EqualizerView, context: Context) {
        view.color = NSColor(color).cgColor
        view.isMoving = isMoving
    }
}

final class EqualizerView: NSView {
    /// 막대마다 한 바퀴 도는 동안의 높이와 걸리는 시간. 시간이 서로 달라 같은 모양이 반복되지 않는다.
    private static let bars: [(rest: CGFloat, heights: [CGFloat], duration: TimeInterval)] = [
        (4, [4, 9, 5, 8, 4], 1.3), (7, [9, 4, 10, 6, 9], 1.1), (5, [5, 8, 4, 9, 5], 1.5),
    ]
    private let layers = bars.map { _ in CALayer() }

    var color: CGColor? { didSet { if color != oldValue { layers.forEach { $0.backgroundColor = color } } } }
    var isMoving = false { didSet { if isMoving != oldValue { animate() } } }

    init() {
        super.init(frame: CGRect(origin: .zero, size: Equalizer.size))
        wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in layers.enumerated() {
            bar.anchorPoint = .zero
            bar.position = CGPoint(x: CGFloat(index) * 4.35, y: 0)
            bar.bounds.size = CGSize(width: 2.3, height: Self.bars[index].rest)
            bar.cornerRadius = 1.15
            layer?.addSublayer(bar)
        }
        CATransaction.commit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 창에서 빠진 레이어는 애니메이션을 잃을 수 있다.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animate()
    }

    private func animate() {
        for (bar, shape) in zip(layers, Self.bars) {
            bar.removeAllAnimations()
            guard isMoving, window != nil else { continue }
            let animation = CAKeyframeAnimation(keyPath: "bounds.size.height")
            animation.values = shape.heights
            animation.duration = shape.duration
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            // 작은 막대라 초당 20번이면 충분하다. 화면을 그리는 WindowServer의 일도 줄인다.
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 24, preferred: 20)
            bar.add(animation, forKey: "level")
        }
    }

    /// 막대가 움직이고 있는지. 테스트에서 확인한다.
    var isAnimating: Bool { layers.allSatisfy { $0.animation(forKey: "level") != nil } }
}
