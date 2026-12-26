import AppKit
import Synchronization
import Testing
@testable import MyNotch

struct ClipColorTests {
    @Test(arguments: [
        ("#f00", "#FF0000"), ("#F008", "#FF000088"), ("#5e5ce6", "#5E5CE6"), ("#5E5CE680", "#5E5CE680"),
        // 여섯 자리와 여덟 자리는 숫자만 있어도 색으로 쓰는 일이 더 많다.
        ("#123456", "#123456"), ("#00000080", "#00000080"), ("#000", "#000000"),
        ("rgb(255, 99, 71)", "#FF6347"), ("rgb(255 99 71 / 50%)", "#FF634780"), ("RGBA(255,99,71,.5)", "#FF634780"),
        ("rgb(100%, 0%, 50%)", "#FF0080"), ("rgba(1, 2, 3, 1)", "#010203"),
        ("hsl(120, 100%, 50%)", "#00FF00"), ("hsl(-120deg 100% 50%)", "#0000FF"), ("hsla(480, 100%, 25%, 0.2)", "#00800033"),
    ])
    func reads(text: String, hex: String) {
        #expect(ClipColor(text)?.formats.first?.text == hex)
    }

    /// `#123`과 `#4821`은 이슈 번호로 본다.
    @Test(arguments: [
        "#123", "#999", "#4821", "#1", "#12345", "#1234567", "#ggg", "#", "fff", "＃fff", "#１２３456",
        "rgb(256, 0, 0)", "rgb(1, 2)", "rgb(1, 2, 3, 4)", "rgb(1,,2,3)", "rgb(10deg, 2, 3)", "rgb(1, 2, 3) 배경", "hsl(1, 2, 3)", "hsl(1, 200%, 3%)",
        "rgb()", "color(1, 2, 3)",
    ])
    func ignores(text: String) {
        #expect(ClipColor(text) == nil)
    }

    @Test func formats() {
        #expect(ClipColor("#5E5CE6")?.formats.map(\.text) == [
            "#5E5CE6", "rgb(94, 92, 230)", "hsl(240.9, 73.4%, 63.1%)", "Color(red: 0.369, green: 0.361, blue: 0.902)",
        ])
        #expect(ClipColor("#FF000080")?.formats.map(\.text) == [
            "#FF000080", "rgba(255, 0, 0, 0.502)", "hsla(0, 100%, 50%, 0.502)", "Color(red: 1, green: 0, blue: 0, opacity: 0.502)",
        ])
    }

    /// 바꾼 글자를 다시 복사해도 같은 색이다.
    @Test(arguments: ["#5E5CE6", "#010203", "#FEFDFC", "#000", "#FFF", "#80808080", "#12F9A3", "#FF0001"])
    func cssFormatsReadBackAsTheSameColor(hex: String) throws {
        let formats = try #require(ClipColor(hex)).formats
        for format in formats.prefix(3) { #expect(ClipColor(format.text)?.formats.first?.text == formats[0].text, "\(format)") }
    }
}

struct ClipQRTests {
    let f = ClipboardFixture()

    private func read(_ image: CGImage) -> String? {
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return (detector?.features(in: CIImage(cgImage: image)).first as? CIQRCodeFeature)?.messageString
    }

    @Test(arguments: ["https://example.com/a?b=1&c=%20#d", "https://ko.wikipedia.org/wiki/한글", "https://example.com/?t=" + String(repeating: "x9", count: 300)])
    func copiedImageReadsBackAndIsNotRecorded(text: String) async throws {
        defer { f.cleanUp() }
        f.module.recordsImages = true
        try await f.start()
        let code = try #require(await QRCode.image(of: text))
        let isCopied = await f.module.copyQR(code)
        #expect(isCopied)
        let copied = try #require(f.board.data(forType: .png).flatMap(NSBitmapImageRep.init(data:))?.cgImage)
        #expect(copied.width >= 1024 && copied.width == copied.height && copied.width.isMultiple(of: code.width))
        #expect(read(copied) == text)
        await f.module.poll()
        #expect(f.module.items.isEmpty)
        #expect(!f.disk.contains("example.com"))
    }

    @Test func hasFourModulesOfWhiteMargin() async throws {
        let code = try #require(await QRCode.image(of: "https://a.kr"))
        let bitmap = NSBitmapImageRep(cgImage: code)
        let isDark = { (x: Int, y: Int) in (bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceGray)?.whiteComponent ?? 0) < 0.5 }
        // 가장 작은 QR 코드는 21칸이다. 왼쪽 위 모서리에는 항상 위치를 찾는 무늬가 있다.
        #expect((code.width - 8 - 21).isMultiple(of: 4))
        #expect(isDark(4, 4))
        #expect(!(0..<code.width).contains { x in (0..<4).contains { isDark(x, $0) || isDark($0, x) } })
    }

    /// 글자 수가 아니라 바이트 수로 센다.
    @Test(arguments: [("a", QRCode.maxBytes, true), ("a", QRCode.maxBytes + 1, false), ("가", 1000, false)])
    func rejectsOnlyWhatDoesNotFit(character: String, count: Int, fits: Bool) async {
        let code = await QRCode.image(of: String(repeating: character, count: count))
        #expect((code != nil) == fits)
    }
}

struct StripFormattingTests {
    let f = ClipboardFixture()
    let html = NSPasteboard.PasteboardType.html

