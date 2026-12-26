import ImageIO
import UniformTypeIdentifiers
import Vision

/// 각 함수는 원본을 읽기만 하고 결과를 `folder` 안에 쓴다.
/// 회전 정보는 픽셀에 반영하고, 위치를 포함한 촬영 정보는 결과에 넣지 않는다.
nonisolated enum ImageTools {
    /// 압축을 풀면 약 800MB가 되는 크기.
    static let maxPixels = 200_000_000

    /// TIFF는 모든 쪽을, 다른 형식은 첫 장면만 쓴다. 여러 쪽이면 쪽마다 번호를 붙인 파일이 된다.
    static func convert(_ url: URL, to type: UTType, in folder: URL, maxPixels: Int = maxPixels) throws -> [ToolOutput] {
        let pages = try open(url)
        guard pages.allSatisfy({ $0.width * $0.height <= maxPixels }) else {
            throw ToolError(L10n.tr("이미지가 너무 큽니다. 먼저 크기를 줄여 주세요: %@", url.lastPathComponent))
        }
        return try write(pages, of: url, suffix: "", in: folder) { page in (try page.image(longestEdge: page.longestEdge), type) }
    }

    /// PNG는 PNG로, 나머지는 JPEG로 저장한다. 투명한 이미지는 투명도를 지키려고 PNG로 저장한다.
    /// 여러 쪽 중 이미 작은 쪽은 그 크기 그대로 담는다.
    static func resize(_ url: URL, longestEdge: Int, in folder: URL) throws -> [ToolOutput] {
        let pages = try open(url)
        let current = pages.map(\.longestEdge).max() ?? 0
        guard longestEdge < current else {
            throw ToolError(
                L10n.tr("긴 변이 이미 %lldpx입니다. 더 작은 값을 입력해 주세요: %@", current, url.lastPathComponent), isSkippable: true)
        }
        return try write(pages, of: url, suffix: L10n.tr(" (크기 조절)"), in: folder) { page in
            let edge = min(longestEdge, page.longestEdge)
            let scale = Double(edge) / Double(page.longestEdge)
            guard Double(page.width * page.height) * scale * scale <= Double(maxPixels) else {
                throw ToolError(L10n.tr("결과 이미지가 너무 큽니다. 더 작은 값을 입력해 주세요"))
            }
            let image = try page.image(longestEdge: edge)
            return (image, page.isPNG || image.hasAlpha ? .png : .jpeg)
        }
    }

    /// 읽은 글자가 없으면 빈 문자열. 쪽 사이에는 빈 줄을 넣는다.
    static func recognizeText(_ url: URL) async throws -> String {
        var texts: [String] = []
        for page in try open(url) {
            try Task.checkCancellation()
            // 긴 스크린샷도 글자가 뭉개지지 않도록 긴 변이 아니라 전체 픽셀 수로 제한한다.
            let scale = min(1, (40_000_000 / Double(page.width * page.height)).squareRoot())
            let image = try page.image(longestEdge: max(1, Int(Double(page.longestEdge) * scale)))
            try Task.checkCancellation()
            var request = RecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = L10n.isEnglish
                ? [Locale.Language(identifier: "en-US"), Locale.Language(identifier: "ko-KR")]
                : [Locale.Language(identifier: "ko-KR"), Locale.Language(identifier: "en-US")]
            let lines = try await request.perform(on: image)
            texts.append(lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n"))
        }
        try Task.checkCancellation()
        return texts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// 움직이는 GIF처럼 장면이 여럿이지만 첫 장면만 쓰는 이미지인지.
    static func usesFirstFrameOnly(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(source) > 1 && !source.has(.tiff)
    }

    /// 이미지 한 장. TIFF는 쪽마다 하나다.
    private struct Page {
        let name: String
        let source: CGImageSource
        let index: Int
        let width: Int
        let height: Int
        let properties: [CFString: Any]
        var longestEdge: Int { max(width, height) }
        var isPNG: Bool { source.has(.png) }

        init(_ name: String, _ source: CGImageSource, _ index: Int) throws {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
            else { throw ToolError(L10n.tr("손상됐거나 지원하지 않는 이미지입니다: %@", name)) }
            (self.name, self.source, self.index, self.width, self.height) = (name, source, index, width, height)
            self.properties = properties
        }

        /// 원본 전체를 펼치지 않고 필요한 크기로 읽고, 회전 정보를 반영한다.
        func image(longestEdge: Int) throws -> CGImage {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: longestEdge,
            ] as CFDictionary) else { throw ToolError(L10n.tr("이미지가 손상되어 읽을 수 없습니다: %@", name)) }
            return image
        }

        /// `image(longestEdge:)`로 읽은 `image`에 적을 해상도. 원본에 없으면 비어 있다.
        func resolution(of image: CGImage) -> [CFString: Any] {
            guard var x = properties[kCGImagePropertyDPIWidth] as? Double,
                  var y = properties[kCGImagePropertyDPIHeight] as? Double, x > 0, y > 0 else { return [:] }
            if x != y {
                var (width, height) = (Double(width), Double(height))
                if (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 { (width, height, x, y) = (height, width, y, x) }
                // 가로와 세로의 해상도가 다르면 ImageIO가 형식에 따라 비율을 맞춰 늘리거나 줄인다. 그만큼 해상도도 고친다.
                let scale = Double(max(image.width, image.height)) / max(width, height)
                x *= Double(image.width) / width / scale
                y *= Double(image.height) / height / scale
            }
            return [kCGImagePropertyDPIWidth: x, kCGImagePropertyDPIHeight: y]
        }
    }

    private static func open(_ url: URL) throws -> [Page] {
        let name = url.lastPathComponent
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw ToolError(L10n.tr("파일이 없거나 읽을 권한이 없습니다: %@", name))
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0
        else { throw ToolError(L10n.tr("손상됐거나 지원하지 않는 이미지입니다: %@", name)) }
        let count = source.has(.tiff) ? CGImageSourceGetCount(source) : 1
        let pages = try (0..<count).map { try Page(count > 1 ? L10n.tr("%@ %lld쪽", name, $0 + 1) : name, source, $0) }
        guard try !isTruncated(url, source, pages[0]) else {
            throw ToolError(L10n.tr("이미지가 손상되어 뒷부분이 없습니다: %@", name))
        }
        return pages
    }

    /// 뒷부분이 잘린 파일인지. ImageIO는 잘린 이미지도 빈 곳을 채워 온전한 것처럼 돌려주고, 상태도 완료라고 한다.
    /// ponytail: 압축하지 않은 TIFF와 BMP는 알아내지 못한다. 필요해지면 TIFF의 strip 위치와 BMP의 파일 크기를 확인한다.
    private static func isTruncated(_ url: URL, _ source: CGImageSource, _ page: Page) throws -> Bool {
        if source.has(.jpeg) {
            // JPEG는 축소하지 않고 끝까지 읽은 뒤에만 상태가 바뀐다. 너무 큰 이미지는 메모리를 아끼려고 줄여 읽는다.
            return autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return true }
                var options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
                if page.width * page.height > maxPixels { options[kCGImageSourceSubsampleFactor] = 8 }
                let image = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
                return image == nil || CGImageSourceGetStatusAtIndex(source, 0) == .statusUnexpectedEOF
            }
        }
        // PNG와 HEIC는 길이가 적힌 조각이 이어진 형식이므로, 적힌 만큼 파일에 있는지 본다.
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        var offset: UInt64 = page.isPNG ? 8 : 0
        while offset + 8 <= size {
            try file.seek(toOffset: offset)
            guard let head = try file.read(upToCount: 16).map(Array.init), head.count >= 8 else { return true }
            func number(_ bytes: ArraySlice<UInt8>) -> UInt64 { bytes.reduce(0) { $0 << 8 | UInt64($1) } }
            let kind = String(decoding: head[4..<8], as: UTF8.self)
            var length = number(head[0..<4])
            if page.isPNG {
                if kind == "IEND" { return false }
                length += 12
            } else {
                if offset == 0, kind != "ftyp" { return false }
                if length == 1, head.count == 16 { length = number(head[8..<16]) }
                // 0은 파일 끝까지라는 뜻이다.
                guard length >= 8 else { return false }
            }
            // 온전한 파일 뒤에 다른 데이터가 붙은 HEIC도 있으므로 이미지 데이터가 모자랄 때만 잘린 것으로 본다.
            guard length <= size - offset else { return page.isPNG || kind == "mdat" }
            offset += length
        }
        return page.isPNG
    }

    private static func write(
        _ pages: [Page], of url: URL, suffix: String, in folder: URL, render: (Page) throws -> (CGImage, UTType)
    ) throws -> [ToolOutput] {
        try pages.enumerated().map { index, page in
            try Task.checkCancellation()
            return try autoreleasepool {
                let (image, type) = try render(page)
                let file = try write(image, as: type, resolution: page.resolution(of: image), in: folder)
                let number = pages.count > 1 ? " " + ToolOutput.number(index, of: pages.count) : ""
                return ToolOutput(temporary: file, original: url, suffix: suffix + number, ext: type.fileExtension)
            }
        }
    }

    private static func write(_ image: CGImage, as type: UTType, resolution: [CFString: Any], in folder: URL) throws -> URL {
        try Task.checkCancellation()
        let file = folder.appending(path: UUID().uuidString)
        // JPEG에는 투명도가 없어 그대로 저장하면 투명한 곳이 검게 나온다.
        let image = type == .jpeg && image.hasAlpha ? try flattened(image) : image
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil) else {
            throw ToolError(L10n.tr("결과 이미지를 만들지 못했습니다"))
        }
        let properties = resolution.merging([kCGImageDestinationLossyCompressionQuality: 0.9]) { $1 }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ToolError(L10n.tr("결과 이미지를 만들지 못했습니다. 저장 공간을 확인해 주세요"))
        }
        return file
    }

    private static func flattened(_ image: CGImage) throws -> CGImage {
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ToolError(L10n.tr("이미지가 너무 큽니다")) }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.draw(image, in: frame)
        guard let result = context.makeImage() else { throw ToolError(L10n.tr("이미지가 너무 큽니다")) }
        return result
    }
}

private extension CGImageSource {
    nonisolated func has(_ type: UTType) -> Bool { CGImageSourceGetType(self) as String? == type.identifier }
}

private extension CGImage {
    nonisolated var hasAlpha: Bool { ![.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo) }
}

private extension UTType {
    nonisolated var fileExtension: String { self == .png ? "png" : "jpg" }
}
