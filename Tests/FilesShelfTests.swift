import AppKit
import Testing
@testable import MyNotch

/// 테스트가 끝나면 지워지는 폴더.
final class TemporaryFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: "MyNotchTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    isolated deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ name: String, _ contents: String = "내용") throws -> URL {
        let file = url.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: file)
        return file
    }

    var names: [String] { (try? FileManager.default.contentsOfDirectory(atPath: url.path).sorted()) ?? [] }
}

struct FilesShelfTests {
    let folder: TemporaryFolder
    let data: TemporaryFolder
    let shelf: ShelfModule

    init() throws {
        folder = try TemporaryFolder()
        data = try TemporaryFolder()
        shelf = ShelfModule(directory: data.url, open: { _ in }, reveal: { _ in })
        shelf.start()
    }

    private func add(_ urls: [URL], to shelf: ShelfModule? = nil) async throws {
        let shelf = shelf ?? self.shelf
        let count = shelf.items.count
        shelf.receive(urls)
        try await waitUntil { shelf.items.count > count }
    }

    /// 새로 실행한 앱처럼 저장된 목록만으로 시작한다.
    private func relaunched() -> ShelfModule {
        let shelf = ShelfModule(directory: data.url, open: { _ in }, reveal: { _ in })
        shelf.start()
        return shelf
    }

    @Test func dropKeepsOriginalsAndSurvivesRestartRenameAndMove() async throws {
        let a = try folder.file("가.txt", "가"), b = try folder.file("b.txt", "b"), sub = try folder.file("폴더/안.txt")
        try await add([a, b, sub.deletingLastPathComponent()])
        #expect(shelf.items.map(\.name) == ["가.txt", "b.txt", "폴더"])
        #expect(folder.names == ["b.txt", "가.txt", "폴더"].sorted())
        #expect(try Data(contentsOf: a) == Data("가".utf8))
        #expect(data.names == ["shelf.json"])

        try FileManager.default.moveItem(at: a, to: folder.url.appending(path: "이름 바꿈.txt"))
        try FileManager.default.moveItem(at: b, to: folder.url.appending(path: "폴더/b.txt"))
        let next = relaunched()
        #expect(next.items.count == 3)
        next.didOpen()
        try await waitUntil { next.items.map(\.name) == ["이름 바꿈.txt", "b.txt", "폴더"] }
        #expect(next.items[1].folder.hasSuffix("폴더"))
        #expect(next.items.allSatisfy { !$0.isMissing })
    }

    @Test func sameFileIsKeptOnceEvenAfterRename() async throws {
        let a = try folder.file("a.txt")
        try await add([a, a])
        #expect(shelf.items.count == 1)
        let renamed = folder.url.appending(path: "b.txt")
        try FileManager.default.moveItem(at: a, to: renamed)
        shelf.receive([renamed, try folder.file("c.txt")])
        // 새 항목이 먼저 보인 뒤에 예전 항목이 같은 파일임을 알게 되면 하나로 합친다.
        try await waitUntil { shelf.items.map(\.name) == ["b.txt", "c.txt"] }
        #expect(try #require(shelf.message).contains("1개는 이미"))
        #expect(relaunched().items.map(\.name) == ["b.txt", "c.txt"])
        shelf.receive([renamed])
        try await waitUntil { shelf.message == "1개는 이미 있음" }
    }

    /// 응답하지 않는 네트워크 파일처럼 확인이 끝나지 않는 항목이 있는 보관함.
    @Test func newFilesAppearWhileOldOnesAreStillChecked() async throws {
        let old = try folder.file("old.txt"), stuck = DispatchSemaphore(value: 0)
        try await add([old])
        let shelf = ShelfModule(directory: data.url, open: { _ in }, reveal: { _ in }, recheck: { item in
            stuck.wait()
            return item.refreshed()
        })
        shelf.start()
        defer { for _ in 0..<10 { stuck.signal() } }
        shelf.didOpen()
        try await add([try folder.file("new.txt")], to: shelf)
        #expect(shelf.items.map(\.name) == ["old.txt", "new.txt"])
        #expect(shelf.selectedItems.map(\.name) == ["new.txt"])
        #expect(shelf.message == "1개 추가")
    }

    @Test func missingFileStaysUntilRemovedAndComesBack() async throws {
        let a = try folder.file("a.txt"), b = try folder.file("b.txt")
        try await add([a, b])
        let trash = folder.url.appending(path: ".Trash/a.txt")
        try FileManager.default.createDirectory(at: trash.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: a, to: trash)
        try FileManager.default.removeItem(at: b)
        shelf.didOpen()
        try await waitUntil { shelf.items.allSatisfy(\.isMissing) }
        #expect(shelf.items.map(\.name) == ["a.txt", "b.txt"])
        #expect(shelf.selectedURLs.isEmpty)
        #expect(shelf.dragURLs(from: shelf.items[0].id).isEmpty)

        try FileManager.default.moveItem(at: trash, to: a)
        shelf.didOpen()
        try await waitUntil { !shelf.items[0].isMissing }
        shelf.click(shelf.items[1].id)
        shelf.removeSelection()
        #expect(shelf.items.map(\.name) == ["a.txt"])
        #expect(relaunched().items.map(\.name) == ["a.txt"])
    }

    @Test func clearTouchesOnlyTheList() async throws {
        let a = try folder.file("a.txt")
        try await add([a])
        shelf.clear()
        #expect(shelf.items.isEmpty && relaunched().items.isEmpty)
        #expect(folder.names == ["a.txt"])
    }

