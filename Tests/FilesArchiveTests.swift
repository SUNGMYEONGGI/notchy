import AVFoundation
import AppKit
import ImageIO
import Synchronization
import Testing
import zlib
@testable import MyNotch

/// 확인할 값을 마음대로 적을 수 있는 ZIP. 정상적인 도구는 이런 파일을 만들지 않는다.
struct TestZip {
    struct Item {
        var name: [UInt8]
        var content = Data("내용".utf8)
        var mode: UInt16 = 0o100644
        var isDeflated = false
        var flags: UInt16 = 0
        /// 비워 두면 실제 값을 적는다.
        var size: UInt32?
        var centralName: [UInt8]?
        /// 압축 데이터 뒤에 몰래 붙이는 바이트.
        var hidden = Data()
        var isListed = true

        init(_ name: String, _ content: String = "내용", mode: UInt16 = 0o100644) {
            self.name = Array(name.utf8)
            self.content = Data(content.utf8)
            self.mode = mode
        }

        static func link(_ name: String, to target: String) -> Item { Item(name, target, mode: 0o120777) }
    }

    static func deflate(_ data: Data) throws -> Data {
        // `NSData`의 zlib은 머리말이 없는 순수한 deflate다.
        try (data as NSData).compressed(using: .zlib) as Data
    }

    static func data(_ items: [Item]) throws -> Data {
        var file = Data(), list = Data(), count: UInt16 = 0
        func add<T: FixedWidthInteger>(_ value: T, to data: inout Data) { withUnsafeBytes(of: value.littleEndian) { data += $0 } }
        for item in items {
            let body = (item.isDeflated ? try deflate(item.content) : item.content) + item.hidden
            let crc = item.content.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count))) }
            let offset = UInt32(file.count), size = item.size ?? UInt32(item.content.count), isLater = item.flags & 8 != 0
            func header(_ data: inout Data, name: [UInt8], isLocal: Bool) {
                add(UInt16(20), to: &data); add(item.flags, to: &data); add(UInt16(item.isDeflated ? 8 : 0), to: &data); add(UInt32(0), to: &data)
                for value in [crc, UInt32(body.count), size] { add(isLocal && isLater ? 0 : value, to: &data) }
                add(UInt16(name.count), to: &data); add(UInt16(0), to: &data)
            }
            add(UInt32(0x0403_4B50), to: &file)
            header(&file, name: item.name, isLocal: true)
            file += item.name + body
            if isLater { for value in [0x0807_4B50, crc, UInt32(body.count), size] { add(value, to: &file) } }
            guard item.isListed else { continue }
            count += 1
            let name = item.centralName ?? item.name
            add(UInt32(0x0201_4B50), to: &list); add(UInt16(0x0314), to: &list)
            header(&list, name: name, isLocal: false)
            for _ in 0..<3 { add(UInt16(0), to: &list) }
            add(UInt32(item.mode) << 16, to: &list); add(offset, to: &list)
            list += name
        }
        let start = UInt32(file.count)
        file += list
        add(UInt32(0x0605_4B50), to: &file); add(UInt32(0), to: &file); add(count, to: &file); add(count, to: &file)
        add(UInt32(list.count), to: &file); add(start, to: &file); add(UInt16(0), to: &file)
        return file
    }
}

