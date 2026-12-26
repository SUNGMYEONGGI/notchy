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
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue { return nil }
        let watch = FolderWatch(path: path, onChange: onChange)
        watch.start()
        return { watch.cancel() }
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

/// 폴더가 지워지거나 디스크가 빠지면, 또는 처음부터 없으면 다시 생길 때까지 기다렸다가 이어서 감시한다.
final class FolderWatch {
    private let path: String
    private let checkInterval: DispatchTimeInterval
    private let onChange: @MainActor @Sendable ([String]) -> Void
    private var stop: (@MainActor () -> Void)?
    private var retry: Task<Void, Never>?

    init(
        path: String, checkInterval: DispatchTimeInterval = .seconds(30),
        onChange: @escaping @MainActor @Sendable ([String]) -> Void
    ) {
        (self.path, self.checkInterval, self.onChange) = (path, checkInterval, onChange)
    }

    func start() { if !open(known: nil) { wait(known: nil) } }

    func cancel() {
        retry?.cancel()
        stop?()
        (retry, stop) = (nil, nil)
    }

    /// `known`은 끊기기 전의 목록. 있으면 그 뒤에 달라진 파일을 바로 알린다.
    private func open(known: [String: FolderFileStamp]?) -> Bool {
        stop = FolderWatcher.start(path: path, known: known, checkInterval: checkInterval, onChange: onChange) { [weak self] in
            self?.wait(known: $0)
        }
        return stop != nil
    }

    private func wait(known: [String: FolderFileStamp]?) {
        cancel()
        retry = Task { [weak self] in
            // 지웠다가 바로 다시 만드는 폴더가 많아 처음에는 빨리 확인한다.
            var delay = Duration.seconds(known == nil ? 30 : 1)
            while !Task.isCancelled {
                try? await Task.sleep(for: delay, tolerance: delay / 5)
                guard !Task.isCancelled, let self else { return }
                if open(known: known) { return }
                delay = .seconds(30)
            }
        }
    }
}

private nonisolated enum FolderWatcher {
    static func start(
        path: String,
        known: [String: FolderFileStamp]?,
        checkInterval: DispatchTimeInterval,
        onChange: @escaping @MainActor @Sendable ([String]) -> Void,
        onLost: @escaping @MainActor @Sendable ([String: FolderFileStamp]) -> Void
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

        @Sendable func check() {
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

        @Sendable func lose() {
            state.pending?.cancel()
            let known = state.known
            Task { @MainActor in
                guard !state.isCancelled else { return }
                onLost(known)
            }
        }

        // 직렬 큐에서 이벤트 처리 전에 초기 목록을 채워 첫 변경만 정확히 걸러낸다.
        queue.async {
            guard !state.isCancelled else { return }
            guard let known else { return state.known = folderSnapshot(at: path) }
            state.known = known
            check()
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .revoke],
            queue: queue
        )
        source.setEventHandler {
            guard !state.isCancelled else { return }
            if !source.data.isDisjoint(with: [.rename, .delete, .revoke]) { return lose() }
            state.pending?.cancel()
            let item = DispatchWorkItem { check() }
            state.pending = item
            queue.asyncAfter(deadline: .now() + .milliseconds(150), execute: item)
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()

        // 상위 폴더가 옮겨지면 이 폴더에는 이벤트가 오지 않아, 경로가 아직 같은 폴더인지 가끔 확인한다.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + checkInterval, repeating: checkInterval, leeway: .seconds(5))
        timer.setEventHandler {
            guard !state.isCancelled else { return }
            var opened = stat(), current = stat()
            guard fstat(fd, &opened) == 0, stat(path, &current) == 0,
                  opened.st_dev == current.st_dev, opened.st_ino == current.st_ino else { return lose() }
        }
        timer.resume()

        return {
            state.cancelled.withLock { $0 = true }
            timer.cancel()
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
