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

    /// Small lead so transitions feel crisp.
    static let lookahead: TimeInterval = 0.15

    /// Returns the last line active at `elapsed`, `lookahead` early.
    func activeIndex(at elapsed: TimeInterval) -> Int? {
        guard case .synced(let lines) = self, !lines.isEmpty else { return nil }
        let target = elapsed + Self.lookahead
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
            // LRC에서 양수 offset은 가사를 앞당긴다.
            (time: max(0, entry.time - offsetSeconds), order: entry.order, text: entry.text)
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
        configuration.httpAdditionalHeaders = ["User-Agent": "MyNotch"]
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

        let records: [LRCLibRecord]
        do {
            records = try await findRecords(searchItems, query: query, cleanTitle: cleanTitle, mainArtist: mainArtist, session: session)
        } catch {
            // 이미 받은 일반 가사까지 잃지 않는다.
            guard let fallbackPlain, !Task.isCancelled else { throw error }
            return .plain(fallbackPlain)
        }

        if let best = bestCandidate(from: records, query: query, cleanTitle: cleanTitle, mainArtist: mainArtist) {
            if let synced = best.syncedLyrics {
                let lines = LRCParser.parse(synced)
                if !lines.isEmpty { return .synced(lines) }
            }
            if best.instrumental == true { return fallbackPlain.map(TrackLyrics.plain) ?? .instrumental }
            if let plain = best.plainLyrics {
                let lines = plainLines(plain)
                if !lines.isEmpty { return .plain(lines) }
            }
        }
        return fallbackPlain.map(TrackLyrics.plain) ?? .unavailable
    }

    private static func findRecords(
        _ items: [URLQueryItem], query: LyricsQuery, cleanTitle: String, mainArtist: String, session: URLSession
    ) async throws -> [LRCLibRecord] {
        var records = try await search(items: items, session: session)
        if !records.isEmpty { return records }
        let combined = [cleanTitle, mainArtist].filter { !$0.isEmpty }.joined(separator: " ")
        if !combined.isEmpty {
            records = try await search(items: [URLQueryItem(name: "q", value: combined)], session: session)
        }
        // 음악 앱은 가수를 "김승민"으로, 가사 서버는 "Kim Seungmin"으로 적기도 해 가수 이름으로는 찾지 못한다.
        guard records.isEmpty, hasNonLatin(mainArtist), let duration = query.duration else { return records }
        func isSameSong(_ record: LRCLibRecord) -> Bool {
            guard let name = record.trackName, let artist = record.artistName, let length = record.duration else { return false }
            // 로마자가 아닌 이름끼리 다르면 다른 가수다.
            return cleanedTitle(name).lowercased() == cleanTitle.lowercased()
                && !hasNonLatin(primaryArtist(String(artist.prefix { !";/".contains($0) })))
                && abs(length - Double(duration)) <= 2
        }
        let title = URLQueryItem(name: "track_name", value: cleanTitle)
        if !query.album.isEmpty {
            let album = URLQueryItem(name: "album_name", value: query.album)
            records = try await search(items: [title, album], session: session).filter(isSameSong)
            if !records.isEmpty { return records }
        }
        // 제목과 길이만 같은 외국 곡을 거르려고, 가사에도 로마자가 아닌 글자가 있어야 받아들인다.
        return try await search(items: [title], session: session).filter {
            isSameSong($0) && hasNonLatin($0.syncedLyrics ?? $0.plainLyrics ?? "")
        }
    }

    private static func hasNonLatin(_ text: String) -> Bool { text.contains(/[\p{L}&&\P{Script=Latin}]/) }

    private static func search(items: [URLQueryItem], session: URLSession) async throws -> [LRCLibRecord] {
        guard let url = makeURL(path: "/api/search", items: items),
              let data = try await getData(from: url, session: session),
              let records = try? JSONDecoder().decode([LRCLibRecord].self, from: data)
        else { return [] }
        return records.filter { $0.syncedLyrics != nil || $0.plainLyrics != nil || $0.instrumental == true }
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
            .compactMap { record -> LRCLibRecord? in
                guard let target = query.duration, let length = record.duration, abs(length - Double(target)) > 10
                else { return record }
                // 길이가 다른 연주곡은 다른 녹음이라 이 곡에 가사가 없다는 뜻이 아니다.
                if record.instrumental == true { return nil }
                // 길이가 다른 녹음의 시간은 맞지 않으므로 글만 쓴다.
                guard let synced = record.syncedLyrics else { return record }
                var record = record
                record.syncedLyrics = nil
                record.plainLyrics = record.plainLyrics ?? LRCParser.parse(synced).map(\.text).joined(separator: "\n")
                return record
            }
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

    /// 접힌 노치에 제목 대신 지금 부르는 가사를 보일지.
    var showsInCompact: Bool {
        didSet {
            defaults.set(showsInCompact, forKey: Self.compactKey)
            if !showsInCompact { stopFollowing() }
        }
    }
    /// 접힌 노치에 보일 가사 한 줄. 줄이 바뀔 때만 바뀐다. 전주이거나 동기화 가사가 없으면 `nil`.
    private(set) var compactLine: String?

    private(set) var loadingKey: LyricsQuery?

    private static let enabledKey = "media.showsLyrics"
    private static let compactKey = "media.showsCompactLyrics"
    /// 음악 앱에서 재생 위치를 옮긴 것을 놓쳐도 이 시간 안에 따라잡는다.
    private static let rereadInterval: TimeInterval = 15
    private static let limit = 24
    private var entries: [(key: LyricsQuery, lyrics: TrackLyrics)] = []
    /// 접힌 노치와 펼친 화면이 같은 가사를 두 번 받지 않게 한다.
    @ObservationIgnored private var loading: [LyricsQuery: Task<TrackLyrics?, Never>] = [:]
    /// 네트워크 오류로 받지 못한 곡. "가사 없음"으로 보여 주되 다음에 볼 때 다시 받는다.
    @ObservationIgnored private var failed: Set<LyricsQuery> = []
    @ObservationIgnored private var compactQuery: LyricsQuery?
    @ObservationIgnored private var compactTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: @Sendable (LyricsQuery) async throws -> TrackLyrics

    init(defaults: UserDefaults, fetch: @escaping @Sendable (LyricsQuery) async throws -> TrackLyrics) {
        self.defaults = defaults
        self.fetch = fetch
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        showsInCompact = defaults.object(forKey: Self.compactKey) as? Bool ?? true
    }

    func lyrics(for query: LyricsQuery) -> TrackLyrics? {
        entries.first { $0.key == query }?.lyrics
    }

    func isLoading(_ query: LyricsQuery) -> Bool { loadingKey == query }

    func load(_ query: LyricsQuery) async {
        guard isEnabled, !query.title.isEmpty else { return }
        if !failed.contains(query), let index = entries.firstIndex(where: { $0.key == query }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            return
        }
        loadingKey = query
        defer { if loadingKey == query { loadingKey = nil } }

        let task = loading[query] ?? Task { [fetch] in try? await fetch(query) }
        loading[query] = task
        let result = await task.value
        if loading[query] == task { loading[query] = nil }
        // 받는 동안 설정을 껐거나 화면이 사라졌을 수 있다.
        guard isEnabled, !Task.isCancelled, !task.isCancelled else { return }
        entries.removeAll { $0.key == query }
        entries.append((query, result ?? .unavailable))
        if result == nil { failed.insert(query) } else { failed.remove(query) }
        if entries.count > Self.limit { entries.removeFirst() }
    }

    /// 재생 위치에 맞춰 `compactLine`을 바꾼다. 곡, 위치, 재생 상태를 새로 읽을 때마다 부른다.
    /// 다음 줄이 시작할 때만 깨어나고, 동기화 가사가 없으면 바로 끝난다.
    func follow(_ query: LyricsQuery, details: MusicPlayer.Details, reread: @escaping () -> Void) {
        guard isEnabled, showsInCompact, details.elapsed(at: .now, isPlaying: true) != nil else { return stopFollowing() }
        compactTask?.cancel()
        if compactQuery != query { setCompactLine(nil) }
        compactQuery = query
        compactTask = Task { [weak self] in
            await self?.load(query)
            var lastRead = details.readAt
            while !Task.isCancelled, let self, let lyrics = lyrics(for: query), case .synced(let lines) = lyrics {
                let now = Date.now
                // 새로 읽으면 이 작업은 취소되고 새 위치로 다시 시작한다. 읽지 못했으면 하던 대로 따라간다.
                if now.timeIntervalSince(lastRead) >= Self.rereadInterval {
                    lastRead = now
                    reread()
                    if Task.isCancelled { return }
                }
                let elapsed = details.elapsed(at: now, isPlaying: true) ?? 0
                let index = lyrics.activeIndex(at: elapsed)
                setCompactLine(index.map { lines[$0].text })
                let next = index.map { $0 + 1 } ?? 0
                let wait = next < lines.count ? lines[next].time - TrackLyrics.lookahead - elapsed : Self.rereadInterval
                try? await Task.sleep(for: .seconds(min(max(wait, 0.02), Self.rereadInterval)))
            }
        }
    }

    func stopFollowing() {
        compactTask?.cancel()
        compactTask = nil
        compactQuery = nil
        setCompactLine(nil)
    }

    /// 같은 값을 다시 넣어 접힌 노치를 헛되이 그리지 않는다.
    private func setCompactLine(_ line: String?) {
        if compactLine != line { compactLine = line }
    }

    func clear() {
        stopFollowing()
        entries = []
        loading.values.forEach { $0.cancel() }
        loading = [:]
        failed = []
        loadingKey = nil
    }
}
