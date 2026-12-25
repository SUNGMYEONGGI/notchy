import AppKit
import ApplicationServices

/// 앱 하나의 창 위치. 좌표는 주 화면 왼쪽 위가 원점이고 아래로 커진다(Accessibility 좌표).
nonisolated struct AppWindows: Codable, Hashable, Sendable {
    var bundleID: String
    var frames: [CGRect]
}

/// 다른 앱의 창을 읽고 옮기는 통로. 테스트는 가짜를 넣어 권한 창이 뜨지 않게 한다.
nonisolated struct WindowClient: Sendable {
    enum Placement: Sendable {
        /// 앱이 아직 저장한 만큼 창을 만들지 않았다.
        case notReady
        case done, failed
    }

    var isTrusted: @Sendable () -> Bool
    /// 시스템 권한 창을 띄운다.
    var requestTrust: @Sendable () -> Void
    /// 최소화하거나 전체 화면인 창은 빼고, 지금 있는 창의 위치.
    var frames: @Sendable (_ bundleID: String) async -> [CGRect]
    /// `isLastTry`면 창이 모자라도 있는 만큼 옮기고 `failed`를 돌려준다.
    var place: @Sendable (_ windows: AppWindows, _ isLastTry: Bool) async -> Placement
}

nonisolated enum WindowLayout {
    /// 저장한 위치마다 지금 가장 가까이 있는 창을 고른다. 창 목록의 순서는 앞뒤 순서라 실행할 때마다 다르다.
    static func match(_ saved: [CGRect], to current: [CGRect]) -> [(window: Int, frame: CGRect)] {
        var free = Array(current.indices)
        return saved.compactMap { frame in
            guard let window = free.min(by: { distance(current[$0], frame) < distance(current[$1], frame) }) else { return nil }
            free.removeAll { $0 == window }
            return (window, frame)
        }
    }

    private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height)
    }

    /// 저장한 뒤 모니터가 바뀌었어도 창 전체가 화면 하나에 들어오게 한다.
    static func clamp(_ frame: CGRect, to screens: [CGRect]) -> CGRect {
        func overlap(_ screen: CGRect) -> CGFloat {
            let common = screen.intersection(frame)
            return common.isNull ? 0 : common.width * common.height
        }
        // 어느 화면과도 겹치지 않으면 첫 번째인 주 화면으로 가져온다.
        guard let first = screens.first else { return frame }
        let screen = screens.dropFirst().reduce(first) { overlap($1) > overlap($0) ? $1 : $0 }
        let size = CGSize(width: min(frame.width, screen.width), height: min(frame.height, screen.height))
        return CGRect(
            x: min(max(frame.minX, screen.minX), screen.maxX - size.width),
            y: min(max(frame.minY, screen.minY), screen.maxY - size.height), width: size.width, height: size.height)
    }

    /// 메뉴 막대와 Dock을 뺀 화면 영역. 첫 번째가 주 화면이다.
    @MainActor
    static func screens() -> [CGRect] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.map { screen in
            let visible = screen.visibleFrame
            return CGRect(x: visible.minX, y: top - visible.maxY, width: visible.width, height: visible.height)
        }
    }
}

extension WindowClient {
    /// 응답하지 않는 앱이 붙잡을 수 있어 메인이 아닌 전용 큐에서 부른다.
    private nonisolated static let queue = DispatchQueue(label: "MyNotch.windows", qos: .userInitiated)

    private nonisolated static func onQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in queue.async { continuation.resume(returning: work()) } }
    }

    static let live = WindowClient(
        isTrusted: { AXIsProcessTrusted() },
        // 상수 kAXTrustedCheckOptionPrompt는 전역 변수라 Swift 6에서 쓸 수 없다.
        requestTrust: { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) },
        frames: { bundleID in await onQueue { AXWindow.all(of: bundleID).map(\.frame) } },
        place: { saved, isLastTry in
            await onQueue {
                let windows = AXWindow.all(of: saved.bundleID)
                guard windows.count >= saved.frames.count || isLastTry else { return .notReady }
                let moves = WindowLayout.match(saved.frames, to: windows.map(\.frame))
                let moved = moves.filter { windows[$0.window].move(to: $0.frame) }
                return moved.count == saved.frames.count ? .done : .failed
            }
        })
}

/// 창 하나. 만든 큐에서만 쓴다.
private nonisolated struct AXWindow {
    let element: AXUIElement
    let frame: CGRect

    static func all(of bundleID: String) -> [AXWindow] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).flatMap { app in
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 1)
            return (value(element, kAXWindowsAttribute) as? [AXUIElement] ?? []).compactMap(AXWindow.init)
        }
    }

    private init?(_ element: AXUIElement) {
        // 제한 시간은 앱 요소에서 창 요소로 이어지지 않는다.
        AXUIElementSetMessagingTimeout(element, 1)
        guard Self.value(element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              Self.value(element, kAXMinimizedAttribute) as? Bool != true,
              Self.value(element, "AXFullScreen") as? Bool != true,
              let frame = Self.frame(of: element) else { return nil }
        (self.element, self.frame) = (element, frame)
    }

    /// 앱이 크기를 글자 단위로 맞추기도 하므로 조금 다른 것은 성공으로 본다.
    func move(to target: CGRect) -> Bool {
        var origin = target.origin, size = target.size
        guard let position = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) else { return false }
        // 옮기기 전 화면의 크기에 막힐 수 있어 옮긴 다음 크기를 바꾸고, 그때 밀린 위치를 다시 맞춘다.
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
        AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, extent)
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
        guard let result = Self.frame(of: element) else { return false }
        return abs(result.minX - target.minX) < 10 && abs(result.minY - target.minY) < 10
            && abs(result.width - target.width) < 40 && abs(result.height - target.height) < 40
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = value(element, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }
}
