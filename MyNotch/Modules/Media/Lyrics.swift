import Foundation

nonisolated extension URL {
    static var myNotchLyrics: URL {
        URL.applicationSupportDirectory.appending(path: "MyNotch/lyrics", directoryHint: .isDirectory)
    }
}

nonisolated struct LyricsQuery: Hashable, Sendable {
    var title: String
    var artist: String
    var album: String
    var duration: Int?

    init(title: String, artist: String, album: String = "", duration: TimeInterval? = nil) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.album = album.trimmingCharacters(in: .whitespacesAndNewlines)
        self.duration = duration.flatMap { $0.isFinite && $0 > 0 ? Int($0.rounded()) : nil }
    }
}

nonisolated struct LyricLine: Equatable, Identifiable, Sendable {
    let id: Int
    let time: TimeInterval
    let text: String
}

nonisolated enum TrackLyrics: Equatable, Sendable {
    case synced([LyricLine])
    case plain([String])
    case instrumental
    case unavailable

    /// Returns the last line active at `elapsed` (with a small 150ms lookahead so transitions feel crisp).
    func activeIndex(at elapsed: TimeInterval) -> Int? {
        guard case .synced(let lines) = self, !lines.isEmpty else { return nil }
        let target = elapsed + 0.15
        var result: Int?
        for (index, line) in lines.enumerated() {
            if line.time <= target {
                result = index
            } else {
                break
            }
        }
        return result
    }
}

nonisolated enum LRCParser {
    static func parse(_ text: String) -> [LyricLine] {
        let timestampPattern = /\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]/
        let offsetPattern = /(?i)^\[offset:\s*([+-]?\d+)\s*\]$/
        let metadataPattern = /^\[[A-Za-z][A-Za-z0-9_-]*:.*\]$/
        let inlineTimestampPattern = /<\d{1,3}:\d{2}(?:[.:]\d{1,3})?>/
        var offsetSeconds: TimeInterval = 0
        var entries: [(time: TimeInterval, order: Int, text: String)] = []
        var order = 0

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if let match = line.wholeMatch(of: offsetPattern), let ms = Double(match.1) {
                offsetSeconds = ms / 1000.0
                continue
            }

            var timestamps: [TimeInterval] = []
            var cursor = line.startIndex
            while cursor < line.endIndex, let match = line[cursor...].prefixMatch(of: timestampPattern) {
                guard let minutes = Double(match.1), let seconds = Double(match.2) else { break }
                var fraction = 0.0
                if let digits = match.3, let value = Double(digits) {
                    let divisor: Double = switch digits.count {
                    case 1: 10
                    case 2: 100
                    default: 1000
                    }
                    fraction = value / divisor
                }
                timestamps.append(minutes * 60 + seconds + fraction)
                cursor = match.range.upperBound
            }

            guard !timestamps.isEmpty else {
                if line.wholeMatch(of: metadataPattern) != nil { continue }
                continue
            }
            let lyric = line[cursor...]
                .replacing(inlineTimestampPattern, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lyric.isEmpty else { continue }
            for time in timestamps {
                entries.append((time: time, order: order, text: lyric))
                order += 1
            }
        }

        guard !entries.isEmpty else { return [] }
        let adjusted = entries.map { entry in
            (time: max(0, entry.time + offsetSeconds), order: entry.order, text: entry.text)
        }
        let sorted = adjusted.sorted { lhs, rhs in
            if lhs.time != rhs.time { return lhs.time < rhs.time }
            return lhs.order < rhs.order
        }
        return sorted.enumerated().map { LyricLine(id: $0.offset, time: $0.element.time, text: $0.element.text) }
    }
}

