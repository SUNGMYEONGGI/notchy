import AppKit
import AVFAudio
import Testing
@testable import MyNotch

/// 소리를 만드는 계산과 엔진. 엔진은 장치 없이 렌더링하므로 실제 소리는 나지 않는다.
struct AmbientSoundTests {
    @Test(arguments: AmbientSound.generated)
    func samplesStayInRangeAroundZero(sound: AmbientSound) {
        var generator = NoiseGenerator(sound, seed: 7)
        var sum = 0.0, power = 0.0, isValid = true
        let count = 480_000
        for _ in 0..<count {
            let value = generator.next()
            isValid = isValid && value.isFinite && abs(value) <= 1
            sum += Double(value)
            power += Double(value * value)
        }
        #expect(isValid)
        #expect(abs(sum / Double(count)) < 0.02)
        #expect((0.03...0.3).contains((power / Double(count)).squareRoot()))
    }

    @Test func lowFrequenciesGrowFromWhiteToPinkToBrown() {
        /// 500Hz 아래가 차지하는 비율.
        func lowShare(_ sound: AmbientSound) -> Float {
            var generator = NoiseGenerator(sound, seed: 7)
            var low: Float = 0, lowPower: Float = 0, power: Float = 0
            for _ in 0..<240_000 {
                let value = generator.next()
                low += (value - low) * 0.0634
                lowPower += low * low
                power += value * value
            }
            return lowPower / power
        }
        let white = lowShare(.white), pink = lowShare(.pink), brown = lowShare(.brown)
        #expect(white < 0.1)
        #expect(pink > white + 0.2)
        #expect(brown > pink + 0.1)
    }

    // MARK: 엔진

    private static func offline() -> AmbientEngine {
        AmbientEngine { engine in
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        }
    }

