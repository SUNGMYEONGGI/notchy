import CoreAudio
import Foundation
import Synchronization
import Testing
@testable import MyNotch

/// 실제 마이크 대신 응답하고, 쓴 값과 남아 있는 관찰을 기록한다.
nonisolated final class FakeMic: Sendable {
    struct State {
        var devices: [String: MicDevice] = [
            "main": MicDevice(uid: "main", name: "MacBook Pro 마이크", control: .mute, values: [0: 0]),
            // 메인이 없어 채널마다 따로 바꿔야 하는 장치
            "usb": MicDevice(uid: "usb", name: "USB 마이크", control: .volume, values: [1: 0.6, 2: 0.4]),
            "fixed": MicDevice(uid: "fixed", name: "가상 장치"),
        ]
        var current: String? = "main"
        var writes = 0
        /// 쓰지 못하는 채널.
        var broken: Set<UInt32> = []
        var ranOnMainThread = false
        var listeners: [UUID: (uid: String?, changed: @Sendable () -> Void)] = [:]
        /// 값을 쓰기 직전에 부른다.
        var willWrite: (@Sendable () -> Void)?
    }

    let state = Mutex(State())
    /// 값을 넣으면 쓰기가 `signal()`까지 멈춘다.
    let gate = Mutex<DispatchSemaphore?>(nil)

    subscript(uid: String) -> MicDevice? { state.withLock { $0.devices[uid] } }
    var writes: Int { state.withLock { $0.writes } }

    func change(_ uid: String?, _ body: (inout State) -> Void) {
        let handlers = state.withLock { state in
            body(&state)
            return state.listeners.values.filter { $0.uid == uid }.map(\.changed)
        }
        for handler in handlers { handler() }
    }

    var system: MicSystem {
        MicSystem(
            read: { uid in
                self.state.withLock { state in
                    if Thread.isMainThread { state.ranOnMainThread = true }
                    return (uid ?? state.current).flatMap { state.devices[$0] }
                }
            },
            write: { uid, _, values in
                self.gate.withLock { $0 }?.wait()
                self.state.withLock { $0.willWrite }?()
                return self.state.withLock { state in
                    state.writes += 1
                    guard state.devices[uid] != nil else { return kAudioHardwareBadDeviceError }
                    for (element, value) in values where !state.broken.contains(element) { state.devices[uid]?.values[element] = value }
                    return state.broken.isDisjoint(with: values.keys) ? noErr : -1
                }
            },
            listen: { uid, _, changed in
                let id = UUID()
                self.state.withLock { $0.listeners[id] = (uid, changed) }
                return { self.state.withLock { $0.listeners[id] = nil } }
            })
    }
}

struct MicTests {
    let fake = FakeMic()
    let defaults = MemoryDefaults()
    let notices = NoticeCenter()
    let module: MirrorModule
    var mic: MicController { module.mic }

    init() async throws {
        module = MirrorModule(notices: notices, camera: FakeCamera().client, mic: fake.system, defaults: defaults)
        #expect(fake.state.withLock { $0.listeners.isEmpty })
        module.start()
        let mic = module.mic
        try await waitUntil { mic.isLoaded }
    }

    private func use(_ uid: String?) async throws {
        fake.change(nil) { $0.current = uid }
        try await waitUntil { mic.device?.uid == uid }
    }

    private func press(muted: Bool) async throws {
        module.handle(.microphone)
        try await waitUntil { mic.device?.isMuted == muted }
    }

    @Test func hotKeyTogglesAndTellsTheResult() async throws {
        #expect(fake.writes == 0 && module.compact == nil)
        module.handle(.mute)
        try await press(muted: true)
        #expect(fake["main"]?.values == [0: 1] && mic.isMutedByApp)
        #expect(notices.current?.text == "마이크 꺼짐" && notices.current?.symbol == "mic.slash.fill")
        #expect(module.compact?.symbol == "mic.slash.fill")
        try await press(muted: false)
        #expect(fake["main"]?.values == [0: 0] && !mic.isMutedByApp)
        #expect(notices.current?.text == "마이크 켜짐" && module.compact == nil)
        #expect(fake.writes == 2)
        #expect(fake.state.withLock { !$0.ranOnMainThread })
    }

