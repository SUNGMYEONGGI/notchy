import AudioToolbox
import CoreAudio
import Foundation

nonisolated struct AudioDevice: Equatable, Identifiable {
    var id: AudioObjectID
    var name: String
}

nonisolated struct AudioState: Equatable {
    var devices: [AudioDevice] = []
    /// 현재 기본 출력 장치.
    var current: AudioObjectID?
    /// 0...1. 장치가 볼륨 조절을 지원하지 않으면 `nil`.
    var volume: Float?
    /// 장치가 음소거를 지원하지 않으면 `nil`.
    var isMuted: Bool?
}

nonisolated enum AudioCommand: Equatable {
    case select(AudioObjectID)
    case volume(Float, AudioObjectID)
    case mute(Bool, AudioObjectID)
}

/// CoreAudio HAL과 주고받는 부분. 다른 프로세스의 응답을 기다리므로 모두 `AudioController`의 큐에서 부른다.
nonisolated struct AudioSystem: Sendable {
    typealias Remove = @Sendable () -> Void

    let read: @Sendable () -> AudioState
    let perform: @Sendable (AudioCommand) -> OSStatus
    /// `nil`이면 장치 목록과 기본 장치를, 아니면 그 장치의 볼륨과 음소거를 관찰한다. 반환값을 부르면 멈춘다.
    let listen: @Sendable (AudioObjectID?, DispatchQueue, @escaping @Sendable () -> Void) -> Remove

    static let live = AudioSystem(read: readState, perform: perform, listen: listen)

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let defaultOutput = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
    /// 메인 볼륨이 없는 스테레오 장치(AirPods 등)는 좌우 균형을 유지하며 채널 볼륨을 함께 조절해 준다.
    private static let volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    private static let mute = address(kAudioDevicePropertyMute)

    private static func readState() -> AudioState {
        var state = AudioState()
        state.devices = objectIDs(system, address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal))
            .filter { get($0, address(kAudioDevicePropertyDeviceCanBeDefaultDevice), UInt32(0)) == 1 }
            .map { AudioDevice(id: $0, name: name(of: $0) ?? "이름 없는 장치") }
        if let id = get(system, defaultOutput, AudioObjectID(kAudioObjectUnknown)), id != kAudioObjectUnknown {
            state.current = id
            if isSettable(id, volume) { state.volume = get(id, volume, Float(0)) }
            if isSettable(id, mute) { state.isMuted = get(id, mute, UInt32(0)).map { $0 != 0 } }
        }
        return state
    }

    private static func perform(_ command: AudioCommand) -> OSStatus {
        switch command {
        case .select(let id):
            // 목록을 보여 준 뒤 사라진 장치일 수 있다.
            guard get(id, address(kAudioDevicePropertyDeviceIsAlive), UInt32(0)) == 1 else {
                return kAudioHardwareBadDeviceError
            }
            return set(system, defaultOutput, id)
        case .volume(let value, let id): return set(id, volume, value)
        case .mute(let value, let id): return set(id, mute, UInt32(value ? 1 : 0))
        }
    }

    private static func listen(
        to device: AudioObjectID?, on queue: DispatchQueue, changed: @escaping @Sendable () -> Void
    ) -> Remove {
        let object = device ?? system
        let addresses = device == nil
            ? [address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal), defaultOutput]
            : [volume,
               // 메인이든 채널별이든 실제 볼륨이 바뀌면 받는다.
               address(kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementWildcard),
               mute]
        // 지울 때도 같은 블록을 넘겨야 한다.
        let block: AudioObjectPropertyListenerBlock = { _, _ in changed() }
        let token = Listener(block: block)
        for address in addresses {
            var address = address
            let status = AudioObjectAddPropertyListenerBlock(object, &address, queue, token.block)
            if status != noErr { NSLog("MyNotch: 오디오 상태 알림을 등록하지 못함 (\(status))") }
        }
        return {
            // 이미 사라진 장치면 오류가 나지만 할 일은 없다.
            for address in addresses {
                var address = address
                AudioObjectRemovePropertyListenerBlock(object, &address, queue, token.block)
            }
        }
    }

    /// 블록은 값을 바꾸지 않고 `changed`만 부르므로 스레드 사이에 넘겨도 된다.
    private struct Listener: @unchecked Sendable { let block: AudioObjectPropertyListenerBlock }

    // MARK: HAL 속성

    private static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func get<Value: BitwiseCopyable>(
        _ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: Value
    ) -> Value? {
        var address = address, value = initial, size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func set<Value: BitwiseCopyable>(
        _ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: Value
    ) -> OSStatus {
        var address = address, value = value
        return AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value)
    }

    private static func isSettable(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address, settable = DarwinBoolean(false)
        return AudioObjectHasProperty(object, &address)
            && AudioObjectIsPropertySettable(object, &address, &settable) == noErr && settable.boolValue
    }

    private static func objectIDs(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var address = address, size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func name(of device: AudioObjectID) -> String? {
        var address = address(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)
        var name: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }
}
