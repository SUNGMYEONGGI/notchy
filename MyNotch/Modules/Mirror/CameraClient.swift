import AVFoundation

nonisolated struct Camera: Equatable, Identifiable, Sendable {
    var id: String
    var name: String
}

nonisolated enum CameraProblem: Error, Equatable {
    case denied, restricted, noCamera, busy, disconnected, failed

    init(_ error: (any Error)?) {
        self = switch (error as? AVError)?.code {
        case .deviceInUseByAnotherApplication, .deviceAlreadyUsedByAnotherSession, .deviceLockedForConfigurationByAnotherProcess: .busy
        case .deviceWasDisconnected, .deviceNotConnected: .disconnected
        case .applicationIsNotAuthorizedToUseDevice: .denied
        default: .failed
        }
    }
}

/// 카메라와 주고받는 부분. `preview`를 뺀 나머지는 막힐 수 있어 `MirrorCamera`의 큐에서 부른다.
nonisolated struct CameraClient: Sendable {
    let access: @Sendable () -> AVAuthorizationStatus
    /// 시스템 권한 창을 띄우고 답을 기다린다.
    let request: @Sendable () async -> Void
    let cameras: @Sendable () -> [Camera]
    /// 카메라 연결이 바뀌면 부른다. 반환값을 부르면 멈춘다.
    let watch: @Sendable (@escaping @Sendable () -> Void) -> @Sendable () -> Void
    /// 화면에 붙일 레이어. 첫 `start`보다 먼저 부른다.
    let preview: @MainActor @Sendable () -> CALayer
    /// 고른 카메라가 없으면 시스템이 권하는 카메라를 켜고, 실제로 켠 카메라의 id를 돌려준다.
    /// 준비하는 동안 `isWanted`가 `false`가 되면 켜지 않는다. 켠 뒤에 생긴 문제는 마지막 인자로 알린다.
    let start: @Sendable (
        _ id: String?, _ isWanted: () -> Bool, _ failed: @escaping @Sendable (CameraProblem) -> Void
    ) -> Result<String, CameraProblem>
    let stop: @Sendable () -> Void

    static var live: CameraClient {
        let camera = LiveCamera()
        return CameraClient(
            access: { AVCaptureDevice.authorizationStatus(for: .video) },
            request: { _ = await AVCaptureDevice.requestAccess(for: .video) },
            cameras: { LiveCamera.devices.map { Camera(id: $0.uniqueID, name: $0.localizedName) } },
            watch: { changed in
                let tokens = [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification].map {
                    NotificationToken($0, object: nil) { _ in changed() }
                }
                return { tokens.forEach { $0.remove() } }
            },
            preview: { camera.preview() },
            start: { camera.start($0, isWanted: $1, failed: $2) },
            stop: { camera.stop() })
    }
}

private nonisolated final class NotificationToken: @unchecked Sendable {
    private let token: any NSObjectProtocol
    init(_ name: Notification.Name, object: AnyObject?, _ body: @escaping @Sendable (Notification) -> Void) {
        token = NotificationCenter.default.addObserver(forName: name, object: object, queue: nil, using: body)
    }
    func remove() { NotificationCenter.default.removeObserver(token) }
}

/// `session`과 `layer`는 첫 `start`를 큐에 넣기 전에 메인에서 한 번 만들고 바꾸지 않는다. 나머지는 큐에서만 쓴다.
private nonisolated final class LiveCamera: @unchecked Sendable {
    private var session: AVCaptureSession?
    private var layer: AVCaptureVideoPreviewLayer?
    private var tokens: [NotificationToken] = []

    static var devices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
    }

    @MainActor func preview() -> CALayer {
        if let layer { return layer }
        let session = AVCaptureSession()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        self.session = session
        self.layer = layer
        return layer
    }

    func start(
        _ id: String?, isWanted: () -> Bool, failed: @escaping @Sendable (CameraProblem) -> Void
    ) -> Result<String, CameraProblem> {
        guard let session else { return .failure(.failed) }
        let devices = Self.devices, preferred = AVCaptureDevice.systemPreferredCamera?.uniqueID
        guard let device = devices.first(where: { $0.uniqueID == id }) ?? devices.first(where: { $0.uniqueID == preferred }) ?? devices.first
        else { return .failure(.noCamera) }
        do {
            // 소리는 필요 없으므로 비디오 입력만 넣는다. 마이크 권한도 묻지 않는다.
            let input = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            let canAdd = session.canAddInput(input)
            if canAdd { session.addInput(input) }
            session.commitConfiguration()
            guard canAdd else { return .failure(.failed) }
        } catch {
            return .failure(CameraProblem(error))
        }
        for connection in session.connections where connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        tokens = [
            NotificationToken(AVCaptureSession.runtimeErrorNotification, object: session) {
                failed(CameraProblem($0.userInfo?[AVCaptureSessionErrorKey] as? any Error))
            },
            // 중단이 끝나면 세션이 저절로 다시 켜지므로, 그 전에 완전히 끈다.
            NotificationToken(AVCaptureSession.wasInterruptedNotification, object: session) { _ in failed(.failed) },
        ]
        guard isWanted() else { return .failure(.failed) }
        session.startRunning()
        guard session.isRunning else { return .failure(device.isInUseByAnotherApplication ? .busy : .failed) }
        return .success(device.uniqueID)
    }

    func stop() {
        tokens.forEach { $0.remove() }
        tokens = []
        guard let session else { return }
        session.stopRunning()
        session.inputs.forEach(session.removeInput)
    }
}
