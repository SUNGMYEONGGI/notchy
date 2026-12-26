import CoreAudio
import Foundation
import Synchronization
import Testing
@testable import MyNotch

/// 실제 오디오 장치 대신 응답하고, 받은 명령과 남아 있는 관찰을 기록한다.
nonisolated final class FakeAudio: Sendable {
    struct Device {
        var name: String
        var volume: Float?
        var isMuted: Bool?
    }

    struct State {
        var devices: [AudioObjectID: Device] = [
            1: Device(name: "스피커", volume: 0.3, isMuted: false),
            2: Device(name: "AirPods", volume: 0.5, isMuted: false),
            3: Device(name: "모니터"),
        ]
        var current: AudioObjectID? = 1
        var commands: [AudioCommand] = []
        var failure: OSStatus?
        var ranOnMainThread = false
        /// 키가 `nil`이면 장치 목록과 기본 장치의 관찰이다.
        var listeners: [UUID: (device: AudioObjectID?, changed: @Sendable () -> Void)] = [:]
    }

    let state = Mutex(State())
    /// 값을 넣으면 명령 처리가 `signal()`까지 멈춘다.
    let gate = Mutex<DispatchSemaphore?>(nil)

    var commands: [AudioCommand] { state.withLock { $0.commands } }
    var listening: [AudioObjectID?] { state.withLock { $0.listeners.values.map(\.device) } }

    /// 앱 밖에서 일어난 변경. `device`를 관찰하는 쪽에만 알린다.
    func change(_ device: AudioObjectID?, _ body: (inout State) -> Void) {
        let handlers = state.withLock { state in
            body(&state)
            return state.listeners.values.filter { $0.device == device }.map(\.changed)
        }
        for handler in handlers { handler() }
    }

    var system: AudioSystem {
        AudioSystem(
            read: {
                self.state.withLock { state in
                    if Thread.isMainThread { state.ranOnMainThread = true }
                    let device = state.current.flatMap { state.devices[$0] }
                    return AudioState(
                        devices: state.devices.sorted { $0.key < $1.key }.map { AudioDevice(id: $0.key, name: $0.value.name) },
                        current: state.current, volume: device?.volume, isMuted: device?.isMuted)
                }
            },
            perform: { command in
                self.gate.withLock { $0 }?.wait()
                return self.state.withLock { state in
                    if Thread.isMainThread { state.ranOnMainThread = true }
                    state.commands.append(command)
                    if let failure = state.failure { return failure }
                    switch command {
                    case .select(let id):
                        guard state.devices[id] != nil else { return kAudioHardwareBadDeviceError }
                        state.current = id
                    case .volume(let value, let id): state.devices[id]?.volume = value
                    case .mute(let value, let id): state.devices[id]?.isMuted = value
                    }
                    return noErr
                }
            },
            listen: { device, _, changed in
                let id = UUID()
                self.state.withLock { $0.listeners[id] = (device, changed) }
                return { self.state.withLock { $0.listeners[id] = nil } }
            })
    }
}

struct AudioTests {
    let fake = FakeAudio()
    let audio: AudioController

    init() async throws {
        audio = AudioController(system: fake.system)
        #expect(fake.listening.isEmpty)
        audio.start()
        let audio = audio
        try await waitUntil { audio.state != nil }
    }

    @Test func listsDevicesWithoutChangingAnything() {
        #expect(audio.state?.devices.map(\.name) == ["스피커", "AirPods", "모니터"])
        #expect(audio.state?.current == 1)
        #expect(audio.volume == 0.3)
        #expect(fake.commands.isEmpty)
        #expect(fake.state.withLock { !$0.ranOnMainThread })
    }

    @Test func selectingMovesDeviceListener() async throws {
        audio.select(AudioDevice(id: 2, name: "AirPods"))
        try await waitUntil { audio.state?.current == 2 }
        #expect(audio.volume == 0.5)
        #expect(fake.listening.count == 2)
        #expect(Set(fake.listening) == [nil, 2])
        #expect(audio.error == nil)
    }

    @Test func deviceThatDisappearedIsReportedAndRemoved() async throws {
        // 알림이 오기 전에 사라진 장치를 고른 상황
        fake.state.withLock { $0.devices[2] = nil }
        audio.select(AudioDevice(id: 2, name: "AirPods"))
        try await waitUntil { audio.error != nil }
        #expect(audio.state?.current == 1)
        #expect(audio.state?.devices.map(\.id) == [1, 3])
        audio.open()
        #expect(audio.error == nil)
    }