    @Test func rejectedDropsAreReported() async throws {
        shelf.receive([folder.url.appending(path: "없음.txt"), URL(string: "https://example.com")!])
        try await waitUntil { shelf.message != nil }
        #expect(shelf.message == "2개는 찾거나 읽을 수 없어 추가하지 못함")
        #expect(shelf.items.isEmpty)
    }

    @Test func largeDropIsLimitedAndReported() async throws {
        let urls = try (0..<ShelfModule.maxItems + 30).map { try folder.file("\($0).txt") }
        let start = ContinuousClock.now
        shelf.receive(urls)
        // 북마크를 만드는 동안 메인 스레드를 막지 않는다.
        #expect(ContinuousClock.now - start < .milliseconds(50))
        try await waitUntil { !shelf.items.isEmpty }
        #expect(shelf.items.count == ShelfModule.maxItems)
        #expect(shelf.items.last?.name == "\(ShelfModule.maxItems - 1).txt")
        #expect(try #require(shelf.message).contains("30개는 최대 200개를 넘어"))
        #expect(folder.names.count == urls.count)
    }

    @Test func removingWhileRefreshingIsNotUndone() async throws {
        try await add([try folder.file("a.txt"), try folder.file("b.txt")])
        shelf.click(shelf.items[0].id)
        shelf.didOpen()
        shelf.removeSelection()
        try await add([try folder.file("c.txt")])
        #expect(shelf.items.map(\.name) == ["b.txt", "c.txt"])
    }

    @Test func damagedOrUnwritableListIsReported() async throws {
        let a = try folder.file("a.txt")
        try data.file("shelf.json", "깨짐")
        let next = relaunched()
        #expect(try #require(next.message).contains("읽지 못했습니다"))
        #expect(data.names.contains { $0.contains("corrupt") })

        // 폴더가 있어야 할 자리에 파일이 있어 저장할 수 없다.
        let blocked = ShelfModule(directory: a, open: { _ in }, reveal: { _ in })
        try await add([a], to: blocked)
        #expect(try #require(blocked.message).contains("저장하지 못했습니다"))
        #expect(try Data(contentsOf: a) == Data("내용".utf8))
    }

    @Test func unreadableListIsNeverOverwritten() async throws {
        let a = try folder.file("a.txt"), b = try folder.file("b.txt")
        try await add([a])
        let list = data.url.appending(path: "shelf.json"), saved = try Data(contentsOf: list)
        for locked in [list, data.url] {
            let mode = try #require(FileManager.default.attributesOfItem(atPath: locked.path)[.posixPermissions])
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: locked.path) }
            let next = relaunched()
            #expect(next.isUnreadable)
            next.receive([b])
            #expect(next.message == "저장된 목록을 읽을 수 없어 1개를 추가하지 않았습니다")
            // 읽을 수 있게 되면 앱을 다시 켜지 않아도 이전 목록에 이어서 추가한다.
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: locked.path)
            #expect(data.names == ["shelf.json"])
            #expect(try Data(contentsOf: list) == saved)
            next.didOpen()
            #expect(!next.isUnreadable && next.message == nil)
            #expect(next.items.map(\.name) == ["a.txt"])
        }
        let next = relaunched()
        try await add([b], to: next)
        #expect(relaunched().items.map(\.name) == ["a.txt", "b.txt"])
    }

    @Test func openFailureIsReported() async throws {
        let shelf = ShelfModule(directory: data.url, open: { _ in throw CocoaError(.fileNoSuchFile) }, reveal: { _ in })
        try await add([try folder.file("a.txt")], to: shelf)
        shelf.open(shelf.selectedURLs)
        try await waitUntil { shelf.message == "열지 못했습니다: a.txt" }
    }

    @Test func copyPassesTheSelectedFiles() async throws {
        var copied: [URL] = [], works = true
        let shelf = ShelfModule(directory: data.url, open: { _ in }, reveal: { _ in }, copy: { copied = $0; return works })
        try await add([try folder.file("a.txt"), try folder.file("b.txt")], to: shelf)
        shelf.click(shelf.items[1].id)
        shelf.copy(shelf.selectedURLs)
        #expect(copied.map(\.lastPathComponent) == ["b.txt"] && shelf.message == "1개를 복사했습니다")
        works = false
        shelf.copy(shelf.selectedURLs)
        #expect(shelf.message == "복사하지 못했습니다")
    }

    @Test func selectionDragAndOrder() async throws {
        try await add(["a", "b", "c", "d"].map { try folder.file($0) })
        let ids = shelf.items.map(\.id)
        shelf.click(ids[1])
        shelf.click(ids[3], modifiers: .shift)
        #expect(shelf.selectedItems.map(\.name) == ["b", "c", "d"])
        shelf.click(ids[2], modifiers: .command)
        #expect(shelf.dragURLs(from: ids[1]).map(\.lastPathComponent) == ["b", "d"])
        #expect(shelf.dragURLs(from: ids[0]).map(\.lastPathComponent) == ["a"])
        shelf.moveSelectionUp()
        #expect(shelf.items.map(\.name) == ["b", "a", "d", "c"])
        #expect(relaunched().items.map(\.name) == ["b", "a", "d", "c"])
    }

    @Test func dragOffersRealFileURLAndNeverMoves() async throws {
        try await add([try folder.file("한글 이름.txt")])
        let url = try #require(shelf.dragURLs(from: shelf.items[0].id).first)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.writeObjects([url as NSURL])
        let read = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(read?.first?.resolvingSymlinksInPath() == folder.url.appending(path: "한글 이름.txt").resolvingSymlinksInPath())
        for context in [NSDraggingContext.outsideApplication, .withinApplication] {
            #expect(ShelfDragSource.shared.draggingSession(NSDraggingSession(), sourceOperationMaskFor: context) == .copy)
        }
    }
}
