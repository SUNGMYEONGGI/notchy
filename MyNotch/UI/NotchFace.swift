import SwiftUI

/// 노치 캐릭터의 표정. 검은 노치가 몸이라 눈만 그린다.
nonisolated enum FaceMood: CaseIterable {
    case open
    /// 급한 알림이나 파일을 끌어올 때.
    case wide
    /// 가늘게 뜬 눈. 집중 중.
    case focus
    /// 끝났거나 성공했을 때.
    case happy
    /// 휴식 중.
    case sleep
    /// 실패했거나 권한이 없을 때.
    case worried

    var canBlink: Bool { self != .happy && self != .sleep }
}

extension Notice {
    /// 결과와 급한 알림만 표정으로 바꾼다. 볼륨, 충전, 기기 연결처럼 기호가 무엇인지 알려 주는 알림은 `nil`.
    var mood: FaceMood? {
        if level != nil { return nil }
        if symbol.hasPrefix("checkmark") || id == "timer" || id == "life.workout" { return .happy }
        if symbol.hasPrefix("exclamationmark") || symbol.hasPrefix("xmark") { return .worried }
        return priority == .alert ? .wide : nil
    }
}

struct NotchFace: View {
    /// 높이는 너비의 절반.
    var mood: FaceMood
    var width: CGFloat
    /// 보는 방향. 두 값 모두 -1에서 1 사이이고 아래쪽이 양수다.
    var gaze = CGSize.zero
    @State private var isBlinking = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// 노치 밖에서 그릴 때는 없다.
    @Environment(NotchController.self) private var controller: NotchController?

    private var isMoving: Bool { !reducesMotion && controller?.settings.animationSpeed != .off && controller?.isSeen != false }

    var body: some View {
        HStack(spacing: width * 0.07) {
            eye(isLeft: true)
            eye(isLeft: false)
        }
        .frame(width: width, height: width / 2)
        // 계속 움직이는 애니메이션 대신 몇 초에 한 번만 깨어난다.
        .task(id: isMoving && mood.canBlink) {
            isBlinking = false
            guard isMoving, mood.canBlink else { return }
            // 접힌 노치의 작은 눈은 중간 모습이 보이지 않으므로 뜨고 감은 두 번만 그린다.
            let isLarge = width > 40
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(.random(in: 2.5...6)))
                if Task.isCancelled { return }
                withAnimation(isLarge ? .easeIn(duration: 0.07) : nil) { isBlinking = true }
                try? await Task.sleep(for: .milliseconds(110))
                withAnimation(isLarge ? .easeOut(duration: 0.1) : nil) { isBlinking = false }
            }
        }
    }

    @ViewBuilder
    private func eye(isLeft: Bool) -> some View {
        let height = width * (mood == .wide ? 0.5 : 0.44), eyeWidth = width * (mood == .wide ? 0.42 : 0.37)
        switch mood {
        case .happy, .sleep:
            ClosedEye(isSmiling: mood == .happy)
                .stroke(.white, style: .init(lineWidth: width * 0.09, lineCap: .round))
                .frame(width: width * 0.32, height: width * 0.13)
                .frame(width: eyeWidth)
        case .open, .wide, .focus, .worried:
            let pupil = width * (mood == .wide ? 0.19 : 0.21)
            Ellipse().fill(.white)
                .overlay {
                    Circle().fill(.black)
                        .overlay { Circle().fill(.white).frame(width: pupil * 0.32).offset(x: pupil * 0.18, y: -pupil * 0.18) }
                        .frame(width: pupil, height: pupil)
                        // 눈동자가 흰자 밖으로 나가지 않는 만큼만 움직인다.
                        .offset(x: gaze.width * (eyeWidth - pupil) * 0.42, y: gaze.height * (height - pupil) * 0.42 + (mood == .focus ? height * 0.1 : 0))
                }
                .clipShape(OpenEye(lid: mood == .focus ? 0.4 : mood == .worried ? 0.24 : 0, slant: mood == .worried ? (isLeft ? -0.2 : 0.2) : 0))
                .scaleEffect(y: isBlinking ? 0.08 : 1)
                .frame(width: eyeWidth, height: height)
        }
    }
}

/// 위 눈꺼풀이 덮은 눈. `slant`가 양수면 오른쪽이 더 처진다.
private nonisolated struct OpenEye: Shape {
    var lid: CGFloat
    var slant: CGFloat

    func path(in rect: CGRect) -> Path {
        let eye = Path(ellipseIn: rect)
        guard lid > 0 else { return eye }
        return eye.intersection(Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * (lid - slant)))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * (lid + slant)))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        })
    }
}

/// 감은 눈. 웃으면 위로, 졸면 아래로 휜다.
private nonisolated struct ClosedEye: Shape {
    let isSmiling: Bool

    func path(in rect: CGRect) -> Path {
        let ends = isSmiling ? rect.maxY : rect.minY, middle = isSmiling ? rect.minY : rect.maxY
        return Path { path in
            path.move(to: CGPoint(x: rect.minX, y: ends))
            // 조절점을 4/3만큼 멀리 두면 곡선의 끝이 `middle`에 닿는다.
            let control = ends + (middle - ends) * 4 / 3
            path.addCurve(
                to: CGPoint(x: rect.maxX, y: ends), control1: CGPoint(x: rect.minX + rect.width * 0.1, y: control),
                control2: CGPoint(x: rect.maxX - rect.width * 0.1, y: control))
        }
    }
}

/// 끌고 있는 파일을 눈으로 따라간다. 위치가 바뀔 때 이 뷰만 다시 그린다.
struct DropFace: View {
    let controller: NotchController
    var width: CGFloat = 92
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        GeometryReader { proxy in
            NotchFace(mood: .wide, width: width, gaze: gaze(from: proxy.frame(in: .global)))
        }
        .frame(width: width, height: width / 2)
        .accessibilityHidden(true)
    }

    private func gaze(from face: CGRect) -> CGSize {
        guard !reducesMotion, controller.settings.animationSpeed != .off, let file = controller.dragLocation else { return .init(width: 0, height: 0.6) }
        return Self.gaze(from: CGPoint(x: face.midX, y: face.midY), to: file)
    }

    /// 가까이 오면 가운데를, 멀면 그쪽 끝을 본다.
    static func gaze(from eye: CGPoint, to file: CGPoint) -> CGSize {
        let dx = file.x - eye.x, dy = file.y - eye.y, distance = max(hypot(dx, dy), 60)
        return CGSize(width: dx / distance, height: dy / distance)
    }
}
