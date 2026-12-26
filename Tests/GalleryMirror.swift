import SwiftUI
import Testing
@testable import MyNotch

@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct MirrorGallery {
    private func shot(
        _ name: String, size: PanelSize = .standard, language: AppLanguage? = nil, turnsOn: Bool = false,
        camera change: (inout FakeCamera.State) -> Void = { _ in }, mic changeMic: (inout FakeMic.State) -> Void = { _ in }, mutes: Bool = false
    ) async throws {
        let camera = FakeCamera(), mic = FakeMic()
        camera.state.withLock { change(&$0) }
        mic.state.withLock { changeMic(&$0) }
        let module = MirrorModule(notices: NoticeCenter(), camera: camera.client, mic: mic.system, defaults: MemoryDefaults(), open: { _ in true })
        module.camera.startsOnOpen = turnsOn
        module.start()
        defer { module.stop() }
        try await waitUntil { module.mic.isLoaded }
        if mutes {
            module.handle(.microphone)
            try await waitUntil { module.mic.isMutedByApp }
        }
        try await snapshot(name, [module], size: size, language: language)
    }

    @Test func mirror() async throws {
        let one: (inout FakeCamera.State) -> Void = { $0.cameras.removeLast() }
        try await shot("mirror-off")
        try await shot("mirror-on", turnsOn: true, mic: { $0.devices["main"]?.isRunning = true })
        try await shot("mirror-on-small-muted", size: .small, turnsOn: true, mutes: true)
        try await shot("mirror-off-small-one", size: .small, camera: one, mic: { $0.current = "usb" }, mutes: true)
        try await shot("mirror-large", size: .large, turnsOn: true)
        try await shot("mirror-denied-small", size: .small, camera: { $0.access = .denied }, mic: { $0.current = "fixed" })
        try await shot("mirror-none", camera: { $0.cameras = [] }, mic: { $0.current = nil })
        try await shot("mirror-busy-small", size: .small, turnsOn: true, camera: { $0.problem = .busy })
        try await shot("mirror-failed-small", size: .small, turnsOn: true, camera: { $0.problem = .failed })
        try await shot("mirror-restricted-small", size: .small, camera: { $0.access = .restricted })
        // 영어로 바꾸면 뒤의 화면도 영어가 되므로 마지막에 찍는다.
        try await shot("mirror-denied-small-en", size: .small, language: .en, camera: { $0.access = .denied }, mic: { $0.current = "usb"; $0.devices["usb"]?.name = "Scarlett 2i2 USB Audio Interface" }, mutes: true)
        try await shot("mirror-on-en", language: .en, turnsOn: true, mic: { $0.devices["main"]?.isRunning = true })
    }
}
