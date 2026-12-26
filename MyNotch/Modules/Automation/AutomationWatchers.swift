import AppKit
import Foundation
import IOKit.ps
import Synchronization

/// 시스템 감시 입력원. 테스트에서는 가짜 구현을 넣어 실제 알림/파일 감시/타이머를 건드리지 않는다.
struct AutomationSources {
    var observeAppActivation: @MainActor (@escaping @MainActor (String) -> Void) -> () -> Void
    var observeDevice: @MainActor (@escaping @MainActor (DeviceEvent) -> Void) -> () -> Void
    var watchFolder: @MainActor (_ path: String, _ onChange: @escaping @MainActor ([String]) -> Void) -> (() -> Void)?
    var scheduleTimer: @MainActor (_ fireDate: Date, _ onFire: @escaping @MainActor () -> Void) -> () -> Void

    static let live = AutomationSources(
        observeAppActivation: liveObserveAppActivation,
        observeDevice: liveObserveDevice,
        watchFolder: liveWatchFolder,
        scheduleTimer: liveScheduleTimer
    )

    @MainActor
    private static func liveObserveAppActivation(_ onActivate: @escaping @MainActor (String) -> Void) -> () -> Void {
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let bundleID = app?.bundleIdentifier else { return }
            MainActor.assumeIsolated { onActivate(bundleID) }
        }
        return { center.removeObserver(token) }
    }

    @MainActor
    private static func liveObserveDevice(_ onEvent: @escaping @MainActor (DeviceEvent) -> Void) -> () -> Void {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let wakeToken = workspaceCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { onEvent(.didWake) }
        }
        let mountToken = workspaceCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { onEvent(.volumeMounted) }
        }
        final class UnlockObserver: NSObject, Sendable {
            let onEvent: @MainActor @Sendable (DeviceEvent) -> Void
            init(_ onEvent: @escaping @MainActor @Sendable (DeviceEvent) -> Void) { self.onEvent = onEvent }
            @objc nonisolated func screenUnlocked(_ note: Notification) {
                let handler = onEvent
                Task { @MainActor in handler(.screenUnlocked) }
            }
        }
        let distributedCenter = DistributedNotificationCenter.default()
        let unlockObserver = UnlockObserver(onEvent)
        distributedCenter.addObserver(
            unlockObserver,
            selector: #selector(UnlockObserver.screenUnlocked(_:)),
            name: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )

        @MainActor final class PowerHandler {
            let onEvent: @MainActor (DeviceEvent) -> Void
            var wasACPower: Bool?
            init(_ onEvent: @escaping @MainActor (DeviceEvent) -> Void) {
                self.onEvent = onEvent
                wasACPower = Self.isACPower()
            }

            func check() {
                guard let current = Self.isACPower() else { return }
                if let previous = wasACPower, previous != current {
                    onEvent(current ? .powerConnected : .powerDisconnected)
                }
                wasACPower = current
            }

            static func isACPower() -> Bool? {
                guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
                      let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
                for item in list {
                    guard let description = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                          description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                          description[kIOPSIsPresentKey] as? Bool != false,
                          let state = description[kIOPSPowerSourceStateKey] as? String else { continue }
                    return state == kIOPSACPowerValue
                }
                return nil
            }
        }

        let handler = PowerHandler(onEvent)
        let context = Unmanaged.passRetained(handler)
        let powerSource: CFRunLoopSource? = IOPSNotificationCreateRunLoopSource({ rawContext in
            guard let rawContext else { return }
            let target = Unmanaged<PowerHandler>.fromOpaque(rawContext).takeUnretainedValue()
            MainActor.assumeIsolated { target.check() }
        }, context.toOpaque())?.takeRetainedValue()

        if let powerSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes)
        } else {
            context.release()
        }

        var isCancelled = false
        return {
            guard !isCancelled else { return }
            isCancelled = true
            workspaceCenter.removeObserver(wakeToken)
            workspaceCenter.removeObserver(mountToken)
            distributedCenter.removeObserver(unlockObserver)
            if let powerSource {
                CFRunLoopSourceInvalidate(powerSource)
                context.release()
            }
        }
    }

    @MainActor
    private static func liveWatchFolder(
        _ path: String,
        _ onChange: @escaping @MainActor ([String]) -> Void
    ) -> (() -> Void)? {
        FolderWatcher.start(path: path, onChange: onChange)
    }

    @MainActor
    private static func liveScheduleTimer(
        _ fireDate: Date,
        _ onFire: @escaping @MainActor () -> Void
    ) -> () -> Void {
        WallTimer.schedule(fireDate: fireDate, onFire: onFire)
    }
}

