import SwiftUI

@Observable
final class MirrorModule: NotchModule {
    let id = "mirror"
    var title: String { L10n.tr("미러", en: "Mirror") }
    let symbol = "web.camera"
    let camera: MirrorCamera
    @ObservationIgnored private let open: (URL) -> Bool

    init(
        camera: CameraClient = .live, defaults: UserDefaults = .standard,
        open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        self.camera = MirrorCamera(client: camera, defaults: defaults)
        self.open = open
    }

    var expandedView: AnyView { AnyView(MirrorView(module: self)) }
    var settingsView: AnyView? { AnyView(MirrorSettings(module: self)) }

    func start() {}
    func stop() { camera.close() }

    func openPrivacySettings() { _ = open(PrivacyPane.camera.url) }
}
