import CoreAudio
import Foundation
import Synchronization

@Observable
final class AudioController {
    /// 아직 읽지 않았으면 `nil`.
    private(set) var state: AudioState?
    /// 마지막 동작이 실패했을 때의 안내.
    private(set) var error: String?
    /// 사용자가 조절 중인 볼륨. 밖에서 온 변경이 슬라이더를 되돌리지 않도록 끝날 때까지 이 값을 보여 준다.
    private var adjusting: Adjustment?

    private struct Adjustment: Equatable {
        var device: AudioObjectID
        var volume: Float
    }

    /// 큐에서만 바꾼다.
    private nonisolated struct Listeners {
        var system: AudioSystem.Remove?
        var device: (id: AudioObjectID, remove: AudioSystem.Remove)?
    }

    @ObservationIgnored private let system: AudioSystem
    /// HAL 호출은 막힐 수 있으므로 메인 스레드 밖에서 한다. 직렬이라 동작과 결과의 순서가 지켜진다.
    @ObservationIgnored private let queue = DispatchQueue(label: "MyNotch.Audio", qos: .userInitiated)
    @ObservationIgnored private let listeners = Mutex(Listeners())
    /// `stop()` 뒤에 도착한 결과를 버리기 위한 번호. `nil`이면 멈춘 상태다.
    @ObservationIgnored private var session: UUID?
    @ObservationIgnored private var isDragging = false
    @ObservationIgnored private var isSendingVolume = false
    /// 단축키로 바꾼 결과가 정해지면 한 번 부른다.
    @ObservationIgnored var onKeyResult: (() -> Void)?

    init(system: AudioSystem) { self.system = system }

    var volume: Float? { state?.volume.map { adjusting?.volume ?? $0 } }

    func start() {
        guard session == nil else { return }
        session = UUID()
        refresh()
    }

    func stop() {
        session = nil
        state = nil
        error = nil
        adjusting = nil
        isDragging = false
        isSendingVolume = false
        onKeyResult = nil
        queue.async {
            self.listeners.withLock {
                $0.system?()
                $0.device?.remove()
                $0 = Listeners()
            }
        }
    }

    /// 화면이 열릴 때 부른다. 지난번 오류는 지운다.
    func open() {
        error = nil
        refresh()
    }

    func refresh() { run(nil) }

    /// 사용자가 직접 골랐을 때만 부른다.
    func select(_ device: AudioDevice) {
        run(.select(device.id)) { [weak self] status in
            self?.error = status == noErr ? nil : L10n.tr("%@(으)로 바꾸지 못했습니다", device.name)
        }
    }

    func setMuted(_ muted: Bool) {
        guard let device = state?.current else { return }
        run(.mute(muted, device)) { [weak self] status in
            self?.error = status == noErr ? nil : L10n.tr("음소거를 바꾸지 못했습니다")
            self?.reportKeyResult()
        }
    }

    func setDragging(_ dragging: Bool) {
        isDragging = dragging
        if dragging {
            adjusting = nil
            if let device = state?.current, let volume = state?.volume {
                adjusting = Adjustment(device: device, volume: volume)
            }
        } else if !isSendingVolume {
            adjusting = nil
        }
    }

    func setVolume(_ volume: Float) {
        guard let device = state?.current, state?.volume != nil else { return }
        // 끄는 도중 출력 장치가 바뀌면, 이전 장치에 맞춘 볼륨을 새 장치에 보내지 않는다.
        if isDragging, adjusting?.device != device { return }
        adjusting = Adjustment(device: device, volume: min(max(volume, 0), 1))
        if !isSendingVolume { sendVolume() }
    }

    /// 키보드와 VoiceOver로 한 단계씩 조절한다.
    func adjustVolume(by step: Float) {
        if let volume { setVolume(volume + step) }
    }

    /// 한 번에 하나만 보내고, 그동안 바뀐 값은 마지막 것만 이어서 보낸다.
    private func sendVolume() {
        guard let sent = adjusting else { return }
        isSendingVolume = true
        run(.volume(sent.volume, sent.device)) { [weak self] status in
            guard let self else { return }
            isSendingVolume = false
            error = status == noErr ? nil : L10n.tr("볼륨을 바꾸지 못했습니다")
            if let adjusting, adjusting != sent {
                sendVolume()
            } else {
                if !isDragging { adjusting = nil }
                reportKeyResult()
            }
        }
    }

    private func reportKeyResult() {
        // 음소거를 풀면서 볼륨도 바꾸는 중이면 볼륨까지 끝난 뒤에 알린다.
        guard !isSendingVolume else { return }
        onKeyResult?()
        onKeyResult = nil
    }

    /// 명령을 보낸 뒤 상태를 다시 읽는다. 명령이 없으면 읽기만 한다.
    private func run(_ command: AudioCommand?, completion: (@MainActor (OSStatus) -> Void)? = nil) {
        guard let session else { return }
        let changed: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        queue.async { [system, queue] in
            // 읽는 사이의 변경을 놓치지 않도록 관찰부터 시작한다.
            self.listeners.withLock { if $0.system == nil { $0.system = system.listen(nil, queue, changed) } }
            let status = command.map(system.perform) ?? noErr
            var state = system.read()
            self.listeners.withLock {
                guard $0.device?.id != state.current else { return }
                $0.device?.remove()
                $0.device = state.current.map { ($0, system.listen($0, queue, changed)) }
                state = system.read()
            }
            Task { @MainActor in
                guard self.session == session else { return }
                if self.state != state { self.state = state }
                // 조절하던 장치가 바뀌었으면 새 장치의 실제 볼륨을 보여 준다.
                if let adjusting = self.adjusting, adjusting.device != state.current { self.adjusting = nil }
                completion?(status)
            }
        }
    }
}
