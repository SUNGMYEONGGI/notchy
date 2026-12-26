import AVFoundation
import Synchronization

/// 미러 탭이 보이는 동안에만 카메라를 켠다. 탭이 닫히면 다시 열어도 사용자가 켜기 전까지 꺼져 있다.
@Observable
final class MirrorCamera {
    enum Phase: Equatable {
        case off, starting
        /// 켜진 카메라의 id.
        case on(String)
        case problem(CameraProblem)
    }

    private(set) var phase = Phase.off
    /// 아직 확인하지 않았으면 `nil`.
    private(set) var cameras: [Camera]?
    /// 사용자가 고른 카메라. 지금 연결되지 않았어도 남겨 둔다.
    private(set) var selectedID: String?
    private(set) var layer: CALayer?
    var startsOnOpen: Bool { didSet { defaults.set(startsOnOpen, forKey: "mirror.startsOnOpen") } }

    @ObservationIgnored private let client: CameraClient
    @ObservationIgnored private let defaults: UserDefaults
    /// 시작과 정지는 메인 스레드를 막는다. 직렬이라 나중에 넣은 정지가 항상 마지막에 실행된다.
    @ObservationIgnored private let queue = DispatchQueue(label: "MyNotch.Camera", qos: .userInitiated)
    /// 지금 켜져 있거나 켜는 중인 요청. 큐에서도 읽어 이미 취소된 시작을 건너뛴다.
    @ObservationIgnored private let request = Mutex<UUID?>(nil)
    /// 탭이 보이는 동안에만 있다.
    @ObservationIgnored private var unwatch: (@Sendable () -> Void)?

    init(client: CameraClient, defaults: UserDefaults) {
        self.client = client
        self.defaults = defaults
        selectedID = defaults.string(forKey: "mirror.camera")
        startsOnOpen = defaults.bool(forKey: "mirror.startsOnOpen")
    }

    private var isActive: Bool { request.withLock { $0 } != nil }

    /// 미러 화면이 보이는 중인지.
    var isShowing: Bool { if case .on = phase { true } else { false } }

    /// 켜져 있거나, 켜면 쓰게 될 카메라. 시스템이 고를 차례면 `nil`.
    var current: Camera? {
        let id = if case .on(let id) = phase { id } else { selectedID }
        return cameras?.first { $0.id == id }
    }

    // MARK: 화면이 부르는 동작

    func open() {
        guard unwatch == nil else { return }
        unwatch = client.watch { [weak self] in Task { @MainActor in self?.refresh() } }
        phase = .off
        refresh()
        if startsOnOpen { turnOn() }
    }

    func close() {
        unwatch?()
        unwatch = nil
        turnOff()
    }

    func turnOn() {
        guard unwatch != nil, !isActive else { return }
        let id = UUID()
        request.withLock { $0 = id }
        phase = .starting
        layer = client.preview()
        Task {
            var access = await readAccess()
            if access == .notDetermined {
                await client.request()
                access = await readAccess()
            }
            // 권한 창에 답하는 동안 탭이 닫혔으면 켜지 않는다.
            guard isCurrent(id) else { return }
            switch access {
            case .authorized: start(id)
            case .restricted: fail(.restricted, id)
            default: fail(.denied, id)
            }
        }
    }

    func turnOff() {
        phase = .off
        end()
    }

    func select(_ camera: Camera) {
        selectedID = camera.id
        defaults.set(camera.id, forKey: "mirror.camera")
        guard isActive else { return }
        turnOff()
        turnOn()
    }

    // MARK: 카메라

    private nonisolated func isCurrent(_ id: UUID) -> Bool { request.withLock { $0 } == id }

    private func readAccess() async -> AVAuthorizationStatus {
        await withCheckedContinuation { continuation in
            queue.async { [client] in continuation.resume(returning: client.access()) }
        }
    }

    private func start(_ id: UUID) {
        let failed: @Sendable (CameraProblem) -> Void = { [weak self] problem in
            Task { @MainActor in self?.fail(problem, id) }
        }
        queue.async { [client, selectedID] in
            guard self.isCurrent(id) else { return }
            let result = client.start(selectedID, { self.isCurrent(id) }, failed)
            Task { @MainActor in
                guard self.isCurrent(id) else { return }
                switch result {
                case .success(let camera): self.phase = .on(camera)
                case .failure(let problem): self.fail(problem, id)
                }
            }
        }
    }

    private func fail(_ problem: CameraProblem, _ id: UUID) {
        guard isCurrent(id) else { return }
        end()
        phase = .problem(problem)
    }

    private func end() {
        guard isActive else { return }
        request.withLock { $0 = nil }
        queue.async { [client] in client.stop() }
    }

    /// 권한은 묻지 않고 확인만 한다.
    private func refresh() {
        queue.async { [client] in
            let cameras = client.cameras(), access = client.access()
            Task { @MainActor in self.update(cameras, access) }
        }
    }

    private func update(_ cameras: [Camera], _ access: AVAuthorizationStatus) {
        guard unwatch != nil else { return }
        if self.cameras != cameras { self.cameras = cameras }
        // 다른 카메라로 저절로 바꾸지 않는다. 어느 카메라를 켤지는 사용자가 정한다.
        if case .on(let id) = phase, !cameras.contains(where: { $0.id == id }), let request = request.withLock({ $0 }) {
            return fail(.disconnected, request)
        }
        guard !isActive else { return }
        switch access {
        case .denied: phase = .problem(.denied)
        case .restricted: phase = .problem(.restricted)
        default:
            if cameras.isEmpty, phase == .off {
                phase = .problem(.noCamera)
            } else if !cameras.isEmpty, [.problem(.noCamera), .problem(.denied), .problem(.restricted)].contains(phase) {
                phase = .off
            }
        }
    }
}