nonisolated enum LyricsDownload {
    static let maxBytes = 512_000
    static let session = makeSession()

    private struct LRCLibRecord: Decodable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    static func isAllowed(_ url: URL) -> Bool {
        url.scheme == "https" && url.host() == "lrclib.net" && url.port == nil && url.user() == nil
    }

    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 15
        configuration.httpAdditionalHeaders = ["User-Agent": "MyNotch/1.0 (https://github.com/SUNGMYEONGGI/notchy)"]
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }

    static func cleanedTitle(_ title: String) -> String {
        var cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacing(/(?i)\s*[\(\[](?:feat\.?|ft\.?|with|remaster(?:ed)?|single version|radio edit|explicit|clean|deluxe|bonus track|live|mono|stereo)[^\)\]]*[\)\]]/, with: "")
        cleaned = cleaned.replacing(/(?i)\s*-\s*(?:remaster(?:ed)?|single version|radio edit|deluxe|live|mono|stereo).*$/, with: "")
        cleaned = cleaned.replacing(/\s*\[[^\]]*\]/, with: "")
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
    }

    static func primaryArtist(_ artist: String) -> String {
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let pattern = /(?i)\s*(?:,|&|\bfeat\.?|\bft\.?)\s*/
        let first = trimmed.split(separator: pattern, maxSplits: 1).first.map(String.init) ?? trimmed
        let result = first.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? trimmed : result
    }

    static func localLyrics(for query: LyricsQuery, in directory: URL) -> TrackLyrics? {
        let title = sanitizeFilename(query.title)
        let artist = sanitizeFilename(query.artist)
        var candidates: [String] = []
        if !artist.isEmpty, !title.isEmpty { candidates.append("\(artist) - \(title).lrc") }
        if !title.isEmpty { candidates.append("\(title).lrc") }

        for name in candidates {
            let fileURL = directory.appending(path: name)
            var info = stat()
            guard lstat(fileURL.path, &info) == 0,
                  (info.st_mode & S_IFMT) == S_IFREG,
                  info.st_size >= 0,
                  info.st_size <= maxBytes,
                  let data = try? Data(contentsOf: fileURL)
            else { continue }
            let text = String(decoding: data, as: UTF8.self)
            let parsed = LRCParser.parse(text)
            if !parsed.isEmpty { return .synced(parsed) }
            let plain = plainLines(text)
            if !plain.isEmpty { return .plain(plain) }
        }
        return nil
    }

    @concurrent
    static func fetch(
        _ query: LyricsQuery, session: URLSession = session, localDirectory: URL? = .myNotchLyrics
    ) async throws -> TrackLyrics {
        if let localDirectory, let local = localLyrics(for: query, in: localDirectory) {
            return local
        }
        guard !query.title.isEmpty else { return .unavailable }

        var fallbackPlain: [String]?
        var getItems = [URLQueryItem(name: "track_name", value: query.title)]
        if !query.artist.isEmpty { getItems.append(URLQueryItem(name: "artist_name", value: query.artist)) }
        if !query.album.isEmpty { getItems.append(URLQueryItem(name: "album_name", value: query.album)) }
        if let duration = query.duration { getItems.append(URLQueryItem(name: "duration", value: String(duration))) }

        if let getURL = makeURL(path: "/api/get", items: getItems),
           let data = try await getData(from: getURL, session: session),
           let record = try? JSONDecoder().decode(LRCLibRecord.self, from: data) {
            if let synced = record.syncedLyrics {
                let lines = LRCParser.parse(synced)
                if !lines.isEmpty { return .synced(lines) }
            }
            if record.instrumental == true { return .instrumental }
            if let plain = record.plainLyrics {
                let lines = plainLines(plain)
                if !lines.isEmpty { fallbackPlain = lines }
            }
        }

        let cleanTitle = cleanedTitle(query.title)
        let mainArtist = primaryArtist(query.artist)
        var searchItems = [URLQueryItem(name: "track_name", value: cleanTitle)]
        if !mainArtist.isEmpty { searchItems.append(URLQueryItem(name: "artist_name", value: mainArtist)) }

        var records = try await search(items: searchItems, session: session)
        if records.isEmpty {
            let combined = [cleanTitle, mainArtist].filter { !$0.isEmpty }.joined(separator: " ")
            if !combined.isEmpty {
                records = try await search(items: [URLQueryItem(name: "q", value: combined)], session: session)
            }
        }

        if let best = bestCandidate(from: records, query: query, cleanTitle: cleanTitle, mainArtist: mainArtist) {
            if let synced = best.syncedLyrics {
                let lines = LRCParser.parse(synced)
                if !lines.isEmpty { return .synced(lines) }
            }
            if best.instrumental == true { return .instrumental }
            if let plain = best.plainLyrics {
                let lines = plainLines(plain)
                if !lines.isEmpty { return .plain(lines) }
            }
        }
        return fallbackPlain.map(TrackLyrics.plain) ?? .unavailable
    }

    private static func search(items: [URLQueryItem], session: URLSession) async throws -> [LRCLibRecord] {
        guard let url = makeURL(path: "/api/search", items: items),
              let data = try await getData(from: url, session: session),
              let records = try? JSONDecoder().decode([LRCLibRecord].self, from: data)
        else { return [] }
        return records
    }

    private static func bestCandidate(
        from records: [LRCLibRecord], query: LyricsQuery, cleanTitle: String, mainArtist: String
    ) -> LRCLibRecord? {
        let lowerTitle = cleanTitle.lowercased()
        let lowerArtist = mainArtist.lowercased()

        func score(_ record: LRCLibRecord) -> Int {
            var points = 0
            if let synced = record.syncedLyrics, !LRCParser.parse(synced).isEmpty {
                points += 1000
            } else if record.instrumental == true {
                points += 300
            } else if let plain = record.plainLyrics, !plainLines(plain).isEmpty {
                points += 200
            } else {
                return -1000
            }
            if let targetDuration = query.duration, let candidateDuration = record.duration {
                let diff = abs(candidateDuration - Double(targetDuration))
                if diff <= 12 {
                    points += Int((12 - diff) * 10)
                } else if diff > 30 {
                    points -= 200
                }
            }
            if !lowerArtist.isEmpty, let artist = record.artistName?.lowercased() {
                if artist == lowerArtist { points += 100 }
                else if artist.contains(lowerArtist) || lowerArtist.contains(artist) { points += 60 }
            }
            if !lowerTitle.isEmpty, let title = record.trackName?.lowercased() {
                let cleanCandidate = cleanedTitle(title).lowercased()
                if cleanCandidate == lowerTitle || title == lowerTitle { points += 80 }
                else if cleanCandidate.contains(lowerTitle) || lowerTitle.contains(cleanCandidate) { points += 40 }
            }
            return points
        }

        return records
            .map { (record: $0, score: score($0)) }
            .filter { $0.score > 0 }
            .max { $0.score < $1.score }?.record
    }

    private static func makeURL(path: String, items: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "lrclib.net"
        components.path = path
        components.queryItems = items
        guard let url = components.url, isAllowed(url) else { return nil }
        return url
    }

    private static func getData(from url: URL, session: URLSession) async throws -> Data? {
        guard isAllowed(url) else { throw URLError(.unsupportedURL) }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 404 { return nil }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard response.expectedContentLength <= maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let disallowed = CharacterSet(charactersIn: "/:\\\0").union(.controlCharacters)
        var cleaned = raw.unicodeScalars.filter { !disallowed.contains($0) }.map(String.init).joined()
        cleaned = cleaned.replacing("..", with: "")
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned
    }

    private static func plainLines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            request.url.map(isAllowed) == true ? request : nil
        }
    }
}

