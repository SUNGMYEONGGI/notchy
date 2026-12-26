import Foundation

/// 유럽중앙은행(ECB)이 영업일마다 고시하는 환율표.
nonisolated struct ExchangeRates: Codable, Equatable, Sendable {
    /// 고시한 날짜. 예: "2026-12-24"
    var date: String
    /// 1유로와 같은 금액.
    var rates: [String: Decimal]

    func convert(_ amount: Decimal, from: String, to: String) -> Decimal? {
        guard let from = rates[from], let to = rates[to], from > 0, to > 0 else { return nil }
        let value = amount * to / from
        return value.isFinite ? value : nil
    }

    /// 형식이 다르거나 이상한 값이 하나라도 있으면 표 전체를 버린다.
    init(json: Data) throws {
        struct Row: Decodable { var date, base, quote: String; var rate: Decimal }
        let rows = try JSONDecoder().decode([Row].self, from: json)
        guard let date = rows.map(\.date).max(), rows.contains(where: { $0.quote == "USD" }),
              rows.allSatisfy({ $0.base == "EUR" && $0.rate > 0 && $0.date.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil }) else {
            throw URLError(.cannotParseResponse)
        }
        self.date = date
        rates = Dictionary(rows.map { ($0.quote, $0.rate) }, uniquingKeysWith: { first, _ in first })
        rates["EUR"] = 1
    }
}

nonisolated enum ExchangeRateDownload {
    static let maxBytes = 64_000
    static let session = makeSession()
    /// 언제나 이 표 전체만 받는다. 사용자가 입력한 금액이나 통화는 넣지 않는다.
    static let url = URL(string: "https://api.frankfurter.dev/v2/rates?base=EUR&providers=ECB")!

    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 15
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }

    @concurrent
    static func fetch(session: URLSession = session) async throws -> ExchangeRates {
        let (bytes, response) = try await session.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard response.expectedContentLength <= maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try ExchangeRates(json: data)
    }

    /// 정한 주소 하나만 쓰므로 다른 곳으로 보내는 응답은 따라가지 않는다.
    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }
}

nonisolated enum ExchangeRateStatus: Equatable, Sendable {
    case off, loading, failed
    case ready(ExchangeRates)
}

/// 켜 둔 동안 하루에 한 번만 환율표를 받아 저장한다. 받지 못하면 마지막 표를 계속 쓴다.
@Observable
final class ExchangeRateStore {
    private struct Saved: Codable {
        var isEnabled = false
        var table: ExchangeRates?
        var fetched: Date?
    }

    private var saved = Saved()
    private var isLoading = false
    private(set) var problem: String?

    @ObservationIgnored private let store: JSONStore<Saved>
    @ObservationIgnored private let fetch: @Sendable () async throws -> ExchangeRates
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var lastFailure: Date?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(directory: URL, now: @escaping () -> Date, fetch: @escaping @Sendable () async throws -> ExchangeRates) {
        store = JSONStore("exchange-rates", directory: directory)
        self.now = now
        self.fetch = fetch
    }

    var isEnabled: Bool { saved.isEnabled }
    var status: ExchangeRateStatus {
        guard isEnabled else { return .off }
        if let table = saved.table { return .ready(table) }
        return isLoading ? .loading : .failed
    }

    func load() { saved = store.load() ?? Saved() }

    func setEnabled(_ isEnabled: Bool) {
        var changed = saved
        changed.isEnabled = isEnabled
        guard save(changed) else { return }
        lastFailure = nil
        if isEnabled { refresh() } else { stop() }
    }

    func refresh() {
        guard isEnabled, !isLoading else { return }
        // 시계를 앞으로 돌려 두었다가 되돌리면 받은 때가 미래가 된다.
        if saved.table != nil, let fetched = saved.fetched, (0..<86_400).contains(now().timeIntervalSince(fetched)) { return }
        // 노치를 여닫을 때마다 실패한 요청을 되풀이하지 않는다.
        if let lastFailure, (0..<60).contains(now().timeIntervalSince(lastFailure)) { return }
        isLoading = true
        task = Task {
            let table = try? await fetch()
            guard !Task.isCancelled else { return }
            isLoading = false
            guard let table else { return lastFailure = now() }
            var changed = saved
            (changed.table, changed.fetched) = (table, now())
            // 저장하지 못해도 받은 표는 쓴다.
            if !save(changed) { saved = changed }
        }
    }

    func stop() {
        task?.cancel()
        isLoading = false
    }

    private func save(_ changed: Saved) -> Bool {
        do {
            if store.problem == .unreadable { load() }
            try store.save(changed)
            (saved, problem) = (changed, nil)
            return true
        } catch {
            problem = L10n.tr("환율 설정을 저장하지 못했습니다", en: "Could not save the exchange rate settings")
            return false
        }
    }
}
