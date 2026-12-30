import AVFoundation
import Foundation
import Synchronization
import SwiftUI
import Testing
@testable import MyNotch

/// 실제 카메라 대신 응답하고, 지금 켜져 있는지와 부른 횟수를 기록한다.
nonisolated final class FakeCamera: Sendable {
    struct State {
        var access = AVAuthorizationStatus.authorized
        /// 권한 창에서 사용자가 고를 답.
        var answer = AVAuthorizationStatus.authorized
        var cameras = [Camera(id: "a", name: "FaceTime HD 카메라"), Camera(id: "b", name: "내 iPhone 카메라")]
        var problem: CameraProblem?
        var isOn = false
        var starts: [String?] = []
        var requests = 0
        var changed: [UUID: @Sendable () -> Void] = [:]
        var failed: (@Sendable (CameraProblem) -> Void)?
        var ranOnMainThread = false
    }

    let state = Mutex(State())
    /// 값을 넣으면 시작이 `signal()`까지 멈춘다.
    let gate = Mutex<DispatchSemaphore?>(nil)
    /// 값을 넣으면 권한 창이 답을 기다린다.
    let answered = Mutex(true)

    var isOn: Bool { state.withLock { $0.isOn } }
    var starts: [String?] { state.withLock { $0.starts } }
    var requests: Int { state.withLock { $0.requests } }

    func change(_ body: (inout State) -> Void) {
        let handlers = state.withLock { state in
            body(&state)
            return Array(state.changed.values)
        }
        for handler in handlers { handler() }
    }

    var client: CameraClient {
        CameraClient(
            access: { self.state.withLock { $0.access } },
            request: {
                self.state.withLock { $0.requests += 1 }
                while !self.answered.withLock({ $0 }) { await Task.yield() }
                self.state.withLock { $0.access = $0.answer }
            },
            cameras: { self.state.withLock { $0.cameras } },
            watch: { changed in
                let id = UUID()
                self.state.withLock { $0.changed[id] = changed }
                return { self.state.withLock { $0.changed[id] = nil } }
            },
            preview: { Self.picture() },
            start: { id, isWanted, failed in
                self.state.withLock {
                    $0.starts.append(id)
                    if Thread.isMainThread { $0.ranOnMainThread = true }
                }
                self.gate.withLock { $0 }?.wait()
                return self.state.withLock { state in
                    if let problem = state.problem { return .failure(problem) }
                    guard let camera = state.cameras.first(where: { $0.id == id }) ?? state.cameras.first else { return .failure(.noCamera) }
                    state.isOn = true
                    state.failed = failed
                    return .success(camera.id)
                }
            },
            stop: { self.state.withLock { $0.isOn = false } })
    }

    @MainActor static func picture() -> CALayer {
        let layer = CAGradientLayer()
        layer.colors = [NSColor.systemTeal.cgColor, NSColor.systemIndigo.cgColor, NSColor.systemOrange.cgColor]
        return layer
    }
}

struct MirrorCameraTests {
    let fake = FakeCamera()
    let defaults = MemoryDefaults()
    let camera: MirrorCamera

    init() { camera = MirrorCamera(client: fake.client, defaults: defaults) }

    /// 큐에 남은 일을 모두 끝낸다. 목록 읽기도 같은 큐를 쓰므로 새 값이 보이면 앞의 일은 끝난 것이다.
    private func settle() async throws {
        let marker = Camera(id: UUID().uuidString, name: "표식")
        if fake.state.withLock({ $0.changed.isEmpty }) { camera.open() }
        fake.change { $0.cameras.append(marker) }
        try await waitUntil { camera.cameras?.contains(marker) == true }
    }

    @Test func openingTheTabNeitherAsksNorStarts() async throws {
        fake.state.withLock { $0.access = .notDetermined }
        camera.open()
        try await settle()
        #expect(camera.phase == .off)
        #expect(fake.requests == 0 && fake.starts.isEmpty)
        // 보이지 않으면 켜지 않는다.
        camera.close()
        camera.turnOn()
        #expect(camera.phase == .off)
    }

