import SwiftUI

final class AudioModule: NotchModule {
    let id = "audio"
    var title: String { L10n.tr("사운드") }
    let symbol = "speaker.wave.2.fill"
    let audio: AudioController

    init(system: AudioSystem = .live) { audio = AudioController(system: system) }

    var expandedView: AnyView { AnyView(AudioView(audio: audio)) }

    func start() { audio.start() }
    func stop() { audio.stop() }
    func didOpen() { audio.open() }
}
