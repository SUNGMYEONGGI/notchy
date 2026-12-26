import Foundation

/// arXiv 논문 하나의 서지 정보. 초록은 보여 줄 곳이 없어 저장하지 않는다.
nonisolated struct ArXivRecord: Codable, Equatable, Sendable {
    /// 판 번호를 뺀 번호. `2401.01234`나 `cs/0301012`.
    var id: String
    /// 저자가 적은 그대로라 LaTeX 표기가 남아 있을 수 있다.
    var title: String
    var authors: [String]
    var year: Int?
    var category: String?
    /// 학술지에 실린 뒤의 DOI.
    var doi: String?

    var bibTeX: String {
        let people = authors.map(Self.bibName).joined(separator: " and ")
        let fields: [(String, String?)] = [
            ("title", Self.escaped(title)), ("author", people.isEmpty ? nil : people), ("year", year.map(String.init)),
            ("eprint", id), ("archivePrefix", "arXiv"), ("primaryClass", category), ("doi", doi), ("url", ArXiv.page(id)),
        ]
        let lines = fields.compactMap { name, value in value.map { "  \(name)={\($0)}" } }
        return "@misc{\(key),\n\(lines.joined(separator: ",\n"))\n}\n"
    }

    /// `vaswani2017attention`처럼 성, 연도, 제목의 첫 단어를 잇는다.
    private var key: String {
        func ascii(_ text: some StringProtocol) -> String {
            text.folding(options: .diacriticInsensitive, locale: nil).lowercased().filter { $0.isASCII && $0.isLetter }
        }
        let family = authors.first?.split(separator: " ").last.map(ascii) ?? ""
        guard !family.isEmpty else { return "arxiv" + id.filter { $0.isLetter || $0.isNumber } }
        let word = LaTeXText.plain(title).split { !$0.isLetter }.map(ascii).first { $0.count > 3 }
        return family + (year.map(String.init) ?? "") + (word ?? "")
    }

    /// 쉼표나 and가 든 이름과 단체 이름은 BibTeX이 나누지 않도록 중괄호로 묶는다.
    private static func bibName(_ name: String) -> String {
        if name == "others" { return name }
        let needsBraces = name.contains(",") || name.contains(/(?i)\b(and|collaboration|consortium|team|group)\b/)
        return needsBraces ? "{\(escaped(name))}" : escaped(name)
    }

    /// 제목에 이미 든 LaTeX 명령과 수식은 두고, 그대로 쓰면 깨지는 글자만 바꾼다.
    static func escaped(_ text: String) -> String {
        let letters = Array(text)
        var depth = 0, isBalanced = true, dollars = 0, i = 0
        while i < letters.count {
            switch letters[i] {
            case "\\": i += 1
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth < 0 { isBalanced = false }
            case "$": dollars += 1
            default: break
            }
            i += 1
        }
        isBalanced = isBalanced && depth == 0
        var result = "", isMath = false
        i = 0
        while i < letters.count {
            let letter = letters[i]
            i += 1
            switch letter {
            case "\\":
                // BibTeX은 \{도 괄호로 세므로 명령으로 남기지 않는다. 끝에 홀로 남으면 닫는 괄호를 먹는다.
                guard i < letters.count else { result += "\\textbackslash{}"; break }
                switch letters[i] {
                case "{": result += isMath ? "\\lbrace " : "\\textbraceleft{}"
                case "}": result += isMath ? "\\rbrace " : "\\textbraceright{}"
                default: result += "\\\(letters[i])"
                }
                i += 1
            case "$" where dollars.isMultiple(of: 2):
                isMath.toggle()
                result.append(letter)
            case "$", "%", "#": result += "\\\(letter)"
            case "{" where !isBalanced: result += "\\textbraceleft{}"
            case "}" where !isBalanced: result += "\\textbraceright{}"
            case "&" where !isMath, "_" where !isMath: result += "\\\(letter)"
            case "~" where !isMath: result += "\\textasciitilde{}"
            case "^" where !isMath: result += "\\textasciicircum{}"
            default: result.append(letter)
            }
        }
        return result
    }
}