    /// 앱처럼 메인이 아닌 스레드에서 렌더링한다. 렌더 블록에 MainActor 검사가 붙으면 여기서 죽는다.
    @concurrent
    private nonisolated static func render(_ ambient: AmbientEngine, seconds: Double) async throws -> [Float] {
        var samples: [Float] = []
        while Double(samples.count) < seconds * 48_000 {
            // 실제 재생보다 훨씬 빨리 돌므로, 렌더링한 것보다 1초 넘게 앞서 읽어 둘 때까지 기다린다. 파일이 아니면 0이다.
            let needed = Double(samples.count) / 48_000 + 1
            let isReady = { ambient.inspect { $1 == 0 || $1 >= needed } }
            for _ in 0..<1000 where !isReady() { try await Task.sleep(for: .milliseconds(10)) }
            try #require(isReady(), "10초 안에 파일을 이어 읽지 않음")
            samples += try ambient.inspect { engine, _ in
                let engine = try #require(engine)
                let buffer = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096))
                #expect(try engine.renderOffline(4096, to: buffer) == .success)
                return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            }
        }
        return samples
    }

    private static func loudness(_ samples: some Collection<Float>) -> Float {
        (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }

    @Test(arguments: AmbientSound.generated)
    func engineRendersNoiseAndLetsGoWhenStopped(sound: AmbientSound) async throws {
        let ambient = Self.offline()
        ambient.play(AmbientSettings(sound: sound, volume: 1)) { Issue.record("재생 실패: \($0)") }
        let loud = try await Self.render(ambient, seconds: 3)
        #expect(Self.loudness(loud.suffix(48_000)) > 0.03)
        ambient.setGain(0.25)
        let quiet = try await Self.render(ambient, seconds: 1)
        #expect(Self.loudness(quiet.suffix(24_000)) < Self.loudness(loud.suffix(48_000)) * 0.5)
        ambient.stop(waits: true)
        #expect(ambient.inspect { engine, _ in engine == nil })
    }

    /// 0.25초짜리 사인파를 이어 붙인다. 틈이나 겹침이 있으면 표본 사이가 크게 벌어지거나 소리가 작아진다.
    @Test func fileLoopsWithoutGapsAndContinuesWhereItStopped() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "cafe.wav")
        try Self.writeSine(to: url)
        let settings = AmbientSettings(sound: .file, volume: 1, file: AmbientFile(bookmark: try url.bookmarkData(), name: "cafe.wav"))

        let ambient = Self.offline()
        for _ in 0..<2 {
            ambient.play(settings) { Issue.record("재생 실패: \($0)") }
            let samples = try await Self.render(ambient, seconds: 4).dropFirst(4096)
            #expect(zip(samples, samples.dropFirst()).allSatisfy { abs($0 - $1) < 0.04 })
            #expect(abs(Self.loudness(samples) - 0.354) < 0.01)
            ambient.stop(waits: true)
        }
    }

    @Test func brokenFilesAreReported() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "cafe.wav")
        try Data("소리가 아님".utf8).write(to: url)
        let settings = AmbientSettings(sound: .file, file: AmbientFile(bookmark: try url.bookmarkData(), name: "cafe.wav"))
        let ambient = Self.offline()
        var failures: [AmbientFailure] = []
        ambient.play(settings) { failures.append($0) }
        try await waitUntil { failures == [.unreadableFile] }
        // 배치 정보가 없는 4채널 WAV. 그대로 재생하면 조용히 무음이 된다.
        var wav = Data("RIFF".utf8)
        func append(_ value: UInt32, bytes: Int = 4) { wav += withUnsafeBytes(of: value.littleEndian) { Data($0.prefix(bytes)) } }
        append(36 + 384_000)
        wav += Data("WAVEfmt ".utf8)
        append(16)
        append(1, bytes: 2)
        append(4, bytes: 2)
        append(48_000)
        append(384_000)
        append(8, bytes: 2)
        append(16, bytes: 2)
        wav += Data("data".utf8)
        append(384_000)
        wav += Data(repeating: 1, count: 384_000)
        try wav.write(to: url)
        #expect(try AVAudioFile(forReading: url).processingFormat.channelCount == 4)
        ambient.play(settings) { failures.append($0) }
        try await waitUntil { failures.count == 2 }
        try FileManager.default.removeItem(at: url)
        ambient.play(settings) { failures.append($0) }
        try await waitUntil { failures == [.unreadableFile, .unreadableFile, .missingFile] }
        #expect(ambient.inspect { engine, _ in engine == nil })
    }

    /// 출력 장치가 바뀌면 엔진이 멈추며 알린다. 새 엔진으로 이어 간다.
    @Test func deviceChangeRestartsTheEngine() async throws {
        let ambient = Self.offline()
        ambient.play(AmbientSettings(sound: .brown, volume: 1)) { Issue.record("재생 실패: \($0)") }
        let old = try #require(ambient.inspect { engine, _ in engine })
        old.stop()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: old)
        try await waitUntil { ambient.inspect { engine, _ in engine !== old && engine?.isRunning == true } }
        #expect(Self.loudness(try await Self.render(ambient, seconds: 1)) > 0.03)
        ambient.stop(waits: true)
    }

    private static func writeSine(to url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 12_000)!
        buffer.frameLength = 12_000
        // 400Hz는 0.25초에 꼭 100번 진동해 끝과 처음이 이어진다.
        for frame in 0..<12_000 {
            let value = 0.5 * sin(2 * Float.pi * 400 * Float(frame % 120) / 48_000)
            for channel in 0..<2 { buffer.floatChannelData![channel][frame] = value }
        }
        try file.write(from: buffer)
    }
}

