import AppKit
import Testing
@testable import MyNotch

struct ScreenshotsTests {
    let folder: TemporaryFolder
    let screenshots: Screenshots

    init() throws {
        folder = try TemporaryFolder()
        screenshots = Screenshots(folder: { [url = folder.url] in url })
    }

    private var names: [String]? {
        if case .shots(let shots) = screenshots.state { shots.map(\.url.lastPathComponent) } else { nil }
    }

    @Test func locationSettingFallsBackToDesktop() {
        #expect(Screenshots.folder(location: nil) == .desktopDirectory)
        #expect(Screenshots.folder(location: "") == .desktopDirectory)
        #expect(Screenshots.folder(location: "~/Shots").path == NSHomeDirectory() + "/Shots")
    }

    @Test func onlyMarkedFilesNewestFirstUpToLimit() throws {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for index in 0..<30 { try folder.screenshot("shot \(index).png", date: base.addingTimeInterval(Double(index))) }
        // 이름만 스크린샷인 파일, 속성이 거짓인 파일, 숨김 파일은 넣지 않는다.
        try folder.file("스크린샷 2026.png")
        try folder.screenshot("거짓.png", date: .now, marked: false)
        try folder.screenshot(".숨김.png", date: .now)
        guard case .shots(let shots) = Screenshots.scan(folder.url) else { return #expect(Bool(false)) }
        #expect(shots.map(\.url.lastPathComponent) == (6..<30).reversed().map { "shot \($0).png" })
    }

    @Test func missingAndDeniedFolders() throws {
        #expect(Screenshots.scan(folder.url.appending(path: "없음")) == .missing(path: folder.url.appending(path: "없음").path))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.url.path) }
        #expect(Screenshots.scan(folder.url) == .denied)
    }

    @Test func watchesOnlyWhileVisible() async throws {
        #expect(screenshots.state == .loading)
        screenshots.start()
        try await waitUntil { names == [] }
        let shot = try folder.screenshot("새것.png", date: .now)
        try await waitUntil { names == ["새것.png"] }
        try FileManager.default.removeItem(at: shot)
        try await waitUntil { names == [] }
        screenshots.stop()
        #expect(screenshots.state == .loading)
    }

    @Test func sharePickerIsOpenUntilChosenOrDismissed() {
        let share = SharePicker()
        // 창에 붙지 않은 자리에서는 열지 않아 노치가 열린 채로 남지 않는다.
        share.show([folder.url], from: NSView())
        #expect(!share.isOpen)
    }
}

extension TemporaryFolder {
    @discardableResult
    func screenshot(_ name: String, date: Date, marked: Bool = true, contents: Data = Data("png".utf8)) throws -> URL {
        let url = url.appending(path: name)
        // macOS처럼 숨김 파일에 다 쓴 뒤 이름을 바꾼다.
        let hidden = self.url.appending(path: ".\(UUID().uuidString)")
        try contents.write(to: hidden)
        let value = try PropertyListSerialization.data(fromPropertyList: marked, format: .binary, options: 0)
        let result = value.withUnsafeBytes { setxattr(hidden.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0) }
        try #require(result == 0)
        try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: hidden.path)
        try FileManager.default.moveItem(at: hidden, to: url)
        return url
    }
}
