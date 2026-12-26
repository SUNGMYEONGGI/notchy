import CoreAudio
import Foundation

nonisolated struct MicDevice: Equatable, Sendable {
    /// 마이크를 끄는 방법. 음소거가 없는 장치는 입력 볼륨을 0으로 낮춘다.
    enum Control: String, Codable { case mute, volume }

    /// 다시 연결해도 바뀌지 않는 이름표. `AudioObjectID`는 연결할 때마다 바뀐다.
    var uid: String
    var name: String
    /// 끌 방법이 없으면 `nil`.
    var control: Control?
    /// 채널별 값. 메인이 있으면 0번 하나다. 음소거는 0 또는 1, 볼륨은 0...1.
    var values: [UInt32: Float] = [:]
    /// 어떤 앱이든 이 장치를 쓰는 중인지.
    var isRunning = false

    /// 채널 하나라도 소리가 들어오면 꺼진 것이 아니다.
    var isMuted: Bool {
        control != nil && !values.isEmpty && values.values.allSatisfy { control == .mute ? $0 != 0 : $0 <= 0.001 }
    }
}

/// CoreAudio 입력 장치와 주고받는 부분. 모두 `MicController`의 큐에서 부른다. 값을 읽고 바꾸는 데 마이크 권한은 필요 없다.
nonisolated struct MicSystem: Sendable {
    /// `nil`이면 기본 입력 장치. 연결되어 있지 않으면 `nil`을 돌려준다.
    let read: @Sendable (_ uid: String?) -> MicDevice?
    let write: @Sendable (_ uid: String, MicDevice.Control, [UInt32: Float]) -> OSStatus
    /// `nil`이면 장치 목록과 기본 장치를, 아니면 그 장치의 상태를 관찰한다. 반환값을 부르면 멈춘다.
    let listen: @Sendable (_ uid: String?, DispatchQueue, @escaping @Sendable () -> Void) -> AudioSystem.Remove

    static let live = MicSystem(read: read, write: write, listen: listen)

    private static let devices = AudioSystem.address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
    private static let defaultInput = AudioSystem.address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
    // ponytail: 입출력이 한 장치로 묶인 USB 헤드셋은 소리만 재생해도 1이 된다. 거슬리면 프로세스별 입력 상태(kAudioProcessPropertyIsRunningInput)로 바꾼다.
    private static let running = AudioSystem.address(kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal)

    private static func address(_ control: MicDevice.Control, _ element: UInt32) -> AudioObjectPropertyAddress {
        AudioSystem.address(
            control == .mute ? kAudioDevicePropertyMute : kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, element: element)
    }

    private static func object(_ uid: String?) -> AudioObjectID? {
        if let uid {
            return AudioSystem.objectIDs(AudioSystem.system, devices).first { AudioSystem.name(of: $0, kAudioDevicePropertyDeviceUID) == uid }
        }
        let id = AudioSystem.get(AudioSystem.system, defaultInput, AudioObjectID(kAudioObjectUnknown))
        return id == kAudioObjectUnknown ? nil : id
    }

    private static func read(_ uid: String?) -> MicDevice? {
        guard let id = object(uid), let uid = AudioSystem.name(of: id, kAudioDevicePropertyDeviceUID) else { return nil }
        var device = MicDevice(uid: uid, name: AudioSystem.name(of: id) ?? L10n.tr("이름 없는 장치"))
        device.isRunning = AudioSystem.get(id, running, UInt32(0)) == 1
        let channels = channelCount(id)
        for control in [MicDevice.Control.mute, .volume] {
            let values = values(id, control, channels)
            if !values.isEmpty {
                device.control = control
                device.values = values
                break
            }
        }
        return device
    }

    /// 메인을 먼저 보고, 없으면 모든 채널을 바꿀 수 있을 때만 채널별로 다룬다.
    private static func values(_ id: AudioObjectID, _ control: MicDevice.Control, _ channels: UInt32) -> [UInt32: Float] {
        for elements in [[kAudioObjectPropertyElementMain], channels > 0 ? Array(1...channels) : []] {
            var values: [UInt32: Float] = [:]
            for element in elements where AudioSystem.isSettable(id, address(control, element)) {
                values[element] = control == .mute
                    ? AudioSystem.get(id, address(control, element), UInt32(0)).map { $0 == 0 ? 0 : 1 }
                    : AudioSystem.get(id, address(control, element), Float(0))
            }
            if !values.isEmpty, values.count == elements.count { return values }
        }
        return [:]
    }

    private static func channelCount(_ id: AudioObjectID) -> UInt32 {
        var address = AudioSystem.address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput), size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size >= MemoryLayout<AudioBufferList>.size else { return 0 }
        let data = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { data.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, data) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(data.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + $1.mNumberChannels }
    }

    private static func write(_ uid: String, _ control: MicDevice.Control, _ values: [UInt32: Float]) -> OSStatus {
        guard let id = object(uid) else { return kAudioHardwareBadDeviceError }
        // 한 채널이 실패해도 나머지는 바꾼다.
        return values.map { element, value in
            control == .mute
                ? AudioSystem.set(id, address(control, element), UInt32(value == 0 ? 0 : 1))
                : AudioSystem.set(id, address(control, element), value)
        }.first { $0 != noErr } ?? noErr
    }

    private static func listen(_ uid: String?, on queue: DispatchQueue, changed: @escaping @Sendable () -> Void) -> AudioSystem.Remove {
        guard let uid else { return AudioSystem.observe(AudioSystem.system, [devices, defaultInput], on: queue, changed: changed) }
        guard let id = object(uid) else { return {} }
        let any = kAudioObjectPropertyElementWildcard
        return AudioSystem.observe(id, [address(.mute, any), address(.volume, any), running], on: queue, changed: changed)
    }
}
