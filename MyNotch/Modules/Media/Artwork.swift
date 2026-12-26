import Foundation
import ImageIO
import SwiftUI

nonisolated struct AlbumPalette: Equatable, Sendable {
    var glow: Color
    var cardFill: Color
    var cardBorder: Color

    static let fallback = AlbumPalette(
        glow: Color(red: 0.118, green: 0.843, blue: 0.376),
        cardFill: Color(red: 0.11, green: 0.18, blue: 0.14),
        cardBorder: Color(red: 0.25, green: 0.72, blue: 0.44).opacity(0.28)
    )

    static let appleMusic = AlbumPalette(
        glow: Color(red: 0.92, green: 0.30, blue: 0.42),
        cardFill: Color(red: 0.20, green: 0.11, blue: 0.14),
        cardBorder: Color(red: 0.92, green: 0.45, blue: 0.54).opacity(0.28)
    )

    static let monochrome = AlbumPalette(
        glow: Color(white: 0.45),
        cardFill: Color(white: 0.17),
        cardBorder: Color.white.opacity(0.16)
    )

    @concurrent static func extractAsync(from image: CGImage) async -> AlbumPalette {
        extract(from: image)
    }

    static func extract(from image: CGImage) -> AlbumPalette {
        let size = 16
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels, width: size, height: size, bitsPerComponent: 8,
                  bytesPerRow: size * 4, space: colorSpace, bitmapInfo: bitmapInfo
              )
        else { return .fallback }

        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        var weightedR = 0.0, weightedG = 0.0, weightedB = 0.0, totalWeight = 0.0
        var avgR = 0.0, avgG = 0.0, avgB = 0.0, avgCount = 0.0
        var maxChroma = 0.0

        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3]) / 255.0
            guard alpha > 0.1 else { continue }
            let r = Double(pixels[index]) / 255.0
            let g = Double(pixels[index + 1]) / 255.0
            let b = Double(pixels[index + 2]) / 255.0
            avgR += r; avgG += g; avgB += b; avgCount += 1

            let maximum = max(r, max(g, b))
            let minimum = min(r, min(g, b))
            let chroma = maximum - minimum
            if chroma > maxChroma { maxChroma = chroma }

            guard chroma > 0.12, (0.15...0.90).contains(maximum) else { continue }
            let weight = chroma * chroma * (0.4 + maximum)
            weightedR += r * weight
            weightedG += g * weight
            weightedB += b * weight
            totalWeight += weight
        }

        guard maxChroma >= 0.08 else { return .monochrome }

        let domR: Double, domG: Double, domB: Double
        if totalWeight > 0 {
            domR = weightedR / totalWeight
            domG = weightedG / totalWeight
            domB = weightedB / totalWeight
        } else if avgCount > 0 {
            domR = avgR / avgCount
            domG = avgG / avgCount
            domB = avgB / avgCount
        } else {
            return .fallback
        }

        let (h, s, _) = rgbToHSB(r: domR, g: domG, b: domB)
        guard s >= 0.08 else { return .monochrome }
        return AlbumPalette(
            glow: Color(hue: h, saturation: min(max(s, 0.35), 0.85), brightness: 0.65),
            cardFill: Color(hue: h, saturation: min(max(s * 0.85, 0.22), 0.62), brightness: 0.24),
            cardBorder: Color(hue: h, saturation: min(max(s * 0.75, 0.20), 0.65), brightness: 0.72).opacity(0.26)
        )
    }

    private static func rgbToHSB(r: Double, g: Double, b: Double) -> (h: Double, s: Double, b: Double) {
        let maxV = max(r, max(g, b))
        let minV = min(r, min(g, b))
        let delta = maxV - minV
        let saturation = maxV == 0 ? 0 : delta / maxV
        var hue = 0.0
        if delta > 0 {
            if maxV == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxV == g {
                hue = ((b - r) / delta) + 2
            } else {
                hue = ((r - g) / delta) + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        return (hue, saturation, maxV)
    }
}

/// 앨범 커버. Spotify는 공식 이미지 서버에서 내려받고 Apple Music은 앱에서 읽는다. 메모리에만 잠시 둔다.
@Observable
final class ArtworkStore {
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { clear() }
        }
    }

    /// 접힌 노치에 커버와 이퀄라이저를 보일지.
    var showsInCompact: Bool { didSet { defaults.set(showsInCompact, forKey: Self.compactKey) } }
    /// 접힌 노치에 보이는 곡의 커버. 곡이 바뀔 때만 바뀐다.
    private(set) var compactURL: URL?

    private static let enabledKey = "media.showsArtwork"
    private static let compactKey = "media.showsCompactArtwork"
    /// 이전 곡으로 돌아갈 때 다시 받지 않을 만큼만 메모리에 둔다.
    private static let limit = 8
    private var images: [(url: URL, image: CGImage, palette: AlbumPalette)] = []
    /// 접힌 노치와 펼친 화면이 같은 커버를 두 번 받지 않게 한다.
    @ObservationIgnored private var loading: [URL: Task<(CGImage, AlbumPalette)?, Never>] = [:]
    @ObservationIgnored private var compactTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: @Sendable (URL) async throws -> CGImage

    init(defaults: UserDefaults, fetch: @escaping @Sendable (URL) async throws -> CGImage) {
        self.defaults = defaults
        self.fetch = fetch
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        showsInCompact = defaults.object(forKey: Self.compactKey) as? Bool ?? true
    }

    func image(for url: URL?) -> CGImage? { images.first { $0.url == url }?.image }
    func palette(for url: URL?, app: MusicApp = .spotify) -> AlbumPalette {
        images.first { $0.url == url }?.palette ?? (app == .spotify ? .fallback : .appleMusic)
    }

    /// 받지 못하면 아무것도 바꾸지 않는다. 화면은 직접 그린 그림을 계속 보여 준다.
    func load(_ url: URL?) async {
        guard isEnabled, let url, ArtworkDownload.isAllowed(url) || url.scheme == MusicApp.artworkScheme, image(for: url) == nil else { return }
        let task = loading[url] ?? Task { [fetch] in
            guard let image = try? await fetch(url) else { return nil }
            return (image, await AlbumPalette.extractAsync(from: image))
        }
        loading[url] = task
        let result = await task.value
        loading[url] = nil
        guard let (image, palette) = result else { return }
        // 받는 동안 설정을 껐거나 화면이 사라졌을 수 있다.
        guard isEnabled, !Task.isCancelled, self.image(for: url) == nil else { return }
        images.append((url, image, palette))
        if images.count > Self.limit { images.removeFirst() }
    }

    /// 접힌 노치에 보일 커버를 정한다. 같은 곡이면 아무 일도 하지 않는다.
    func showInCompact(_ url: URL?) {
        let url = isEnabled && showsInCompact ? url : nil
        guard url != compactURL else { return }
        compactURL = url
        compactTask?.cancel()
        compactTask = url.map { url in Task { [weak self] in await self?.load(url) } }
    }

    func clear() {
        images = []
        loading.values.forEach { $0.cancel() }
        loading = [:]
        compactTask?.cancel()
        compactURL = nil
    }
}

