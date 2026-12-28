import SwiftUI

/// 부엌 타이머처럼 돌려서 맞추는 둥근 눈금. 끄는 동안은 미리 보여 주기만 하고, 손을 떼면 한 번 알린다.
struct TimerDial<Content: View>: View {
    /// 없으면 빈 눈금만 보인다.
    let seconds: Int?
    /// 타이머의 전체 길이(분).
    let length: Int
    var isDimmed = false
    let set: (Int) -> Void
    /// 가운데 내용. 눈금의 지름과, 끄는 중이면 놓았을 때 정해질 분을 받는다.
    @ViewBuilder let content: (_ size: CGFloat, _ preview: Int?) -> Content

    @State private var preview: Int?
    /// 창이 닫히는 등 끌기가 취소되면 `onEnded` 없이 `false`로 돌아온다.
    @GestureState private var isPressed = false

    private let lineWidth: CGFloat = 10
    private let thumb: CGFloat = 16

    /// 한 바퀴가 나타내는 분. 끄는 동안에는 길이가 바뀌지 않아 손잡이가 손끝에 머문다.
    private var turn: Int { min(max(60, length), TimerModule.minuteRange.upperBound) }

    private var progress: Double? { seconds.map { min(Double($0) / Double(turn * 60), 1) } }

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            ZStack {
                ring(size)
                content(size, preview)
            }
            .frame(width: size, height: size)
        }
        .aspectRatio(1, contentMode: .fit)
        .padding(.vertical, 4)
    }

    /// 가운데 입력 칸의 방향키를 가로채지 않도록 조작은 눈금에만 붙인다.
    private func ring(_ size: CGFloat) -> some View {
        let shown = preview.map { Double($0) / Double(turn) } ?? progress
        return ZStack {
            Ring(progress: shown ?? 0, lineWidth: lineWidth).opacity(isDimmed ? 0.4 : 1)
            if turn == 60 {
                ForEach(0..<12, id: \.self) { index in
                    Capsule().fill(Theme.tertiary)
                        .frame(width: 1.5, height: 4)
                        .offset(y: 16 - size / 2)
                        .rotationEffect(.degrees(Double(index) * 30))
                }
            }
            if let shown {
                Circle().fill(.white)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .frame(width: thumb, height: thumb)
                    .position(thumbCenter(shown, size))
            }
        }
        // 테 둘레 30pt만 잡힌다. 가운데를 누르면 입력 칸이나 패널로 간다.
        .contentShape(Path {
            let bounds = CGRect(x: 0, y: 0, width: size, height: size)
            $0.addEllipse(in: bounds.insetBy(dx: -8, dy: -8))
            $0.addEllipse(in: bounds.insetBy(dx: 22, dy: 22))
        }, eoFill: true)
        // 패널을 고정하려고 누른 것만으로 실행 중인 시간이 바뀌면 안 되므로, 움직였을 때만 받는다.
        .gesture(DragGesture(minimumDistance: 4)
            .updating($isPressed) { _, isPressed, _ in isPressed = true }
            .onChanged { preview = minutes(at: $0, size) }
            .onEnded {
                set(minutes(at: $0, size))
                preview = nil
            })
        .onChange(of: isPressed) { if !isPressed { preview = nil } }
        .contentShape(.focusEffect, .circle)
        .focusable()
        .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow], phases: [.down, .repeat]) {
            step(up: $0.key == .rightArrow || $0.key == .upArrow)
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel(L10n.tr("타이머 시간 조절", en: "Adjust timer"))
        .accessibilityValue(seconds.map { TimerModule.format($0) } ?? "")
        .accessibilityAdjustableAction {
            switch $0 {
            case .increment: step(up: true)
            case .decrement: step(up: false)
            @unknown default: break
            }
        }
    }

    private func thumbCenter(_ progress: Double, _ size: CGFloat) -> CGPoint {
        let angle = progress * 2 * .pi, radius = (size - lineWidth) / 2
        return CGPoint(x: size / 2 + radius * sin(angle), y: size / 2 - radius * cos(angle))
    }

    private func minutes(at drag: DragGesture.Value, _ size: CGFloat) -> Int {
        var previous = preview
        // 손잡이를 잡았으면 지금 값에서 이어 간다. 꼭대기에 있는 손잡이의 반대쪽을 잡아도 값이 튀지 않는다.
        if previous == nil, let seconds, let progress {
            let center = thumbCenter(progress, size)
            if hypot(drag.startLocation.x - center.x, drag.startLocation.y - center.y) <= thumb / 2 + 2 {
                previous = (seconds + 59) / 60
            }
        }
        return Self.minutes(at: drag.location, in: CGSize(width: size, height: size), turn: turn, from: previous)
    }

    private func step(up: Bool) {
        if let minutes = Self.step(from: seconds ?? 0, up: up) { set(minutes) }
    }

    /// 가운데에서 본 방향을 분으로 바꾼다. 맨 위에서 시계 방향으로 한 바퀴가 `turn`분이다.
    /// `previous`가 있으면 꼭대기를 넘어도 반대쪽 끝으로 넘어가지 않는다.
    static func minutes(at point: CGPoint, in size: CGSize, turn: Int, from previous: Int?) -> Int {
        let angle = atan2(point.x - size.width / 2, size.height / 2 - point.y) / (2 * .pi)
        let fraction = angle < 0 ? angle + 1 : angle
        if let previous {
            if previous * 4 > turn * 3, fraction < 0.25 { return turn }
            if previous * 4 < turn, fraction > 0.75 { return 1 }
        }
        return min(max(Int((fraction * Double(turn)).rounded()), 1), turn)
    }

    /// 다음이나 이전의 정각 분. 더 갈 곳이 없으면 `nil`.
    static func step(from seconds: Int, up: Bool) -> Int? {
        let minutes = up ? seconds / 60 + 1 : (seconds - 1) / 60
        return TimerModule.minuteRange.contains(minutes) ? minutes : nil
    }
}
