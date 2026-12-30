import AVFAudio

nonisolated enum AmbientFailure: Error, Equatable {
    case missingFile, unreadableFile, noOutput

    var message: String {
        switch self {
        case .missingFile: L10n.tr("집중 소리 파일을 찾을 수 없습니다. 파일을 다시 골라 주세요", en: "Can't find the focus sound file. Choose it again")
        case .unreadableFile: L10n.tr("집중 소리 파일을 재생할 수 없습니다. 다른 파일을 골라 주세요", en: "Can't play the focus sound file. Choose another one")
        case .noOutput: L10n.tr("출력 장치를 열 수 없어 집중 소리를 멈췄습니다", en: "Focus sound stopped because the output device is unavailable")
        }
    }
}

/// 집중 소리 재생. 테스트에서 실제 소리가 나지 않도록 클로저로 받는다.
struct AmbientPlayer {
    /// 재생하던 소리가 있으면 새 소리로 바꾼다. 재생하지 못하거나 도중에 끊기면 이유를 알린다.
    let play: (AmbientSettings, _ onFailure: @escaping @MainActor @Sendable (AmbientFailure) -> Void) -> Void
    let setGain: (Float) -> Void
    /// `waits`가 참이면 소리가 잦아들 때까지 잠깐 기다린다. 앱을 끝내거나 잠들기 직전에 쓴다.
    let stop: (_ waits: Bool) -> Void

    static let live = {
        let engine = AmbientEngine()
        return AmbientPlayer(play: engine.play, setGain: engine.setGain, stop: engine.stop)
    }()
}