    @Test func deviceWithoutVolumeOrMuteIgnoresCommands() async throws {
        fake.change(nil) { $0.current = 3 }
        try await waitUntil { audio.state?.current == 3 }
        #expect(audio.volume == nil)
        #expect(audio.state?.isMuted == nil)
        audio.setVolume(1)
        try await Task.sleep(for: .milliseconds(30))
        #expect(fake.commands.isEmpty)
    }

    @Test func followsOutsideChanges() async throws {
        fake.change(1) { $0.devices[1]?.volume = 0.8 }
        try await waitUntil { audio.volume == 0.8 }
        fake.change(1) { $0.devices[1]?.isMuted = true }
        try await waitUntil { audio.state?.isMuted == true }
        fake.change(nil) { $0.devices[4] = .init(name: "새 장치") }
        try await waitUntil { audio.state?.devices.count == 4 }
        #expect(fake.commands.isEmpty)
    }

    @Test func draggingIgnoresEchoesAndSendsOnlyTheLatest() async throws {
        let gate = DispatchSemaphore(value: 0)
        fake.gate.withLock { $0 = gate }
        audio.setDragging(true)
        for value: Float in [0.4, 0.5, 0.6, 0.7] { audio.setVolume(value) }
        gate.signal()
        gate.signal()
        try await waitUntil { audio.state?.volume == 0.7 }
        #expect(fake.commands == [.volume(0.4, 1), .volume(0.7, 1)])

        // 끄는 동안 밖에서 온 값은 슬라이더를 움직이지 않는다.
        fake.change(1) { $0.devices[1]?.volume = 0.1 }
        try await waitUntil { audio.state?.volume == 0.1 }
        #expect(audio.volume == 0.7)
        audio.setDragging(false)
        #expect(audio.volume == 0.1)
        #expect(fake.commands.count == 2)
    }

    @Test func volumeIsNotSentToADeviceThatAppearsWhileDragging() async throws {
        audio.setDragging(true)
        audio.setVolume(0.9)
        try await waitUntil { audio.state?.volume == 0.9 }
        fake.change(nil) { $0.current = 2 }
        try await waitUntil { audio.state?.current == 2 }
        audio.setVolume(1)
        #expect(audio.volume == 0.5)
        try await Task.sleep(for: .milliseconds(30))
        #expect(fake.commands == [.volume(0.9, 1)])
        // 새로 잡으면 새 장치를 조절한다.
        audio.setDragging(false)
        audio.setDragging(true)
        audio.setVolume(0.6)
        try await waitUntil { fake.commands.last == .volume(0.6, 2) }
    }

    @Test func failedCommandsShowAMessage() async throws {
        fake.state.withLock { $0.failure = -1 }
        audio.setMuted(true)
        try await waitUntil { audio.error == "음소거를 바꾸지 못했습니다" }
        audio.setVolume(0.9)
        try await waitUntil { audio.error == "볼륨을 바꾸지 못했습니다" }
        #expect(audio.volume == 0.3)
        fake.state.withLock { $0.failure = nil }
        audio.setMuted(true)
        try await waitUntil { audio.state?.isMuted == true }
        #expect(audio.error == nil)
    }

    @Test func stopRemovesEveryListenerAndCanRestart() async throws {
        #expect(fake.listening.count == 2)
        audio.stop()
        #expect(audio.state == nil)
        try await waitUntil { fake.listening.isEmpty }
        try await Task.sleep(for: .milliseconds(30))
        #expect(audio.state == nil)
        audio.start()
        try await waitUntil { audio.state != nil }
        #expect(fake.listening.count == 2)
    }

    @Test func stepsStayInRange() async throws {
        audio.adjustVolume(by: 0.05)
        try await waitUntil { fake.commands.count == 1 }
        guard case .volume(let value, 1) = fake.commands[0] else { Issue.record("볼륨 명령이 아님"); return }
        #expect(abs(value - 0.35) < 0.001)
        audio.adjustVolume(by: 5)
        try await waitUntil { audio.state?.volume == 1 }
        audio.adjustVolume(by: -5)
        try await waitUntil { audio.state?.volume == 0 }
        #expect(audio.volume == 0)
    }

