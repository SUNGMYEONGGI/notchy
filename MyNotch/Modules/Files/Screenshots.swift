import AppKit

/// 최근 스크린샷 목록. 화면이 보이는 동안에만 폴더를 읽고 변경을 감시한다.
@Observable
final class Screenshots {
    nonisolated struct Shot: Identifiable, Equatable, Sendable {
        let url: URL
        let date: Date
        var id: URL { url }
    }

    nonisolated enum State: Equatable, Sendable {
        case loading
        /// 최근 것부터.
        case shots([Shot])
        case denied
        /// 정해 둔 폴더가 없다.
        case missing(path: String)
    }

    nonisolated static let limit = 24

    private(set) var state = State.loading
    @ObservationIgnored private let folder: @Sendable () -> URL
    @ObservationIgnored private var task: Task<Void, Never>?

    init(folder: @escaping @Sendable () -> URL = Screenshots.systemFolder) { self.folder = folder }

    func start() {
        task?.cancel()
        task = Task { [weak self, folder] in
            for await state in Self.updates(folder) {
                guard let self, !Task.isCancelled else { return }
                self.state = state
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        state = .loading
    }

    // MARK: 폴더

    /// 화면 캡처 도구에서 정한 저장 위치.
    nonisolated static func systemFolder() -> URL {
        let app = "com.apple.screencapture" as CFString
        CFPreferencesAppSynchronize(app)
        return folder(location: CFPreferencesCopyAppValue("location" as CFString, app) as? String)
    }

    nonisolated static func folder(location: String?) -> URL {
        guard let location, !location.isEmpty else { return .desktopDirectory }
        return URL(filePath: (location as NSString).expandingTildeInPath, directoryHint: .isDirectory)
    }

    /// 지금 목록을 바로 보내고, 폴더에 파일이 생기거나 없어질 때마다 다시 보낸다. 읽지 못한 폴더는 감시하지 않는다.
    private nonisolated static func updates(_ folder: @escaping @Sendable () -> URL) -> AsyncStream<State> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            // 권한을 묻는 동안이나 네트워크 폴더에서는 오래 막힐 수 있다.
            let queue = DispatchQueue(label: "MyNotch.Screenshots", qos: .userInitiated)
            queue.async {
                let url = folder()
                // 처음 읽는 동안 생긴 파일도 놓치지 않도록 감시할 준비를 먼저 한다.
                let descriptor = open(url.path, O_EVTONLY)
                let first = scan(url)
                continuation.yield(first)
                guard descriptor >= 0 else { return continuation.finish() }
                guard case .shots = first else {
                    close(descriptor)
                    return continuation.finish()
                }
                let source = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: queue)
                source.setEventHandler {
                    // 여러 파일이 한꺼번에 바뀌면 쉬는 동안 온 이벤트가 하나로 합쳐진다.
                    Thread.sleep(forTimeInterval: 0.2)
                    continuation.yield(scan(url))
                }
                source.setCancelHandler { close(descriptor) }
                // 이미 끝난 스트림이면 바로 불린다.
                continuation.onTermination = { _ in source.cancel() }
                source.resume()
            }
        }
    }

    nonisolated static func scan(_ folder: URL) -> State {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey], options: .skipsHiddenFiles)
        } catch CocoaError.fileReadNoPermission {
            return .denied
        } catch {
            return .missing(path: (folder.path as NSString).abbreviatingWithTildeInPath)
        }
        let recent = files.compactMap { url -> Shot? in
            guard let values = try? url.resourceValues(forKeys: [.creationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true, let date = values.creationDate else { return nil }
            return Shot(url: url, date: date)
        }.sorted { ($0.date, $0.url.path) > ($1.date, $1.url.path) }
        // 확장 속성은 최근 것부터 필요한 만큼만 읽는다.
        return .shots(Array(recent.lazy.filter { isScreenshot($0.url) }.prefix(limit)))
    }

    /// 파일 이름은 언어마다 다르므로 macOS가 남기는 확장 속성을 본다.
    private nonisolated static func isScreenshot(_ url: URL) -> Bool {
        var bytes = [UInt8](repeating: 0, count: 256)
        let count = getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", &bytes, bytes.count, 0, 0)
        guard count > 0 else { return false }
        return (try? PropertyListSerialization.propertyList(from: Data(bytes.prefix(count)), format: nil)) as? Bool == true
    }
}
