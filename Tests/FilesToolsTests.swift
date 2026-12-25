import AppKit
import ImageIO
import PDFKit
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import MyNotch

struct FilesToolsTests {
    let folder: TemporaryFolder
    let downloads: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
        downloads = try TemporaryFolder()
    }

    // MARK: 도우미

    /// 쪽마다 너비가 `width`부터 1씩 커져 순서를 확인할 수 있는 PDF.
    private func pdf(_ name: String, pages: Int, width: Int = 101, options: [PDFDocumentWriteOption: Any] = [:]) throws -> URL {
        let document = PDFDocument()
        for index in 0..<pages {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: width + index, height: 50), for: .mediaBox)
            document.insert(page, at: index)
        }
        let url = folder.url.appending(path: name)
        try #require(document.write(to: url, withOptions: options))
        return url
    }

    private func widths(_ url: URL) throws -> [Int] {
        let document = try #require(PDFDocument(url: url))
        return (0..<document.pageCount).map { Int(document.page(at: $0)!.bounds(for: .mediaBox).width) }
    }

    private func image(
        _ name: String, _ type: UTType, width: Int, height: Int, alpha: Bool = false, orientation: Int = 1,
        draw: (CGContext) -> Void = { _ in }
    ) throws -> URL {
        let info: CGImageAlphaInfo = alpha ? .premultipliedLast : .noneSkipLast
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue))
        draw(context)
        let url = folder.url.appending(path: name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return url
    }

    private func load(_ url: URL) throws -> (type: String?, image: CGImage) {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return (CGImageSourceGetType(source) as String?, try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)))
    }

    private func run(_ operation: FileOperation, _ urls: [URL]) async throws -> [URL] {
        try await operation.run(on: urls, fallback: downloads.url, progress: { _ in }).results
    }

    private func failure(_ operation: FileOperation, _ urls: [URL]) async throws -> String {
        let before = folder.names
        let error = await #expect(throws: ToolError.self) { try await run(operation, urls) }
        #expect(folder.names == before && downloads.names.isEmpty)
        return try #require(error).message
    }

    // MARK: 쪽 범위

    @Test func rangesKeepOrderAndRejectMistakes() throws {
        #expect(try PDFTools.ranges(" 1-3, 5 ,2~2", pageCount: 5) == [1...3, 5...5, 2...2])
        for text in ["", "  ", "a", "1,,2", "1,", "3-1", "0", "1-6", "-2", "2-", "1-2-3", "99999999999999999999"] {
            #expect(throws: ToolError.self, "\(text)") { try PDFTools.ranges(text, pageCount: 5) }
        }
    }

    // MARK: PDF

    @Test func pdfOperationsWriteNewFilesAndKeepOriginals() async throws {
        let a = try pdf("가.pdf", pages: 4), b = try pdf("b.pdf", pages: 2, width: 201)
        let original = try (Data(contentsOf: a), Data(contentsOf: b))

        let merged = try await run(.mergePDF, [b, a])
        #expect(merged.map(\.lastPathComponent) == ["b (병합).pdf"])
        #expect(try widths(merged[0]) == [201, 202, 101, 102, 103, 104])

        let extracted = try await run(.extractPDF("4, 1-2"), [a])
        #expect(extracted.map(\.lastPathComponent) == ["가 (추출).pdf"])
        #expect(try widths(extracted[0]) == [104, 101, 102])

        // 왼쪽으로 돌린 결과를 다시 돌려 0도 아래와 360도 경계를 모두 지난다.
        let left = try await run(.rotatePDF(-90), [a])
        #expect(PDFDocument(url: left[0])?.page(at: 3)?.rotation == 270)
        let back = try await run(.rotatePDF(90), left)
        #expect(PDFDocument(url: back[0])?.page(at: 3)?.rotation == 0)

        let pages = try await run(.splitPDF(nil), [a])
        #expect(pages.map(\.lastPathComponent) == ["가 (분할)"])
        let names = try FileManager.default.contentsOfDirectory(atPath: pages[0].path).sorted()
        #expect(names == ["가 1.pdf", "가 2.pdf", "가 3.pdf", "가 4.pdf"])
        #expect(try widths(pages[0].appending(path: "가 3.pdf")) == [103])

        let parts = try await run(.splitPDF("1-3, 4"), [a])
        #expect(parts.map(\.lastPathComponent) == ["가 (분할) 2"])
        #expect(try widths(parts[0].appending(path: "가 1 (1-3쪽).pdf")) == [101, 102, 103])
        #expect(try widths(parts[0].appending(path: "가 2 (4쪽).pdf")) == [104])

        #expect(try (Data(contentsOf: a), Data(contentsOf: b)) == original)
        #expect(downloads.names.isEmpty)
    }

    /// 링크와 목차가 가리키는 쪽을 너비로 읽는다. 쪽이 없으면 0.
    private func targets(_ url: URL) throws -> (links: [Int], outline: [String]) {
        let document = try #require(PDFDocument(url: url))
        func width(_ destination: PDFDestination?) -> Int { Int(destination?.page?.bounds(for: .mediaBox).width ?? 0) }
        func entries(_ outline: PDFOutline) -> [String] {
            (0..<outline.numberOfChildren).flatMap { index -> [String] in
                let child = outline.child(at: index)!
                return ["\(child.label ?? "") \(width(child.destination))"] + entries(child)
            }
        }
        let links = (0..<document.pageCount).flatMap { document.page(at: $0)!.annotations }.filter { $0.type == "Link" && $0.url == nil }
        return (links.map { width($0.destination) }, document.outlineRoot.map(entries) ?? [])
    }

    /// 첫 쪽에 둘째 쪽과 넷째 쪽으로 가는 링크와 웹 링크가 있고, 목차가 두 단계인 네 쪽짜리 PDF.
    private func linkedPDF(_ name: String, width: Int) throws -> URL {
        let document = PDFDocument()
        let pages = (0..<4).map { index in
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: width + index, height: 50), for: .mediaBox)
            document.insert(page, at: index)
            return page
        }
        func destination(_ index: Int) -> PDFDestination { PDFDestination(page: pages[index], at: CGPoint(x: 5, y: 40)) }
        let actions = [PDFActionGoTo(destination: destination(1)), PDFActionGoTo(destination: destination(3)),
                       PDFActionURL(url: URL(string: "https://example.com")!)]
        for (index, action) in actions.enumerated() {
            let link = PDFAnnotation(bounds: CGRect(x: index * 20, y: 0, width: 10, height: 10), forType: .link, withProperties: nil)
            link.action = action
            pages[0].addAnnotation(link)
        }
        func entry(_ label: String, _ index: Int) -> PDFOutline {
            let entry = PDFOutline()
            entry.label = label
            entry.destination = destination(index)
            return entry
        }
        let root = PDFOutline(), chapter = entry("1장", 0)
        chapter.insertChild(entry("1.1", 1), at: 0)
        root.insertChild(chapter, at: 0)
        root.insertChild(entry("2장", 3), at: 1)
        document.outlineRoot = root
        let url = folder.url.appending(path: name)
        try #require(document.write(to: url))
        return url
    }

    @Test func linksAndOutlinesFollowTheirPages() async throws {
        let a = try linkedPDF("a.pdf", width: 101), b = try linkedPDF("b.pdf", width: 201)
        #expect(try targets(a) == ([102, 104], ["1장 101", "1.1 102", "2장 104"]))
        let merged = try targets(try await run(.mergePDF, [b, a])[0])
        #expect(merged.links == [202, 204, 102, 104])
        #expect(merged.outline == ["1장 201", "1.1 202", "2장 204", "1장 101", "1.1 102", "2장 104"])

        // 순서를 바꾸고 둘째, 셋째 쪽을 뺀다. 빠진 쪽으로 가는 링크와 목차는 없어진다.
        let extracted = try await run(.extractPDF("4, 1"), [a])[0]
        #expect(try targets(extracted) == ([104], ["1장 101", "2장 104"]))
        let web = try #require(PDFDocument(url: extracted)?.page(at: 1)).annotations.compactMap(\.url)
        #expect(web == [URL(string: "https://example.com")!])

        // 장 제목이 있던 쪽이 빠져도 남은 하위 항목은 그 아래에 그대로 둔다.
        let parts = try await run(.splitPDF("1-2, 2-4"), [a])[0]
        #expect(try targets(parts.appending(path: "a 1 (1-2쪽).pdf")) == ([102], ["1장 101", "1.1 102"]))
        #expect(try targets(parts.appending(path: "a 2 (2-4쪽).pdf")) == ([], ["1장 0", "1.1 102", "2장 104"]))
    }

    @Test func unusablePDFsAreExplained() async throws {
        let good = try pdf("good.pdf", pages: 2)
        let locked = try pdf("locked.pdf", pages: 1, options: [.userPasswordOption: "u", .ownerPasswordOption: "o"])
        let restricted = try pdf("restricted.pdf", pages: 1, options: [.ownerPasswordOption: "o", .accessPermissionsOption: 0])
        let damaged = try folder.file("damaged.pdf", "%PDF-1.4 깨짐")
        #expect(try await failure(.mergePDF, [good, locked]).contains("암호"))
        #expect(try await failure(.rotatePDF(90), [restricted]).contains("제한"))
        #expect(try await failure(.splitPDF(nil), [damaged]).contains("손상"))
        #expect(try await failure(.rotatePDF(90), [folder.url.appending(path: "없음.pdf")]).contains("없거나"))
        #expect(try await failure(.extractPDF("3"), [good]).contains("2쪽"))
        // 앞 파일이 성공했어도 뒤 파일이 실패하면 아무것도 내놓지 않는다.
        _ = try await failure(.rotatePDF(90), [good, damaged])
    }

    // MARK: 이름 충돌과 저장 위치

    @Test func existingFilesAreNeverOverwritten() async throws {
        let a = try pdf("a.pdf", pages: 1)
        let mine = try folder.file("a (회전).pdf", "내 파일")
        #expect(try await run(.rotatePDF(90), [a]).map(\.lastPathComponent) == ["a (회전) 2.pdf"])
        #expect(try await run(.rotatePDF(90), [a]).map(\.lastPathComponent) == ["a (회전) 3.pdf"])
        #expect(try Data(contentsOf: mine) == Data("내 파일".utf8))
    }

    @Test func simultaneousRunsGetDifferentNames() async throws {
        let a = try pdf("a.pdf", pages: 1)
        let downloads = downloads.url
        let jobs = (0..<12).map { _ in
            Task { try await FileOperation.rotatePDF(90).run(on: [a], fallback: downloads, progress: { _ in }) }
        }
        var names = Set<String>()
        for job in jobs { names.formUnion(try await job.value.results.map(\.lastPathComponent)) }
        #expect(names.count == 12)
        #expect(folder.names.count == 13)
    }

    /// 배타적 이동을 지원하지 않는 볼륨에서 쓰는 복사 경로.
    @Test func exclusiveCopyRefusesExistingTargets() throws {
        let source = try folder.file("s", "새 내용"), target = try folder.file("t", "내 파일")
        #expect(ToolOutput.moveExclusively(source, to: target) == EEXIST)
        #expect(ToolOutput.copyExclusively(source, to: target) == EEXIST)
        #expect(try Data(contentsOf: target) == Data("내 파일".utf8))

        let directory = try folder.file("d/안.txt").deletingLastPathComponent()
        let copy = folder.url.appending(path: "d2")
        #expect(ToolOutput.copyExclusively(directory, to: copy) == 0)
        #expect(try Data(contentsOf: copy.appending(path: "안.txt")) == Data("내용".utf8))
        #expect(ToolOutput.copyExclusively(directory, to: copy) == EEXIST)
    }

    /// 앱이 복사 중에 끝나도 잘린 결과가 완성본의 이름으로 남지 않아야 한다.
    @Test func unfinishedCopyNeverHasTheFinalName() async throws {
        // 읽기를 열면 쓰는 쪽이 나타날 때까지 멈추는 파이프로 복사를 중간에 붙잡는다.
        let source = try folder.file("결과/1.pdf").deletingLastPathComponent()
        let pipe = source.appending(path: "2.pdf"), target = downloads.url.appending(path: "결과")
        try #require(mkfifo(pipe.path, 0o600) == 0)
        let copy = Task.detached { ToolOutput.copyExclusively(source, to: target) }
        try await waitUntil { !downloads.names.isEmpty }
        #expect(downloads.names.allSatisfy { $0.hasPrefix(".") })
        let writer = open(pipe.path, O_WRONLY)
        close(writer)
        // 파이프는 복사할 수 없으므로 실패하고, 만들던 것을 모두 치운다.
        #expect(await copy.value != 0)
        #expect(downloads.names.isEmpty)
    }

    @Test func cancelledCopyLeavesNothing() async throws {
        let source = folder.url.appending(path: "큰 결과"), target = downloads.url.appending(path: "큰 결과")
        try Data(count: 8_000_000).write(to: source)
        let code = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return ToolOutput.copyExclusively(source, to: target)
        }.value
        #expect(code == ECANCELED && downloads.names.isEmpty)
    }

    @Test func readOnlyFolderFallsBackToDownloads() async throws {
        let a = try pdf("a.pdf", pages: 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.url.path) }
        let result = try await run(.rotatePDF(90), [a])
        #expect(result.map { $0.deletingLastPathComponent().lastPathComponent } == [downloads.url.lastPathComponent])
        #expect(downloads.names == ["a (회전).pdf"])

        // 두 곳 모두 쓸 수 없으면 이유를 알린다.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: downloads.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: downloads.url.path) }
        let tools = FileTools(fallback: downloads.url)
        tools.run(.rotatePDF(90), on: [a]) { _ in }
        try await waitUntil { !tools.isBusy }
        #expect(tools.phase == .failed("원본 폴더와 다운로드 폴더에 저장할 권한이 없습니다"))
    }

    @Test func longKoreanNamesStillWork() async throws {
        let a = try pdf(String(repeating: "가", count: 80) + ".pdf", pages: 2)
        #expect(try widths(try await run(.rotatePDF(90), [a])[0]).count == 2)
        let split = try await run(.splitPDF("1, 2"), [a])
        let parts = try FileManager.default.contentsOfDirectory(at: split[0], includingPropertiesForKeys: nil)
        #expect(try parts.map { try widths($0).count } == [1, 1])
    }

    // MARK: 취소

    @Test func cancelLeavesNothing() async throws {
        let a = try pdf("a.pdf", pages: 40), b = try pdf("b.pdf", pages: 40)
        let photo = try image("p.png", .png, width: 300, height: 300)
        let before = folder.names
        for (operation, urls) in [
            (FileOperation.mergePDF, [a, b]), (.splitPDF(nil), [a]), (.rotatePDF(90), [a, b]), (.convertImage(.jpeg), [photo, photo]),
        ] {
            // 결과가 만들어지기 시작한 뒤에 취소한다. 취소가 테스트로 번지지 않도록 따로 실행한다.
            let job = Task { [downloads = downloads.url] in
                try await operation.run(on: urls, fallback: downloads) { _ in withUnsafeCurrentTask { $0?.cancel() } }
            }
            await #expect(throws: CancellationError.self) { try await job.value }
            #expect(folder.names == before && downloads.names.isEmpty)
        }
    }

    @Test func cancelReturnsToMenuAndAllowsNextJob() async throws {
        let notices = NoticeCenter()
        let tools = FileTools(notices: notices, fallback: downloads.url, recognize: { _ in
            try await Task.sleep(for: .seconds(60))
            return ""
        })
        let a = try pdf("a.pdf", pages: 1)
        tools.recognizeText(in: a)
        tools.run(.rotatePDF(90), on: [a]) { _ in }
        tools.cancel()
        #expect(tools.phase == .cancelling)
        try await waitUntil { !tools.isBusy }
        #expect(tools.phase == .idle && notices.current == nil)
        #expect(folder.names == ["a.pdf"])

        var results: [URL] = []
        tools.run(.rotatePDF(90), on: [a]) { results = $0 }
        try await waitUntil { !tools.isBusy }
        #expect(tools.phase == .finished(results) && results.count == 1)
        #expect(notices.current?.text == "파일 작업 완료")
    }

    // MARK: 이미지

    @Test func convertAndResizeKeepAspectOrientationAndOriginal() async throws {
        // 저장된 픽셀은 400x200이지만 회전 정보 때문에 200x400으로 보인다.
        let photo = try image("사진.jpg", .jpeg, width: 400, height: 200, orientation: 6) {
            $0.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            $0.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        }
        let original = try Data(contentsOf: photo)

        let png = try await run(.convertImage(.png), [photo])
        #expect(png.map(\.lastPathComponent) == ["사진.png"])
        let converted = try load(png[0])
        #expect(converted.type == UTType.png.identifier)
        #expect((converted.image.width, converted.image.height) == (200, 400))
        // 왼쪽 절반이 위로 와야 한다.
        let top = try #require(NSBitmapImageRep(cgImage: converted.image).colorAt(x: 100, y: 50))
        #expect(top.redComponent > 0.8)

        let small = try await run(.resizeImage(100), [photo])
        #expect(small.map(\.lastPathComponent) == ["사진 (크기 조절).jpg"])
        let resized = try load(small[0])
        #expect(resized.type == UTType.jpeg.identifier)
        #expect((resized.image.width, resized.image.height) == (50, 100))

        #expect(try Data(contentsOf: photo) == original)
        #expect(try await failure(.resizeImage(400), [photo]).contains("400px"))
    }

    @Test func smallImagesAreSkippedWhenOthersShrink() async throws {
        let big = try image("큰.png", .png, width: 400, height: 200), small = try image("작은.png", .png, width: 50, height: 50)
        let notices = NoticeCenter()
        let tools = FileTools(notices: notices, fallback: downloads.url)
        var results: [URL] = []
        tools.run(.resizeImage(100), on: [small, big]) { results = $0 }
        try await waitUntil { !tools.isBusy }
        #expect(tools.phase == .finished(results, skipped: 1))
        #expect(results.map(\.lastPathComponent) == ["큰 (크기 조절).png"])
        #expect(notices.current?.text == "파일 작업 완료, 1개 건너뜀")
        #expect(try await failure(.resizeImage(400), [small, big]).contains("2개가 모두"))
    }

    @Test func transparencyBecomesWhiteInJPEGAndSurvivesResize() async throws {
        let clear = try image("투명.png", .png, width: 40, height: 40, alpha: true)
        let jpeg = try await run(.convertImage(.jpeg), [clear])
        let color = try #require(NSBitmapImageRep(cgImage: load(jpeg[0]).image).colorAt(x: 20, y: 20))
        #expect(color.redComponent > 0.95 && color.blueComponent > 0.95)
        let small = try await run(.resizeImage(20), [clear])
        #expect(NSBitmapImageRep(cgImage: try load(small[0]).image).colorAt(x: 10, y: 10)?.alphaComponent == 0)
    }

    @Test func unusableImagesAreExplained() async throws {
        #expect(try await failure(.convertImage(.png), [try folder.file("x.jpg", "깨짐")]).contains("손상"))
        let big = try image("big.png", .png, width: 100, height: 100)
        #expect(throws: ToolError.self) { try ImageTools.convert(big, to: .jpeg, in: folder.url, maxPixels: 9_999) }
        #expect(folder.names == ["big.png", "x.jpg"])
    }

    @Test func cmykConvertsToPNG() async throws {
        let context = try #require(CGContext(
            data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceCMYK(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let url = folder.url.appending(path: "cmyk.jpg")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        try #require(CGImageDestinationFinalize(destination))
        #expect(try load(try await run(.convertImage(.png), [url])[0]).image.width == 20)
    }

    @Test func textRecognitionReadsKoreanAndEnglish() async throws {
        let url = try image("글자.png", .png, width: 900, height: 300) { context in
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 900, height: 300))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let font = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 64)]
            ("안녕하세요 노치" as NSString).draw(at: CGPoint(x: 40, y: 170), withAttributes: font)
            ("Hello World" as NSString).draw(at: CGPoint(x: 40, y: 50), withAttributes: font)
            NSGraphicsContext.current = nil
        }
        let text = try await ImageTools.recognizeText(url)
        #expect(text.contains("안녕하세요") && text.contains("Hello"))
        #expect(folder.names == ["글자.png"])
    }

    @Test func recognizedTextIsCopiedOnlyOnRequest() async throws {
        var copied: [String] = []
        let tools = FileTools(fallback: downloads.url, copy: { copied.append($0) }, recognize: { _ in "글" })
        tools.recognizeText(in: folder.url)
        try await waitUntil { tools.phase == .recognized("글") }
        #expect(copied.isEmpty)
        tools.copy("글")
        #expect(copied == ["글"])

        let empty = FileTools(fallback: downloads.url, copy: { _ in }, recognize: { _ in "" })
        empty.recognizeText(in: folder.url)
        try await waitUntil { empty.phase == .failed("이미지에서 글자를 찾지 못했습니다") }
    }

    /// 보관함과 연결한 전체 흐름. 결과는 목록 끝에 더해지고 원래 선택은 유지된다.
    @Test func resultsJoinTheShelf() async throws {
        let data = try TemporaryFolder()
        let tools = FileTools(fallback: downloads.url)
        let shelf = ShelfModule(
            directory: data.url, open: { _ in }, reveal: { _ in },
            tools: (view: { _ in AnyView(EmptyView()) }, stop: tools.cancel))
        shelf.start()
        shelf.receive([try pdf("a.pdf", pages: 1), try pdf("b.pdf", pages: 1)])
        try await waitUntil { shelf.selectedURLs.count == 2 }
        tools.run(.mergePDF, on: shelf.selectedURLs) { shelf.refresh(adding: $0) }
        try await waitUntil { shelf.items.map(\.name) == ["a.pdf", "b.pdf", "a (병합).pdf"] }
        #expect(shelf.selectedItems.map(\.name) == ["a.pdf", "b.pdf"])
    }
}
