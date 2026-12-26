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

    /// 여러 장을 담은 파일.
    private func images(_ name: String, _ type: UTType, _ images: [CGImage], _ properties: [CFString: Any] = [:]) throws -> URL {
        let url = folder.url.appending(path: name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, images.count, nil))
        for image in images { CGImageDestinationAddImage(destination, image, properties as CFDictionary) }
        try #require(CGImageDestinationFinalize(destination))
        return url
    }

    /// 압축해도 작아지지 않는 잡음에 `text`를 적은 그림. 잡음이 없으면 흰 바탕이다.
    private func picture(_ width: Int, _ height: Int, noise: Bool = false, text: String = "") throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if noise {
            let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
            for index in 0..<context.bytesPerRow * height { bytes[index] = .random(in: 0...255) }
        }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (text as NSString).draw(at: CGPoint(x: 40, y: 60), withAttributes: [.font: NSFont.systemFont(ofSize: 64)])
        NSGraphicsContext.current = nil
        return try #require(context.makeImage())
    }

    private func dpi(_ url: URL) throws -> [Double] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight].map { (properties?[$0] as? Double ?? 0).rounded() }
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

    @Test func resultsKeepTheDocumentAttributes() async throws {
        func titled(_ name: String) throws -> URL {
            let url = try pdf(name, pages: 2)
            let document = try #require(PDFDocument(url: url))
            document.documentAttributes = [
                PDFDocumentAttribute.titleAttribute: "\(name) 제목", PDFDocumentAttribute.authorAttribute: "저자",
                PDFDocumentAttribute.keywordsAttribute: ["하나", "둘"],
            ]
            try #require(document.write(to: url))
            return url
        }
        let a = try titled("a.pdf"), b = try titled("b.pdf")
        for (operation, urls) in [
            (FileOperation.extractPDF("2"), [a]), (.splitPDF(nil), [a]), (.rotatePDF(90), [a]), (.mergePDF, [a, b]),
        ] {
            var result = try await run(operation, urls)[0]
            if case .splitPDF = operation { result.append(path: "a 2.pdf") }
            let attributes = try #require(PDFDocument(url: result)?.documentAttributes)
            #expect(attributes[PDFDocumentAttribute.titleAttribute] as? String == "a.pdf 제목", "\(operation)")
            #expect(attributes[PDFDocumentAttribute.authorAttribute] as? String == "저자", "\(operation)")
            #expect(attributes[PDFDocumentAttribute.keywordsAttribute] as? [String] == ["하나", "둘"], "\(operation)")
        }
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

    /// 강제 종료로 남은 숨김 파일은 다음 저장 때 치우되, 이 앱이 만든 오래된 파일이라고 확신할 수 있는 것만 지운다.
    @Test func onlyOldLeftoversOfThisAppAreRemoved() async throws {
        let a = try pdf("a.pdf", pages: 1), id = UUID().uuidString
        func add(_ name: String, days: Double = 2) throws {
            let file = try folder.file(name)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -days * 86_400)], ofItemAtPath: file.path)
        }
        try add(".MyNotch-\(id)")
        let kept = [
            ".MyNotch-\(id.lowercased())x", ".MyNotch-\(UUID().uuidString.lowercased())", ".MyNotch-\(UUID().uuidString).pdf",
            ".MyNotch-", ".MyNotch-메모", "MyNotch-\(UUID().uuidString)", ".mynotch-\(UUID().uuidString)", ".MyNotch-\(id.dropLast())",
        ]
        for name in kept { try add(name) }
        let fresh = ".MyNotch-\(UUID().uuidString)", nested = ".MyNotch-\(UUID().uuidString)", link = ".MyNotch-\(UUID().uuidString)"
        try add(fresh, days: 0.9)
        try add("\(nested)/사용자 파일.txt")
        let target = try folder.file("원본.txt"), old = Date(timeIntervalSinceNow: -200_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: folder.url.appending(path: nested).path)
        try FileManager.default.createSymbolicLink(at: folder.url.appending(path: link), withDestinationURL: target)
        var times = [timeval(tv_sec: Int(old.timeIntervalSince1970), tv_usec: 0), timeval(tv_sec: Int(old.timeIntervalSince1970), tv_usec: 0)]
        try #require(lutimes(folder.url.appending(path: link).path, &times) == 0)

        ToolOutput.removeLeftovers(in: folder.url, owner: getuid() + 1)
        #expect(folder.names.contains(".MyNotch-\(id)"))
        _ = try await run(.rotatePDF(90), [a])
        #expect(Set(folder.names) == Set(kept + [fresh, nested, link, "원본.txt", "a.pdf", "a (회전).pdf"]))
        #expect(FileManager.default.fileExists(atPath: folder.url.appending(path: "\(nested)/사용자 파일.txt").path))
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

    /// 앱은 `stop()`이 끝나면 바로 종료된다. 그 순간에 남은 파일이 없어야 한다.
    @Test func stopRemovesUnfinishedResultsBeforeReturning() async throws {
        // 첫 파일의 결과가 임시 폴더에 생긴 뒤, 읽기를 열면 멈추는 파이프로 작업을 중간에 붙잡는다.
        let temporary = try TemporaryFolder(), pipes = try TemporaryFolder()
        let a = try pdf("a.pdf", pages: 3), pipe = pipes.url.appending(path: "b.pdf")
        try #require(mkfifo(pipe.path, 0o600) == 0)
        let tools = FileTools(fallback: downloads.url, temporary: temporary.url)
        tools.run(.splitPDF(nil), on: [a, pipe]) { _ in }
        try await waitUntil { FileManager.default.subpaths(atPath: temporary.url.path)?.contains { $0.hasSuffix("a 3.pdf") } == true }
        // `stop()`이 취소한 뒤에야 파이프를 놓아준다. 그동안 메인 스레드는 `stop()` 안에 있다.
        withObservationTracking { _ = tools.phase } onChange: {
            Thread.detachNewThread { close(open(pipe.path, O_WRONLY)) }
        }
        tools.stop(timeout: .seconds(60))
        #expect(temporary.names.isEmpty && folder.names == ["a.pdf"] && pipes.names == ["b.pdf"] && downloads.names.isEmpty)
        try await waitUntil { !tools.isBusy }
        #expect(tools.phase == .idle)
    }

    /// 멈추지 않는 작업 때문에 종료가 막히지 않고, 그래도 임시 폴더는 치운다.
    @Test func stopDoesNotWaitForever() async throws {
        let temporary = try TemporaryFolder(), mine = try temporary.file("MyNotch-내 파일")
        let pipe = folder.url.appending(path: "a.pdf")
        try #require(mkfifo(pipe.path, 0o600) == 0)
        let tools = FileTools(fallback: downloads.url, temporary: temporary.url)
        tools.run(.rotatePDF(90), on: [pipe]) { _ in }
        try await waitUntil { temporary.names.count == 2 }
        let start = ContinuousClock.now
        tools.stop(timeout: .milliseconds(100))
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(temporary.names == [mine.lastPathComponent])
        close(open(pipe.path, O_WRONLY))
        try await waitUntil { !tools.isBusy }
    }

    // MARK: 선택과 결과

    @Test func resultsBelongToTheFilesTheyCameFrom() async throws {
        let a = try pdf("a.pdf", pages: 1), b = try pdf("b.pdf", pages: 1)
        let tools = FileTools(fallback: downloads.url)
        tools.run(.extractPDF("9"), on: [a]) { _ in }
        #expect(tools.phase(for: [b]) == .running(progress: 0))
        try await waitUntil { !tools.isBusy }
        guard case .failed = tools.phase(for: [a]) else { Issue.record("오류가 보여야 함"); return }
        #expect(tools.phase(for: [b]) == .idle && tools.phase(for: [a, b]) == .idle)

        var results: [URL] = []
        tools.run(.rotatePDF(90), on: [b]) { results = $0 }
        try await waitUntil { !tools.isBusy }
        #expect(tools.phase(for: [b]) == .finished(results) && results.count == 1)
        #expect(tools.phase(for: [a]) == .idle)
    }

    // MARK: 이미지

    @Test func everyTIFFPageIsConvertedAndResized() async throws {
        let scan = try images("스캔.tiff", .tiff, [picture(400, 300), picture(100, 50), picture(300, 300)])
        let original = try Data(contentsOf: scan)
        try folder.file("스캔 2.png", "내 파일")

        let converted = try await run(.convertImage(.png), [scan])
        #expect(converted.map(\.lastPathComponent) == ["스캔 1.png", "스캔 2 2.png", "스캔 3.png"])
        #expect(try converted.map { try load($0).image.width } == [400, 100, 300])

        // 이미 작은 쪽도 빠뜨리지 않고 그 크기 그대로 담는다.
        let resized = try await run(.resizeImage(200), [scan])
        #expect(resized.map(\.lastPathComponent) == ["스캔 (크기 조절) 1.jpg", "스캔 (크기 조절) 2.jpg", "스캔 (크기 조절) 3.jpg"])
        #expect(try resized.map { try load($0).image.width } == [200, 100, 200])
        #expect(try Data(contentsOf: scan) == original)
        #expect(try Data(contentsOf: folder.url.appending(path: "스캔 2.png")) == Data("내 파일".utf8))
        #expect(try await failure(.resizeImage(400), [scan]).contains("400px"))
    }

    @Test func textOfEveryTIFFPageIsRead() async throws {
        let scan = try images("scan.tiff", .tiff, [
            picture(900, 200, text: "First page"), picture(900, 200), picture(900, 200, text: "Second sheet"),
        ])
        #expect(try await ImageTools.recognizeText(scan) == "First page\n\nSecond sheet")
    }

    @Test func animatedImagesSayOnlyTheFirstFrameWasUsed() async throws {
        let gif = try images("움직임.gif", .gif, [picture(400, 300), picture(400, 300, noise: true)])
        let still = try images("그림.gif", .gif, [picture(400, 300)])
        let notices = NoticeCenter()
        let tools = FileTools(notices: notices, fallback: downloads.url, recognize: { _ in "글" })
        for operation in [FileOperation.convertImage(.png), .resizeImage(100)] {
            var results: [URL] = []
            tools.run(operation, on: [gif, still]) { results = $0 }
            try await waitUntil { !tools.isBusy }
            #expect(tools.phase == .finished(results, firstFrameOnly: 1) && results.count == 2)
            #expect(notices.current?.text == "파일 작업 완료, 1개는 첫 장면만 사용")
        }
        tools.recognizeText(in: gif)
        try await waitUntil { !tools.isBusy }
        #expect(tools.phase == .recognized("글", firstFrameOnly: true))
        tools.recognizeText(in: still)
        try await waitUntil { !tools.isBusy }
        #expect(tools.phase == .recognized("글"))

        let empty = FileTools(fallback: downloads.url, recognize: { _ in "" })
        empty.recognizeText(in: gif)
        try await waitUntil { empty.phase == .failed("이미지의 첫 장면에서 글자를 찾지 못했습니다") }
    }

    @Test func resolutionSurvivesConvertAndResize() async throws {
        for (name, type) in [("a.jpg", UTType.jpeg), ("b.png", .png), ("c.tiff", .tiff)] {
            let url = try images(name, type, [picture(400, 300)], [kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300])
            for operation in [FileOperation.convertImage(.png), .convertImage(.jpeg), .resizeImage(133)] {
                #expect(try dpi(try await run(operation, [url])[0]) == [300, 300], "\(name) \(operation)")
            }
        }
        #expect(try dpi(try await run(.convertImage(.png), [images("d.png", .png, [picture(40, 30)])])[0]) == [0, 0])
    }

    /// 팩스처럼 가로와 세로의 해상도가 다른 이미지. 인쇄 크기인 2x3인치가 그대로여야 한다.
    @Test func unevenResolutionKeepsThePrintedSize() async throws {
        let uneven: [CFString: Any] = [kCGImagePropertyDPIWidth: 200, kCGImagePropertyDPIHeight: 100]
        for (name, type) in [("a.jpg", UTType.jpeg), ("b.tiff", .tiff)] {
            for orientation in [1, 6] {
                let url = try images("\(orientation)\(name)", type, [picture(400, 300)],
                                     uneven.merging([kCGImagePropertyOrientation: orientation]) { $1 })
                let result = try await run(.convertImage(.png), [url])[0]
                let image = try load(result).image, dpi = try dpi(result)
                let inches = [Double(image.width) / dpi[0], Double(image.height) / dpi[1]]
                let expected: [Double] = orientation == 1 ? [2, 3] : [3, 2]
                #expect(zip(inches, expected).allSatisfy { abs($0 - $1) < 0.05 }, "\(name) \(orientation) \(inches)")
            }
        }
    }

    @Test func truncatedImagesAreRejected() async throws {
        for (name, type) in [("a.jpg", UTType.jpeg), ("b.png", .png), ("c.heic", .heic), ("d.tiff", .tiff), ("e.gif", .gif)] {
            let whole = try images(name, type, [picture(400, 300, noise: true)])
            let data = try Data(contentsOf: whole)
            // 뒤에 다른 데이터가 붙은 온전한 파일은 그대로 읽는다.
            try (data + Data(repeating: 7, count: 100)).write(to: whole)
            #expect(try load(try await run(.convertImage(.png), [whole])[0]).image.width == 400, "\(name)")
            for percent in [50, 95] {
                let cut = folder.url.appending(path: "\(percent)\(name)")
                try data.prefix(data.count * percent / 100).write(to: cut)
                for operation in [FileOperation.convertImage(.png), .resizeImage(100)] {
                    #expect(try await failure(operation, [cut]).contains("손상"), "\(percent) \(name)")
                }
                await #expect(throws: ToolError.self, "\(percent) \(name)") { try await ImageTools.recognizeText(cut) }
            }
        }
    }

    /// 압축하지 않은 회색 TIFF. 목차가 앞에 있어 뒤가 잘려도 ImageIO는 온전한 것처럼 읽는다. `lengths`는 조각마다 적을 길이다.
    private func tiff(bigEndian: Bool, tiled: Bool = false, lengths: UInt32? = nil) -> Data {
        // 64x48을 16행짜리 strip 셋이나 32x16짜리 tile 여섯으로 나눈다. 모든 조각의 합은 같다.
        let pieces = tiled ? 6 : 3, bytes = 64 * 48 / pieces
        var data = Data(bigEndian ? "MM".utf8 : "II".utf8)
        func add(_ value: UInt32, _ count: Int) {
            let bytes = (0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
            data += bigEndian ? bytes.reversed() : bytes
        }
        let shape: [(UInt32, UInt32)] = tiled ? [(322, 32), (323, 16)] : [(278, 16)]
        let tags: [(UInt32, UInt32)] = [(256, 64), (257, 48), (258, 8), (259, 1), (262, 1), (277, 1)] + shape
        let arrays = UInt32(8 + 2 + (tags.count + 2) * 12 + 4), pixels = arrays + UInt32(pieces * 8)
        add(42, 2); add(8, 4); add(UInt32(tags.count + 2), 2)
        for (tag, value) in tags { add(tag, 2); add(4, 2); add(1, 4); add(value, 4) }
        for (tag, offset) in [(UInt32(tiled ? 324 : 273), arrays), (UInt32(tiled ? 325 : 279), arrays + UInt32(pieces * 4))] {
            add(tag, 2); add(4, 2); add(UInt32(pieces), 4); add(offset, 4)
        }
        add(0, 4)
        for index in 0..<pieces { add(pixels + UInt32(index * bytes), 4) }
        for _ in 0..<pieces { add(lengths ?? UInt32(bytes), 4) }
        return data + Data(repeating: 200, count: 64 * 48)
    }

    /// 압축하지 않은 24비트 BMP. 가로 63픽셀이라 행마다 채움이 3바이트 있다. `fileSize`는 헤더에 적을 파일 크기다.
    private func bmp(height: Int32 = 48, fileSize: UInt32 = 0, old: Bool = false) -> Data {
        var data = Data("BM".utf8)
        func add(_ value: Int, _ count: Int) { data += (0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        add(Int(fileSize), 4); add(0, 4); add(14 + (old ? 12 : 40), 4)
        if old {
            add(12, 4); add(63, 2); add(Int(height), 2); add(1, 2); add(24, 2)
        } else {
            add(40, 4); add(63, 4); add(Int(height), 4); add(1, 2); add(24, 2)
            for _ in 0..<6 { add(0, 4) }
        }
        return data + Data(repeating: 200, count: 192 * 48)
    }

    @Test func uncompressedImagesWithMissingPixelsAreRejected() async throws {
        let samples: [(name: String, data: Data, padding: Int)] = [
            ("little.tiff", tiff(bigEndian: false), 0), ("big.tiff", tiff(bigEndian: true), 0),
            ("tile.tiff", tiff(bigEndian: false, tiled: true), 0), ("tileBig.tiff", tiff(bigEndian: true, tiled: true), 0),
            // 조각의 길이를 0이나 너무 큰 값으로 적은 파일도 픽셀은 온전하다.
            ("zero.tiff", tiff(bigEndian: false, lengths: 0), 0), ("huge.tiff", tiff(bigEndian: true, lengths: .max), 0),
            // 파일 크기를 0이나 틀린 값으로 적은 BMP, 위에서 아래로 저장한 BMP, 옛 헤더.
            ("a.bmp", bmp(), 3), ("b.bmp", bmp(fileSize: 7), 3), ("c.bmp", bmp(fileSize: .max), 3), ("d.bmp", bmp(height: -48), 3),
            ("e.bmp", bmp(old: true), 3),
        ]
        for (name, data, padding) in samples {
            let whole = folder.url.appending(path: name)
            // 뒤에 다른 데이터가 붙었거나 마지막 행의 채움만 없는 파일은 온전하다.
            for data in [data, data + Data(count: 100), data.dropLast(padding)] {
                try data.write(to: whole)
                let image = try load(try await run(.convertImage(.png), [whole])[0]).image
                #expect(image.width == (name.hasSuffix("bmp") ? 63 : 64) && image.height == 48, "\(name)")
            }
            for missing in [padding + 1, data.count / 20, data.count / 2] {
                let cut = folder.url.appending(path: "cut-\(name)")
                try data.dropLast(missing).write(to: cut)
                #expect(try await failure(.convertImage(.png), [cut]).contains("손상"), "\(missing) \(name)")
            }
        }
    }

    /// 헤더의 어느 값이 손상돼도 넘침이나 범위 밖 읽기로 앱이 멈추지 않아야 한다.
    @Test func damagedImageHeadersNeverCrash() throws {
        let file = folder.url.appending(path: "x")
        for data in [tiff(bigEndian: false), tiff(bigEndian: true, tiled: true), bmp(), bmp(old: true)] {
            for offset in 0..<180 {
                for (value, count) in [(UInt8.max, 1), (.max, 4), (.max, 8), (0x80, 1), (0, 4)] as [(UInt8, Int)] {
                    var damaged = Data(data.prefix(400))
                    damaged.replaceSubrange(offset..<offset + count, with: Data(repeating: value, count: count))
                    try damaged.write(to: file)
                    _ = try ImageTools.isTruncatedTIFF(ByteReader(file), pages: 3)
                    _ = try ImageTools.isTruncatedBMP(ByteReader(file))
                }
            }
            for length in 0..<180 {
                try data.prefix(length).write(to: file)
                #expect(try data[0] == 0x42 ? ImageTools.isTruncatedBMP(ByteReader(file)) : ImageTools.isTruncatedTIFF(ByteReader(file), pages: 1))
            }
        }
    }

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
            tools: (view: { _ in AnyView(EmptyView()) }, stop: { tools.stop() }))
        shelf.start()
        shelf.receive([try pdf("a.pdf", pages: 1), try pdf("b.pdf", pages: 1)])
        try await waitUntil { shelf.selectedURLs.count == 2 }
        tools.run(.mergePDF, on: shelf.selectedURLs) { shelf.refresh(adding: $0) }
        try await waitUntil { shelf.items.map(\.name) == ["a.pdf", "b.pdf", "a (병합).pdf"] }
        #expect(shelf.selectedItems.map(\.name) == ["a.pdf", "b.pdf"])
    }
}