private nonisolated enum WallTimer {
    static func schedule(
        fireDate: Date,
        onFire: @escaping @MainActor @Sendable () -> Void
    ) -> @MainActor () -> Void {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let timestamp = fireDate.timeIntervalSince1970
        let seconds = Int(floor(timestamp))
        let nanoseconds = Int((timestamp - Double(seconds)) * 1_000_000_000)
        let wallTime = DispatchWallTime(timespec: timespec(tv_sec: seconds, tv_nsec: max(0, nanoseconds)))
        let state = WallTimerState()

        timer.schedule(wallDeadline: wallTime, repeating: .never, leeway: .seconds(1))
        timer.setEventHandler {
            MainActor.assumeIsolated {
                guard state.consume() else { return }
                timer.cancel()
                onFire()
            }
        }
        timer.resume()

        return {
            guard state.consume() else { return }
            timer.cancel()
        }
    }
}

private nonisolated final class WallTimerState: @unchecked Sendable {
    private var isActive = true
    private let lock = NSLock()
    func consume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard isActive else { return false }
        isActive = false
        return true
    }
}

private nonisolated enum FolderWatcher {
    static func start(
        path: String,
        onChange: @escaping @MainActor @Sendable ([String]) -> Void
    ) -> (@MainActor () -> Void)? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else {
            close(fd)
            return nil
        }

        let queue = DispatchQueue(label: "mynotch.automation.folder", qos: .utility)
        let state = FolderWatcherState()

        // 직렬 큐에서 이벤트 처리 전에 초기 목록을 채워 첫 변경만 정확히 걸러낸다.
        queue.async {
            guard !state.isCancelled else { return }
            state.known = folderSnapshot(at: path)
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: queue
        )
        source.setEventHandler {
            guard !state.isCancelled else { return }
            state.pending?.cancel()
            let item = DispatchWorkItem {
                guard !state.isCancelled else { return }
                let current = folderSnapshot(at: path)
                let changed = current.compactMap { name, stamp in
                    state.known[name] == stamp ? nil : name
                }.sorted()
                state.known = current
                guard !changed.isEmpty else { return }
                Task { @MainActor in
                    guard !state.isCancelled else { return }
                    onChange(changed)
                }
            }
            state.pending = item
            queue.asyncAfter(deadline: .now() + .milliseconds(150), execute: item)
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()

        return {
            state.cancelled.withLock { $0 = true }
            source.cancel()
            queue.async {
                state.pending?.cancel()
                state.pending = nil
            }
        }
    }
}

private nonisolated struct FolderFileStamp: Equatable, Sendable {
    var size: off_t
    var seconds: Int
    var nanoseconds: Int
}

private nonisolated final class FolderWatcherState: @unchecked Sendable {
    var known: [String: FolderFileStamp] = [:]
    var pending: DispatchWorkItem?
    let cancelled = Mutex(false)
    var isCancelled: Bool { cancelled.withLock { $0 } }
}

private nonisolated func folderSnapshot(at path: String) -> [String: FolderFileStamp] {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return [:] }
    var result: [String: FolderFileStamp] = [:]
    result.reserveCapacity(names.count)
    for name in names where name != ".DS_Store" {
        let fullPath = (path as NSString).appendingPathComponent(name)
        var info = stat()
        guard stat(fullPath, &info) == 0 else { continue }
        result[name] = FolderFileStamp(
            size: info.st_size,
            seconds: info.st_mtimespec.tv_sec,
            nanoseconds: info.st_mtimespec.tv_nsec
        )
    }
    return result
}