struct FilesArchiveTests {
    let folder: TemporaryFolder
    let downloads: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
        downloads = try TemporaryFolder()
    }

    private func run(_ operation: FileOperation, _ urls: [URL]) async throws -> [URL] {
        try await operation.run(on: urls, fallback: downloads.url, progress: { _ in }).results
    }

    private func zip(_ name: String, _ items: [TestZip.Item]) throws -> URL {
        let url = folder.url.appending(path: name)
        try TestZip.data(items).write(to: url)
        return url
    }

    /// 실패하면 원본 폴더, 다운로드 폴더, 임시 폴더 어디에도 아무것도 남지 않아야 한다.
    private func refuses(_ url: URL, _ problem: ArchiveTools.Problem, _ note: String = "", limits: ArchiveTools.Limits = .init()) async throws {
        #expect(throws: problem, "\(note)") { try ArchiveTools.verify(ByteReader(url), limits: limits) }
        let before = folder.names, temporary = try TemporaryFolder(), work = temporary.url.appending(path: "작업")
        await #expect(throws: ToolError.self, "\(note)") {
            try await FileOperation.unzip.run(on: [url], fallback: downloads.url, in: work, progress: { _ in })
        }
        #expect(folder.names == before && downloads.names.isEmpty && temporary.names.isEmpty, "\(note)")
    }

    private func text(_ url: URL) throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }

    // MARK: 압축

    @Test func filesAndFoldersSurviveARoundTrip() async throws {
        let memo = try folder.file("메모.txt", "메모"), tree = try folder.file("자료 v1.2/하위/한글 이름.txt", "안쪽")
        let root = tree.deletingLastPathComponent().deletingLastPathComponent()
        let script = try folder.file("자료 v1.2/run.sh", "echo")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try FileManager.default.createSymbolicLink(atPath: root.appending(path: "링크").path, withDestinationPath: "하위/한글 이름.txt")
        try FileManager.default.createDirectory(at: root.appending(path: "빈 폴더"), withIntermediateDirectories: false)
        let other = try folder.file("다른 곳/메모.txt", "다른 메모")

        let one = try await run(.zip, [root])
        #expect(one.map(\.lastPathComponent) == ["자료 v1.2.zip"])
        let single = try await run(.unzip, one)[0]
        #expect(single.lastPathComponent == "자료 v1.2 2")
        #expect(try text(single.appending(path: "자료 v1.2/하위/한글 이름.txt")) == "안쪽")

        let all = try await run(.zip, [memo, other, root])
        #expect(all.map(\.lastPathComponent) == ["메모.txt 외 2개.zip"])
        #expect(try await run(.zip, [memo, other, root]).map(\.lastPathComponent) == ["메모.txt 외 2개 2.zip"])
        let result = try await run(.unzip, all)[0]
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: result.path)) == ["메모.txt", "메모 2.txt", "자료 v1.2"])
        #expect(try text(result.appending(path: "메모.txt")) == "메모" && text(result.appending(path: "메모 2.txt")) == "다른 메모")
        #expect(try text(result.appending(path: "자료 v1.2/링크")) == "안쪽")
        #expect(FileManager.default.isExecutableFile(atPath: result.appending(path: "자료 v1.2/run.sh").path))
        #expect(FileManager.default.fileExists(atPath: result.appending(path: "자료 v1.2/빈 폴더").path))
        // 원본은 그대로다.
        #expect(try text(memo) == "메모" && text(other) == "다른 메모" && text(tree) == "안쪽")
        #expect(downloads.names.isEmpty)
    }

    /// UTF-8이라고 적어야 Windows에서도 한글 이름이 깨지지 않는다.
    @Test func koreanNamesAreMarkedAsUTF8() async throws {
        let result = try await run(.zip, [try folder.file("한글.txt")])[0]
        #expect(result.lastPathComponent == "한글.txt.zip")
        let bytes = Array(try Data(contentsOf: result))
        #expect(bytes.number(6, 2) & 0x800 != 0)
        let central = try #require(Data(bytes).range(of: Data([0x50, 0x4B, 1, 2])))
        #expect(bytes.number(central.lowerBound + 8, 2) & 0x800 != 0)
    }

    /// 잠긴 파일과 쓰기가 막힌 폴더도 압축하고, 만들던 복사본을 남기지 않는다.
    @Test func lockedOriginalsLeaveNoCopies() async throws {
        let locked = try folder.file("잠김.txt"), inner = try folder.file("폴더/안/잠김.txt")
        let directory = inner.deletingLastPathComponent().deletingLastPathComponent()
        for file in [locked, inner] { try #require(chflags(file.path, UInt32(UF_IMMUTABLE)) == 0) }
        for path in [inner.deletingLastPathComponent().path, directory.path] { chmod(path, 0o555) }
        defer { ToolOutput.remove(directory); ToolOutput.remove(locked) }
        let temporary = try TemporaryFolder(), work = temporary.url.appending(path: "작업")
        let results = try await FileOperation.zip.run(on: [locked, directory], fallback: downloads.url, in: work, progress: { _ in }).results
        #expect(temporary.names.isEmpty)
        let result = try await run(.unzip, results)[0]
        #expect(try text(result.appending(path: "폴더/안/잠김.txt")) == "내용" && text(result.appending(path: "잠김.txt")) == "내용")
        ToolOutput.remove(result)
        #expect(!FileManager.default.fileExists(atPath: result.path))
    }

    @Test func unreadableItemsAreExplained() async throws {
        let secret = try folder.file("폴더/비밀.txt")
        chmod(secret.path, 0)
        let error = await #expect(throws: ToolError.self) { try await run(.zip, [secret.deletingLastPathComponent()]) }
        #expect(error?.message.contains("비밀.txt") == true && folder.names == ["폴더"])
    }

    // MARK: 풀기

    @Test func ordinaryArchivesOpenInANewFolder() async throws {
        var deflated = TestZip.Item("d/큰 파일.txt", String(repeating: "가나다", count: 200_000)), later = deflated
        deflated.isDeflated = true
        (later.name, later.isDeflated, later.flags) = (Array("later".utf8), true, 8)
        // 서버가 압축하지 않고 스트림으로 보낸 항목과 빈 항목.
        var stream = TestZip.Item("stream", "그대로"), empty = TestZip.Item("empty", "")
        (stream.flags, empty.flags) = (8, 8)
        // 옛 Windows에서 만든 한글 이름.
        var windows = TestZip.Item("x")
        windows.name = [0xC7, 0xD1, 0xB1, 0xDB] + Array(".txt".utf8)
        let url = try zip("묶음.zip", [
            TestZip.Item("d/", "", mode: 0o40755), deflated, later, stream, empty, windows, .link("d/안쪽 링크", to: "../later"), TestZip.Item("./빈 파일", ""),
        ])
        try folder.file("묶음/내 파일.txt")
        let result = try await run(.unzip, [url])
        #expect(result.map(\.lastPathComponent) == ["묶음 2"])
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: result[0].path)) == ["d", "later", "stream", "empty", "한글.txt", "빈 파일"])
        #expect(try text(result[0].appending(path: "d/안쪽 링크")).count == 600_000)
        #expect(try text(result[0].appending(path: "stream")) == "그대로")
        try await refuses(zip("빈.zip", []), .empty)
    }

    @Test func archivesThatReachOutsideAreRefused() async throws {
        let outside = try TemporaryFolder()
        let cases: [(String, [TestZip.Item])] = [
            ("위로", [TestZip.Item("a.txt"), TestZip.Item("../evil.txt")]),
            ("중간에서 위로", [TestZip.Item("a/../../evil.txt")]),
            ("절대 경로", [TestZip.Item(outside.url.path + "/evil.txt")]),
            ("절대 링크", [.link("l", to: "/etc")]),
            ("바깥 링크", [.link("a/l", to: "../../evil")]),
            ("링크 아래에 쓰기", [.link("l", to: "a"), TestZip.Item("l/evil.txt")]),
            ("대소문자만 다른 링크 아래", [.link("L", to: "a"), TestZip.Item("l/evil.txt")]),
            // 글자만 보면 안쪽이지만 링크를 따라가면 바깥이다.
            ("링크를 거친 링크", [.link("a/b/up", to: "../.."), .link("l", to: "a/b/up/../evil")]),
            ("서로 도는 링크", [.link("a", to: "b"), .link("b", to: "a")]),
        ]
        for (note, items) in cases {
            try await refuses(zip("x.zip", items), .unsafe, note)
        }
        #expect(outside.names.isEmpty)
    }

    /// `ditto`는 이런 파일도 오류 없이 푼다.
    @Test func archivesThatLieAreRefused() async throws {
        func item(_ change: (inout TestZip.Item) -> Void) -> [TestZip.Item] {
            var item = TestZip.Item("a.txt", String(repeating: "0", count: 100_000))
            item.isDeflated = true
            change(&item)
            return [item, TestZip.Item("b.txt")]
        }
        let inner = try TestZip.data([TestZip.Item("숨김.txt")])
        let cases: [(String, [TestZip.Item])] = [
            ("적힌 크기보다 큼", item { $0.size = 10 }),
            ("적힌 크기보다 작음", item { $0.size = 1_000_000 }),
            ("앞뒤 이름이 다름", item { $0.centralName = Array("c.txt".utf8) }),
            ("목차에 없는 항목", item { $0.isListed = false }),
            ("데이터 뒤에 숨은 항목", item { $0.hidden = inner }),
            ("압축하지 않은 데이터 속에 숨은 항목", item { $0.isDeflated = false; $0.flags = 8; $0.content = Data([0x50, 0x4B, 7, 8]) + inner }),
            ("특수 파일", [TestZip.Item("fifo", "", mode: 0o10644)]),
            ("이름 중간에 0", [TestZip.Item("a\0/../../b")].map { var item = $0; item.name = Array("a\0b".utf8); return item }),
        ]
        for (note, items) in cases { try await refuses(zip("x.zip", items), .damaged, note) }
        try await refuses(zip("x.zip", item { $0.flags = 1 }), .encrypted)
        try await refuses(zip("x.zip", [TestZip.Item("A.txt"), TestZip.Item("a.txt")]), .conflict)

        // 잘리거나 바뀐 파일. 어디가 바뀌어도 앱이 멈추지 않아야 한다.
        let whole = try TestZip.data(item { _ in }), url = folder.url.appending(path: "x.zip")
        for length in [0, 10, whole.count / 2, whole.count - 1] {
            try whole.prefix(length).write(to: url)
            try await refuses(url, .damaged)
        }
        var damaged = whole
        damaged[40] ^= 0xFF
        try damaged.write(to: url)
        try await refuses(url, .damaged)
        for offset in 0..<whole.count - 8 {
            var damaged = whole
            damaged.replaceSubrange(offset..<offset + 8, with: Data(repeating: 0xFF, count: 8))
            try damaged.write(to: url)
            let work = folder.url.appending(path: "work", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            // 풀리더라도 확인을 통과한 것이다. 풀기까지 하면 느리므로 크기 한도로 막는다.
            await #expect(throws: ToolError.self) { try await ArchiveTools.unzip(url, in: work, limits: .init(bytes: 1)) }
        }
    }

    @Test func bombsAreRefusedBeforeUnzipping() async throws {
        var bomb = TestZip.Item("0")
        (bomb.content, bomb.isDeflated) = (Data(count: 5_000_000), true)
        let url = try zip("bomb.zip", [bomb, TestZip.Item("1"), TestZip.Item("2")])
        let work = try TemporaryFolder()
        for limits in [ArchiveTools.Limits(bytes: 5_000_000), .init(entries: 2)] {
            await #expect(throws: ToolError.self) { try await ArchiveTools.unzip(url, in: work.url, limits: limits) }
        }
        #expect(work.names.isEmpty)
        _ = try await ArchiveTools.unzip(url, in: work.url, limits: .init(bytes: 6_000_000, entries: 3))
        // 크기를 4GB씩 적은 항목이 모여 한도를 넘는다. 실제로 풀어 보기 전에 거절한다.
        let many = (0..<6).map { index in var item = TestZip.Item("\(index)"); item.size = .max - 1; return item }
        try await refuses(zip("many.zip", many), .tooLarge)
    }

    /// 인터넷에서 받은 압축 파일의 격리 표시는 푼 파일에도 이어져야 Gatekeeper가 확인한다. 다른 볼륨으로 복사할 때도 같다.
    @Test func quarantineAndPermissionsAreKept() async throws {
        let url = try zip("a.zip", [TestZip.Item("run", "echo", mode: 0o100755), .link("l", to: "run")])
        let mark = Array("0081;00000000;Safari;".utf8)
        try #require(setxattr(url.path, "com.apple.quarantine", mark, mark.count, 0, 0) == 0)
        let result = try await run(.unzip, [url])[0], copy = downloads.url.appending(path: "복사")
        try #require(ToolOutput.copyExclusively(result, to: copy) == 0)
        for folder in [result, copy] {
            let file = folder.appending(path: "run")
            #expect(getxattr(file.path, "com.apple.quarantine", nil, 0, 0, 0) > 0)
            #expect(FileManager.default.isExecutableFile(atPath: file.path))
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: folder.appending(path: "l").path) == "run")
        }
    }

    /// 압축을 푼 결과가 생긴 뒤 다음 파일에서 멈춘 작업과, 오래 걸리는 압축을 끝나기 전에 취소한다.
    @Test func cancellingLeavesNothing() async throws {
        let url = try zip("a.zip", [TestZip.Item("a.txt")]), pipes = try TemporaryFolder(), pipe = pipes.url.appending(path: "b.zip")
        try #require(mkfifo(pipe.path, 0o600) == 0)
        // 실제로 자리를 차지하지 않는 5GB 파일.
        let big = try folder.file("big", "")
        try #require(truncate(big.path, 5_000_000_000) == 0)
        let before = folder.names
        for (operation, urls, made) in [(FileOperation.unzip, [url, pipe], "a.txt"), (.zip, [big], "")] {
            let temporary = try TemporaryFolder()
            let tools = FileTools(fallback: downloads.url, temporary: temporary.url)
            tools.run(operation, on: urls) { _ in }
            try await waitUntil {
                (FileManager.default.subpaths(atPath: temporary.url.path) ?? []).contains { $0.contains("/") && $0.hasSuffix(made) }
            }
            withObservationTracking { _ = tools.phase } onChange: {
                Thread.detachNewThread { if operation == .unzip { close(open(pipe.path, O_WRONLY)) } }
            }
            tools.stop(timeout: .seconds(60))
            #expect(temporary.names.isEmpty && downloads.names.isEmpty && folder.names == before)
            try await waitUntil { !tools.isBusy }
            #expect(tools.phase == .idle)
        }
    }
}

