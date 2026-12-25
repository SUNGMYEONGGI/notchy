import AppKit

/// 노치와 패널의 위치. 모두 AppKit 전역 좌표(원점은 좌하단)를 쓴다.
struct NotchGeometry: Equatable {
    let screenFrame: CGRect
    /// 접혀 있고 표시할 정보가 없을 때의 영역.
    let idleFrame: CGRect

    /// 노치가 없는 화면이면 `nil`.
    init?(screenFrame: CGRect, safeAreaTop: CGFloat, leftArea: CGRect?, rightArea: CGRect?) {
        guard safeAreaTop > 0, let leftArea, let rightArea else { return nil }
        let width = screenFrame.width - leftArea.width - rightArea.width
        guard width > 0 else { return nil }

        self.screenFrame = screenFrame
        // NSWindow는 좌표를 정수로 내림하므로, 0.5pt가 비지 않게 바깥쪽 정수로 넓힌다.
        idleFrame = CGRect(
            x: screenFrame.minX + leftArea.width, y: screenFrame.maxY - safeAreaTop,
            width: width, height: safeAreaTop
        ).integral
    }

    init?(screen: NSScreen) {
        self.init(
            screenFrame: screen.frame, safeAreaTop: screen.safeAreaInsets.top,
            leftArea: screen.auxiliaryTopLeftArea, rightArea: screen.auxiliaryTopRightArea)
    }

    static func current() -> NotchGeometry? {
        NSScreen.screens.lazy.compactMap(NotchGeometry.init(screen:)).first
    }

    /// 접힌 노치 옆에 정보를 붙인 영역.
    func collapsedFrame(left: CGFloat, right: CGFloat) -> CGRect {
        CGRect(x: idleFrame.minX - left, y: idleFrame.minY, width: left + idleFrame.width + right, height: idleFrame.height)
    }

    func expandedFrame(_ size: PanelSize) -> CGRect {
        let size = size.expandedSize(notchHeight: idleFrame.height)
        return CGRect(
            x: (idleFrame.midX - size.width / 2).rounded(.down), y: idleFrame.maxY - size.height,
            width: size.width, height: size.height)
    }

    /// 공개된 전체화면 감지 API가 없어 창 배치로 판단한다. macOS 27.3에서 확인한 차이를 쓴다.
    /// 전체화면 Space에는 Finder의 데스크탑 아이콘 창이 없고, 화면을 채운 앱 창이나 검은 배경 창이 있다.
    /// 메뉴 막대 창은 전체화면에서도 남아 있어 기준으로 쓸 수 없다.
    /// 창의 위치와 레벨만 읽으므로 화면 기록 권한이 필요 없다.
    func isFullScreen(windows: [(layer: Int, bounds: CGRect)]) -> Bool {
        let filling = windows.filter {
            $0.bounds.minX == screenFrame.minX && $0.bounds.width == screenFrame.width
                && screenFrame.intersects($0.bounds)
                // 노치 아래부터 채우는 앱과 노치 옆까지 채우는 앱이 모두 있다.
                && $0.bounds.height >= screenFrame.height - idleFrame.height - 1
        }
        let backdrop = Int(CGWindowLevelForKey(.desktopWindow)) + 1
        return !filling.contains { $0.layer == Int(CGWindowLevelForKey(.desktopIconWindow)) }
            && filling.contains { $0.layer == 0 || $0.layer == backdrop }
    }

    /// 지금 화면에 보이는 창 목록.
    static func windowsOnScreen() -> [(layer: Int, bounds: CGRect)] {
        // 창 목록의 좌표는 주 화면 좌상단이 원점이라 AppKit 좌표로 바꾼다.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { window in
            guard let layer = window[kCGWindowLayer] as? Int,
                  let dictionary = window[kCGWindowBounds] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary) else { return nil }
            return (layer, CGRect(x: bounds.minX, y: top - bounds.maxY, width: bounds.width, height: bounds.height))
        }
    }
}
