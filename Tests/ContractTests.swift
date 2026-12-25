import Foundation
import Testing
@testable import MyNotch

final class TestClock { var now = Date(timeIntervalSince1970: 0) }

struct NoticeCenterTests {
    let clock = TestClock()
    let center: NoticeCenter

    init() {
        let clock = clock
        center = NoticeCenter(now: { clock.now })
    }

    @Test func higherPriorityWinsThenOlderReturnsUntilItExpires() {
        center.post(Notice(id: "timer", symbol: "", text: "끝", priority: .alert, duration: 5))
        center.post(Notice(id: "power", symbol: "", text: "충전", duration: 10))
        #expect(center.current?.id == "timer")
        clock.now += 5
        center.update()
        #expect(center.current?.id == "power")
        clock.now += 5
        center.update()
        #expect(center.current == nil)
    }

    @Test func sameIDReplacesAndLatestWins() {
        center.post(Notice(id: "a", symbol: "", text: "1"))
        center.post(Notice(id: "b", symbol: "", text: "2"))
        #expect(center.current?.id == "b")
        center.post(Notice(id: "a", symbol: "", text: "3"))
        #expect(center.current?.text == "3")
        center.cancel(id: "a")
        #expect(center.current?.id == "b")
    }

    @Test func expiresByItself() async throws {
        let center = NoticeCenter()
        center.post(Notice(id: "a", symbol: "", text: "", duration: 0.05))
        try await waitUntil { center.current == nil }
    }

    @Test func expiresEvenWhenTheClockGoesBack() async throws {
        center.post(Notice(id: "a", symbol: "", text: "", duration: 0.05))
        clock.now -= 3600
        try await waitUntil { center.current == nil }
    }
}

struct JSONStoreTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    @Test func roundTripIsPrivate() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONStore<[String]>("notes", directory: directory)
        #expect(store.load() == nil)
        try store.save(["메모"])
        #expect(store.load() == ["메모"])
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func unreadableFileIsKept() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONStore<[String]>("notes", directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("깨진 파일".utf8).write(to: store.url)
        #expect(store.load() == nil)
        try store.save([])
        let kept = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.contains("corrupt") }
        #expect(try Data(contentsOf: #require(kept)) == Data("깨진 파일".utf8))
    }

    @Test func filesCorruptedInTheSameSecondAreAllKept() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONStore<[String]>("notes", directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for index in 1...3 {
            try Data("깨진 파일 \(index)".utf8).write(to: store.url)
            #expect(store.load() == nil)
            try store.save([])
        }
        let kept = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.wholeMatch(of: /notes\.corrupt-\d+\.json/) != nil }
            .map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(Set(kept) == ["깨진 파일 1", "깨진 파일 2", "깨진 파일 3"])
    }

    /// 파일을 열 수 없거나, 깨졌는데 옮길 수 없거나, 폴더를 볼 수 없는 경우.
    @Test(arguments: [("notes.json", 0, #"["예전"]"#), ("", 0o500, "깨짐"), ("", 0, #"["예전"]"#)])
    func fileThatCannotBeOpenedIsNeverOverwritten(locked: String, mode: Int, text: String) throws {
        let files = FileManager.default
        let target = directory.appending(path: locked).path
        defer {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target)
            try? files.removeItem(at: directory)
        }
        let store = JSONStore<[String]>("notes", directory: directory)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: store.url)
        try files.setAttributes([.posixPermissions: mode], ofItemAtPath: target)
        #expect(store.load() == nil)
        #expect(throws: (any Error).self) { try store.save(["새것"]) }
        // 한 번도 읽지 않고 저장부터 하는 경우.
        let unloaded = JSONStore<[String]>("notes", directory: directory)
        #expect(throws: (any Error).self) { try unloaded.save(["새것"]) }

        // 다시 열 수 있게 되어도, 새로 읽어 합칠 기회를 주기 전에는 덮어쓰지 않는다.
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target)
        #expect(throws: (any Error).self) { try store.save(["새것"]) }
        #expect(try String(contentsOf: store.url, encoding: .utf8) == text)
        let old = store.load() ?? []
        #expect(old == (text == "깨짐" ? [] : ["예전"]))
        try store.save(old + ["새것"])
        #expect(store.load() == old + ["새것"])
    }

    @Test func savingWorksAfterTheUnreadableFileIsRemoved() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONStore<[String]>("notes", directory: directory)
        try FileManager.default.createDirectory(at: store.url, withIntermediateDirectories: true)
        #expect(store.load() == nil)
        #expect(throws: (any Error).self) { try store.save(["새것"]) }
        try FileManager.default.removeItem(at: store.url)
        try store.save(["새것"])
        #expect(store.load() == ["새것"])
    }
}