struct FilesMediaTests {
    let folder: TemporaryFolder
    let downloads: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
        downloads = try TemporaryFolder()
    }

    private func run(_ operation: FileOperation, _ urls: [URL]) async throws -> [URL] {
        try await operation.run(on: urls, fallback: downloads.url, progress: { _ in }).results
    }

    /// 다른 스위트가 언어를 잠깐 바꿀 수 있어 두 언어 중 하나면 된다.
    private func fails(_ operation: FileOperation, _ url: URL, _ reasons: String...) async throws {
        let before = folder.names
        let error = await #expect(throws: ToolError.self) { try await run(operation, [url]) }
        #expect(folder.names == before && downloads.names.isEmpty)
        let message = try #require(error).message
        #expect(reasons.contains { message.contains($0) }, "\(message)")
    }

    /// 앞 절반은 빨강, 뒤 절반은 파랑인 영상. 위치 정보가 들어 있다.
    private func movie(
        _ name: String, size: CGSize = CGSize(width: 640, height: 360), seconds: Double = 2, audio: Bool = true, isRotated: Bool = false
    ) async throws -> URL {
        let url = folder.url.appending(path: name), scale: CMTimeScale = 10
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let place = AVMutableMetadataItem()
        place.identifier = .quickTimeMetadataLocationISO6709
        place.dataType = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
        place.value = "+37.5665+126.9780/" as NSString
        writer.metadata = [place]
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
        ])
        if isRotated { video.transform = CGAffineTransform(rotationAngle: .pi / 2) }
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        writer.add(video)
        let sound = audio ? try tone(seconds: seconds) : nil
        let track = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: sound?.formatDescription)
        if audio { writer.add(track) }
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        if let sound {
            try await waitUntil { track.isReadyForMoreMediaData }
            try #require(track.append(sound))
            track.markAsFinished()
        }
        let count = Int(seconds * Double(scale))
        for index in 0..<count {
            try await waitUntil { video.isReadyForMoreMediaData }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, nil, &buffer)
            let frame = try #require(buffer)
            CVPixelBufferLockBaseAddress(frame, [])
            let bytes = CVPixelBufferGetBytesPerRow(frame) * Int(size.height)
            var color: UInt32 = index < count / 2 ? 0xFFFF_0000 : 0xFF00_00FF
            memset_pattern4(CVPixelBufferGetBaseAddress(frame)!, &color, bytes)
            CVPixelBufferUnlockBaseAddress(frame, [])
            try #require(pixels.append(frame, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: scale)))
        }
        video.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
        await writer.finishWriting()
        try #require(writer.status == .completed, "\(String(describing: writer.error))")
        return url
    }

    /// 440Hz 소리. 압축하지 않은 16비트 모노다.
    private func tone(seconds: Double) throws -> CMSampleBuffer {
        let rate = 44_100.0, count = Int(seconds * rate)
        var samples = (0..<count).map { Int16(sin(Double($0) * 440 * 2 * .pi / rate) * 8_000) }
        var description = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, buffer: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &format)
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: count * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        CMBlockBufferReplaceDataBytes(with: &samples, blockBuffer: try #require(block), offsetIntoDestination: 0, dataLength: count * 2)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: try #require(block), formatDescription: try #require(format), sampleCount: count,
            presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &buffer)
        return try #require(buffer)
    }

    private func size(_ url: URL) async throws -> CGSize {
        let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first)
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        let shown = size.applying(transform)
        return CGSize(width: abs(shown.width), height: abs(shown.height))
    }

    @Test func videosBecomeMP4WithoutEnlargingOrLocation() async throws {
        let big = try await movie("큰 영상.mov", size: CGSize(width: 1920, height: 1080), seconds: 1), small = try await movie("small.mov")
        let tall = try await movie("tall.mov", size: CGSize(width: 1920, height: 1080), seconds: 1, isRotated: true)
        let original = try Data(contentsOf: big)
        #expect(try await AVURLAsset(url: big).load(.metadata).contains { $0.identifier == .quickTimeMetadataLocationISO6709 })

        let results = try await run(.convertVideo(720), [big, small, tall])
        #expect(results.map(\.lastPathComponent) == ["큰 영상 (720p).mp4", "small (720p).mp4", "tall (720p).mp4"])
        #expect(try await size(results[0]) == CGSize(width: 1280, height: 720))
        #expect(try await size(results[1]) == CGSize(width: 640, height: 360))
        let portrait = try await size(results[2])
        #expect(portrait.width < portrait.height && portrait.width <= 720)
        for result in results {
            let asset = AVURLAsset(url: result)
            let (metadata, duration, tracks) = try await asset.load(.metadata, .duration, .tracks)
            #expect(!metadata.contains { "\($0.identifier?.rawValue ?? "")".lowercased().contains("location") })
            #expect(!metadata.contains { ($0.identifier?.rawValue ?? "").contains("xyz") })
            #expect(abs(duration.seconds - (result == results[1] ? 2 : 1)) < 0.2)
            #expect(Set(tracks.map(\.mediaType)) == [.video, .audio])
            let format = try await asset.loadTracks(withMediaType: .video)[0].load(.formatDescriptions)[0]
            #expect(format.mediaSubType == .h264)
        }
        #expect(try await run(.convertVideo(1080), [big]).map(\.lastPathComponent) == ["큰 영상 (1080p).mp4"])
        #expect(try Data(contentsOf: big) == original)
    }

    @Test func audioIsExtractedAndConverted() async throws {
        let video = try await movie("영상.mov"), silent = try await movie("무음.mov", audio: false)
        let extracted = try await run(.convertAudio, [video])
        #expect(extracted.map(\.lastPathComponent) == ["영상.m4a"])
        // 이미 M4A인 파일도 원본을 덮어쓰지 않는다.
        let again = try await run(.convertAudio, extracted)
        #expect(again.map(\.lastPathComponent) == ["영상 2.m4a"])
        for result in extracted + again {
            let (tracks, duration) = try await AVURLAsset(url: result).load(.tracks, .duration)
            #expect(tracks.map(\.mediaType) == [.audio] && abs(duration.seconds - 2) < 0.2)
        }
        try await fails(.convertAudio, silent, "소리가 없는", "no audio")
    }

    @Test func gifsAreLimitedAndKeepTheChosenPart() async throws {
        let video = try await movie("영상.mov"), tall = try await movie("tall.mov", isRotated: true)
        func gif(_ url: URL, _ start: Double, _ length: Double, _ width: Int) async throws -> (count: Int, first: CGImage, last: CGImage, delay: Double) {
            let result = try await run(.makeGIF(.init(start: start, length: length, width: width)), [url])[0]
            #expect(result.pathExtension == "gif")
            let source = try #require(CGImageSourceCreateWithURL(result as CFURL, nil)), count = CGImageSourceGetCount(source)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let delay = (properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFDelayTime] as? Double
            return (count, try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)),
                    try #require(CGImageSourceCreateImageAtIndex(source, count - 1, nil)), delay ?? 0)
        }
        func isRed(_ image: CGImage) throws -> Bool {
            let color = try #require(NSBitmapImageRep(cgImage: image).colorAt(x: 10, y: 10))
            return color.redComponent > color.blueComponent
        }
        let whole = try await gif(video, 0, 15, 320)
        #expect(whole.count == 20 && whole.delay == 0.1 && whole.first.width == 320 && whole.first.height == 180)
        #expect(try isRed(whole.first) && !isRed(whole.last))
        let part = try await gif(video, 1.2, 0.5, 480)
        #expect(try part.count == 5 && part.first.width == 480 && !isRed(part.first))
        // 원본보다 크게 만들지 않고, 회전 정보를 따른다.
        let rotated = try await gif(tall, 0, 0.5, 480)
        #expect((rotated.first.width, rotated.first.height) == (360, 640))
        // 화면에서 막는 값이 들어와도 한도를 지킨다.
        let long = try await movie("long.mov", size: CGSize(width: 64, height: 64), seconds: 17, audio: false)
        #expect(try await gif(long, 0, 100, 320).count == 150)
        try await fails(.makeGIF(.init(start: 2, length: 5, width: 320)), video, "시작 시간", "start time")
    }

    @Test func unsupportedFilesAreExplained() async throws {
        let broken = try folder.file("깨짐.mkv", "영상이 아님"), gif = MediaTools.GIF(start: 0, length: 1, width: 320)
        for operation in [FileOperation.convertVideo(720), .convertAudio, .makeGIF(gif)] {
            try await fails(operation, broken, "지원하지 않는", "doesn’t support")
        }
        let sound = try await run(.convertAudio, [try await movie("a.mov")])[0]
        try await fails(.convertVideo(720), sound, "영상이 들어 있지", "no video")
        try await fails(.makeGIF(gif), sound, "영상이 들어 있지", "no video")
        try await fails(.convertAudio, folder.url.appending(path: "없음.mp3"), "없거나", "없음.mp3")
    }

    @Test func cancellingLeavesNothing() async throws {
        let video = try await movie("a.mov", size: CGSize(width: 1920, height: 1080), seconds: 8), before = folder.names
        for operation in [FileOperation.convertVideo(1080), .convertAudio, .makeGIF(.init(start: 0, length: 8, width: 480))] {
            // 첫 진행률이 오면 취소한다. 늦어도 첫 영상이 끝났을 때는 온다.
            let temporary = try TemporaryFolder(), work = temporary.url.appending(path: "작업")
            let running = Mutex<Task<[URL], Error>?>(nil)
            let job = Task { [downloads = downloads.url] in
                try await operation.run(on: [video, video], fallback: downloads, in: work) { _ in running.withLock { $0?.cancel() } }.results
            }
            running.withLock { $0 = job }
            await #expect(throws: CancellationError.self) { try await job.value }
            #expect(temporary.names.isEmpty && downloads.names.isEmpty && folder.names == before)
        }

        // 앱을 끝낼 때처럼 만드는 도중에 멈춘다. 아주 느린 컴퓨터에서는 이미 끝났을 수도 있다.
        let temporary = try TemporaryFolder()
        let tools = FileTools(fallback: downloads.url, temporary: temporary.url)
        tools.run(.convertVideo(1080), on: [video, video]) { _ in }
        try await waitUntil { !temporary.names.isEmpty || !tools.isBusy }
        tools.stop(timeout: .seconds(60))
        #expect(temporary.names.isEmpty && downloads.names.isEmpty)
        try await waitUntil { !tools.isBusy }
        if tools.phase == .idle { #expect(folder.names == before) }
    }
}