    @Test func buttonAsksOnceThenStartsAndClosingStops() async throws {
        fake.state.withLock { $0.access = .notDetermined }
        camera.open()
        camera.turnOn()
        try await waitUntil { camera.phase == .on("a") }
        #expect(fake.requests == 1 && fake.isOn && camera.current?.id == "a")
        #expect(fake.state.withLock { !$0.ranOnMainThread })
        camera.close()
        #expect(camera.phase == .off)
        try await waitUntil { !fake.isOn }
        #expect(fake.state.withLock { $0.changed.isEmpty })
    }

    @Test func closingWhileStartingNeverLeavesTheCameraOn() async throws {
        let gate = DispatchSemaphore(value: 0)
        fake.gate.withLock { $0 = gate }
        camera.open()
        camera.turnOn()
        try await waitUntil { fake.starts.count == 1 }
        camera.close()
        // 첫 시작이 막혀 있는 동안 열고 닫기를 되풀이한다.
        for _ in 0..<5 {
            camera.open()
            camera.turnOn()
            camera.close()
        }
        fake.gate.withLock { $0 = nil }
        gate.signal()
        try await settle()
        #expect(!fake.isOn && camera.phase == .off)
        #expect(fake.starts.count == 1, "이미 취소된 시작은 카메라를 켜지 않아야 함")
    }

    @Test func reopeningWhileStoppingEndsUpOn() async throws {
        let gate = DispatchSemaphore(value: 0)
        fake.gate.withLock { $0 = gate }
        camera.open()
        camera.turnOn()
        try await waitUntil { fake.starts.count == 1 }
        camera.close()
        camera.open()
        camera.turnOn()
        fake.gate.withLock { $0 = nil }
        gate.signal()
        try await waitUntil { camera.phase == .on("a") }
        #expect(fake.isOn && fake.starts.count == 2)
    }

    @Test func answeringThePermissionAfterClosingDoesNotStart() async throws {
        fake.state.withLock { $0.access = .notDetermined }
        fake.answered.withLock { $0 = false }
        camera.open()
        camera.turnOn()
        try await waitUntil { fake.requests == 1 }
        camera.close()
        fake.answered.withLock { $0 = true }
        try await waitUntil { fake.state.withLock { $0.access } == .authorized }
        try await settle()
        #expect(fake.starts.isEmpty && camera.phase == .off)
    }

    @Test func settingStartsOnOpenAndIsKept() async throws {
        #expect(!camera.startsOnOpen)
        camera.startsOnOpen = true
        let next = MirrorCamera(client: fake.client, defaults: defaults)
        next.open()
        try await waitUntil { next.phase == .on("a") }
        next.close()
        try await waitUntil { !fake.isOn }
    }

    @Test func eachProblemIsShown() async throws {
        camera.open()
        fake.state.withLock { $0.access = .notDetermined; $0.answer = .denied }
        camera.turnOn()
        try await waitUntil { camera.phase == .problem(.denied) }
        #expect(fake.starts.isEmpty)
        // 시스템 설정에서 켜고 돌아온 경우
        camera.close()
        fake.state.withLock { $0.access = .authorized }
        camera.open()
        #expect(camera.phase == .off)

        for problem in [CameraProblem.busy, .failed] {
            fake.state.withLock { $0.problem = problem }
            camera.turnOn()
            try await waitUntil { camera.phase == .problem(problem) }
        }
        fake.change { $0.problem = nil; $0.cameras = [] }
        camera.turnOn()
        try await waitUntil { camera.phase == .problem(.noCamera) }
        fake.change { $0.cameras = [Camera(id: "c", name: "USB")] }
        try await waitUntil { camera.phase == .off }
    }

    @Test func systemErrorsMapToProblems() {
        #expect(CameraProblem(AVError(.deviceInUseByAnotherApplication)) == .busy)
        #expect(CameraProblem(AVError(.deviceWasDisconnected)) == .disconnected)
        #expect(CameraProblem(AVError(.applicationIsNotAuthorizedToUseDevice)) == .denied)
        #expect(CameraProblem(nil) == .failed)
    }

