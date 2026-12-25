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
}