    @Test(arguments: [4, 5])
    func fastPressesEndInTheLastState(count: Int) async throws {
        let gate = DispatchSemaphore(value: 0)
        fake.gate.withLock { $0 = gate }
        for _ in 0..<count { module.handle(.microphone) }
        fake.gate.withLock { $0 = nil }
        gate.signal()
        let muted = count % 2 == 1
        try await waitUntil { notices.current?.text == (muted ? "마이크 꺼짐" : "마이크 켜짐") }
        #expect(mic.device?.isMuted == muted && fake["main"]?.isMuted == muted)
    }

    @Test func channelVolumesGoToZeroAndComeBack() async throws {
        try await use("usb")
        try await press(muted: true)
        #expect(fake["usb"]?.values == [1: 0, 2: 0])
        try await press(muted: false)
        #expect(fake["usb"]?.values == [1: 0.6, 2: 0.4])
    }

    @Test func halfMutedDeviceIsReportedAsOnAndPutBack() async throws {
        try await use("usb")
        fake.state.withLock { $0.broken = [2] }
        module.handle(.microphone)
        try await waitUntil { notices.current?.priority == .alert }
        #expect(mic.device?.isMuted == false && !mic.isMutedByApp)
        #expect(fake["usb"]?.values == [1: 0.6, 2: 0.4])
        #expect(defaults.object(forKey: "mirror.mic.originals") == nil)
    }

    @Test func unsupportedAndMissingDevicesSaySo() async throws {
        try await use("fixed")
        module.handle(.microphone)
        #expect(notices.current?.text == "끌 수 없는 마이크")
        try await use(nil)
        module.handle(.microphone)
        #expect(notices.current?.text == "마이크 없음")
        #expect(fake.writes == 0)
    }

    @Test func mutingFollowsTheDefaultDeviceAndUnmutingRestoresAll() async throws {
        try await press(muted: true)
        try await use("usb")
        #expect(mic.device?.isMuted == true && mic.isMutedByApp)
        // 앞의 마이크도 켜지지 않는다. 회의 앱이 직접 골라 쓰고 있을 수 있다.
        #expect(fake["main"]?.isMuted == true)
        try await press(muted: false)
        #expect(fake["main"]?.values == [0: 0] && fake["usb"]?.values == [1: 0.6, 2: 0.4])
    }

    @Test func newDeviceThatCannotBeMutedIsShownAsOnWithAnAlert() async throws {
        try await press(muted: true)
        try await use("fixed")
        try await waitUntil { notices.current?.text == "새 마이크는 켜져 있음" }
        #expect(mic.device?.isMuted == false && !mic.isMutedByApp && notices.current?.priority == .alert)
        module.stop()
        #expect(fake["main"]?.isMuted == false)
    }

    @Test func outsideChangesWin() async throws {
        // 다른 앱이 켠 경우
        try await press(muted: true)
        fake.change("main") { $0.devices["main"]?.values = [0: 0] }
        try await waitUntil { mic.device?.isMuted == false }
        #expect(notices.current?.text == "마이크가 켜졌습니다" && !mic.isMutedByApp)
        // 다시 끄지 않는다.
        try await use("usb")
        #expect(mic.device?.isMuted == false)

        // 다른 앱이 끈 경우. 원래 볼륨을 모르므로 절반으로 켠다.
        fake.change("usb") { $0.devices["usb"]?.values = [1: 0, 2: 0] }
        try await waitUntil { mic.device?.isMuted == true }
        #expect(!mic.isMutedByApp && module.compact == nil)
        try await press(muted: false)
        #expect(fake["usb"]?.values == [1: 0.5, 2: 0.5])
    }

