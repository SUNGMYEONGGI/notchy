import ImageIO
import UniformTypeIdentifiers
import Vision

/// 각 함수는 원본을 읽기만 하고 결과를 `folder` 안에 쓴다.
/// 회전 정보는 픽셀에 반영하고, 위치를 포함한 촬영 정보는 결과에 넣지 않는다.
nonisolated enum ImageTools {
    /// 압축을 풀면 약 800MB가 되는 크기.
    static let maxPixels = 200_000_000

    static func convert(_ url: URL, to type: UTType, in folder: URL, maxPixels: Int = maxPixels) throws -> ToolOutput {
        let source = try open(url)
        guard source.width * source.height <= maxPixels else {
            throw ToolError("이미지가 너무 큽니다. 먼저 크기를 줄여 주세요: \(url.lastPathComponent)")
        }
        let file = try write(try source.image(longestEdge: source.longestEdge), as: type, in: folder)
        return ToolOutput(temporary: file, original: url, suffix: "", ext: type.fileExtension)
    }

    /// PNG는 PNG로, 나머지는 JPEG로 저장한다. 투명한 이미지는 투명도를 지키려고 PNG로 저장한다.
    static func resize(_ url: URL, longestEdge: Int, in folder: URL) throws -> ToolOutput {
        let source = try open(url)
        guard longestEdge < source.longestEdge else {
            throw ToolError(
                "긴 변이 이미 \(source.longestEdge)px입니다. 더 작은 값을 입력해 주세요: \(url.lastPathComponent)", isSkippable: true)
        }
        let scale = Double(longestEdge) / Double(source.longestEdge)
        guard Double(source.width * source.height) * scale * scale <= Double(maxPixels) else {
            throw ToolError("결과 이미지가 너무 큽니다. 더 작은 값을 입력해 주세요")
        }
        let image = try source.image(longestEdge: longestEdge)
        let type: UTType = source.isPNG || image.hasAlpha ? .png : .jpeg
        let file = try write(image, as: type, in: folder)
        return ToolOutput(temporary: file, original: url, suffix: " (크기 조절)", ext: type.fileExtension)
    }

    /// 읽은 글자가 없으면 빈 문자열.
    static func recognizeText(_ url: URL) async throws -> String {
        let source = try open(url)
        // 긴 스크린샷도 글자가 뭉개지지 않도록 긴 변이 아니라 전체 픽셀 수로 제한한다.
        let scale = min(1, (40_000_000 / Double(source.width * source.height)).squareRoot())
        let image = try source.image(longestEdge: max(1, Int(Double(source.longestEdge) * scale)))
        try Task.checkCancellation()
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [Locale.Language(identifier: "ko-KR"), Locale.Language(identifier: "en-US")]
        let lines = try await request.perform(on: image)
        try Task.checkCancellation()
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private struct Source {
        let name: String
        let source: CGImageSource
        let width: Int
        let height: Int
        var longestEdge: Int { max(width, height) }
        var isPNG: Bool { CGImageSourceGetType(source) as String? == UTType.png.identifier }

        /// 원본 전체를 펼치지 않고 필요한 크기로 읽고, 회전 정보를 반영한다.
        func image(longestEdge: Int) throws -> CGImage {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: longestEdge,
            ] as CFDictionary) else { throw ToolError("이미지가 손상되어 읽을 수 없습니다: \(name)") }
            return image
        }
    }

    private static func open(_ url: URL) throws -> Source {
        let name = url.lastPathComponent
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw ToolError("파일이 없거나 읽을 권한이 없습니다: \(name)")
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { throw ToolError("손상됐거나 지원하지 않는 이미지입니다: \(name)") }
        return Source(name: name, source: source, width: width, height: height)
    }

    private static func write(_ image: CGImage, as type: UTType, in folder: URL) throws -> URL {
        try Task.checkCancellation()
        let file = folder.appending(path: UUID().uuidString)
        // JPEG에는 투명도가 없어 그대로 저장하면 투명한 곳이 검게 나온다.
        let image = type == .jpeg && image.hasAlpha ? try flattened(image) : image
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil) else {
            throw ToolError("결과 이미지를 만들지 못했습니다")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ToolError("결과 이미지를 만들지 못했습니다. 저장 공간을 확인해 주세요")
        }
        return file
    }

    private static func flattened(_ image: CGImage) throws -> CGImage {
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ToolError("이미지가 너무 큽니다") }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.draw(image, in: frame)
        guard let result = context.makeImage() else { throw ToolError("이미지가 너무 큽니다") }
        return result
    }
}

private extension CGImage {
    nonisolated var hasAlpha: Bool { ![.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo) }
}

private extension UTType {
    nonisolated var fileExtension: String { self == .png ? "png" : "jpg" }
}
