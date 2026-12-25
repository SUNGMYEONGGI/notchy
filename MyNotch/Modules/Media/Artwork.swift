import Foundation
import ImageIO

/// 앨범 커버. 네트워크를 쓰므로 사용자가 켰을 때만, 음악 화면이 보이는 동안에만 받는다.
@Observable
final class ArtworkStore {
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { clear() }
        }
    }

    private static let enabledKey = "media.showsArtwork"
    /// 이전 곡으로 돌아갈 때 다시 받지 않을 만큼만 메모리에 둔다.
    private static let limit = 8
    private var images: [(url: URL, image: CGImage)] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: @Sendable (URL) async throws -> CGImage

    init(defaults: UserDefaults, fetch: @escaping @Sendable (URL) async throws -> CGImage) {
        self.defaults = defaults
        self.fetch = fetch
        isEnabled = defaults.bool(forKey: Self.enabledKey)
    }

    func image(for url: URL?) -> CGImage? { images.first { $0.url == url }?.image }

    /// 받지 못하면 아무것도 바꾸지 않는다. 화면은 직접 그린 그림을 계속 보여 준다.
    func load(_ url: URL?) async {
        guard isEnabled, let url, ArtworkDownload.isAllowed(url), image(for: url) == nil,
              let image = try? await fetch(url) else { return }
        // 받는 동안 설정을 껐거나 화면이 사라졌을 수 있다.
        guard isEnabled, !Task.isCancelled, self.image(for: url) == nil else { return }
        images.append((url, image))
        if images.count > Self.limit { images.removeFirst() }
    }

    func clear() { images = [] }
}

nonisolated enum ArtworkDownload {
    static let maxBytes = 2_000_000
    static let session = makeSession()

    /// 주소는 다른 앱이 알려 준 값이므로 Spotify의 이미지 서버만 허용한다.
    static func isAllowed(_ url: URL) -> Bool {
        url.scheme == "https" && url.host() == "i.scdn.co" && url.port == nil && url.user() == nil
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
