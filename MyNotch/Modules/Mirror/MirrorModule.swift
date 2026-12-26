import SwiftUI

@Observable
final class MirrorModule: NotchModule {
    let id = "mirror"
    var title: String { L10n.tr("미러", en: "Mirror") }
    let symbol = "web.camera"
    let camera: MirrorCamera
    let mic: MicController
    var showsMic: Bool { didSet { defaults.set(!showsMic, forKey: "mirror.hidesMic") } }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let open: (URL) -> Bool

    init(
        notices: NoticeCenter, camera: CameraClient = .live, mic: MicSystem = .live, defaults: UserDefaults = .standard,
        open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        self.camera = MirrorCamera(client: camera, defaults: defaults)
        self.mic = MicController(system: mic, defaults: defaults, notices: notices)
        showsMic = !defaults.bool(forKey: "mirror.hidesMic")
        self.defaults = defaults
        self.open = open
    }

    var expandedView: AnyView { AnyView(MirrorView(module: self)) }
    var settingsView: AnyView? { AnyView(MirrorSettings(module: self)) }

    /// 이 앱으로 껐으면 항상, 아니면 어떤 앱이 마이크를 쓰는 동안에만 보인다.
    var compact: CompactContent? {
        guard showsMic, let device = mic.device, mic.isMutedByApp || device.isRunning else { return nil }
        return CompactContent(symbol: device.isMuted ? "mic.slash.fill" : "mic.fill", text: "")
    }

    func start() { mic.start() }

    func stop() {
        camera.close()
        mic.stop()
    }

    func handle(_ action: HotKeys.Action) {
        if action == .microphone { mic.toggle() }
    }

    func openPrivacySettings() { _ = open(PrivacyPane.camera.url) }
}