    @Test func stoppingRestoresBeforeReturning() async throws {
        try await use("usb")
        try await press(muted: true)
        module.stop()
        #expect(fake["usb"]?.values == [1: 0.6, 2: 0.4])
        #expect(fake.state.withLock { $0.listeners.isEmpty })
        #expect(defaults.object(forKey: "mirror.mic.originals") == nil && module.compact == nil)
        module.start()
        try await waitUntil { mic.isLoaded }
        #expect(mic.device?.isMuted == false)
    }

    @Test func stoppingRightAfterAPressLeavesTheMicOn() async throws {
        let gate = DispatchSemaphore(value: 0)
        fake.gate.withLock { $0 = gate }
        module.handle(.microphone)
        fake.gate.withLock { $0 = nil }
        gate.signal()
        module.stop()
        #expect(fake["main"]?.isMuted == false)
    }

    @Test func crashIsRepairedOnTheNextStart() async throws {
        try await use("usb")
        // 볼륨을 바꾸기 전에 이미 저장되어 있어야 한다.
        let savedFirst = Mutex(false)
        nonisolated(unsafe) let store = defaults
        fake.state.withLock {
            $0.willWrite = { let saved = store.object(forKey: "mirror.mic.originals") != nil; savedFirst.withLock { $0 = saved } }
        }
        try await press(muted: true)
        #expect(savedFirst.withLock { $0 })
        fake.state.withLock { $0.willWrite = nil; $0.listeners = [:] }

        // `stop()` 없이 끝난 뒤 장치가 빠진 채로 다시 시작하고, 나중에 연결한다.
        let device = fake["usb"]
        fake.state.withLock { $0.devices["usb"] = nil; $0.current = "main" }
        let next = MicController(system: fake.system, defaults: defaults, notices: notices)
        next.start()
        try await waitUntil { next.isLoaded }
        #expect(defaults.object(forKey: "mirror.mic.originals") != nil)
        fake.change(nil) { $0.devices["usb"] = device }
        try await waitUntil { fake["usb"]?.values == [1: 0.6, 2: 0.4] }
        try await waitUntil { defaults.object(forKey: "mirror.mic.originals") == nil }
    }

    @Test func crashRepairLeavesAMicSomeoneAlreadyTurnedOn() async throws {
        try await use("usb")
        try await press(muted: true)
        fake.state.withLock { $0.listeners = [:]; $0.devices["usb"]?.values = [1: 0.2, 2: 0.2] }
        let next = MicController(system: fake.system, defaults: defaults, notices: notices)
        next.start()
        try await waitUntil { next.isLoaded }
        #expect(fake["usb"]?.values == [1: 0.2, 2: 0.2])
    }

    @Test func closedNotchShowsUseAndCanBeTurnedOff() async throws {
        fake.change("main") { $0.devices["main"]?.isRunning = true }
        try await waitUntil { module.compact?.symbol == "mic.fill" }
        try await press(muted: true)
        #expect(module.compact?.symbol == "mic.slash.fill")
        module.showsMic = false
        #expect(module.compact == nil)
        #expect(!MirrorModule(notices: notices, camera: FakeCamera().client, mic: fake.system, defaults: defaults).showsMic)
    }

    /// 실제 장치를 읽고 관찰을 붙였다 떼기만 한다. 저장해 둔 값이 없으므로 아무것도 쓰지 않는다.
    @Test func liveSystemIsReadable() async throws {
        let live = MicSystem.live
        let readOnly = MicSystem(read: live.read, write: { _, _, _ in Issue.record("실제 마이크에 쓰면 안 됨"); return -1 }, listen: live.listen)
        let controller = MicController(system: readOnly, defaults: MemoryDefaults(), notices: notices)
        controller.start()
        try await waitUntil { controller.isLoaded }
        if let device = controller.device, device.control != nil { #expect(device.values.values.allSatisfy { (0...1).contains($0) }) }
        print("LIVE", controller.device as Any)
        controller.stop()
    }
}
