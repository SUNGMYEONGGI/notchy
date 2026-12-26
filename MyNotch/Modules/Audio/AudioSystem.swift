import AudioToolbox
import CoreAudio
import Foundation
import Synchronization

nonisolated struct AudioDevice: Equatable, Identifiable {
    var id: AudioObjectID
    var name: String
    /// SF Symbol 이름과 연결 방식.
    var symbol = "hifispeaker.fill"
    var connection = L10n.tr("외부 장치")

    init(id: AudioObjectID, name: String) {
        self.id = id
        self.name = name
    }

    /// 연결 방식과 이름으로 알맞은 그림을 고른다. 노치가 있는 Mac은 모두 노트북이다.
    init(id: AudioObjectID, name: String, transport: UInt32?, dataSource: UInt32?) {
        self.init(id: id, name: name)
        (symbol, connection) = switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            dataSource == fourCharCode("hdpn") ? ("headphones", L10n.tr("헤드폰 단자")) : ("laptopcomputer", L10n.tr("내장"))
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: ("headphones", "Bluetooth")
        case kAudioDeviceTransportTypeHDMI: ("display", "HDMI")
        case kAudioDeviceTransportTypeDisplayPort: ("display", "DisplayPort")
        case kAudioDeviceTransportTypeAirPlay: ("airplay.audio", "AirPlay")
        case kAudioDeviceTransportTypeUSB: ("hifispeaker.fill", "USB")
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: ("waveform", L10n.tr("가상 장치"))
        default: ("hifispeaker.fill", L10n.tr("외부 장치"))
        }
        for (word, airpods) in [("AirPods Max", "airpods.max"), ("AirPods Pro", "airpods.pro"), ("AirPods", "airpods")]
        where name.localizedCaseInsensitiveContains(word) {
            symbol = airpods
            break
        }
    }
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
            .map {
                AudioDevice(
                    id: $0, name: name(of: $0) ?? L10n.tr("이름 없는 장치"),
                    transport: get($0, address(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal), UInt32(0)),
                    dataSource: get($0, address(kAudioDevicePropertyDataSource), UInt32(0)))
            }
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
        return observe(object, addresses, on: queue, changed: changed)
    }

    /// 블록을 받는 API는 쓰지 않는다. Swift가 넘길 때마다 블록을 새로 만들어, 지워도 성공이라고만 하고 지워지지 않는다.
    static func observe(
        _ object: AudioObjectID, _ addresses: [AudioObjectPropertyAddress], on queue: DispatchQueue,
        changed: @escaping @Sendable () -> Void
    ) -> Remove {
        let listener = Listener(queue: queue, changed: changed)
        let key = listener.key
        listeners.withLock { $0[key] = listener }
        for address in addresses {
            var address = address
            let status = AudioObjectAddPropertyListener(object, &address, listenerProc, UnsafeMutableRawPointer(bitPattern: key))
            if status != noErr { NSLog("%@", L10n.tr("MyNotch: 오디오 상태 알림을 등록하지 못함 (%d)", status)) }
        }
        return {
            // 이미 사라진 장치면 오류가 나지만 할 일은 없다.
            for address in addresses {
                var address = address
                AudioObjectRemovePropertyListener(object, &address, listenerProc, UnsafeMutableRawPointer(bitPattern: key))
            }
            listeners.withLock { $0[key] = nil }
        }
    }

    private final class Listener: Sendable {
        let queue: DispatchQueue
        let changed: @Sendable () -> Void
        /// HAL에 넘기는 포인터 값.
        var key: UInt { UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque()) }

        init(queue: DispatchQueue, changed: @escaping @Sendable () -> Void) {
            self.queue = queue
            self.changed = changed
        }
    }

    /// 등록된 `Listener`를 붙들고 있는 표. HAL 스레드의 콜백은 받은 포인터를 역참조하지 않고 여기서 찾기만 하므로,
    /// 지운 뒤 늦게 온 콜백이 해제된 메모리를 건드릴 수 없다. 찾은 동안에는 강한 참조가 남는다.
    private static let listeners = Mutex<[UInt: Listener]>([:])

    /// 지울 때 같은 함수 포인터를 넘기도록 하나만 둔다.
    private static let listenerProc: AudioObjectPropertyListenerProc = { _, _, _, client in
        if let listener = listeners.withLock({ $0[UInt(bitPattern: client)] }) { listener.queue.async(execute: listener.changed) }
        return noErr
    }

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