extension Citation {
    nonisolated init?(_ record: ArXivRecord) {
        self.init(
            key: nil, title: LaTeXText.plain(record.title),
            author: record.authors.map { $0 == "others" ? L10n.tr("외") : LaTeXText.plain($0) }.joined(separator: ", "),
            doi: record.doi, url: ArXiv.page(record.id))
        // 학술지 쪽은 유료일 수 있어 arXiv 쪽을 연다.
        link = ArXiv.page(record.id)
        arXiv = record
    }
}

/// arXiv 공개 API. 사용자가 추가를 누를 때만 번호 하나를 보낸다.
nonisolated enum ArXiv {
    enum Failure: LocalizedError, Equatable {
        case notAnID, notFound, offline, timedOut, tooLarge, busy, unreadable

        var errorDescription: String? {
            switch self {
            case .notAnID: L10n.tr("arXiv 번호나 주소가 아닙니다. 예: 2401.01234", en: "Not an arXiv ID or link. Example: 2401.01234")
            case .notFound: L10n.tr("arXiv에 없는 번호입니다", en: "arXiv has no paper with this ID")
            case .offline: L10n.tr("arXiv에 연결하지 못했습니다. 인터넷 연결을 확인하세요", en: "Couldn't reach arXiv. Check your internet connection")
            case .timedOut: L10n.tr("arXiv가 제때 답하지 않았습니다. 잠시 뒤 다시 시도하세요", en: "arXiv took too long to respond. Try again later")
            case .tooLarge: L10n.tr("arXiv의 응답이 너무 커서 읽지 않았습니다", en: "The arXiv response was too large to read")
            case .busy: L10n.tr("arXiv가 요청을 잠시 막았습니다. 잠시 뒤 다시 시도하세요", en: "arXiv is limiting requests. Try again later")
            case .unreadable: L10n.tr("arXiv의 응답을 읽지 못했습니다", en: "Couldn't read the arXiv response")
            }
        }
    }

    // MARK: 번호

    /// 번호나 arxiv.org 주소에서 번호와 판을 읽는다. 다른 주소면 `nil`.
    static func parse(_ text: String) -> (id: String, version: String)? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercased = text.lowercased()
        if ["arxiv.org/", "www.arxiv.org/"].contains(where: lowercased.hasPrefix) { text = "https://" + text }
        if text.contains("://") {
            guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()),
                  ["arxiv.org", "www.arxiv.org", "export.arxiv.org"].contains(url.host()?.lowercased()),
                  url.user() == nil, url.password() == nil, url.port == nil,
                  let match = url.path().wholeMatch(of: /\/(?:abs|pdf|html)\/(.+?)(?:\.pdf)?\/?/) else { return nil }
            text = String(match.1)
        } else {
            // 논문 옆에는 `arXiv:2401.01234v2 [cs.CL]`처럼 적혀 있다.
            text = String(text.trimmingPrefix(/(?i)arxiv:\s*/).replacing(/\s*\[[A-Za-z.\-]+\]$/, with: ""))
        }
        if let match = text.wholeMatch(of: /([0-9]{2}(?:0[1-9]|1[0-2])\.[0-9]{4,5})(v[1-9][0-9]{0,2})?/) {
            return (String(match.1), match.2.map(String.init) ?? "")
        }
        // 2007년 3월까지의 번호. API는 `cs.CL/0301012`를 찾지 못하고 `cs/0301012`만 찾는다.
        if let match = text.wholeMatch(of: /([A-Za-z]+(?:-[A-Za-z]+)?)(?:\.[A-Za-z]{2})?\/([0-9]{2}(?:0[1-9]|1[0-2])[0-9]{3})(v[1-9][0-9]{0,2})?/) {
            return ("\(match.1.lowercased())/\(match.2)", match.3.map(String.init) ?? "")
        }
        return nil
    }

    static func page(_ id: String) -> String { "https://arxiv.org/abs/" + id }

    /// arXiv가 모든 논문에 붙이는 DOI. BibTeX나 Zotero로 가져온 같은 논문을 알아보는 데 쓴다.
    static func workID(_ link: String?) -> String? {
        guard let link, link.contains("://"), let id = parse(link)?.id else { return nil }
        return "doi:10.48550/arxiv." + id
    }

    // MARK: 요청

    static let maxBytes = 2_000_000
    static let session = makeSession()

    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        // 기본값은 사용자의 언어 목록을 보낸다.
        configuration.httpAdditionalHeaders = ["User-Agent": "MyNotch", "Accept-Language": "en"]
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }

    static func isAllowed(_ url: URL) -> Bool {
        url.scheme == "https" && url.host() == "export.arxiv.org" && url.port == nil && url.user() == nil && url.password() == nil
    }

    @concurrent static func fetch(_ text: String, session: URLSession = session) async throws -> ArXivRecord {
        guard let (id, version) = parse(text) else { throw Failure.notAnID }
        var components = URLComponents(string: "https://export.arxiv.org/api/query")!
        components.queryItems = [URLQueryItem(name: "id_list", value: id + version)]
        do {
            let (bytes, response) = try await session.bytes(from: components.url!)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: break
            // 번호의 형식이 틀렸다는 답이다.
            case 400, 404: throw Failure.notFound
            case 429, 503: throw Failure.busy
            default: throw Failure.unreadable
            }
            guard response.expectedContentLength <= maxBytes else { throw Failure.tooLarge }
            var data = Data()
            for try await byte in bytes {
                guard data.count < maxBytes else { throw Failure.tooLarge }
                data.append(byte)
            }
            return try record(from: data, id: id)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw Failure.timedOut
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed: throw Failure.offline
            default: throw Failure.unreadable
            }
        }
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? {
            request.url.map(isAllowed) == true ? request : nil
        }
    }

    // MARK: Atom

    /// 없는 번호에는 항목이 없거나, 논문이 아닌 오류 항목이 온다.
    static func record(from data: Data, id: String) throws -> ArXivRecord {
        let reader = AtomReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), reader.isFeed else { throw Failure.unreadable }
        guard let entry = reader.entry, let found = parse(entry.id) else { throw Failure.notFound }
        guard found.id == id, !entry.title.isEmpty else { throw Failure.unreadable }
        // 수천 명이 쓴 논문도 있다. 나머지는 BibTeX의 관례대로 others로 줄인다.
        let authors = entry.authors.count > 100 ? entry.authors.prefix(100) + ["others"] : entry.authors
        return ArXivRecord(
            id: id, title: entry.title, authors: authors, year: Int(entry.published.prefix(4)),
            category: entry.category.flatMap { $0.wholeMatch(of: /[A-Za-z.\-]+/) == nil ? nil : $0 },
            doi: entry.doi.firstMatch(of: /10\.[0-9]{4,9}\/[^\s{}\\]+/).map { String($0.output) })
    }

    private final class AtomReader: NSObject, XMLParserDelegate {
        struct Entry { var id = "", title = "", published = "", doi = "", category: String?, authors: [String] = [] }

        private(set) var isFeed = false
        private(set) var entry: Entry?
        private var isFinished = false
        private var path: [String] = []
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            path.append(name)
            text = ""
            if path == ["feed"] { isFeed = true }
            guard !isFinished else { return }
            if path == ["feed", "entry"] { entry = Entry() }
            if path == ["feed", "entry", "primary_category"] { entry?.category = attributes["term"] }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            defer { _ = path.popLast(); text = "" }
            guard !isFinished else { return }
            let value = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            switch path.dropFirst(2) {
            case []: if path == ["feed", "entry"] { isFinished = true }
            case ["id"]: entry?.id = value
            case ["title"]: entry?.title = value
            case ["published"]: entry?.published = value
            case ["doi"]: entry?.doi = value
            case ["author", "name"]: if !value.isEmpty { entry?.authors.append(value) }
            default: break
            }
        }
    }
}