    /// 다른 앱이 서식이 있는 글을 복사한 상황. 기록할 틈은 주지 않는다.
    private func copyRich(_ text: String = "굵은 글", extra: [NSPasteboard.PasteboardType] = []) {
        f.board.clearContents()
        f.board.writeObjects([NSAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: 12)])])
        f.board.setString("<b>\(text)</b>", forType: html)
        for type in extra { f.board.setData(Data(), forType: type) }
    }

    @Test func hotKeyLeavesOnlyTextAndRecordsTheOriginalOnce() async throws {
        defer { f.cleanUp() }
        try await f.start()
        copyRich()
        f.module.handle(.mute)
        f.module.handle(.plainText)
        try await waitUntil { f.notices.current != nil }
        #expect(f.board.string(forType: .string) == "굵은 글")
        #expect(f.board.data(forType: .rtf) == nil && f.board.data(forType: html) == nil)
        #expect(f.texts == ["굵은 글"])
        await f.module.poll()
        #expect(f.texts == ["굵은 글"])
        #expect(f.notices.current?.text.contains("굵은") == false)

        // 이미 글자뿐이면 다시 쓰지 않는다.
        let count = f.board.changeCount
        await f.module.stripFormatting()
        #expect(f.board.changeCount == count)
        await f.copy("다음")
        #expect(f.texts == ["다음", "굵은 글"])
    }

    /// 주기적인 확인이 원문을 읽는 중에 눌러도 기록이 빠지지 않는다.
    @Test func waitsForTheRecordingInProgress() async throws {
        defer { f.cleanUp() }
        try await f.start()
        copyRich()
        async let poll: Void = f.module.poll()
        async let strip: Void = f.module.stripFormatting()
        _ = await (poll, strip)
        #expect(f.texts == ["굵은 글"])
        #expect(f.board.data(forType: .rtf) == nil)
    }

    @Test func worksWhilePausedWithoutRecording() async throws {
        defer { f.cleanUp() }
        try await f.start()
        f.module.isPaused = true
        copyRich("SECRET")
        await f.module.stripFormatting()
        #expect(f.board.data(forType: .rtf) == nil)
        #expect(f.board.string(forType: .string) == "SECRET")
        f.module.isPaused = false
        try await waitUntil { f.module.lastCount != nil }
        await f.module.poll()
        #expect(f.module.items.isEmpty && !f.disk.contains("SECRET"))
    }

    @Test func excludedAppStaysUnrecorded() async throws {
        defer { f.cleanUp() }
        try await f.start()
        f.frontmost = "com.apple.Passwords"
        copyRich("SECRET")
        await f.module.stripFormatting()
        f.frontmost = "com.example.editor"
        await f.module.poll()
        #expect(f.board.data(forType: .rtf) == nil)
        #expect(f.module.items.isEmpty && !f.disk.contains("SECRET"))
    }

    @Test(arguments: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "public.file-url", "com.apple.pasteboard.promised-file-url"])
    func leavesPrivateContentAndFiles(type: String) async throws {
        defer { f.cleanUp() }
        try await f.start()
        copyRich(extra: [.init(type)])
        let count = f.board.changeCount
        await f.module.stripFormatting()
        #expect(f.board.changeCount == count)
        #expect(f.board.data(forType: .rtf) != nil)
        #expect(f.notices.current != nil)
    }

    @Test func leavesImagesAndEmptyClipboard() async throws {
        defer { f.cleanUp() }
        try await f.start()
        f.board.clearContents()
        await f.module.stripFormatting()
        #expect(f.notices.current != nil)
        f.board.setData(Data([1]), forType: .tiff)
        let count = f.board.changeCount
        await f.module.stripFormatting()
        #expect(f.board.changeCount == count)
        #expect(f.board.data(forType: .tiff) == Data([1]))
    }

    @Test(arguments: [NSPasteboard.AccessBehavior.default, .ask, .alwaysDeny])
    func neverReadsWithoutAccess(behavior: NSPasteboard.AccessBehavior) async throws {
        defer { f.cleanUp() }
        f.behavior.withLock { $0 = behavior }
        try await f.start()
        let provider = StringProvider {}
        f.offer(provider)
        let count = f.board.changeCount
        await f.module.stripFormatting()
        #expect(provider.reads.withLock { $0 } == 0)
        #expect(f.board.changeCount == count)
        #expect(f.notices.current?.symbol == "lock.fill")
    }

    /// 글자를 읽는 사이에 다른 앱이 복사하거나 비밀 표식을 붙인 경우.
    @Test(arguments: [true, false])
    func neverOverwritesWhatChangedWhileReading(copiesAgain: Bool) async throws {
        defer { f.cleanUp() }
        let name = f.board.name
        let provider = StringProvider {
            let board = NSPasteboard(name: name)
            if copiesAgain {
                board.clearContents()
                board.setString("새로 복사한 글", forType: .string)
            } else {
                board.addTypes([.init("org.nspasteboard.ConcealedType")], owner: nil)
            }
        }
        f.offer(provider)
        let result = await PasteboardClient(name: name).stripFormatting()
        #expect(result == .changed)
        #expect(provider.reads.withLock { $0 } == 1)
        if copiesAgain {
            #expect(f.board.string(forType: .string) == "새로 복사한 글")
        } else {
            #expect(f.board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
        }
    }
}

private extension ClipboardFixture {
    /// 글자를 요청받을 때 주는 앱.
    func offer(_ provider: StringProvider) {
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.string])
        item.setData(Data(), forType: .rtf)
        board.clearContents()
        board.writeObjects([item])
    }
}

private nonisolated final class StringProvider: NSObject, NSPasteboardItemDataProvider {
    let reads = Mutex(0)
    let onRead: @Sendable () -> Void
    init(onRead: @escaping @Sendable () -> Void) { self.onRead = onRead }
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        reads.withLock { $0 += 1 }
        item.setString("내용", forType: type)
        onRead()
    }
}
