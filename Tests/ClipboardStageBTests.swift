import AppKit
import SwiftUI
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

    @Test func unreadableFileIsNeverOverwritten() async throws {
        defer { f.cleanUp() }
        try await f.start()
        save("예전", text: "예전 문구")
        let file = f.directory.appending(path: "clipboard-snippets.json"), original = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        try await f.restart()
        #expect(f.module.problem != nil)
        save("새것", text: "새 문구")
        #expect(store.draft?.text == "새 문구")
        #expect(f.module.problem != nil)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == original)
        store.saveDraft()
        #expect(store.draft == nil)
        #expect(Set(store.snippets.map(\.name)) == ["예전", "새것"])
        try await f.restart()
        #expect(store.snippets.count == 2)
    }

    @Test func openingShowsSnippetsThatBecameReadable() async throws {
        defer { f.cleanUp() }
        try await f.start()
        save("예전", text: "예전 문구")
        let file = f.directory.appending(path: "clipboard-snippets.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        try await f.restart()
        #expect(store.snippets.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        f.module.didOpen()
        #expect(store.snippets.map(\.name) == ["예전"])
        #expect(f.module.problem == nil)
    }

    @Test func draftSurvivesQuittingUntilSavedOrCancelled() async throws {
        defer { f.cleanUp() }
        try await f.start()
        let draft = Snippet(name: "이름", group: "그룹", text: "쓰던 문구")
        store.draft = draft
        try await f.restart()
        #expect(store.draft == draft)
        let files = try FileManager.default.contentsOfDirectory(at: f.directory, includingPropertiesForKeys: nil)
        for file in files {
            #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        }

        store.draft = nil
        #expect(!f.disk.contains("쓰던 문구"))
        try await f.restart()
        #expect(store.draft == nil)

        store.draft = draft
        try await f.restart()
        store.saveDraft()
        store.delete(draft)
        #expect(!f.disk.contains("쓰던 문구"))
        try await f.restart()
        #expect(store.draft == nil)
    }
}

/// 저장 버튼은 `NSApp.keyWindow`에서 조합을 확정하므로 패널이 키 창이어야 한다.
/// 키 창은 하나뿐이라, 이를 다투는 테스트는 모두 `PanelTests` 안에 두어 하나씩 실행한다.
extension PanelTests {
    struct SnippetKeyTests {
        let f = ClipboardFixture()
        var store: SnippetStore { f.module.snippets }

        private func show() async throws -> NotchPanel {
            let panel = NotchPanel()
            panel.acceptsKey = true
            panel.setFrame(CGRect(x: -9000, y: -9000, width: 568, height: 212), display: false)
            panel.contentView = NSHostingView(rootView: f.module.expandedView)
            panel.orderFrontRegardless()
            panel.makeKey()
            // 다른 테스트와 함께 돌면 화면이 늦게 그려질 수 있다.
            try await waitUntil { panel.contentView!.textInputs.count == 3 }
            try await Task.sleep(for: .milliseconds(100))
            return panel
        }

        /// 이름, 그룹, 내용 어디서든 한글을 조합하는 중에 저장 버튼을 눌러도 마지막 글자가 빠지지 않는다.
        @Test(arguments: 0..<3)
        func saveButtonKeepsTheComposingSyllable(index: Int) async throws {
            defer { f.cleanUp() }
            try await f.start()
            var draft = Snippet(name: "이름", group: "그룹", text: "내용")
            store.draft = draft
            let panel = try await show()
            defer { panel.close() }
            #expect(panel.makeFirstResponder(panel.contentView!.textInputs[index]))
            let editor = try #require(panel.firstResponder as? NSTextView)
            let none = NSRange(location: NSNotFound, length: 0)
            editor.setSelectedRange(NSRange(location: 2, length: 0))
            editor.insertText("안", replacementRange: none)
            editor.setMarkedText("녕", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
            try await Task.sleep(for: .milliseconds(100))
            #expect(editor.hasMarkedText())

            // 저장 버튼은 맨 윗줄 오른쪽 끝에 있다.
            let name = panel.contentView!.textInputs[0]
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(try #require(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: 568 - 20, y: name.convert(name.bounds, to: nil).midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            try await waitUntil { !store.snippets.isEmpty }
            draft[keyPath: [\Snippet.name, \.group, \.text][index]] += "안녕"
            #expect(store.snippets == [draft])
            // 사라지는 입력 칸이 끝난 편집을 되살리지 않는다.
            try await Task.sleep(for: .milliseconds(100))
            #expect(store.draft == nil)
        }

        /// 앱이 갑자기 끝나도 노치를 닫을 때까지 쓴 글은 남는다.
        @Test func closingTheNotchKeepsTheDraftOnDisk() async throws {
            defer { f.cleanUp() }
            try await f.start()
            store.draft = Snippet(text: "쓰던 문구")
            let panel = try await show()
            #expect(!f.disk.contains("쓰던 문구"))
            panel.contentView = nil
            panel.close()
            try await waitUntil { f.disk.contains("쓰던 문구") }
        }
    }
}

private extension NSView {
    /// 화면에 놓인 순서대로 이름, 그룹, 내용.
    var textInputs: [NSView] {
        if (self as? NSTextField)?.isEditable == true || (self as? NSTextView)?.isEditable == true { return [self] }
        return subviews.flatMap(\.textInputs).sorted {
            let a = $0.convert($0.bounds, to: nil), b = $1.convert($1.bounds, to: nil)
            return a.midY == b.midY ? a.minX < b.minX : a.midY > b.midY
        }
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