nonisolated enum ArtworkDownload {
    static let maxBytes = 2_000_000
    /// 음악 앱에서 바로 읽는 커버는 원본 크기라 더 크다.
    static let maxRawBytes = 12_000_000
    static let allowedHosts: Set<String> = [
        "i.scdn.co",
        "mosaic.scdn.co",
        "image-cdn-ak.spotifycdn.com",
        "image-cdn-fa.spotifycdn.com",
        "seeded-session-images.scdn.co",
    ]
    static let session = makeSession()

    /// 주소는 다른 앱이 알려 준 값이므로 Spotify의 공식 이미지 서버만 허용한다.
    static func isAllowed(_ url: URL) -> Bool {
        url.scheme == "https" && url.host().map(allowedHosts.contains) == true && url.port == nil && url.user() == nil
    }

    /// 쿠키, 캐시, 인증 정보를 쓰지도 남기지도 않는다.
    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }

    @concurrent
    static func image(from url: URL, session: URLSession = session) async throws -> CGImage {
        guard isAllowed(url) else { throw URLError(.unsupportedURL) }
        let (bytes, response) = try await session.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard response.expectedContentLength <= maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try decode(data)
    }

    @concurrent static func decodeAsync(_ data: Data) async throws -> CGImage { try decode(data) }

    private static func decode(_ data: Data) throws -> CGImage {
        // 압축된 크기가 작아도 펼치면 클 수 있으므로 화면에 필요한 크기로만 푼다.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw URLError(.cannotDecodeContentData)
        }
        return image
    }

    /// 다른 서버로 넘기는 응답은 따라가지 않는다.
    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            request.url.map(isAllowed) == true ? request : nil
        }
    }
}
