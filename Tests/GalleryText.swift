import SwiftUI
import Testing
@testable import MyNotch

/// 원하는 상태의 화면을 실제 탭 자리에 넣는다.
private final class GalleryScreen: NotchModule {
    let id: String, title: String, symbol: String
    let expandedView: AnyView
    init(_ module: any NotchModule, _ view: some View) {
        (id, title, symbol) = (module.id, module.title, module.symbol)
        expandedView = AnyView(view)
    }
    func start() {}
    func stop() {}
}

@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct TextGallery {
    let f = ClipboardFixture()

    func fillClipboard() async throws {
        f.clock.now = Date()
        f.module.recordsImages = true
        try await f.start()
        let now = f.clock.now
        f.clock.now = now - 2 * 86_400
        f.frontmost = "com.apple.mail"
        await f.copy("서울시 중구 세종대로 110 3층 회의실")
        f.module.togglePin(try #require(f.module.items.first))
        f.clock.now = now - 86_400
        f.frontmost = "com.apple.finder"
        await f.copy("/Users/hong/Documents/2026/발표자료-최종.key")
        f.clock.now = now - 7200
        f.frontmost = "com.apple.dt.Xcode"
        await f.copy("#5E5CE6")
        f.clock.now = now - 3000
        f.frontmost = "com.apple.Preview"
        let image = NSImage(size: CGSize(width: 320, height: 200), flipped: false) { rect in
            NSGradient(colors: [.systemTeal, .systemIndigo])?.draw(in: rect, angle: 40)
            return true
        }
        f.board.clearContents()
        f.board.setData(NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:]), forType: .png)
        await f.module.poll()
        f.clock.now = now - 600
        f.frontmost = "com.apple.Safari"
        await f.copy("https://developer.apple.com/documentation/appkit/nspasteboard/accessbehavior-swift.enum?changes=latest_minor")
        f.clock.now = now - 40
        f.frontmost = "com.apple.Notes"
        await f.copy("다음 주 화요일 회의는 3시로 옮기고, 발표 순서는 디자인 → 개발 → 운영으로 합니다. 자료는 월요일 저녁까지 공유 폴더에 올려 주세요.")
        f.clock.now = now
        for (name, group, text) in [
            ("서명", "메일", "감사합니다. 홍길동 드림"), ("회의 요청", "메일", "안녕하세요. 다음 주 중 30분 정도 시간을 내주실 수 있을까요?"),
            ("계좌번호", "", "국민 123456-01-234567 홍길동"), ("PR 설명", "개발", "## 바뀐 점\n- \n## 확인한 방법\n- "),
        ] {
            f.module.snippets.draft = Snippet(name: name, group: group, text: text)
            f.module.snippets.saveDraft()
        }
    }

    private func screen(_ view: ClipboardView) -> [any NotchModule] { [GalleryScreen(f.module, view)] }

    @Test func clipboard() async throws {
        defer { f.cleanUp() }
        try await fillClipboard()
        try await snapshot("clip-list", [f.module])
        try await snapshot("clip-list-small", [f.module], size: .small)
        try await snapshot("clip-list-large", [f.module], size: .large)
        try await snapshot("clip-confirm", screen(ClipboardView(module: f.module, confirmsClear: true)), size: .small)
        try await snapshot("clip-search", screen(ClipboardView(module: f.module, query: "홍")))
        try await snapshot("clip-none", screen(ClipboardView(module: f.module, query: "없는 말")))
        try await snapshot("clip-snippets", screen(ClipboardView(module: f.module, showsSnippets: true)))
        await f.module.copy(f.module.items[2])
        try await snapshot("clip-copied", screen(ClipboardView(module: f.module)))
        f.module.isPaused = true
        await f.module.copy(ClipboardItem(text: "", image: "없음", date: .now))
        try await snapshot("clip-paused-problem-small", [f.module], size: .small)
        f.module.isPaused = false
        f.behavior.withLock { $0 = .ask }
        await f.copy("x")
        try await snapshot("clip-ask-list", [f.module], size: .small)
        f.module.snippets.draft = f.module.snippets.snippets.last
        try await snapshot("clip-editor", [f.module], size: .small)
    }

    @Test func clipboardMessages() async throws {
        defer { f.cleanUp() }
        try await f.start()
        try await snapshot("clip-empty", [f.module])
        try await snapshot("clip-snippets-empty", screen(ClipboardView(module: f.module, showsSnippets: true)), size: .small)
        for (behavior, name) in [(NSPasteboard.AccessBehavior.default, "consent"), (.ask, "ask"), (.alwaysDeny, "denied")] {
            f.behavior.withLock { $0 = behavior }
            await f.copy(name)
            try await snapshot("clip-\(name)", [f.module], size: .small)
        }
        f.module.isPaused = true
        try await snapshot("clip-paused", [f.module])
    }

    @Test func colorsAndQR() async throws {
        defer {
            f.cleanUp()
            L10n.language = .system
        }
        f.clock.now = Date()
        try await f.start()
        for text in ["보통 글", "rgba(255, 99, 71, 0.5)", "hsl(150 60% 45%)", "#fff", "#5E5CE6", "이슈 번호는 색이 아님", "#123"] { await f.copy(text) }
        try await snapshot("clip-colors", [f.module], size: .small)
        let long = "https://example.com/share?token=" + String(repeating: "a1b2", count: 300)
        try await snapshot("clip-qr", screen(ClipboardView(module: f.module, qrText: "https://developer.apple.com/documentation/appkit/nspasteboard")))
        try await snapshot("clip-qr-small", screen(ClipboardView(module: f.module, qrText: long)), size: .small)
        try await snapshot("clip-qr-large", screen(ClipboardView(module: f.module, qrText: long)), size: .large)
        try await snapshot("clip-qr-too-long", screen(ClipboardView(module: f.module, qrText: long + long + long)), size: .small)
        await f.module.stripFormatting()
        try await snapshot("clip-strip", [f.module], notices: f.notices, size: .small)
        try await snapshot("clip-strip-en", [f.module], notices: f.notices, size: .small, language: .en)
        try await snapshot("clip-qr-en", screen(ClipboardView(module: f.module, qrText: long)), size: .small, language: .en)
    }

    @Test func rowActions() async throws {
        defer { f.cleanUp() }
        let action = { (label: String, symbol: String) in ClipRowAction(label: label, symbol: symbol) {} }
        let formats = ClipRowAction(label: "다른 색 형식으로 복사", symbol: "paintpalette", children: [action("HEX로 복사", "paintpalette")]) {}
        let actions = [formats, action("QR 코드 보기", "qrcode"), action("스니펫으로 저장", "quote.opening"), action("고정", "pin"), action("삭제", "trash")]
        let title = "다음 주 화요일 회의는 3시로 옮기고, 발표 순서는 디자인 → 개발 → 운영으로 합니다. 자료는 월요일까지 올려 주세요."
        try await snapshot("clip-hover", [GalleryScreen(f.module, VStack(spacing: 2) {
            ForEach([true, false], id: \.self) { hovering in
                ClipRow(symbol: "text.alignleft", title: title, detail: "메모 · 1분 전", isCopied: false, actions: actions, copy: {},
                        thumbnail: { EmptyView() }, isHovering: hovering)
            }
        }.frame(maxHeight: .infinity, alignment: .top).padding(6).card())])
    }

    @Test func notes() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let module = NotesModule(notices: NoticeCenter(), directory: directory, now: { clock.now }, undoTime: .seconds(60))
        module.start()
        try await snapshot("notes-empty", [module])
        for (days, text) in [
            (400.0, "여행 준비물\n여권, 충전기, 상비약"), (12, "읽을 책\n사피엔스"),
            (3, "2026년 4분기 목표와 분기별로 확인해야 할 아주 긴 제목의 메모\n1. 논문 초고"), (1, "장보기\n우유, 달걀, 대파, 두부"),
            (0.1, "주간 회의\n\n발표 순서는 디자인, 개발, 운영으로 한다.\n자료는 월요일 저녁까지 공유 폴더에 올린다.\n\n확인할 것\n- 회의실 예약이 화요일 3시로 바뀌었는지\n- 외부 참석자에게 출입 안내를 보냈는지\n- 지난주에 정한 일정 가운데 아직 끝나지 않은 일이 무엇인지 각자 정리해 오기"),
        ] {
            clock.now = Date() - days * 86_400
            module.create()
            module.edit(module.selection!, text: text)
        }
        clock.now = Date()
        module.togglePin(module.notes.last!.id)
        try await snapshot("notes-list", [module])
        try await snapshot("notes-list-small", [module], size: .small)
        try await snapshot("notes-list-large", [module], size: .large)
        module.create()
        try await snapshot("notes-new", [module])
        module.query = "없는 말"
        try await snapshot("notes-none", [module], size: .small)
        module.query = ""
        module.select(module.notes[1].id)
        // 저장 폴더 자리를 파일로 막아 저장 오류와 삭제 취소를 함께 보인다.
        try FileManager.default.removeItem(at: directory)
        try Data().write(to: URL(filePath: String(directory.path(percentEncoded: false).dropLast())))
        module.delete(module.notes[2].id)
        try await snapshot("notes-problem-undo", [module], size: .small)
        module.delete(module.selection!)
        try await snapshot("notes-unselected", [GalleryScreen(module, NotesView(module: module))])
    }
}