/// 타이머 상태에 따른 재생과 정지. 재생기는 부른 순서만 적는다.
@Suite(.serialized)
final class AmbientTimerTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let clock = TimerTests.Clock()
    final class Recorder {
        var log: [String] = []
        var fail: ((AmbientFailure) -> Void)?
    }

    let recorder = Recorder()
    var modules: [TimerModule] = []

    isolated deinit {
        modules.forEach { $0.stop() }
        try? FileManager.default.removeItem(at: directory)
    }

    func launch() -> TimerModule {
        modules.forEach { $0.stop() }
        let clock = clock, recorder = recorder
        let module = TimerModule(
            notices: NoticeCenter(), directory: directory,
            alerts: TimerAlerts(authorize: { true }, notify: { _, _ in }, playSound: {}),
            now: { clock.now }, uptime: { clock.uptime },
            player: AmbientPlayer(
                play: { settings, onFailure in
                    recorder.log.append("play \(settings.sound)")
                    recorder.fail = { onFailure($0) }
                },
                setGain: { recorder.log.append("gain \($0)") },
                stop: { _ in recorder.log.append("stop") }))
        module.start()
        modules.append(module)
        return module
    }

    /// 마지막으로 확인한 뒤에 부른 것.
    func calls() -> [String] {
        defer { recorder.log = [] }
        return recorder.log
    }

    @Test func offByDefault() {
        let module = launch()
        module.startCountdown(minutes: 5)
        module.cancel()
        #expect(calls() == [])
        #expect(!module.ambient.isOn)
    }

    @Test func playsOnlyDuringFocus() {
        let module = launch()
        module.ambient.isOn = true
        #expect(calls() == [])
        module.startPomodoro()
        #expect(calls() == ["play rain"])
        clock.advance(1)
        module.check()
        #expect(calls() == [])
        module.pause()
        #expect(calls() == ["stop"])
        module.resume()
        #expect(calls() == ["play rain"])
        clock.advance(25 * 60)
        module.check()
        #expect(module.session?.phase == .shortBreak)
        #expect(calls() == ["stop"])
        clock.advance(5 * 60)
        module.check()
        #expect(module.session?.phase == .focus)
        #expect(calls() == ["play rain"])
        module.cancel()
        #expect(calls() == ["stop"])
        module.startCountdown(minutes: 1)
        clock.advance(60)
        module.check()
        #expect(module.session == nil)
        #expect(calls() == ["play rain", "stop"])
    }

    @Test func stopsForSleepAndWhenTheModuleIsTurnedOff() {
        let module = launch()
        module.ambient.isOn = true
        module.startCountdown(minutes: 60)
        let center = NSWorkspace.shared.notificationCenter
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        module.check()
        #expect(calls() == ["play rain", "stop"])
        clock.advance(60)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(calls() == ["play rain"])
        module.stop()
        #expect(calls() == ["stop"])
        module.ambient.sound = .brown
        #expect(calls() == [])
        module.start()
        #expect(calls() == ["play brown"])
    }

    @Test func changingTheSoundRestartsButVolumeDoesNot() async throws {
        let module = launch()
        module.ambient.isOn = true
        module.startCountdown(minutes: 5)
        module.ambient.sound = .white
        module.ambientVolume = 1
        #expect(calls() == ["play rain", "play white", "gain 1.0"])
        module.ambient.isOn = false
        #expect(calls() == ["stop"])
        module.ambientVolume = 0.25
        // 바로 꺼도 볼륨까지 저장된다.
        #expect(launch().ambient == AmbientSettings(sound: .white, volume: 0.25))
    }

    @Test func previewPlaysWithoutATimerAndHandsOverToIt() {
        let module = launch()
        module.togglePreview()
        module.togglePreview()
        #expect(calls() == ["play rain", "stop"])
        module.togglePreview()
        module.ambient.isOn = true
        module.startCountdown(minutes: 5)
        module.togglePreview()
        // 미리 듣던 소리를 끊지 않고 이어 간다.
        #expect(calls() == ["play rain"])
        #expect(!module.isPreviewing)
    }

    @Test func failureIsShownOnceAndRetriedAfterAChange() throws {
        let module = launch()
        module.ambient.isOn = true
        module.startCountdown(minutes: 5)
        recorder.fail?(.noOutput)
        #expect(module.ambientProblem != nil)
        #expect(!module.isPlayingAmbient)
        clock.advance(1)
        module.check()
        #expect(calls() == ["play rain"])

        let file = directory.appending(path: "cafe.wav")
        try Data([1]).write(to: file)
        let stale = recorder.fail
        module.useAmbientFile(file)
        #expect(calls() == ["play file"])
        #expect(module.ambientProblem == nil)
        stale?(.noOutput)
        #expect(module.ambientProblem == nil)
        #expect(module.ambient.file?.name == "cafe.wav")
        // 같은 파일을 다시 골라도 다시 시도한다.
        recorder.fail?(.unreadableFile)
        module.useAmbientFile(file)
        #expect(calls() == ["play file"])
    }
}
