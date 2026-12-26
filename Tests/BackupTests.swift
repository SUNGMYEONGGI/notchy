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

    @Test func rejectsSymlinksInBackupAndStagedTree() throws {
        let outside = root.appending(path: "outside.txt")
        try Data("secret".utf8).write(to: outside)

        let withDataLink = try backup.export(to: root, settings: [:], now: Date(timeIntervalSince1970: 1000))
        try files.createSymbolicLink(at: withDataLink.appending(path: "Data/escape"), withDestinationURL: outside)
        #expect(throws: Backup.Failure.notABackup) { try backup.stage(withDataLink) }
        #expect(!backup.isStaged)

        let withDirSymlink = try backup.export(to: root, settings: [:], now: Date(timeIntervalSince1970: 2000))
        try files.removeItem(at: withDirSymlink.appending(path: "Data"))
        try files.createSymbolicLink(at: withDirSymlink.appending(path: "Data"), withDestinationURL: root)
        #expect(throws: Backup.Failure.notABackup) { try backup.stage(withDirSymlink) }

        let withSettingsLink = try backup.export(to: root, settings: [:], now: Date(timeIntervalSince1970: 3000))
        try files.removeItem(at: withSettingsLink.appending(path: "settings.plist"))
        try files.createSymbolicLink(at: withSettingsLink.appending(path: "settings.plist"), withDestinationURL: outside)
        #expect(throws: Backup.Failure.notABackup) { try backup.stage(withSettingsLink) }

        let valid = try backup.export(to: root, settings: [:], now: Date(timeIntervalSince1970: 4000))
        try backup.stage(valid)
        try files.createSymbolicLink(
            at: root.appending(path: "support/MyNotch.restore/Data/escape"), withDestinationURL: outside)
        #expect(throws: Backup.Failure.notABackup) { try backup.applyStaged() }
        #expect(read("notes.json") == "old")
    }

    @Test func filtersSystemDefaultsAndTightensRestoredPermissions() throws {
        let folder = try backup.export(to: root, settings: ["accent": "blue"])
        let plistURL = folder.appending(path: "settings.plist")
        let tampered: [String: Any] = ["accent": "green", "NSWindow Frame": "0 0 1 1", "com.apple.test": true]
        try PropertyListSerialization.data(fromPropertyList: tampered, format: .xml, options: 0).write(to: plistURL)

        let sub = folder.appending(path: "Data/sub", directoryHint: .isDirectory)
        try files.createDirectory(at: sub, withIntermediateDirectories: true)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: "Data").path)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sub.path)
        let subFile = sub.appending(path: "item.json")
        try Data("{}".utf8).write(to: subFile)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: subFile.path)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: folder.appending(path: "Data/notes.json").path)

        try backup.stage(folder)
        let staged = root.appending(path: "support/MyNotch.restore")
        #expect(try files.attributesOfItem(atPath: staged.path)[.posixPermissions] as? Int == 0o700)

        let settings = try #require(try backup.applyStaged())
        #expect(settings as? [String: String] == ["accent": "green"])
        #expect(try files.attributesOfItem(atPath: data.path)[.posixPermissions] as? Int == 0o700)
        #expect(try files.attributesOfItem(atPath: data.appending(path: "sub").path)[.posixPermissions] as? Int == 0o700)
        #expect(try files.attributesOfItem(atPath: data.appending(path: "notes.json").path)[.posixPermissions] as? Int == 0o600)
        #expect(try files.attributesOfItem(atPath: data.appending(path: "sub/item.json").path)[.posixPermissions] as? Int == 0o600)
    }
}
