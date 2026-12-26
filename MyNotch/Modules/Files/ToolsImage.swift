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
    private static func isTruncated(_ url: URL, _ source: CGImageSource, _ page: Page) throws -> Bool {
        if source.has(.tiff) { return try isTruncatedTIFF(ByteReader(url), pages: CGImageSourceGetCount(source)) }
        if source.has(.bmp) { return try isTruncatedBMP(ByteReader(url)) }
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

    /// 쪽마다 이미지 조각(strip이나 tile)의 위치와 길이를 파일 크기와 견준다.
    /// ponytail: 4GB가 넘는 이미지에 쓰는 BigTIFF와 조각이 백만 개를 넘는 쪽은 확인하지 않는다. 필요해지면 8바이트 위치를 읽는다.
    static func isTruncatedTIFF(_ file: ByteReader, pages: Int) throws -> Bool {
        guard let header = try file.bytes(at: 0, count: 8) else { return true }
        let big = header[0] == 0x4D
        guard header.number(2, 2, bigEndian: big) == 42 else { return false }
        var directory = header.number(4, 4, bigEndian: big)
        for _ in 0..<pages where directory != 0 {
            guard let head = try file.bytes(at: directory, count: 2) else { return true }
            let count = Int(head.number(0, 2, bigEndian: big))
            guard let entries = try file.bytes(at: directory + 2, count: count * 12 + 4) else { return true }
            directory = entries.number(count * 12, 4, bigEndian: big)

            /// 태그의 값. 태그가 없거나 정수가 아니거나 너무 많으면 비어 있고, 파일에 다 들어 있지 않으면 `nil`이다.
            func values(_ tag: UInt64) throws -> [UInt64]? {
                guard let entry = (0..<count).first(where: { entries.number($0 * 12, 2, bigEndian: big) == tag }).map({ $0 * 12 }),
                      let width = [3: 2, 4: 4][entries.number(entry + 2, 2, bigEndian: big)],
                      case let length = Int(entries.number(entry + 4, 4, bigEndian: big)), length <= 1_000_000 else { return [] }
                // 4바이트에 들어가는 값은 위치 대신 그 자리에 적혀 있다.
                let bytes = width * length <= 4 ? Array(entries[entry + 8..<entry + 12])
                    : try file.bytes(at: entries.number(entry + 8, 4, bigEndian: big), count: width * length)
                return bytes.map { bytes in (0..<length).map { bytes.number($0 * width, width, bigEndian: big) } }
            }
            guard let width = try values(256), let height = try values(257), let bits = try values(258), let compression = try values(259),
                  let samples = try values(277), let planar = try values(284), let rows = try values(278),
                  let tileWidth = try values(322), let tileHeight = try values(323),
                  let offsets = try values(tileWidth.isEmpty ? 273 : 324), let lengths = try values(tileWidth.isEmpty ? 279 : 325)
            else { return true }

            let perPixel = planar.first == 2 ? bits.first ?? 1
                : bits.count > 1 ? bits.reduce(0, +) : (bits.first ?? 1).timesOrMax(samples.first ?? 1)
            let rowBytes = (tileWidth.first ?? width.first ?? 0).timesOrMax(perPixel).dividedRoundingUp(by: 8)
            let total = height.first ?? 0, perPiece = tileHeight.first ?? min(rows.first ?? total, total)
            for (index, offset) in offsets.enumerated() where offset != 0 {
                var needed = index < lengths.count ? lengths[index] : 0
                if compression.first ?? 1 == 1 {
                    // 길이를 0이나 너무 큰 값으로 적은 온전한 파일도 있으므로, 실제로 필요한 만큼만 본다.
                    var rows = perPiece
                    if tileHeight.isEmpty, perPiece > 0 {
                        let start = (UInt64(index) % total.dividedRoundingUp(by: perPiece)) * perPiece
                        rows = min(perPiece, total - start)
                    }
                    let expected = rowBytes.timesOrMax(rows)
                    needed = needed == 0 ? expected : min(needed, expected)
                }
                guard file.contains(offset, count: needed) else { return true }
            }
        }
        return false
    }

    /// 헤더에 적힌 파일 크기는 틀린 채로도 잘 열리는 파일이 많아 보지 않고, 픽셀이 다 있는지만 본다.
    /// ponytail: 행의 길이가 정해져 있지 않은 RLE 압축은 확인하지 않는다.
    static func isTruncatedBMP(_ file: ByteReader) throws -> Bool {
        guard let start = try file.bytes(at: 0, count: 18) else { return true }
        let headerSize = start.number(14, 4)
        // OS/2의 옛 헤더는 12바이트이고 가로와 세로가 2바이트씩이다.
        guard headerSize == 12 || headerSize >= 40 else { return false }
        guard let header = try file.bytes(at: 14, count: headerSize == 12 ? 12 : 40) else { return true }
        let width, height, bits: UInt64
        if headerSize == 12 {
            (width, height, bits) = (header.number(4, 2), header.number(6, 2), header.number(10, 2))
        } else {
            let compression = header.number(16, 4)
            // OS/2의 64바이트 헤더에서는 3이 다른 압축을 뜻한다.
            guard compression == 0 || [3, 6].contains(compression) && headerSize != 64 else { return false }
            // 세로가 음수이면 위에서 아래로 저장한 것이다.
            (width, height, bits) = (
                header.number(4, 4), UInt64(Int32(truncatingIfNeeded: header.number(8, 4)).magnitude), header.number(14, 2))
        }
        guard width > 0, height > 0 else { return true }
        // 행은 4바이트의 배수로 채우지만, 마지막 행의 채움은 빠져 있어도 픽셀은 온전하다.
        let last = (width * bits).dividedRoundingUp(by: 8)
        let needed = (last.dividedRoundingUp(by: 4) * 4).timesOrMax(height - 1)
        let (sum, overflow) = needed.addingReportingOverflow(last)
        return overflow || !file.contains(max(start.number(10, 4), 14 + headerSize), count: sum)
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

/// 손상된 헤더의 큰 값을 곱해도 앱이 멈추지 않게 한다.
private extension UInt64 {
    nonisolated func timesOrMax(_ other: UInt64) -> UInt64 {
        let (result, overflow) = multipliedReportingOverflow(by: other)
        return overflow ? .max : result
    }

    nonisolated func dividedRoundingUp(by other: UInt64) -> UInt64 { self / other + (self % other == 0 ? 0 : 1) }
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
