import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// 각 함수는 원본을 읽기만 하고 결과를 `folder` 안에 쓴다. 위치를 포함한 촬영 정보는 결과에 넣지 않는다.
nonisolated enum MediaTools {
    typealias Progress = @Sendable (Double) -> Void

    /// 움직이는 GIF로 만들 구간과 크기. 초당 장면 수는 `framesPerSecond`로 고정한다.
    struct GIF: Equatable, Sendable {
        static let maxLength = 15.0
        static let framesPerSecond = 10
        static let widths = [320, 480]
        var start: Double
        var length: Double
        var width: Int
    }

    /// H.264 MP4. 원본이 더 작으면 키우지 않는다.
    static func convertVideo(_ url: URL, height: Int, in folder: URL, progress: @escaping Progress) async throws -> ToolOutput {
        let asset = try await open(url)
        guard try await track(.video, of: asset) != nil else { throw noVideo(url) }
        let preset = height == 720 ? AVAssetExportPreset1280x720 : AVAssetExportPreset1920x1080
        let file = try await export(asset, url, preset, as: .mp4, in: folder, progress: progress)
        return ToolOutput(temporary: file, original: url, suffix: " (\(height)p)", ext: "mp4")
    }

    /// 영상이면 소리만 뽑고, 오디오이면 형식을 바꾼다.
    static func convertAudio(_ url: URL, in folder: URL, progress: @escaping Progress) async throws -> ToolOutput {
        let asset = try await open(url)
        guard try await track(.audio, of: asset) != nil else {
            throw ToolError(L10n.tr("소리가 없는 파일입니다: %@", en: "This file has no audio: %@", url.lastPathComponent))
        }
        let file = try await export(asset, url, AVAssetExportPresetAppleM4A, as: .m4a, in: folder, progress: progress)
        return ToolOutput(temporary: file, original: url, suffix: "", ext: "m4a")
    }

    static func makeGIF(_ url: URL, _ options: GIF, in folder: URL, progress: @escaping Progress) async throws -> ToolOutput {
        let asset = try await open(url)
        guard let track = try await track(.video, of: asset) else { throw noVideo(url) }
        let range = try await track.load(.timeRange)
        let length = min(options.length, GIF.maxLength, range.end.seconds - options.start)
        guard length > 0, options.start >= 0 else {
            throw ToolError(L10n.tr("시작 시간이 영상보다 깁니다: %@", en: "The start time is past the end: %@", url.lastPathComponent))
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: options.width, height: 0)
        // 장면 간격의 절반까지는 어긋나도 된다. 정확한 장면만 찾으면 훨씬 느리다.
        let tolerance = CMTime(value: 1, timescale: CMTimeScale(GIF.framesPerSecond * 2))
        (generator.requestedTimeToleranceBefore, generator.requestedTimeToleranceAfter) = (tolerance, tolerance)
        let count = max(1, Int(length * Double(GIF.framesPerSecond)))
        let times = (0..<count).map { CMTime(seconds: options.start + Double($0) / Double(GIF.framesPerSecond), preferredTimescale: 600) }

        let file = folder.appending(path: UUID().uuidString)
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw ToolError(L10n.tr("결과 이미지를 만들지 못했습니다"))
        }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / Double(GIF.framesPerSecond)]] as CFDictionary
        var done = 0
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            do {
                CGImageDestinationAddImage(destination, try result.image, frame)
            } catch {
                throw failed(url, error)
            }
            done += 1
            progress(Double(done) / Double(count))
        }
        try Task.checkCancellation()
        guard CGImageDestinationFinalize(destination) else {
            throw ToolError(L10n.tr("결과 이미지를 만들지 못했습니다. 저장 공간을 확인해 주세요"))
        }
        return ToolOutput(temporary: file, original: url, suffix: "", ext: "gif")
    }

    private static func open(_ url: URL) async throws -> AVURLAsset {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw ToolError(L10n.tr("파일이 없거나 읽을 권한이 없습니다: %@", url.lastPathComponent))
        }
        let asset = AVURLAsset(url: url)
        let isProtected: Bool
        do {
            let (tracks, protected) = try await asset.load(.tracks, .hasProtectedContent)
            guard !tracks.isEmpty else { throw AVError(.fileFormatNotRecognized) }
            isProtected = protected
        } catch {
            try Task.checkCancellation()
            throw ToolError(L10n.tr(
                "손상됐거나 macOS가 지원하지 않는 형식입니다: %@", en: "Damaged, or a format macOS doesn’t support: %@", url.lastPathComponent))
        }
        guard !isProtected else {
            throw ToolError(L10n.tr("복사가 금지된 파일입니다: %@", en: "This file is copy-protected: %@", url.lastPathComponent))
        }
        return asset
    }

    private static func track(_ type: AVMediaType, of asset: AVAsset) async throws -> AVAssetTrack? {
        try await asset.loadTracks(withMediaType: type).first
    }

    private static func export(
        _ asset: AVAsset, _ url: URL, _ preset: String, as type: AVFileType, in folder: URL, progress: @escaping Progress
    ) async throws -> URL {
        guard await AVAssetExportSession.compatibility(ofExportPreset: preset, with: asset, outputFileType: type),
              let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ToolError(L10n.tr("이 파일은 바꿀 수 없는 형식입니다: %@", en: "This file can’t be converted: %@", url.lastPathComponent))
        }
        session.metadataItemFilter = .forSharing()
        let states = session.states(updateInterval: 0.2)
        let watcher = Task {
            for await case .exporting(let current) in states { progress(current.fractionCompleted) }
        }
        defer { watcher.cancel() }
        let file = folder.appending(path: "\(UUID().uuidString).\(type == .mp4 ? "mp4" : "m4a")")
        do {
            try await session.export(to: file, as: type)
        } catch {
            try Task.checkCancellation()
            throw failed(url, error)
        }
        return file
    }

    private static func noVideo(_ url: URL) -> ToolError {
        ToolError(L10n.tr("영상이 들어 있지 않은 파일입니다: %@", en: "This file has no video: %@", url.lastPathComponent))
    }

    private static func failed(_ url: URL, _ error: Error) -> Error {
        if (error as? AVError)?.code == .diskFull { return POSIXError(.ENOSPC) }
        return ToolError(L10n.tr("바꾸지 못했습니다: %@ (%@)", en: "Couldn’t convert: %@ (%@)", url.lastPathComponent, error.localizedDescription))
    }
}