    @Test func shortcutsShowTheValueReadBackFromTheDevice() async throws {
        let notices = NoticeCenter()
        let module = AudioModule(notices: notices, system: fake.system)
        // 아직 읽지 않았으면 아무 일도 하지 않는다.
        module.handle(.volumeUp)
        #expect(fake.commands.isEmpty)
        module.start()
        defer { module.stop() }
        try await waitUntil { module.audio.state != nil }

        module.handle(.volumeUp)
        try await waitUntil { notices.current?.text == "36%" }
        #expect(notices.current?.level.map { abs($0 - 0.3625) < 0.001 } == true)

        module.handle(.mute)
        try await waitUntil { notices.current?.text == "음소거됨" }
        #expect(notices.current?.level == 0)
        #expect(notices.current?.symbol == "speaker.slash.fill")

        // 음소거한 채 올리면 소리도 다시 켠다.
        module.handle(.volumeUp)
        try await waitUntil { notices.current?.text == "43%" }
        #expect(module.audio.state?.isMuted == false)

        fake.state.withLock { $0.failure = -1 }
        module.handle(.volumeDown)
        try await waitUntil { notices.current?.text == "볼륨을 바꾸지 못했습니다" }
        fake.state.withLock { $0.failure = nil }

        // 화면에서 바꿀 때는 HUD를 띄우지 않는다.
        notices.cancel(id: "volume")
        module.audio.setVolume(0.5)
        try await waitUntil { module.audio.state?.volume == 0.5 }
        #expect(notices.current == nil)

        fake.change(nil) { $0.current = 3 }
        try await waitUntil { module.audio.state?.current == 3 }
        let count = fake.commands.count
        module.handle(.volumeUp)
        #expect(notices.current?.text == "볼륨 조절 미지원")
        module.handle(.mute)
        #expect(notices.current?.text == "음소거 미지원")
        #expect(fake.commands.count == count)
    }

    @Test func deviceSymbolFollowsConnectionAndName() {
        func symbol(_ transport: UInt32?, _ name: String = "장치", source: UInt32? = nil) -> String {
            AudioDevice(id: 1, name: name, transport: transport, dataSource: source).symbol
        }
        #expect(symbol(kAudioDeviceTransportTypeBuiltIn, source: fourCharCode("ispk")) == "laptopcomputer")
        #expect(symbol(kAudioDeviceTransportTypeBuiltIn, source: fourCharCode("hdpn")) == "headphones")
        #expect(symbol(kAudioDeviceTransportTypeBluetooth, "내 AirPods Pro") == "airpods.pro")
        #expect(symbol(kAudioDeviceTransportTypeHDMI) == "display")
        #expect(symbol(nil) == "hifispeaker.fill")
    }

    /// 이 프로세스에만 적용되는 HAL 속성을 바꿔 알림을 일으킨다. 사용자의 장치와 볼륨은 건드리지 않는다.
    @Test func removedListenerIsNeverCalledAgain() async throws {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyUnloadingIsAllowed, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var original = UInt32(0), size = UInt32(4)
        try #require(AudioObjectGetPropertyData(system, &address, 0, nil, &size, &original) == noErr)
        func set(_ value: UInt32) {
            var value = value
            #expect(AudioObjectSetPropertyData(system, &address, 0, nil, 4, &value) == noErr)
        }
        defer { set(original) }

        let removed = Mutex(0), kept = Mutex(0)
        let queue = DispatchQueue(label: "AudioTests")
        let remove = AudioSystem.observe(system, [address], on: queue) { removed.withLock { $0 += 1 } }
        let removeKept = AudioSystem.observe(system, [address], on: queue) { kept.withLock { $0 += 1 } }
        defer { removeKept() }
        set(original == 0 ? 1 : 0)
        try await waitUntil { removed.withLock { $0 } == 1 && kept.withLock { $0 } == 1 }

        remove()
        set(original)
        // 남겨 둔 관찰이 불렸으면 지운 쪽도 불릴 기회가 지난 것이다.
        try await waitUntil { kept.withLock { $0 } == 2 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(removed.withLock { $0 } == 1)

        // 지우는 도중에 알림이 쏟아져도 해제된 메모리를 건드리지 않는다.
        let probe = address
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @concurrent in
                var address = probe
                for index in 0..<400 {
                    var value = UInt32(index % 2)
                    AudioObjectSetPropertyData(system, &address, 0, nil, 4, &value)
                }
            }
            group.addTask { @concurrent in
                for _ in 0..<200 { AudioSystem.observe(system, [probe], on: queue) {}() }
            }
        }
    }

    /// 실제 장치를 읽고 관찰을 붙였다 떼기만 한다. 볼륨과 출력 장치는 바꾸지 않는다.
    @Test func liveSystemIsReadable() async throws {
        let live = AudioController(system: .live)
        live.start()
        try await waitUntil { live.state != nil }
        let state = try #require(live.state)
        if let current = state.current { #expect(state.devices.contains { $0.id == current }) }
        if let volume = state.volume { #expect((0...1).contains(volume)) }
        live.stop()
        print("LIVE", state)
    }
}
