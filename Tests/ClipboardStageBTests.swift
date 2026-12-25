import AppKit
import Testing
@testable import MyNotch

struct ClipboardSnippetTests {
    let f = ClipboardFixture()
    var store: SnippetStore { f.module.snippets }

    func save(_ name: String, group: String = "", text: String) {
        store.draft = Snippet(name: name, group: group, text: text)
        store.saveDraft()
    }

    @Test func createEditDeleteAndRestart() async throws {
        defer { f.cleanUp() }
        try await f.start()
        save("서명", group: " 메일 ", text: "감사합니다")
        save("", text: "\n이름 없는 문구")
        #expect(store.draft == nil)
        #expect(store.groups.map(\.name) == ["", "메일"])
        #expect(store.snippets.map(\.name) == ["이름 없는 문구", "서명"])

        try await f.restart()
        var edited = try #require(store.snippets.last)
        edited.text = "고맙습니다"
        store.draft = edited
        store.saveDraft()
        #expect(store.snippets.count == 2)
        #expect(!f.disk.contains("감사합니다"))
        store.delete(edited)
        #expect(!f.disk.contains("고맙습니다"))
        #expect(store.snippets.count == 1)
    }

    @Test func blankSnippetIsNotSaved() async throws {
        defer { f.cleanUp() }
        try await f.start()
        save("이름만", text: " \n")
        #expect(store.snippets.isEmpty)
        #expect(store.draft != nil)
    }

    @Test func copyDoesNotAddToHistoryAndClearingHistoryKeepsSnippets() async throws {
        defer { f.cleanUp() }
        try await f.start()
        save("서명", text: "감사합니다")
        await f.copy("기록")
        await f.module.copy(try #require(store.snippets.first))
        #expect(f.board.string(forType: .string) == "감사합니다")
        await f.module.poll()
        #expect(f.texts == ["기록"])
        f.module.clear(keepingPinned: false)
        try await f.restart()
        #expect(store.snippets.map(\.text) == ["감사합니다"])
    }

    @Test func failedSaveKeepsDraftAndReports() async throws {
        defer { f.cleanUp() }
        try await f.start()
        // 저장할 파일 자리에 폴더가 있으면 쓸 수 없다.
        try FileManager.default.createDirectory(
            at: f.directory.appending(path: "clipboard-snippets.json"), withIntermediateDirectories: true)
        save("서명", text: "감사합니다")
        #expect(store.draft?.text == "감사합니다")
        #expect(store.snippets.isEmpty)
        #expect(f.module.problem != nil)
    }
}

struct ClipboardImageTests {
    let f = ClipboardFixture()
    var folder: URL { f.module.images.url }
    var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }

    func bitmap(_ size: Int) -> NSBitmapImageRep {
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    }

    /// 너비가 다르면 다른 이미지다.
    func copyImage(_ width: Int, as type: NSPasteboard.PasteboardType = .png) async {
        let rep = bitmap(width)
        f.board.clearContents()
        f.board.setData(type == .png ? rep.representation(using: .png, properties: [:]) : rep.tiffRepresentation, forType: type)
        await f.module.poll()
    }

    @Test func offByDefault() async throws {
        defer { f.cleanUp() }
        try await f.start()
        await copyImage(10)
        #expect(f.module.items.isEmpty)
        #expect(files.isEmpty)
    }

    @Test func storedPrivatelyAndDeletedWithItem() async throws {
        defer { f.cleanUp() }
        f.module.recordsImages = true
        try await f.start()
        await copyImage(10)
        await copyImage(20, as: .tiff)
        await copyImage(10)
        #expect(f.texts == ["이미지 10 × 4", "이미지 20 × 4"])
        #expect(files.count == 2)
        for file in files {
            let path = folder.appending(path: file).path
            #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
        }

        try await f.restart()
        let item = try #require(f.module.items.last)
        await f.module.copy(item)
        #expect(PasteboardImage.size(of: try #require(f.board.data(forType: .png)))?.width == 20)
        await f.module.poll()
        #expect(f.module.items.count == 2)

        f.module.delete(item)
        #expect(files == f.module.items.compactMap(\.image))
        f.module.clear(keepingPinned: false)
        #expect(files.isEmpty)
    }

    @Test func limitsAndExpiryRemoveFiles() async throws {
        defer { f.cleanUp() }
        f.module.recordsImages = true
        f.module.maxImageCount = 2
        try await f.start()
        await copyImage(1)
        f.module.togglePin(try #require(f.module.items.first))
        for width in 2...4 { await copyImage(width) }
        #expect(f.texts == ["이미지 4 × 4", "이미지 3 × 4", "이미지 1 × 4"])
        #expect(files.count == 3)
        f.module.maxImageBytes = 10
        await copyImage(5)
        #expect(f.module.problem != nil)
        #expect(files.count == 3)

        f.clock.now += 8 * 86_400
        try await f.restart()
        #expect(f.texts == ["이미지 1 × 4"])
        #expect(files.count == 1)
    }

    @Test func markedImagesAreSkippedAndOrphansRemovedAtStart() async throws {
        defer { f.cleanUp() }
        f.module.recordsImages = true
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("남은 파일".utf8).write(to: folder.appending(path: "orphan.png"))
        try await f.start()
        #expect(files.isEmpty)
        f.board.clearContents()
        f.board.setData(bitmap(10).representation(using: .png, properties: [:]), forType: .png)
        f.board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        await f.module.poll()
        #expect(f.module.items.isEmpty)
        #expect(files.isEmpty)
    }

    @Test func corruptHistoryKeepsImagesUntilItsBackupIsGone() async throws {
        defer { f.cleanUp() }
        f.clock.now = Date()
        f.module.recordsImages = true
        try await f.start()
        await copyImage(10)
        f.module.togglePin(try #require(f.module.items.first))
        let file = f.directory.appending(path: "clipboard.json")

        // 읽을 수 없지만 그대로 있는 파일.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        try await f.restart()
        #expect(files.count == 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)

        // 깨져서 옆으로 옮긴 파일.
        try Data("깨짐".utf8).write(to: file)
        try await f.restart()
        #expect(files.count == 1)
        try await f.restart()
        #expect(files.count == 1)
        await copyImage(20)
        f.clock.now += 6 * 86_400
        await copyImage(20)
        f.clock.now += 2 * 86_400
        f.center.post(name: .NSCalendarDayChanged, object: nil)
        try await waitUntil { files.count == 1 }
        #expect(files == f.module.items.compactMap(\.image))
    }

    @Test func missingFileIsReported() async throws {
        defer { f.cleanUp() }
        f.module.recordsImages = true
        try await f.start()
        await copyImage(10)
        try FileManager.default.removeItem(at: folder)
        await f.module.copy(try #require(f.module.items.first))
        #expect(f.module.problem != nil)
        #expect(f.module.copiedID == nil)
    }
}