/// 재생하는 동안에만 `AVAudioEngine`을 갖는다. 멈추면 엔진을 버려 오디오 장치를 놓는다.
///
/// Bluetooth 장치는 여는 데 오래 걸릴 수 있어 모든 일을 `queue`에서 하고, 상태도 거기서만 만진다.
nonisolated final class AmbientEngine: @unchecked Sendable {
    private typealias Request = (settings: AmbientSettings, onFailure: @MainActor @Sendable (AmbientFailure) -> Void)

    private static let fadeSteps = 10
    private static let fadeStep = 0.015

    private let queue = DispatchQueue(label: "MyNotch.ambient", qos: .userInitiated)
    private let configure: (AVAudioEngine) throws -> Void
    private var engine: AVAudioEngine?
    private var loop: AmbientFileLoop?
    private var observer: (any NSObjectProtocol)?
    private var request: Request?
    private var gain: Float = 0
    /// 다음 집중에서 이어 들을 자리.
    private var filePosition: (bookmark: Data, frame: AVAudioFramePosition)?

    /// 테스트는 `configure`에서 장치 없이 렌더링하는 방식으로 바꾼다.
    init(configure: @escaping (AVAudioEngine) throws -> Void = { _ in }) { self.configure = configure }

    func play(_ settings: AmbientSettings, onFailure: @escaping @MainActor @Sendable (AmbientFailure) -> Void) {
        queue.async { [self] in
            close()
            request = (settings, onFailure)
            gain = settings.gain
            open()
        }
    }

    func setGain(_ value: Float) {
        queue.async { [self] in
            gain = value
            engine?.mainMixerNode.outputVolume = value
        }
    }

    func stop(waits: Bool) {
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            request = nil
            close()
            done.signal()
        }
        // 장치가 응답하지 않아도 앱 종료를 오래 붙잡지 않는다.
        if waits { _ = done.wait(timeout: .now() + 0.5) }
    }

    /// 앞서 부른 일이 모두 끝난 뒤의 상태를 본다. `scheduledSeconds`는 재생을 시작한 뒤 플레이어에 넘긴 파일 분량이고, 파일이 아니면 0이다.
    func inspect<T>(_ body: (_ engine: AVAudioEngine?, _ scheduledSeconds: Double) throws -> T) rethrows -> T {
        try queue.sync { try body(engine, loop?.scheduledSeconds ?? 0) }
    }

    // MARK: queue에서만 부른다

    private func open(retries: Int = 3) {
        guard let request else { return }
        do {
            let engine = AVAudioEngine()
            try configure(engine)
            // 출력 장치가 없을 때 mainMixerNode를 만들면 Swift에서 잡을 수 없는 예외가 난다.
            let output = engine.outputNode.outputFormat(forBus: 0)
            guard output.sampleRate > 0, output.channelCount > 0 else { throw AmbientFailure.noOutput }
            self.engine = engine
            engine.mainMixerNode.outputVolume = 0
            if request.settings.sound == .file {
                guard let file = request.settings.file else { throw AmbientFailure.missingFile }
                loop = try AmbientFileLoop(
                    file, from: filePosition?.bookmark == file.bookmark ? filePosition!.frame : 0, engine: engine, queue: queue
                ) { [weak self] in self?.fail($0) }
            } else {
                try Self.connectNoise(request.settings.sound, to: engine)
            }
            // 알림은 엔진 안의 스레드에서 오므로, 거기서 엔진을 없애지 않게 옮겨서 처리한다.
            observer = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
            ) { [weak self, weak engine] _ in
                self?.queue.async { [weak self, weak engine] in
                    guard let self, let engine, engine === self.engine, !engine.isRunning else { return }
                    close()
                    open()
                }
            }
            do { try engine.start() } catch { throw AmbientFailure.noOutput }
            try loop?.start()
            fade(to: gain)
        } catch {
            close()
            let failure = error as? AmbientFailure ?? .noOutput
            guard failure == .noOutput, retries > 0 else { return fail(failure) }
            // 장치를 바꾸는 중에는 새 장치가 잠깐 없을 수 있다. 그 사이 멈추거나 다시 재생했으면 그만둔다.
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in
                if let self, engine == nil { open(retries: retries - 1) }
            }
        }
    }

    private func fail(_ failure: AmbientFailure) {
        guard let onFailure = request?.onFailure else { return }
        request = nil
        close()
        Task { @MainActor in onFailure(failure) }
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let engine, engine.isRunning, engine.mainMixerNode.outputVolume > 0 { fade(to: 0) }
        if let loop { filePosition = (loop.bookmark, loop.stop()) }
        loop = nil
        engine?.stop()
        engine = nil
    }

    /// 볼륨을 잘게 나눠 바꾼다. 이 큐는 이 엔진만 쓰므로 기다려도 다른 일을 막지 않는다.
    private func fade(to target: Float) {
        guard let mixer = engine?.mainMixerNode else { return }
        let start = mixer.outputVolume
        for step in 1...Self.fadeSteps {
            mixer.outputVolume = start + (target - start) * Float(step) / Float(Self.fadeSteps)
            Thread.sleep(forTimeInterval: Self.fadeStep)
        }
    }

    /// 렌더 블록은 실시간 스레드에서 불린다. 이 함수가 `nonisolated`라 블록에 MainActor 검사가 붙지 않고,
    /// 생성기를 포인터로 다뤄 할당, 잠금, 독점 접근 검사가 없다.
    private static func connectNoise(_ sound: AmbientSound, to engine: AVAudioEngine) throws {
        let generators = NoiseGenerators(sound)
        let format = AVAudioFormat(standardFormatWithSampleRate: NoiseGenerator.sampleRate, channels: 2)!
        let node = AVAudioSourceNode(format: format) { [generators, pointer = generators.pointer] _, _, frameCount, output in
            withExtendedLifetime(generators) {
                let channels = UnsafeMutableAudioBufferListPointer(output)
                for channel in 0..<min(channels.count, NoiseGenerators.count) {
                    guard let samples = channels[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
                    for frame in 0..<Int(frameCount) { samples[frame] = pointer[channel].next() }
                }
            }
            return noErr
        }
        engine.attach(node)
        try engine.connectNode(node, to: engine.mainMixerNode, format: format)
    }
}

/// 왼쪽과 오른쪽을 따로 만들어야 소리가 머리 한가운데에 뭉치지 않는다. 메모리는 노드가 사라질 때 함께 놓는다.
private nonisolated final class NoiseGenerators {
    static let count = 2
    let pointer = UnsafeMutablePointer<NoiseGenerator>.allocate(capacity: count)

    init(_ sound: AmbientSound) {
        for channel in 0..<Self.count {
            (pointer + channel).initialize(to: NoiseGenerator(sound, seed: .random(in: 1 ... .max)))
        }
    }

    deinit {
        pointer.deinitialize(count: Self.count)
        pointer.deallocate()
    }
}

