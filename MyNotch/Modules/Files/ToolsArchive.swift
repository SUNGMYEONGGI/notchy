import Foundation
import zlib

/// ZIP 압축과 풀기. 압축 자체는 `ditto`에 맡기고, 풀기 전에 압축 파일을 직접 읽어 믿을 수 있는지 확인한다.
/// `ditto`는 체크섬과 적힌 크기를 확인하지 않고, 바깥을 가리키는 심볼릭 링크도 그대로 만든다.
nonisolated enum ArchiveTools {
    /// 압축을 풀 때 받아들이는 전체 크기와 항목 수.
    struct Limits {
        var bytes: UInt64 = 20_000_000_000
        var entries = 200_000
    }

    private static let ditto = "/usr/bin/ditto"

    // MARK: 압축

    /// 원본은 읽기만 한다. 여러 개이면 `folder` 안에 모은 복사본을 압축한다. APFS에서는 복사본이 공간을 차지하지 않는다.
    static func zip(_ urls: [URL], in folder: URL) async throws -> ToolOutput {
        for url in urls where !FileManager.default.isReadableFile(atPath: url.path) {
            throw ToolError(L10n.tr("파일이 없거나 읽을 권한이 없습니다: %@", url.lastPathComponent))
        }
        var source = urls[0], options = ["-c", "-k", "--sequesterRsrc"]
        if urls.count > 1 {
            source = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
            for url in urls {
                let copy = source.appending(path: UUID().uuidString)
                try await run(["--clone", url.path, copy.path], failure: L10n.tr("압축하지 못했습니다", en: "Couldn’t compress"))
                // 잠긴 파일은 이름을 바꿀 수 없다.
                lchflags(copy.path, 0)
                // 다른 폴더에서 온 같은 이름은 번호를 붙여 구분한다.
                _ = try ToolOutput(temporary: copy, original: url, suffix: "", ext: url.pathExtension).place(in: source)
            }
        } else if isFolder(source) {
            options.append("--keepParent")
        }
        let file = folder.appending(path: UUID().uuidString)
        try await run(options + [source.path, file.path], failure: L10n.tr("압축하지 못했습니다", en: "Couldn’t compress"))
        // 표시를 못 해도 압축 파일은 온전하다.
        try? markNamesAsUTF8(file)
        // Finder처럼 원래 확장자까지 이름에 남긴다. `v1.2` 같은 폴더 이름도 잘리지 않는다.
        return ToolOutput(
            temporary: file, original: urls[0].appendingPathExtension("zip"),
            suffix: urls.count > 1 ? L10n.tr(" 외 %lld개", urls.count - 1) : "", ext: "zip")
    }

    private static func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }

    /// `ditto`는 이름을 UTF-8로 쓰면서 그렇다고 적지 않아, Windows에서 한글 이름이 깨진다.
    private static func markNamesAsUTF8(_ file: URL) throws {
        let (entries, _) = try entries(of: ByteReader(file), limit: .max)
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        for entry in entries where !entry.name.allSatisfy({ $0 < 0x80 }) {
            try Task.checkCancellation()
            let flags = entry.flags | 0x800
            for offset in [entry.record + 8, entry.offset + 6] {
                try handle.seek(toOffset: offset)
                try handle.write(contentsOf: [UInt8(flags & 0xFF), UInt8(flags >> 8)])
            }
        }
    }

    // MARK: 풀기

    /// 항상 새 폴더에 푼다. 확인을 통과하지 못하면 아무것도 풀지 않는다.
    static func unzip(_ url: URL, in folder: URL, limits: Limits = Limits()) async throws -> ToolOutput {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw ToolError(L10n.tr("파일이 없거나 읽을 권한이 없습니다: %@", url.lastPathComponent))
        }
        let total: UInt64
        do {
            total = try verify(ByteReader(url), limits: limits)
        } catch let problem as Problem {
            throw ToolError(problem.message(url.lastPathComponent))
        }
        let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let free, free > 0, total > UInt64(free) { throw POSIXError(.ENOSPC) }

        let output = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        try await run(["-x", "-k", url.path, output.path], failure: L10n.tr("압축을 풀지 못했습니다", en: "Couldn’t unzip"))
        guard try isContained(output) else { throw ToolError(Problem.unsafe.message(url.lastPathComponent)) }
        return ToolOutput(temporary: output, original: url, suffix: "", ext: "")
    }

    /// 풀지 않는 이유.
    enum Problem: Error {
        case damaged, empty, unsafe, encrypted, tooLarge, tooMany, conflict

        func message(_ name: String) -> String {
            switch self {
            case .damaged: L10n.tr("손상됐거나 지원하지 않는 ZIP입니다: %@", en: "Damaged or unsupported ZIP: %@", name)
            case .empty: L10n.tr("비어 있는 ZIP입니다: %@", en: "This ZIP is empty: %@", name)
            case .unsafe: L10n.tr("폴더 바깥에 파일을 만들려는 ZIP이라 풀지 않았습니다: %@", en: "Not unzipped because it tries to reach outside its folder: %@", name)
            case .encrypted: L10n.tr("암호가 걸린 ZIP은 풀 수 없습니다: %@", en: "Password-protected ZIPs aren’t supported: %@", name)
            case .tooLarge: L10n.tr("풀면 너무 커지는 ZIP입니다: %@", en: "This ZIP is too large when unzipped: %@", name)
            case .tooMany: L10n.tr("항목이 너무 많은 ZIP입니다: %@", en: "This ZIP has too many items: %@", name)
            case .conflict: L10n.tr("대소문자만 다르거나 같은 이름이 겹쳐 있는 ZIP입니다: %@", en: "Items in this ZIP have conflicting names: %@", name)
            }
        }
    }

    /// 목차(central directory)에 적힌 항목 하나.
    private struct Entry {
        let name: [UInt8]
        let flags, method, crc: UInt64
        var size, compressed, offset: UInt64
        let mode: mode_t
        /// 목차에서 이 항목이 적힌 위치.
        let record: UInt64

        var isLink: Bool { mode & S_IFMT == S_IFLNK }
        var isFolder: Bool { name.last == UInt8(ascii: "/") || mode & S_IFMT == S_IFDIR }
        /// 옛 Windows에서 만든 이름은 UTF-8이 아니다. 비교만 하므로 바이트마다 한 글자로 읽어도 된다.
        var components: [String] {
            let text = String(validating: name, as: UTF8.self) ?? String(String.UnicodeScalarView(name.map { Unicode.Scalar($0) }))
            return ArchiveTools.components(text)
        }
    }

    private static func components(_ path: String) -> [String] { path.split(separator: "/").map(String.init).filter { $0 != "." } }

    /// 대소문자와 자모 분리만 다른 이름은 같은 파일이 된다. 자모 분리는 `String` 비교가 알아서 같게 본다.
    private static func key(_ components: some Sequence<String>) -> String { components.joined(separator: "/").lowercased() }

    /// 목차의 항목과 목차가 시작하는 위치.
    private static func entries(of file: ByteReader, limit: Int) throws -> ([Entry], start: UInt64) {
        // 끝에는 22바이트짜리 기록과 최대 65535바이트의 설명이 있다.
        let tailStart = file.size - min(file.size, 22 + 65_535)
        guard let tail = try file.bytes(at: tailStart, count: Int(file.size - tailStart)), tail.count >= 22,
              let end = (0...tail.count - 22).last(where: {
                  tail[$0] == 0x50 && tail.number($0, 4) == 0x0605_4B50 && $0 + 22 + Int(tail.number($0 + 20, 2)) <= tail.count
              })
        else { throw Problem.damaged }
        var length = tail.number(end + 12, 4), start = tail.number(end + 16, 4)
        if tail.number(end + 10, 2) == 0xFFFF || length == 0xFFFF_FFFF || start == 0xFFFF_FFFF, end >= 20,
           tail.number(end - 20, 4) == 0x0706_4B50 {
            guard let record = try file.bytes(at: tail.number(end - 12, 8), count: 56), record.number(0, 4) == 0x0606_4B50
            else { throw Problem.damaged }
            (length, start) = (record.number(40, 8), record.number(48, 8))
        }
        guard length <= 1_000_000_000 else { throw Problem.tooMany }
        guard let list = try file.bytes(at: start, count: Int(length)) else { throw Problem.damaged }

        var entries: [Entry] = [], position = 0
        while position < list.count {
            try Task.checkCancellation()
            guard entries.count < limit else { throw Problem.tooMany }
            guard position + 46 <= list.count, list.number(position, 4) == 0x0201_4B50 else { throw Problem.damaged }
            let name = position + 46, extra = name + Int(list.number(position + 28, 2))
            let comment = extra + Int(list.number(position + 30, 2)), next = comment + Int(list.number(position + 32, 2))
            guard next <= list.count else { throw Problem.damaged }
            let sizes = try sizes(
                [list.number(position + 24, 4), list.number(position + 20, 4), list.number(position + 42, 4)], extra: Array(list[extra..<comment]))
            entries.append(Entry(
                name: Array(list[name..<extra]), flags: list.number(position + 8, 2), method: list.number(position + 10, 2),
                crc: list.number(position + 16, 4), size: sizes[0], compressed: sizes[1], offset: sizes[2],
                mode: mode_t(list.number(position + 40, 2)), record: start + UInt64(position)))
            position = next
        }
        return (entries, start)
    }

    /// 4바이트에 담지 못한 크기와 위치는 ZIP64 추가 정보에서 차례로 읽는다.
    private static func sizes(_ values: [UInt64], extra: [UInt8]) throws -> [UInt64] {
        guard values.contains(0xFFFF_FFFF) else { return values }
        var position = 0
        while position + 4 <= extra.count {
            let end = position + 4 + Int(extra.number(position + 2, 2))
            guard end <= extra.count else { break }
            if extra.number(position, 2) == 1 {
                var field = position + 4
                return try values.map { value in
                    guard value == 0xFFFF_FFFF else { return value }
                    guard field + 8 <= end else { throw Problem.damaged }
                    defer { field += 8 }
                    return extra.number(field, 8)
                }
            }
            position = end
        }
        throw Problem.damaged
    }

    /// 풀어도 되는지 확인하고, 풀었을 때의 전체 크기를 돌려준다.
    /// `ditto`는 목차가 아니라 파일 앞에서부터 차례로 읽는다. 목차에 없는 항목이 숨어 있지 않도록, 목차의 항목이 빈틈없이 이어지는지도 본다.
    static func verify(_ file: ByteReader, limits: Limits) throws -> UInt64 {
        let (entries, start) = try entries(of: file, limit: limits.entries)
        guard !entries.isEmpty else { throw Problem.empty }
        var total: UInt64 = 0
        var isFolder: [String: Bool] = [:]
        for entry in entries {
            try Task.checkCancellation()
            let parts = entry.components
            guard entry.name.first != UInt8(ascii: "/"), !parts.contains("..") else { throw Problem.unsafe }
            // 경로의 한도(1024바이트)를 넘거나 중간에 끝나는 이름, 장치 같은 특수 파일은 만들 수 없다.
            guard !entry.name.isEmpty, entry.name.count < 1024, !entry.name.contains(0),
                  [0, S_IFREG, S_IFDIR, S_IFLNK].contains(entry.mode & S_IFMT) else { throw Problem.damaged }
            guard entry.flags & 1 == 0 else { throw Problem.encrypted }
            guard [0, 8].contains(entry.method), !entry.isLink || entry.size <= 1024 else { throw Problem.damaged }
            let (sum, overflow) = total.addingReportingOverflow(entry.size)
            guard !overflow, sum <= limits.bytes else { throw Problem.tooLarge }
            total = sum
            // 같은 이름이 두 번 나오면 하나가 말없이 사라진다. 폴더는 여러 번 나와도 된다.
            if let earlier = isFolder.updateValue(entry.isFolder, forKey: key(parts)), !(earlier && entry.isFolder) { throw Problem.conflict }
        }
        // 파일이나 링크의 아래에 놓인 항목은 링크를 따라 다른 곳에 쓰일 수 있다.
        var checked: Set<String> = []
        for entry in entries {
            try Task.checkCancellation()
            var parts = entry.components
            while parts.popLast() != nil, !parts.isEmpty, case let parent = key(parts), checked.insert(parent).inserted {
                if isFolder[parent] == false { throw Problem.unsafe }
            }
        }

        var position: UInt64 = 0
        var links: [(place: [String], target: String)] = []
        for entry in entries.sorted(by: { $0.offset < $1.offset }) {
            try Task.checkCancellation()
            guard entry.offset == position, let head = try file.bytes(at: position, count: 30), head.number(0, 4) == 0x0403_4B50,
                  let rest = try file.bytes(at: position + 30, count: Int(head.number(26, 2) + head.number(28, 2))),
                  case let nameLength = Int(head.number(26, 2)), Array(rest[..<nameLength]) == entry.name,
                  head.number(8, 2) == entry.method, (head.number(6, 2) ^ entry.flags) & 0b1001 == 0
            else { throw Problem.damaged }
            let local = try sizes([head.number(22, 4), head.number(18, 4)], extra: Array(rest[nameLength...]))
            // 스트림으로 만든 항목은 크기를 데이터 뒤에 적고 앞에는 0을 적는다.
            let isLater = entry.flags & 8 != 0
            guard Swift.zip(local, [entry.size, entry.compressed]).allSatisfy({ $0 == $1 || isLater && $0 == 0 }) else { throw Problem.damaged }
            position += 30 + UInt64(rest.count)
            guard file.contains(position, count: entry.compressed) else { throw Problem.damaged }

            // 압축하지 않은 데이터는 길이가 앞에 없으면 뒤에 붙는 표식까지로 읽는다. 데이터 안에 표식이 있으면 거기서 끊긴다.
            if entry.method == 0, local[1] != entry.compressed, try containsDescriptor(entry, at: position, in: file) { throw Problem.damaged }
            let content = try check(entry, at: position, in: file)
            if entry.isLink { links.append((entry.components, String(decoding: content, as: UTF8.self))) }
            position += entry.compressed
            if isLater { position += try descriptorLength(of: entry, at: position, in: file) }
        }
        guard position == start else { throw Problem.damaged }
        guard areInside(links) else { throw Problem.unsafe }
        return total
    }

    private static func containsDescriptor(_ entry: Entry, at start: UInt64, in file: ByteReader) throws -> Bool {
        let signature = Data([0x50, 0x4B, 7, 8])
        var done: UInt64 = 0, tail: [UInt8] = []
        while done < entry.compressed {
            try Task.checkCancellation()
            guard let bytes = try file.bytes(at: start + done, count: Int(min(entry.compressed - done, 1 << 18))) else { return true }
            // 표식이 두 덩어리에 걸칠 수 있다.
            if Data(tail + bytes).range(of: signature) != nil { return true }
            tail = Array(bytes.suffix(3))
            done += UInt64(bytes.count)
        }
        return false
    }

    /// 데이터 뒤에 적은 체크섬과 크기의 길이. 표식이 없거나 크기가 8바이트일 수 있다.
    private static func descriptorLength(of entry: Entry, at position: UInt64, in file: ByteReader) throws -> UInt64 {
        for (signature, width) in [(4, 4), (4, 8), (0, 4), (0, 8)] {
            guard let bytes = try file.bytes(at: position, count: signature + 4 + width * 2),
                  signature == 0 || bytes.number(0, 4) == 0x0807_4B50, bytes.number(signature, 4) == entry.crc,
                  bytes.number(signature + 4, width) == entry.compressed, bytes.number(signature + 4 + width, width) == entry.size
            else { continue }
            return UInt64(bytes.count)
        }
        throw Problem.damaged
    }

    /// 내용을 끝까지 풀어 보며 적힌 크기, 체크섬과 같은지 확인한다. 적힌 크기를 넘으면 바로 멈춘다. 링크이면 내용을 돌려준다.
    private static func check(_ entry: Entry, at start: UInt64, in file: ByteReader) throws -> [UInt8] {
        // zlib은 상태의 주소가 바뀌면 거절한다.
        let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        stream.initialize(to: z_stream())
        defer { stream.deallocate() }
        guard inflateInit2_(stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw POSIXError(.ENOMEM) }
        defer { inflateEnd(stream) }

        var output = [UInt8](repeating: 0, count: 1 << 18), content: [UInt8] = []
        var crc: uLong = 0, size: UInt64 = 0, done: UInt64 = 0, isFinished = entry.method == 0
        func receive(_ bytes: UnsafeBufferPointer<UInt8>) throws {
            crc = crc32(crc, bytes.baseAddress, uInt(bytes.count))
            size += UInt64(bytes.count)
            guard size <= entry.size else { throw Problem.damaged }
            if entry.isLink { content += bytes }
        }
        while done < entry.compressed {
            try Task.checkCancellation()
            guard var input = try autoreleasepool(invoking: {
                try file.bytes(at: start + done, count: Int(min(entry.compressed - done, 1 << 18)))
            }) else { throw Problem.damaged }
            done += UInt64(input.count)
            if entry.method == 0 {
                try input.withUnsafeBufferPointer(receive)
                continue
            }
            guard !isFinished else { throw Problem.damaged }
            try input.withUnsafeMutableBufferPointer { input in
                stream.pointee.next_in = input.baseAddress
                stream.pointee.avail_in = uInt(input.count)
                repeat {
                    try output.withUnsafeMutableBufferPointer { output in
                        stream.pointee.next_out = output.baseAddress
                        stream.pointee.avail_out = uInt(output.count)
                        let code = inflate(stream, Z_NO_FLUSH)
                        guard [Z_OK, Z_STREAM_END, Z_BUF_ERROR].contains(code) else { throw Problem.damaged }
                        isFinished = code == Z_STREAM_END
                        try receive(UnsafeBufferPointer(rebasing: output[..<(output.count - Int(stream.pointee.avail_out))]))
                    }
                } while !isFinished && (stream.pointee.avail_in > 0 || stream.pointee.avail_out == 0)
                // 압축 데이터가 끝난 뒤에 남은 바이트가 있으면 `ditto`는 그것을 다음 항목으로 읽는다.
                guard stream.pointee.avail_in == 0 else { throw Problem.damaged }
            }
        }
        guard isFinished, size == entry.size, UInt64(crc) == entry.crc else { throw Problem.damaged }
        return content
    }

    /// 링크가 모두 압축을 푼 폴더 안을 가리키는지. 링크를 거쳐 가는 링크도 끝까지 따라간다.
    private static func areInside(_ links: [(place: [String], target: String)]) -> Bool {
        let targets = Dictionary(links.map { (key($0.place), $0.target) }) { first, _ in first }
        return links.allSatisfy { link in
            var place = Array(link.place.dropLast()), hops = 0
            guard !link.target.hasPrefix("/") else { return false }
            var rest = Array(components(link.target).reversed())
            while let next = rest.popLast() {
                guard next != ".." else {
                    guard place.popLast() != nil else { return false }
                    continue
                }
                place.append(next)
                guard let target = targets[key(place)] else { continue }
                hops += 1
                guard hops <= 32, !target.hasPrefix("/") else { return false }
                place.removeLast()
                rest += components(target).reversed()
            }
            return true
        }
    }

    /// 실제로 만들어진 것을 다시 확인한다. 파일, 폴더, 안을 가리키는 링크만 있어야 한다.
    private static func isContained(_ folder: URL) throws -> Bool {
        guard let items = FileManager.default.enumerator(atPath: folder.path) else { return false }
        var links: [(place: [String], target: String)] = []
        while let path = items.nextObject() as? String {
            try Task.checkCancellation()
            switch items.fileAttributes?[.type] as? FileAttributeType {
            case .typeRegular, .typeDirectory: continue
            case .typeSymbolicLink:
                links.append((components(path), try FileManager.default.destinationOfSymbolicLink(atPath: folder.appending(path: path).path)))
            default: return false
            }
        }
        return areInside(links)
    }

    // MARK: 실행

    /// 큰 파일은 오래 걸리므로 사실상 시간을 제한하지 않는다. 사용자가 취소하면 바로 멈춘다.
    private static func run(_ arguments: [String], failure: String) async throws {
        let output: ProcessRunner.Output
        do {
            output = try await ProcessRunner(allowed: [ditto]).run(ditto, arguments, timeout: .seconds(86_400))
        } catch {
            try Task.checkCancellation()
            throw error
        }
        guard output.status != 0 else { return }
        if output.errorText.contains("No space left on device") { throw POSIXError(.ENOSPC) }
        // `ditto: /경로/이름: Permission denied`에서 이름과 이유만 보여 준다.
        let reason = output.errorText.split(separator: "\n").first.map { (String($0) as NSString).lastPathComponent } ?? "\(output.status)"
        throw ToolError("\(failure): \(reason)")
    }
}
