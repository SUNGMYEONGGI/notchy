import SwiftUI

final class AudioModule: NotchModule {
    let id = "audio"
    var title: String { L10n.tr("사운드") }
    let symbol = "speaker.wave.2.fill"
    let audio: AudioController
    private let notices: NoticeCenter

    init(notices: NoticeCenter, system: AudioSystem = .live) {
        self.notices = notices
        audio = AudioController(system: system)
    }

    var expandedView: AnyView { AnyView(AudioView(audio: audio)) }

    func start() { audio.start() }
    func stop() { audio.stop() }
    func didOpen() { audio.open() }

    // MARK: 단축키와 HUD

    /// macOS의 볼륨 키와 같은 16단계. 키보드의 볼륨 키는 macOS가 그대로 처리하고, 이 앱의 단축키만 노치에 보여 준다.
    private static let step: Float = 1 / 16

    func handle(_ action: HotKeys.Action) {
        guard let state = audio.state else { return }
        switch action {
        case .volumeUp, .volumeDown:
            guard state.volume != nil else { return show("speaker.slash", L10n.tr("볼륨 조절 미지원", en: "Volume not adjustable")) }
            // 음소거한 채 올리면 소리가 나지 않아 고장으로 보인다.
            if action == .volumeUp, state.isMuted == true { audio.setMuted(false) }
            audio.onKeyResult = { [weak self] in self?.showVolume() }
            audio.adjustVolume(by: action == .volumeUp ? Self.step : -Self.step)
        case .mute:
            guard let isMuted = state.isMuted else { return show("speaker.slash", L10n.tr("음소거 미지원")) }
            audio.onKeyResult = { [weak self] in self?.showVolume() }
            audio.setMuted(!isMuted)
        default: break
        }
    }

    /// 요청한 값이 아니라 장치에서 다시 읽은 값을 보여 준다.
    private func showVolume() {
        if let error = audio.error { return show("exclamationmark.triangle.fill", error) }
        guard let state = audio.state else { return }
        let level = state.isMuted == true ? 0 : state.volume.map(Double.init)
        let symbol = state.isMuted == true || level == 0 ? "speaker.slash.fill"
            : (level ?? 1) < 0.34 ? "speaker.wave.1.fill" : (level ?? 1) < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        let text = state.isMuted == true ? L10n.tr("음소거됨") : level.map { "\(Int(($0 * 100).rounded()))%" } ?? L10n.tr("음소거 해제")
        show(symbol, text, level: level)
    }

    private func show(_ symbol: String, _ text: String, level: Double? = nil) {
        notices.post(Notice(id: "volume", symbol: symbol, text: text, duration: 1.5, level: level))
    }
}
