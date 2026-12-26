import SwiftUI

/// 노치 안에서 쓰는 색, 글자, 모서리 값. 화면마다 따로 정하지 않고 여기서만 고른다.
enum Theme {
    /// 모듈마다 하나씩 고정된 색. 아이콘, 진행 표시, 주요 버튼에만 쓴다.
    static func hue(_ moduleID: String?) -> Color {
        switch moduleID {
        case "media": Color(red: 0.33, green: 0.88, blue: 0.52)
        case "shelf": Color(red: 0.40, green: 0.70, blue: 1.00)
        case "clipboard": Color(red: 0.98, green: 0.70, blue: 0.36)
        case "timer": Color(red: 1.00, green: 0.50, blue: 0.36)
        case "notes": Color(red: 1.00, green: 0.83, blue: 0.38)
        case "calendar": Color(red: 1.00, green: 0.44, blue: 0.47)
        case "mirror": Color(red: 0.78, green: 0.85, blue: 0.98)
        case "tasks": Color(red: 0.36, green: 0.84, blue: 0.82)
        case "system": Color(red: 0.62, green: 0.86, blue: 0.40)
        case "audio": Color(red: 0.74, green: 0.60, blue: 1.00)
        case "workspace": Color(red: 0.56, green: 0.62, blue: 1.00)
        case "developer": Color(red: 0.36, green: 0.80, blue: 0.96)
        case "research": Color(red: 0.93, green: 0.58, blue: 0.90)
        case "usage": Color(red: 0.96, green: 0.62, blue: 0.42)
        case "life": Color(red: 1.00, green: 0.56, blue: 0.70)
        case "automation": Color(red: 0.90, green: 0.80, blue: 0.46)
        default: .white
        }
    }

    /// 패널 바탕의 가장 아래쪽 색. 위쪽은 노치와 같은 검은색이다.
    static let floor = Color(red: 0.155, green: 0.15, blue: 0.165)
    static let surface = Color.white.opacity(0.11)
    static let raised = Color.white.opacity(0.15)
    static let selected = Color.white.opacity(0.16)
    static let hairline = Color.white.opacity(0.10)
    /// 보조 글자. 가장 밝은 카드 위에서도 대비 4.5:1을 넘는다.
    static let secondary = Color.white.opacity(0.77)
    /// 자리 표시처럼 읽지 않아도 되는 글자와 장식에만 쓴다.
    static let tertiary = Color.white.opacity(0.45)

    static let cardRadius: CGFloat = 16
    static let controlRadius: CGFloat = 9
}

extension Font {
    /// 화면에서 가장 큰 숫자 하나.
    static func hero(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .rounded).monospacedDigit() }
    static let notchTitle = Font.system(size: 15, weight: .semibold)
    static let notchBody = Font.system(size: 12.5)
    static let notchLabel = Font.system(size: 10.5, weight: .medium)
    static let notchNumber = Font.system(size: 12.5, weight: .medium, design: .rounded).monospacedDigit()
}

extension View {
    /// 서로 관련된 내용을 묶는 면. 카드 안에 카드를 넣지 않는다.
    func card(_ fill: Color = Theme.surface, radius: CGFloat = Theme.cardRadius) -> some View {
        background(fill, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.hairline)
                    .allowsHitTesting(false)
            }
    }

    /// 테두리 없는 입력 칸.
    func notchField() -> some View {
        textFieldStyle(.plain)
            .font(.notchBody)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Theme.surface, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
    }
}

/// 글자가 있는 버튼. 한 화면에서 `prominent`는 하나만 쓴다.
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: prominent ? .semibold : .medium))
            .lineLimit(1)
            .foregroundStyle(prominent ? .black : .white)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.raised), in: .capsule)
            .modifier(PressFeedback(isPressed: configuration.isPressed))
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(.capsule)
    }
}

/// 아이콘만 있는 둥근 버튼. 반드시 `accessibilityLabel`을 붙인다.
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 28
    var prominent = false
    /// 평소에는 바탕 없이 아이콘만 보인다.
    var quiet = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(prominent ? .black : quiet ? Theme.secondary : .white)
            .frame(width: size, height: size)
            .background(
                prominent ? AnyShapeStyle(.tint) : quiet ? AnyShapeStyle(.clear) : AnyShapeStyle(Theme.raised),
                in: .circle)
            .modifier(PressFeedback(isPressed: configuration.isPressed))
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(.circle)
    }
}

private struct PressFeedback: ViewModifier {
    let isPressed: Bool
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    func body(content: Content) -> some View {
        content
            .brightness(isPressed ? -0.12 : isHovering ? 0.08 : 0)
            .scaleEffect(isPressed && !reducesMotion ? 0.95 : 1)
            .animation(.spring(duration: 0.2), value: isPressed)
            .onHover { isHovering = $0 }
    }
}

/// 제목이 있는 카드. 패널을 두세 칸으로 나눌 때 쓴다.
struct TitledCard<Content: View, Accessory: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .accessibilityHidden(true)
                Text(verbatim: title).font(.system(size: 12.5, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                accessory
            }
            .lineLimit(1)
            .frame(height: 20)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(12)
        .card()
    }
}

extension TitledCard where Accessory == EmptyView {
    init(_ title: String, symbol: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, symbol: symbol, accessory: { EmptyView() }, content: content)
    }
}

/// 한 모듈 안에서 화면을 바꾸는 알약 모양 선택.
struct Segments<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button { selection = option.value } label: {
                    Text(verbatim: option.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isSelected ? .black : Theme.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(height: 22)
                        .background(isSelected ? .white : .clear, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.surface, in: .capsule)
        .overlay { Capsule().strokeBorder(Theme.hairline).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// 남은 양을 보여 주는 둥근 눈금. 숫자는 가운데에 겹쳐 쓴다.
struct Ring: View {
    /// 0에서 1 사이.
    let progress: Double
    var lineWidth: CGFloat = 6
    var body: some View {
        ZStack {
            Circle().stroke(Theme.raised, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(.tint, style: .init(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}

/// 가로 진행 막대.
struct Meter: View {
    let progress: Double
    var height: CGFloat = 4
    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(Theme.raised)
            Capsule().fill(.tint).frame(width: max(height, geometry.size.width * min(max(progress, 0), 1)))
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// 최근 값의 흐름을 보여 주는 가는 선. 가장 새로운 값이 오른쪽 끝이다.
struct Sparkline: View {
    /// 0에서 1 사이.
    let values: [Double]
    /// 가로를 채우는 데 필요한 개수. 모자라면 왼쪽을 비워 둔다.
    let capacity: Int

    var body: some View {
        GeometryReader { geometry in
            let points = Self.points(values, capacity: capacity, in: geometry.size)
            if let first = points.first, let last = points.last, points.count > 1 {
                let line = Path { $0.addLines(points) }
                Path {
                    $0.addLines(points + [CGPoint(x: last.x, y: geometry.size.height), CGPoint(x: first.x, y: geometry.size.height)])
                    $0.closeSubpath()
                }
                .fill(.tint.opacity(0.16))
                line.stroke(.tint, style: .init(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                Circle().fill(.tint).frame(width: 5, height: 5).position(last)
            }
        }
        .accessibilityHidden(true)
    }

    static func points(_ values: [Double], capacity: Int, in size: CGSize) -> [CGPoint] {
        let shown = values.suffix(capacity), step = size.width / CGFloat(max(capacity - 1, 1))
        return shown.enumerated().map { index, value in
            CGPoint(x: size.width - CGFloat(shown.count - 1 - index) * step, y: size.height * (1 - min(max(value, 0), 1)))
        }
    }
}