    @Test func pickingSwitchesAndUnpluggingStopsWithoutSwitching() async throws {
        camera.open()
        camera.turnOn()
        try await waitUntil { camera.phase == .on("a") }
        camera.select(Camera(id: "b", name: "내 iPhone 카메라"))
        try await waitUntil { camera.phase == .on("b") }
        #expect(defaults.string(forKey: "mirror.camera") == "b")

        fake.change { $0.cameras.removeAll { $0.id == "b" } }
        try await waitUntil { camera.phase == .problem(.disconnected) }
        try await waitUntil { !fake.isOn }
        // 같은 장치의 알림이 여러 번 와도 안내가 남는다.
        fake.change { _ in }
        try await settle()
        #expect(camera.phase == .problem(.disconnected))
        camera.turnOn()
        try await waitUntil { camera.phase == .on("a") }
        #expect(defaults.string(forKey: "mirror.camera") == "b", "고른 카메라는 다시 연결될 때를 위해 남긴다")

        let failed = try #require(fake.state.withLock { $0.failed })
        failed(.failed)
        try await waitUntil { camera.phase == .problem(.failed) }
        try await waitUntil { !fake.isOn }
    }

    // MARK: 실제 노치 화면

    /// 화면 밖에 노치를 만들어 펼친다. 키보드 포커스는 받지 않는다.
    private func expandedNotch(_ module: MirrorModule) async throws -> NotchController {
        module.camera.startsOnOpen = true
        let settings = AppSettings(defaults: MemoryDefaults())
        settings.openDelay = 0
        settings.closeDelay = 0
        let registry = ModuleRegistry(modules: [module, HomeModule()], defaults: MemoryDefaults())
        registry.startAll()
        let controller = NotchController(registry: registry, settings: settings, notices: NoticeCenter())
        let side = CGRect(x: 0, y: 0, width: 663, height: 32)
        controller.findGeometry = {
            NotchGeometry(screenFrame: CGRect(x: -9000, y: -9000, width: 1512, height: 982), safeAreaTop: 32, leftArea: side, rightArea: side)
        }
        var pointer = CGPoint(x: 0, y: 0)
        controller.pointerLocation = { pointer }
        controller.windowsOnScreen = { [] }
        controller.start()
        pointer = CGPoint(x: -9000 + 756, y: -9000 + 970)
        controller.pointerEntered()
        try await waitUntil { module.camera.phase == .on("a") }
        // 켠 뒤에 저절로 꺼지지 않는지 본다.
        try await Task.sleep(for: .milliseconds(200))
        try #require(fake.isOn)
        return controller
    }

    enum Leaving: CaseIterable { case dismiss, tab, hide, disable, quit }

    @Test(arguments: Leaving.allCases)
    func leavingTheTabTurnsTheCameraOff(_ leaving: Leaving) async throws {
        let module = MirrorModule(notices: NoticeCenter(), camera: fake.client, mic: FakeMic().system, defaults: defaults, open: { _ in true })
        let controller = try await expandedNotch(module)
        defer { controller.stop() }
        switch leaving {
        case .dismiss: controller.dismiss()
        case .tab: controller.select("home")
        case .hide: controller.isHidden = true
        case .disable: controller.registry.setEnabled("mirror", false)
        case .quit: controller.registry.stopAll()
        }
        try await waitUntil { !fake.isOn }
        #expect(module.camera.phase == .off)
    }

    /// 화면 잠금처럼 SwiftUI 화면은 그대로인데 창만 안 보이게 된 경우.
    @Test func hiddenWindowReportsWithoutTheViewDisappearing() {
        /// 실제 가림 상태는 다른 창과 화면 잠금에 따라 달라져 직접 정한다.
        final class Window: NSWindow {
            var isSeen = true
            override var occlusionState: NSWindow.OcclusionState { isSeen ? .visible : [] }
        }
        var hidden = 0
        let workspace = NotificationCenter()
        let window = Window(contentRect: CGRect(x: 0, y: 0, width: 8, height: 8), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = CameraPreview.PreviewView(content: FakeCamera.picture(), workspace: workspace) { hidden += 1 }
        defer { window.close() }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(hidden == 0)
        window.isSeen = false
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(hidden == 1)
        // 화면이 꺼지면 가림 상태가 바뀌지 않아도 끈다. 떼어 낸 뒤에는 듣지 않는다.
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        #expect(hidden == 2)
        window.contentView = nil
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        #expect(hidden == 2)
    }
}
