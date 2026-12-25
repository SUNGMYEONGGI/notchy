import AppKit

/// 노치와 패널의 위치. 모두 AppKit 전역 좌표(원점은 좌하단)를 쓴다.
struct NotchGeometry: Equatable {
    static let expandedSize = CGSize(width: 480, height: 160)

    let idleFrame: CGRect
    let expandedFrame: CGRect

    /// 노치가 없는 화면이면 `nil`.
    init?(screenFrame: CGRect, safeAreaTop: CGFloat, leftArea: CGRect?, rightArea: CGRect?) {
        guard safeAreaTop > 0, let leftArea, let rightArea else { return nil }
        let width = screenFrame.width - leftArea.width - rightArea.width
        guard width > 0 else { return nil }

        // NSWindow는 좌표를 정수로 내림하므로, 0.5pt가 비지 않게 바깥쪽 정수로 넓힌다.
        idleFrame = CGRect(
            x: screenFrame.minX + leftArea.width, y: screenFrame.maxY - safeAreaTop,
            width: width, height: safeAreaTop
        ).integral
        expandedFrame = CGRect(
            x: idleFrame.midX - Self.expandedSize.width / 2, y: screenFrame.maxY - Self.expandedSize.height,
            width: Self.expandedSize.width, height: Self.expandedSize.height)
    }

    init?(screen: NSScreen) {
        self.init(
            screenFrame: screen.frame, safeAreaTop: screen.safeAreaInsets.top,
            leftArea: screen.auxiliaryTopLeftArea, rightArea: screen.auxiliaryTopRightArea)
    }
}
