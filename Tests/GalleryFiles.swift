import AppKit
import PDFKit
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import MyNotch

@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct FilesGallery {
    let folder: TemporaryFolder
    let data: TemporaryFolder
    let shots: TemporaryFolder
    let tools: FileTools
    let shelf: ShelfModule

    init() throws {
        folder = try TemporaryFolder()
        data = try TemporaryFolder()
        shots = try TemporaryFolder()
        let tools = FileTools(fallback: folder.url, copy: { _ in }, recognize: { _ in "" })
        self.tools = tools
        shelf = ShelfModule(
            directory: data.url, open: { _ in }, reveal: { _ in }, copy: { _ in true },
            screenshots: Screenshots(folder: { [url = shots.url] in url }),
            // 방금 만든 파일도 목록에 나오도록 한 시간 뒤로 본다.
            tidy: FolderTidy(directory: data.url, downloads: folder.url, now: { Date().addingTimeInterval(3_600) }),
            tools: (view: { AnyView(ToolsView(shelf: $0, tools: tools)) }, stop: {}))
    }

    // MARK: 가짜 파일

    /// 실제로 자리를 차지하지 않는 크기만 있는 파일.
    private func file(_ name: String, size: Int) throws -> URL {
        let url = try folder.file(name, "")
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(size))
        try handle.close()
        return url
    }

    private func photo(_ name: String, width: Int, height: Int, _ colors: [NSColor]) throws -> URL {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGradient(colors: colors)?.draw(in: CGRect(x: 0, y: 0, width: width, height: height), angle: 60)
        NSGraphicsContext.restoreGraphicsState()
        let url = folder.url.appending(path: name)
        try #require(bitmap.representation(using: name.hasSuffix("png") ? .png : .jpeg, properties: [:])).write(to: url)
        return url
    }

    private func pdf(_ name: String) throws -> URL {
        let url = folder.url.appending(path: name)
        var box = CGRect(x: 0, y: 0, width: 420, height: 594)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<3 {
            context.beginPDFPage(nil)
            context.setFillColor(gray: 0.15, alpha: 1)
            context.fill(CGRect(x: 50, y: 500, width: 240, height: 26))
            context.setFillColor(gray: 0.7, alpha: 1)
            for line in 0..<16 { context.fill(CGRect(x: 50, y: 460 - line * 26, width: line % 5 == 4 ? 180 : 320, height: 9)) }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    private func add(_ urls: [URL], select: [Int] = []) async throws {
        shelf.start()
        shelf.receive(urls)
        try await waitUntil { shelf.items.count >= urls.count }
        shelf.deselect()
        for index in select { shelf.click(shelf.items[index].id, modifiers: .command) }
    }

    private func mixedFiles() throws -> [URL] {
        [
            try pdf("2026년 4분기 사용자 조사 결과 보고서 최종 검토본.pdf"),
            try photo("제주도 여행 사진.jpg", width: 1200, height: 800, [.systemOrange, .systemPink, .systemIndigo]),
            try photo("스크린샷 2026-12-24 오후 11.02.48.png", width: 900, height: 1200, [.systemTeal, .systemBlue]),
            try file("발표 자료 원본.zip", size: 248_000_000),
            try file("회의록.docx", size: 38_400),
            try folder.file("프로젝트 자료/메모.txt").deletingLastPathComponent(),
            try file("예산안 v3.xlsx", size: 91_000),
            try file("인터뷰 녹음 2차 참가자 07.m4a", size: 18_300_000),
            try pdf("계약서.pdf"),
            try file("데이터.csv", size: 4_200_000),
            try file("읽어 보기.txt", size: 1_200),
            try file("시연 영상.mov", size: 1_240_000_000),
            try file("README", size: 900),
            try file("archive-with-a-very-long-english-file-name-2026-12-25.tar.gz", size: 7_700_000),
        ]
    }

    private func shoot(_ name: String, sizes: [PanelSize] = [.standard, .small], language: AppLanguage? = nil) async throws {
        // 언어는 앱 전체에 적용되므로 다음 화면으로 번지지 않게 되돌린다.
        defer { L10n.language = .system }
        for size in sizes {
            let name = size == .standard ? name : "\(name)-\(size.rawValue)"
            let file = try #require(galleryFolder).appending(path: "\(name).png")
            // 미리보기를 기다리는 동안 다른 앱이 키보드 포커스를 가져가면 패널이 접히므로 다시 찍는다.
            for _ in 0..<15 {
                try await snapshot(name, [shelf], size: size, wait: .milliseconds(700), language: language)
                if let image = NSImage(contentsOf: file), image.size.width > 600 { break }
            }
        }
    }

    // MARK: 보관함

    @Test func empty() async throws {
        shelf.start()
        try await shoot("shelf-empty")
    }

    @Test func unreadable() async throws {
        let list = try data.file("shelf.json", "[]")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: list.path)
        shelf.start()
        try await shoot("shelf-unreadable")
    }

    @Test func list() async throws {
        let files = try mixedFiles()
        try await add(files)
        try await shoot("shelf-list", sizes: PanelSize.allCases)

        try FileManager.default.removeItem(at: files[4])
        shelf.click(shelf.items[0].id)
        shelf.click(shelf.items[2].id, modifiers: .command)
        shelf.click(shelf.items[4].id, modifiers: .command)
        try await shoot("shelf-selected")
        try await snapshot("shelf-selected-en", [shelf], size: .small, wait: .milliseconds(700), language: .en)
        L10n.language = .system
    }

    @Test func fewWithMessage() async throws {
        let files = try Array(mixedFiles().prefix(3))
        try await add(files)
        shelf.receive([files[0], try pdf("새 문서.pdf"), folder.url.appending(path: "없음")])
        try await waitUntil { shelf.items.count == 4 }
        try await shoot("shelf-message")
    }

    // MARK: 스크린샷

    @Test func screenshots() async throws {
        shelf.start()
        shelf.part = .screenshots
        try await shoot("screenshots-empty", sizes: [.small])
        let colors: [[NSColor]] = [[.systemTeal, .systemBlue], [.white, .lightGray], [.systemOrange, .systemPink], [.black, .darkGray]]
        for index in 0..<9 {
            let image = try photo("원본\(index).png", width: index % 3 == 1 ? 500 : 1400, height: 900, colors[index % 4])
            let contents = try Data(contentsOf: image)
            try shots.screenshot("스크린샷 2026-12-24 오후 11.0\(index).48.png", date: .now.addingTimeInterval(-Double(index * index) * 3_000 - 60), contents: contents)
        }
        try await shoot("screenshots")
        shelf.refresh(adding: [shots.url.appending(path: try #require(shots.names.first))])
        try await waitUntil { shelf.message != nil }
        try await snapshot("screenshots-en", [shelf], size: .small, wait: .milliseconds(700), language: .en)
        L10n.language = .system

        let tile = ScreenshotTile(shelf: shelf, shot: .init(url: shots.url.appending(path: shots.names[0]), date: .now), isHovering: true)
        try await snapshot("screenshots-hover", [HoverScreen(AnyView(tile.frame(width: 144, height: 112)))], wait: .milliseconds(700))
    }

    @Test func screenshotFolderProblems() async throws {
        shelf.start()
        shelf.part = .screenshots
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: shots.url.path)
        try await shoot("screenshots-denied", sizes: [.small])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shots.url.path)
        try FileManager.default.removeItem(at: shots.url)
        try await shoot("screenshots-missing", sizes: [.small])
    }

    // MARK: 정리

    @Test func folderTidy() async throws {
        shelf.start()
        shelf.part = .tidy
        try await shoot("tidy-empty", sizes: [.small])
        _ = try mixedFiles()
        for name in ["설치.dmg", "MyNotch-1.1.pkg", "main.swift", "build.sh"] { _ = try file(name, size: 900) }
        try await shoot("tidy")
        shelf.tidy.toggle(.videos)
        shelf.tidy.toggle(.code)
        shelf.tidy.refresh()
        try await waitUntil { shelf.tidy.plan != nil }
        try FileManager.default.removeItem(at: folder.url.appending(path: "계약서.pdf"))
        try FileManager.default.removeItem(at: folder.url.appending(path: "데이터.csv"))
        await shelf.tidy.move()
        // 화면을 다시 열면 결과 문구가 지워지므로 이미 연 화면에서 옮긴 모습은 한 번만 찍는다.
        try await snapshot("tidy-undo", [shelf], size: .small, wait: .milliseconds(700))
        await shelf.tidy.undo()
        try await snapshot("tidy-en", [shelf], size: .small, wait: .milliseconds(700), language: .en)
        L10n.language = .system
        await shelf.tidy.setFolder(shots.url)
        try FileManager.default.removeItem(at: shots.url)
        try await shoot("tidy-missing", sizes: [.small])
    }

    // MARK: 도구

    @Test func pdfTools() async throws {
        let one = try pdf("2026년 4분기 사용자 조사 결과 보고서 최종 검토본.pdf"), two = try pdf("계약서.pdf")
        try await add([one, two, try pdf("부록 A 설문 문항.pdf")], select: [0])
        shelf.isShowingTools = true
        try await shoot("tools-pdf")
        tools.phase = .failed("‘9-12’은(는) 범위를 벗어납니다. 이 PDF는 3쪽입니다")
        try await shoot("tools-pdf-error")
        tools.phase = .running(progress: 0.42)
        try await shoot("tools-running")
        tools.phase = .cancelling
        try await shoot("tools-cancelling", sizes: [.standard])
        tools.phase = .finished([two])
        try await shoot("tools-finished")
        tools.phase = .idle
        shelf.selectAll()
        try await shoot("tools-pdf-many")
    }

    @Test func imageTools() async throws {
        let one = try photo("제주도 여행 사진.jpg", width: 1200, height: 800, [.systemOrange, .systemPink, .systemIndigo])
        let two = try photo("스크린샷 2026-12-24 오후 11.02.48.png", width: 900, height: 1200, [.systemTeal, .systemBlue])
        try await add([one, two], select: [0])
        shelf.isShowingTools = true
        try await shoot("tools-image")
        tools.phase = .recognized("""
        시립 도서관 열람실
        연말 휴관 안내
        12월 31일(목)부터 1월 3일(일)까지 휴관합니다. 반납은 1층 무인 반납함을 이용해 주세요.
        예약 도서는 1월 4일(월)부터 찾아갈 수 있습니다.
        문의 02-000-0000
        """)
        try await shoot("tools-text")
        shelf.selectAll()
        tools.phase = .finished([one, two], skipped: 2)
        try await shoot("tools-finished-skipped")
        tools.phase = .idle
        try await shoot("tools-image-many", sizes: [.standard])
    }

    @Test func mediaAndArchiveTools() async throws {
        let files = [
            try file("시연 영상 최종본 2026-12-24.mov", size: 1_240_000_000), try file("인터뷰 녹음 2차 참가자 07.wav", size: 18_300_000),
            try file("발표 자료 원본.zip", size: 248_000_000),
        ]
        try await add(files, select: [0])
        shelf.isShowingTools = true
        try await shoot("tools-video")
        try await shoot("tools-video-en", language: .en)
        tools.phase = .failed("손상됐거나 macOS가 지원하지 않는 형식입니다: 시연 영상 최종본 2026-12-24.mov")
        try await shoot("tools-video-error", sizes: [.small])
        tools.phase = .failed("바꾸지 못했습니다: 시연 영상 최종본 2026-12-24.mov (작업을 완료할 수 없습니다. 예기치 않은 오류가 발생했습니다. 다시 시도해 주세요)")
        try await shoot("tools-video-error-long", sizes: [.small])
        tools.phase = .idle
        shelf.click(shelf.items[1].id)
        try await shoot("tools-audio")
        shelf.click(shelf.items[2].id)
        try await shoot("tools-zip")
        tools.phase = .failed("폴더 바깥에 파일을 만들려는 ZIP이라 풀지 않았습니다: 발표 자료 원본.zip")
        try await shoot("tools-zip-error", sizes: [.small])
        tools.phase = .idle
        try await shoot("tools-zip-en", sizes: [.small], language: .en)
    }

    @Test func unsupported() async throws {
        try await add([try pdf("계약서.pdf"), try file("발표 자료 원본.zip", size: 248_000_000)], select: [0, 1])
        shelf.isShowingTools = true
        try await shoot("tools-none")
    }
}

/// 마우스를 올린 모습처럼 화면만 따로 찍을 때 쓴다.
private final class HoverScreen: NotchModule {
    let id = "shelf", title = "파일 보관함", symbol = "tray"
    let expandedView: AnyView
    init(_ view: AnyView) { expandedView = view }
    func start() {}
    func stop() {}
}
