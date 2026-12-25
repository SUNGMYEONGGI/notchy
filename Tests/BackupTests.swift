import Foundation
import Testing
@testable import MyNotch

final class BackupTests {
    let files = FileManager.default
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    var data: URL { root.appending(path: "support/MyNotch", directoryHint: .isDirectory) }
    var backup: Backup { Backup(data: data) }

    init() throws {
        try files.createDirectory(at: data, withIntermediateDirectories: true)
        try write("old", "notes.json")
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    private func write(_ text: String, _ name: String) throws { try Data(text.utf8).write(to: data.appending(path: name)) }
    private func read(_ name: String) -> String? { try? String(contentsOf: data.appending(path: name), encoding: .utf8) }

    @Test func roundTripKeepsTheReplacedData() throws {
        let folder = try backup.export(to: root, settings: ["accent": "blue", "NSWindow Frame": "x"])
        #expect(try files.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)
        try write("new", "notes.json")
        try write("extra", "tasks.json")

        try backup.stage(folder)
        #expect(read("notes.json") == "new")
        let settings = try #require(try backup.applyStaged())
        #expect(settings as? [String: String] == ["accent": "blue"])
        #expect(read("notes.json") == "old" && read("tasks.json") == nil && !backup.isStaged)
        // 되돌리기 전 데이터와 백업 원본은 남아 있다.
        let kept = try #require(try files.contentsOfDirectory(atPath: data.deletingLastPathComponent().path).first { $0.contains("복원 전") })
        #expect(try String(contentsOf: data.deletingLastPathComponent().appending(path: "\(kept)/notes.json"), encoding: .utf8) == "new")
        #expect(files.fileExists(atPath: folder.appending(path: "Data/notes.json").path))
        #expect(try backup.applyStaged() == nil)
    }

    @Test func rejectsOtherFoldersAndNeverOverwrites() throws {
        #expect(throws: Backup.Failure.notABackup) { try backup.stage(data) }
        #expect(!backup.isStaged)
        let now = Date()
        _ = try backup.export(to: root, settings: [:], now: now)
        #expect(throws: Backup.Failure.alreadyExists) { try backup.export(to: root, settings: [:], now: now) }
        #expect(read("notes.json") == "old")
    }

    @Test func aBrokenStageLeavesTheDataInPlace() throws {
        try backup.stage(backup.export(to: root, settings: [:]))
        try files.removeItem(at: root.appending(path: "support/MyNotch.restore/Data"))
        #expect(throws: (any Error).self) { try backup.applyStaged() }
        #expect(read("notes.json") == "old")
    }
}