@Observable
final class LyricsStore {
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { clear() }
        }
    }

    private(set) var loadingKey: LyricsQuery?

    private static let enabledKey = "media.showsLyrics"
    private static let limit = 24
    private var entries: [(key: LyricsQuery, lyrics: TrackLyrics)] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: @Sendable (LyricsQuery) async throws -> TrackLyrics

    init(defaults: UserDefaults, fetch: @escaping @Sendable (LyricsQuery) async throws -> TrackLyrics) {
        self.defaults = defaults
        self.fetch = fetch
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    func lyrics(for query: LyricsQuery) -> TrackLyrics? {
        entries.first { $0.key == query }?.lyrics
    }

    func isLoading(_ query: LyricsQuery) -> Bool { loadingKey == query }

    func load(_ query: LyricsQuery) async {
        guard isEnabled, !query.title.isEmpty else { return }
        if let index = entries.firstIndex(where: { $0.key == query }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            return
        }
        loadingKey = query
        defer { if loadingKey == query { loadingKey = nil } }

        let result: TrackLyrics
        do {
            result = try await fetch(query)
        } catch {
            guard !Task.isCancelled else { return }
            result = .unavailable
        }
        guard isEnabled, !Task.isCancelled else { return }
        entries.removeAll { $0.key == query }
        entries.append((query, result))
        if entries.count > Self.limit { entries.removeFirst() }
    }

    func clear() {
        entries = []
        loadingKey = nil
    }
}