/// 파일을 조금씩 읽어 끝과 처음을 틈 없이 잇는다. 몇 초 분량만 메모리에 둔다. `queue`에서만 쓴다.
/// ponytail: 끝과 처음을 섞지는 않는다. 반복용이 아닌 파일은 이음매가 들릴 수 있고, 거슬리면 교차 페이드를 넣는다.
private nonisolated final class AmbientFileLoop: @unchecked Sendable {
    private static let secondsAhead = 2.0

    let bookmark: Data
    private let file: AVAudioFile
    private let player = AVAudioPlayerNode()
    private let queue: DispatchQueue
    private let onFailure: (AmbientFailure) -> Void
    private var queued: AVAudioFramePosition = 0
    private var scheduled: AVAudioFramePosition = 0
    private var isStopped = false

    private var queuedSeconds: Double { Double(queued) / file.processingFormat.sampleRate }
    var scheduledSeconds: Double { Double(scheduled) / file.processingFormat.sampleRate }

    init(
        _ source: AmbientFile, from position: AVAudioFramePosition, engine: AVAudioEngine, queue: DispatchQueue,
        onFailure: @escaping (AmbientFailure) -> Void
    ) throws {
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: source.bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale),
            FileManager.default.fileExists(atPath: url.path),
            // 북마크는 휴지통까지 따라간다.
            !url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" })
        else { throw AmbientFailure.missingFile }
        // 아주 짧은 파일은 반복해도 소리가 아니라 잡음이 되고, 버퍼만 끝없이 만들게 된다.
        guard let file = try? AVAudioFile(forReading: url), Double(file.length) >= file.processingFormat.sampleRate * 0.1
        else { throw AmbientFailure.unreadableFile }
        // 채널 배치를 모르는 다채널 파일은 믹서가 오류 없이 무음으로 만든다.
        let layout = (file.processingFormat.channelLayout?.layoutTag ?? kAudioChannelLayoutTag_Unknown) & 0xFFFF_0000
        guard file.processingFormat.channelCount <= 2
            || ![kAudioChannelLayoutTag_Unknown, kAudioChannelLayoutTag_DiscreteInOrder].contains(layout)
        else { throw AmbientFailure.unreadableFile }
        file.framePosition = position < file.length ? position : 0
        (self.file, self.queue, self.onFailure, bookmark) = (file, queue, onFailure, source.bookmark)
        engine.attach(player)
        do { try engine.connectNode(player, to: engine.mainMixerNode, format: file.processingFormat) }
        catch { throw AmbientFailure.unreadableFile }
    }

    func start() throws {
        try refill()
        try player.playAudio()
    }

    /// 멈추고, 마지막으로 들린 자리를 돌려준다.
    func stop() -> AVAudioFramePosition {
        isStopped = true
        let position = (file.framePosition - queued) % file.length
        player.stop()
        return position < 0 ? position + file.length : position
    }

    private func refill() throws {
        while queuedSeconds < Self.secondsAhead {
            let buffer = try read()
            let frames = AVAudioFramePosition(buffer.frameLength)
            queued += frames
            scheduled += frames
            player.scheduleBuffer(buffer, completionCallbackType: .dataConsumed) { [weak self, queue] _ in
                queue.async { [weak self] in self?.consumed(frames) }
            }
        }
    }

    private func consumed(_ frames: AVAudioFramePosition) {
        guard !isStopped else { return }
        queued -= frames
        do { try refill() } catch { onFailure(.unreadableFile) }
    }

    /// 압축 파일은 길이가 어림값일 수 있어, 읽히지 않으면 끝으로 보고 처음부터 다시 읽는다. 처음도 안 읽히면 오류다.
    private func read() throws -> AVAudioPCMBuffer {
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate / 2))
        else { throw AmbientFailure.unreadableFile }
        if file.framePosition < file.length { try? file.read(into: buffer) }
        if buffer.frameLength == 0 {
            file.framePosition = 0
            try file.read(into: buffer)
        }
        guard buffer.frameLength > 0 else { throw AmbientFailure.unreadableFile }
        return buffer
    }
}
