import PDFKit

/// 각 함수는 원본을 읽기만 하고 결과를 `folder` 안에 쓴다. 진행률은 0에서 1까지다.
nonisolated enum PDFTools {
    typealias Progress = @Sendable (Double) -> Void

    static func merge(_ urls: [URL], in folder: URL, progress: @escaping Progress) throws -> ToolOutput {
        let sources = try urls.map(open)
        let pages = sources.flatMap { source in (0..<source.pageCount).map { (source, $0) } }
        let file = folder.appending(path: UUID().uuidString)
        try write(pages, to: file, progress: progress)
        return ToolOutput(temporary: file, original: urls[0], suffix: L10n.tr(" (병합)"), ext: "pdf")
    }

    static func rotate(_ url: URL, by degrees: Int, in folder: URL, progress: @escaping Progress) throws -> ToolOutput {
        let source = try open(url)
        for index in 0..<source.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                let page = try page(index, of: source)
                page.rotation = (page.rotation + degrees + 360) % 360
            }
        }
        let file = folder.appending(path: UUID().uuidString)
        try save(source, to: file, progress: progress)
        return ToolOutput(temporary: file, original: url, suffix: L10n.tr(" (회전)"), ext: "pdf")
    }

    static func extract(_ url: URL, pages text: String, in folder: URL, progress: @escaping Progress) throws -> ToolOutput {
        let source = try open(url)
        let pages = try ranges(text, pageCount: source.pageCount).joined()
        let file = folder.appending(path: UUID().uuidString)
        try write(pages.map { (source, $0 - 1) }, to: file, progress: progress)
        return ToolOutput(temporary: file, original: url, suffix: L10n.tr(" (추출)"), ext: "pdf")
    }

    /// 파일이 많을 수 있어 새 폴더 하나에 담는다. `text`가 `nil`이면 한 쪽씩 나눈다.
    static func split(_ url: URL, ranges text: String?, in folder: URL, progress: @escaping Progress) throws -> ToolOutput {
        let source = try open(url)
        let parts = try text.map { try ranges($0, pageCount: source.pageCount) }
            ?? (1...source.pageCount).map { $0...$0 }
        let output = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        for (index, part) in parts.enumerated() {
            try autoreleasepool {
                let number = ToolOutput.number(index, of: parts.count)
                let label = text == nil ? "" : part.count == 1 ? L10n.tr(" (%lld쪽)", part.lowerBound) : L10n.tr(" (%lld-%lld쪽)", part.lowerBound, part.upperBound)
                let file = folder.appending(path: UUID().uuidString)
                try write(part.map { (source, $0 - 1) }, to: file, progress: { _ in })
                // 긴 이름이 폴더와 파일에 겹치면 전체 경로가 시스템 한도(1024바이트)를 넘어 열 수 없게 된다.
                _ = try ToolOutput(temporary: file, original: url, suffix: " \(number)\(label)", ext: "pdf")
                    .place(in: output, limit: 30)
            }
            progress(Double(index + 1) / Double(parts.count))
        }
        return ToolOutput(temporary: output, original: url, suffix: L10n.tr(" (분할)"), ext: "")
    }

    /// "1-3, 5"를 읽는다. 쪽 번호는 1부터이고, 적은 순서를 지킨다.
    static func ranges(_ text: String, pageCount: Int) throws -> [ClosedRange<Int>] {
        guard !text.allSatisfy(\.isWhitespace) else { throw ToolError(L10n.tr("쪽 범위를 입력해 주세요. 예: 1-3, 5")) }
        return try text.split(separator: ",", omittingEmptySubsequences: false).map { part in
            let part = part.trimmingCharacters(in: .whitespaces)
            let ends = part.split(omittingEmptySubsequences: false, whereSeparator: { "-–~".contains($0) })
                .map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard ends.count <= 2, let first = ends.first ?? nil, let last = ends.last ?? nil else {
                throw ToolError(part.isEmpty ? L10n.tr("쉼표 사이에 쪽 번호가 없습니다. 예: 1-3, 5") : L10n.tr("‘%@’을(를) 읽을 수 없습니다. 예: 1-3, 5", part))
            }
            guard first <= last else { throw ToolError(L10n.tr("‘%@’은(는) 앞 번호가 더 큽니다", part)) }
            guard first >= 1, last <= pageCount else { throw ToolError(L10n.tr("‘%@’은(는) 범위를 벗어납니다. 이 PDF는 %lld쪽입니다", part, pageCount)) }
            return first...last
        }
    }

    private static func open(_ url: URL) throws -> PDFDocument {
        let name = url.lastPathComponent
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw ToolError(L10n.tr("파일이 없거나 읽을 권한이 없습니다: %@", name))
        }
        guard let document = PDFDocument(url: url) else {
            throw ToolError(L10n.tr("손상됐거나 PDF가 아닌 파일입니다: %@", name))
        }
        guard !document.isLocked else { throw ToolError(L10n.tr("암호가 걸린 PDF는 처리할 수 없습니다: %@", name)) }
        guard document.allowsDocumentAssembly else { throw ToolError(L10n.tr("편집이 제한된 PDF입니다: %@", name)) }
        guard document.pageCount > 0 else { throw ToolError(L10n.tr("쪽이 없는 PDF입니다: %@", name)) }
        return document
    }

    private static func page(_ index: Int, of document: PDFDocument) throws -> PDFPage {
        guard let page = document.page(at: index) else { throw ToolError(L10n.tr("%lld쪽이 손상되어 읽을 수 없습니다", index + 1)) }
        return page
    }

    /// 문서 안의 링크와 목차는 새 쪽을 가리키게 고치고, 결과에 없는 쪽을 가리키면 뺀다.
    private static func write(_ pages: [(PDFDocument, Int)], to file: URL, progress: @escaping Progress) throws {
        let output = PDFDocument()
        // 제목과 저자. 여러 문서를 합치면 첫 문서의 것을 쓴다.
        output.documentAttributes = pages.first?.0.documentAttributes
        /// 원본의 쪽마다 결과에 들어간 쪽. 여러 번 넣었으면 처음 것. 키가 유효하도록 원본도 붙잡아 둔다.
        var placed: [ObjectIdentifier: (original: PDFPage, copy: PDFPage)] = [:]
        var links: [(PDFAnnotation, PDFDestination)] = []
        for (source, index) in pages {
            try Task.checkCancellation()
            try autoreleasepool {
                // 같은 쪽을 두 번 넣을 수 있고, 원본 문서에서 쪽을 떼어 내지 않도록 복사본을 넣는다.
                let original = try page(index, of: source)
                guard let copy = original.copy() as? PDFPage else {
                    throw ToolError(L10n.tr("%lld쪽을 복사하지 못했습니다", index + 1))
                }
                // PDFKit은 링크의 목적지를 처음 읽을 때 찾는다. 결과에 넣은 뒤에는 원본의 쪽을 찾지 못하므로 먼저 읽는다.
                links += copy.annotations.compactMap { link in link.destination.map { (link, $0) } }
                output.insert(copy, at: output.pageCount)
                if placed[ObjectIdentifier(original)] == nil { placed[ObjectIdentifier(original)] = (original, copy) }
            }
        }

        func moved(_ old: PDFDestination?) -> PDFDestination? {
            guard let old, let target = old.page.flatMap({ placed[ObjectIdentifier($0)] }) else { return nil }
            let new = PDFDestination(page: target.copy, at: old.point)
            new.zoom = old.zoom
            return new
        }
        /// 가리키던 쪽이 빠진 항목은 하위 항목이 남아 있을 때만 제목으로 둔다.
        func moved(_ old: PDFOutline) -> PDFOutline? {
            let new = PDFOutline()
            new.label = old.label
            for index in 0..<old.numberOfChildren {
                if let child = old.child(at: index).flatMap(moved) { new.insertChild(child, at: new.numberOfChildren) }
            }
            new.isOpen = old.isOpen
            if let destination = moved(old.destination) {
                new.destination = destination
            } else if new.numberOfChildren == 0 {
                return nil
            }
            return new
        }

        for (link, destination) in links {
            if let destination = moved(destination) {
                link.action = PDFActionGoTo(destination: destination)
            } else {
                link.page?.removeAnnotation(link)
            }
        }
        let outline = PDFOutline()
        var sources: [PDFDocument] = []
        for (source, _) in pages where !sources.contains(where: { $0 === source }) {
            try Task.checkCancellation()
            sources.append(source)
            guard let root = source.outlineRoot else { continue }
            for index in 0..<root.numberOfChildren {
                if let child = root.child(at: index).flatMap(moved) { outline.insertChild(child, at: outline.numberOfChildren) }
            }
        }
        if outline.numberOfChildren > 0 { output.outlineRoot = outline }
        try save(output, to: file, progress: progress)
    }

    /// PDFKit의 저장은 중간에 멈출 수 없다. 취소하면 저장이 끝난 뒤 결과를 버린다.
    private static func save(_ document: PDFDocument, to file: URL, progress: @escaping Progress) throws {
        try Task.checkCancellation()
        let count = document.pageCount
        let observer = NotificationCenter.default.addObserver(
            forName: .PDFDocumentDidEndPageWrite, object: document, queue: nil
        ) { note in
            if let index = note.userInfo?["PDFDocumentPageIndex"] as? Int { progress(Double(index + 1) / Double(count)) }
        }
        let saved = document.write(to: file)
        NotificationCenter.default.removeObserver(observer)
        try Task.checkCancellation()
        guard saved, PDFDocument(url: file)?.pageCount == count else {
            throw ToolError(L10n.tr("결과 PDF를 만들지 못했습니다. 저장 공간을 확인해 주세요"))
        }
    }
}
