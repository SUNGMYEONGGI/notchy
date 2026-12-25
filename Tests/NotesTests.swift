import AppKit
import SwiftUI
import Testing
@testable import MyNotch

final class NotesTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let clock = TestClock()
    let notices = NoticeCenter()
    var file: URL { directory.appending(path: "notes.json") }

    isolated deinit { try? FileManager.default.removeItem(at: directory) }

    func launch(saveDelay: Duration = .seconds(60), undoTime: Duration = .seconds(60)) -> NotesModule {
        let clock = clock
        // 부를 때마다 1초씩 흘러 고친 순서가 항상 구분된다.
        let module = NotesModule(
            notices: notices, directory: directory, now: { clock.now += 1; return clock.now },
            saveDelay: saveDelay, undoTime: undoTime)
        module.start()
        return module
    }

    @discardableResult
    func write(_ text: String, in module: NotesModule) -> Note.ID {
        module.create()
        module.edit(module.selection!, text: text)
        return module.selection!
    }

    var savedTexts: [String]? { JSONStore<[Note]>("notes", directory: directory).load()?.map(\.text) }

    @Test func notesSurviveRestartNewestFirst() {
        let module = launch()
        let first = write("하나", in: module)
        write("둘", in: module)
        module.edit(first, text: "하나 고침")
        module.stop()
        #expect(launch().notes.map(\.text) == ["하나 고침", "둘"])
    }

    @Test func listKeepsItsOrderWhileTyping() {
        let module = launch()
        let first = write("하나", in: module)
        let second = write("둘", in: module)
        module.select(first)
        module.edit(first, text: "하나 더")
        #expect(module.notes.map(\.id) == [second, first])
        module.select(second)
        #expect(module.notes.map(\.id) == [first, second])
        // 고르기만 해서는 순서가 바뀌지 않는다.
        module.select(first)
        #expect(module.notes.map(\.id) == [first, second])
    }

    @Test func emptyNotesAreNotKept() {
        let module = launch()
        let first = write("하나", in: module)
        module.create()
        module.create()
        #expect(module.notes.count == 2)
        module.edit(module.selection!, text: " \n")
        module.select(first)
        #expect(module.notes.map(\.text) == ["하나"])
        module.edit(first, text: "")
        module.close()
        #expect(module.notes.isEmpty)
        #expect(module.selection == nil)
        #expect(savedTexts == [])
    }

    @Test func searchKeepsAMatchWhileItIsEdited() {
        let module = launch()
        let milk = write("장보기\n우유 Milk", in: module)
        write("회의", in: module)
        module.query = " milk "
        #expect(module.visibleNotes.map(\.id) == [milk])
        module.edit(milk, text: "장보기")
        #expect(module.visibleNotes.map(\.id) == [milk])
        module.query = "없음"
        #expect(module.visibleNotes.isEmpty)
        module.create()
        #expect(module.query.isEmpty)
        #expect(module.visibleNotes.count == 3)
    }

    @Test func deleteIsSavedAndCanBeUndone() {
        let module = launch()
        let first = write("하나", in: module)
        let second = write("둘", in: module)
        module.delete(second)
        module.delete(first)
        #expect(savedTexts == [])
        module.undoDelete()
        #expect(module.notes.map(\.text) == ["둘", "하나"])
        #expect(module.selection == first)
        #expect(module.deleted.isEmpty)
        #expect(savedTexts == ["둘", "하나"])
    }

    @Test func undoExpires() async throws {
        let module = launch(undoTime: .milliseconds(50))
        module.delete(write("하나", in: module))
        #expect(module.deleted.count == 1)
        try await waitUntil { module.deleted.isEmpty }
        module.undoDelete()
        #expect(module.notes.isEmpty)
    }

    @Test func typingIsSavedAfterAShortDelayNotPerKeystroke() async throws {
        let module = launch(saveDelay: .milliseconds(100))
        let id = write("ㄱ", in: module)
        module.edit(id, text: "가")
        #expect(savedTexts == nil)
        try await waitUntil { savedTexts == ["가"] }
    }

    @Test func stopSavesAtOnce() {
        let module = launch()
        write("하나", in: module)
        #expect(savedTexts == nil)
        module.stop()
        #expect(savedTexts == ["하나"])
    }

    @Test func failedSaveKeepsTheTextAndCanBeRetried() throws {
        // 폴더 자리를 파일이 막고 있어 저장할 수 없다.
        try Data().write(to: URL(filePath: directory.path(percentEncoded: false).trimmingSuffix("/")))
        let module = launch()
        write("하나", in: module)
        module.stop()
        #expect(module.problem == .saveFailed)
        #expect(notices.current?.priority == .alert)
        module.start()
        #expect(module.notes.map(\.text) == ["하나"])

        try FileManager.default.removeItem(at: directory)
        module.dismissProblem()
        #expect(module.problem == nil)
        #expect(savedTexts == ["하나"])
    }

    @Test func unreadableFileIsNeverOverwritten() throws {
        let old = launch()
        write("예전", in: old)
        old.stop()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)

        let module = launch()
        #expect(module.problem == .unreadable)
        write("새 글", in: module)
        module.flush()
        #expect(module.problem == .unreadable)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(savedTexts == ["예전"])
        module.dismissProblem()
        #expect(module.problem == nil)
        #expect(savedTexts == ["새 글", "예전"])
    }

    @Test func warningEndsWhenTheUnreadableFileIsMovedAway() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let module = launch()
        write("새 글", in: module)
        #expect(module.problem == .unreadable)
        try FileManager.default.removeItem(at: file)
        module.dismissProblem()
        #expect(module.problem == nil)
        #expect(savedTexts == ["새 글"])
    }

    @Test func pinnedNotesStayOnTopAndOldFilesStillLoad() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(#"[{"id":"\#(UUID())","text":"예전","editedAt":-978307200}]"#.utf8).write(to: file)
        let module = launch()
        #expect(module.problem == nil)
        let old = try #require(module.notes.first)
        write("새 글", in: module)
        module.togglePin(old.id)
        #expect(module.notes.map(\.text) == ["예전", "새 글"])
        #expect(launch().notes.map(\.pinned) == [true, false])
        module.togglePin(old.id)
        #expect(module.notes.map(\.text) == ["새 글", "예전"])
    }

    /// 삭제 취소는 몇 초 뒤 사라지므로 저장 오류가 있어도 가려지면 안 된다. 취소할 수 있는 동안과 그 뒤의 화면이 달라야 한다.
    @Test func undoStaysVisibleNextToAnError() async throws {
        let module = launch(undoTime: .milliseconds(300))
        write("하나", in: module)
        let other = write("둘", in: module)
        module.flush()
        try FileManager.default.removeItem(at: directory)
        try Data().write(to: URL(filePath: directory.path(percentEncoded: false).trimmingSuffix("/")))
        module.delete(other)

        func image() throws -> Data? {
            let view = NSHostingView(rootView: module.expandedView.frame(width: 584, height: 212).background(.black))
            view.frame = CGRect(x: 0, y: 0, width: 584, height: 212)
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return bitmap.tiffRepresentation
        }
        let before = try image()
        #expect(try image() == before)
        #expect(module.deleted.count == 1)
        try await waitUntil { module.deleted.isEmpty }
        #expect(module.problem == .saveFailed)
        #expect(try image() != before)
    }

    @Test func oneNoteCanBeExported() async throws {
        let module = launch()
        write("하나", in: module)
        write("둘", in: module)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "out.txt")
        await module.exportFromNotch(try #require(module.notes.last), to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == "하나")
        #expect(notices.current?.priority == .status)
        await module.exportFromNotch(try #require(module.notes.last), to: directory.appending(path: "없는 폴더/out.txt"))
        #expect(notices.current?.priority == .alert)
    }

    @Test func corruptFileIsReported() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("깨짐".utf8).write(to: file)
        let module = launch()
        #expect(module.problem == .corrupt)
        write("새 글", in: module)
        module.flush()
        #expect(module.problem == .corrupt)
        module.dismissProblem()
        #expect(module.problem == nil)
        #expect(savedTexts == ["새 글"])
    }

    @Test func exportWritesEveryNote() async throws {
        let module = launch()
        write("하나", in: module)
        write("둘\n셋", in: module)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "out.txt")
        try await module.export(to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("하나") && text.contains("둘\n셋"))
        await #expect(throws: (any Error).self) { try await module.export(to: directory.appending(path: "없는 폴더/out.txt")) }
    }

    /// 한글 조합 중에 저장과 목록 갱신이 일어나도 조합이 끊기지 않고, 조합 중인 글자도 저장된다.
    @Test func savingDoesNotBreakHangulComposition() async throws {
        let module = launch(saveDelay: .milliseconds(20))
        let other = write("다른 메모", in: module)
        write("메모 ", in: module)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: NotchLayout.moduleContentSize),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: module.expandedView)
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        try await waitUntil { window.contentView?.firstTextView != nil }
        let editor = try #require(window.contentView?.firstTextView)
        window.makeFirstResponder(editor)
        let none = NSRange(location: NSNotFound, length: 0)
        editor.setSelectedRange(NSRange(location: 3, length: 0))

        for composing in ["ㅎ", "하", "한"] {
            editor.setMarkedText(composing, selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
            try await waitUntil { savedTexts?.contains("메모 \(composing)") == true }
            module.query = module.query.isEmpty ? "메모" : ""
            try await Task.sleep(for: .milliseconds(50))
            #expect(editor.hasMarkedText())
            #expect(editor.string == "메모 \(composing)")
        }
        editor.insertText("한", replacementRange: none)
        editor.insertText("글", replacementRange: none)
        module.select(other)
        #expect(module.notes.map(\.text) == ["메모 한글", "다른 메모"])
    }
}

private extension NSView {
    var firstTextView: NSTextView? {
        if let view = self as? NSTextView, view.isEditable { return view }
        return subviews.lazy.compactMap(\.firstTextView).first
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : self }
}
