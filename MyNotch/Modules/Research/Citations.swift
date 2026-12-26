import Foundation

/// 참고문헌 파일에서 읽은 논문 하나.
nonisolated struct Citation: Equatable, Sendable {
    /// 같은 논문인지 알아보는 값. 확실한 것부터 `zotero:`, `doi:`, `bib:` 순서다.
    var ids: [String]
    var title: String
    var author: String
    var link: String?
    var arXiv: ArXivRecord?

    /// 인용 키는 파일마다 따로 정하므로 다른 논문이 같은 키를 쓸 수 있다.
    func isSameWork(_ other: Paper.Source) -> Bool {
        // arXiv에도 있는 논문은 DOI가 둘일 수 있다.
        let mine = ids.filter { $0.hasPrefix("doi:") }, theirs = other.ids.filter { $0.hasPrefix("doi:") }
        if !mine.isEmpty, !theirs.isEmpty { return !theirs.isDisjoint(with: mine) }
        return title == other.title || author == other.author
    }

    init?(key: String?, zotero: (id: String, link: String)? = nil, title: String, author: String, doi: String?, url: String?) {
        guard !title.isEmpty else { return nil }
        (self.title, self.author) = (title, author)
        let doi = doi.flatMap { $0.firstMatch(of: /10\.\d{4,9}\/\S+/).map { String($0.output) } }
        ids = [zotero?.id, doi.map { "doi:" + $0.lowercased() }, ArXiv.workID(url), key.flatMap { $0.isEmpty ? nil : "bib:" + $0 }].compactMap(\.self)
        // 구분할 값이 없으면 제목과 저자로 알아본다.
        if ids.isEmpty { ids = ["text:\(title)|\(author)"] }
        // 가져온 파일의 주소는 사용자가 직접 적은 것이 아니므로 웹 주소만 받는다.
        let web = Self.webURL(url)
        link = zotero?.link ?? doi.flatMap(Self.doiLink) ?? web
    }

    static func webURL(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace),
              let target = OpenTarget.web(trimmed),
              let parsed = URL(string: target.value),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              !(parsed.host() ?? "").isEmpty else { return nil }
        return target.value
    }

    static func isAllowedPaperLink(_ link: String) -> Bool {
        if webURL(link) != nil { return true }
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "zotero",
              url.host()?.lowercased() == "select" else { return false }
        return true
    }

    private static func doiLink(_ doi: String) -> String? {
        doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["?", "#", "%"])).map { "https://doi.org/" + $0 }
    }

    /// 한글과 한자 이름은 성을 앞에 붙여 쓴다.
    static func fullName(given: String, family: String) -> String {
        let isEastAsian = (family + given).unicodeScalars.contains { (0x3040...0x9FFF).contains($0.value) || (0xAC00...0xD7A3).contains($0.value) }
        return isEastAsian ? family + given : [given, family].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Zotero에서 내보낸 파일. Zotero 데이터베이스는 읽지 않는다.
nonisolated enum CitationFile {
    struct Contents: Equatable, Sendable {
        var citations: [Citation] = []
        /// 형식이 깨졌거나 제목이 없어 건너뛴 항목 수.
        var skipped = 0
    }

    enum Failure: LocalizedError {
        case tooLarge, notCitations

        var errorDescription: String? {
            switch self {
            case .tooLarge: L10n.tr("50MB가 넘는 파일은 가져올 수 없습니다")
            case .notCitations: L10n.tr("BibTeX나 CSL JSON 형식이 아닙니다")
            }
        }
    }

    static func read(_ url: URL) throws -> Contents {
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 50_000_000 else { throw Failure.tooLarge }
        var data = try Data(contentsOf: url)
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        if url.pathExtension.lowercased() == "json" { return try cslJSON(Data(data)) }
        // 오래된 .bib 파일은 UTF-8이 아닌 경우가 있다.
        let contents = bibTeX(String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? "")
        guard contents != Contents() || data.isEmpty else { throw Failure.notCitations }
        return contents
    }

    static func bibTeX(_ text: String) -> Contents {
        let (entries, broken) = BibTeX.parse(text)
        var contents = Contents(skipped: broken)
        for entry in entries {
            func address(_ name: String) -> String? {
                entry.fields[name]?.replacing("\\textasciitilde", with: "~").filter { !"{}\\".contains($0) }.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let people = entry.fields["author"] ?? entry.fields["editor"] ?? ""
            if let citation = Citation(
                key: entry.key, title: LaTeXText.plain(entry.fields["title"] ?? ""),
                author: BibTeX.names(people).joined(separator: ", "), doi: address("doi"), url: address("url")) {
                contents.citations.append(citation)
            } else {
                contents.skipped += 1
            }
        }
        return contents
    }

    static func cslJSON(_ data: Data) throws -> Contents {
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [Any] else { throw Failure.notCitations }
        var contents = Contents()
        for item in items {
            guard let item = item as? [String: Any], let title = item["title"] as? String else {
                contents.skipped += 1
                continue
            }
            let id = (item["id"] as? String) ?? (item["id"] as? Int).map(String.init) ?? ""
            let zotero = zoteroItem(id)
            let people = (item["author"] ?? item["editor"]) as? [[String: Any]] ?? []
            let names = people.map { person in
                person["literal"] as? String ?? Citation.fullName(
                    given: person["given"] as? String ?? "",
                    family: [person["non-dropping-particle"], person["family"]].compactMap { $0 as? String }.joined(separator: " "))
            }
            if let citation = Citation(
                key: item["citation-key"] as? String ?? (zotero == nil ? id : nil), zotero: zotero,
                title: title.replacing(/<\/?(i|b|sup|sub|span|sc)\b[^>]*>/, with: "").split(whereSeparator: \.isWhitespace).joined(separator: " "),
                author: names.filter { !$0.isEmpty }.joined(separator: ", "),
                doi: item["DOI"] as? String, url: item["URL"] as? String) {
                contents.citations.append(citation)
            } else {
                contents.skipped += 1
            }
        }
        return contents
    }

    /// Zotero의 CSL JSON은 `http://zotero.org/users/123/items/ABCD2345` 형식의 id를 쓴다.
    private static func zoteroItem(_ id: String) -> (id: String, link: String)? {
        guard let match = id.wholeMatch(of: /https?:\/\/(?:www\.)?zotero\.org\/(users|groups)\/((?:local\/)?\w+)\/items\/(\w+)/) else { return nil }
        let (_, kind, owner, key) = match.output
        return ("zotero:\(kind)/\(owner)/\(key)", "zotero://select/\(kind == "users" ? "library" : "groups/\(owner)")/items/\(key)")
    }
}

/// BibTeX 해석기. 깨진 항목은 건너뛰고 다음 항목부터 이어서 읽는다.
nonisolated struct BibTeX {
    struct Entry: Equatable {
        var key: String
        /// 이름은 소문자. 값은 LaTeX 명령이 남아 있는 원문이다.
        var fields: [String: String] = [:]
    }

    private struct Broken: Error {}

    /// 문법에 쓰이는 글자는 모두 ASCII라 바이트로 읽어도 한글이 깨지지 않는다.
    private let bytes: [UInt8]
    private var i = 0
    private var strings = Dictionary(uniqueKeysWithValues: ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"].map { ($0, $0) })

    static func parse(_ text: String) -> (entries: [Entry], skipped: Int) {
        var parser = BibTeX(bytes: Array(text.utf8))
        return parser.run()
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    private mutating func run() -> (entries: [Entry], skipped: Int) {
        var entries: [Entry] = [], skipped = 0
        /// 깨진 항목 안에 있는 @를 새 항목으로 읽지 않으려고, 복구할 때는 줄 맨 앞의 @만 찾는다.
        var isRecovering = false
        while i < bytes.count {
            guard startsEntry(at: i), !isRecovering || isLineStart(i) else {
                i += 1
                continue
            }
            isRecovering = false
            i += 1
            let type = word().lowercased()
            skipSpace()
            let close = UInt8(ascii: bytes[i] == UInt8(ascii: "{") ? "}" : ")")
            i += 1
            let body = i
            do {
                switch type {
                case "comment", "preamble":
                    _ = try text(until: close, allowsEntries: true)
                case "string":
                    let (name, value) = try field()
                    skipSpace()
                    guard consume(close) else { throw Broken() }
                    strings[name] = value
                default:
                    entries.append(try entry(close))
                }
            } catch {
                i = body
                isRecovering = true
                if type != "comment" { skipped += 1 }
            }
        }
        return (entries, skipped)
    }

    private mutating func entry(_ close: UInt8) throws -> Entry {
        let start = i
        while i < bytes.count, bytes[i] != UInt8(ascii: ","), bytes[i] != close {
            // 키를 빼먹고 바로 필드를 쓴 항목.
            guard !"={}\"@".utf8.contains(bytes[i]) else { throw Broken() }
            i += 1
        }
        var entry = Entry(key: string(start..<i).trimmingCharacters(in: .whitespacesAndNewlines))
        while true {
            skipSpace()
            while consume(UInt8(ascii: ",")) { skipSpace() }
            if consume(close) { return entry }
            let (name, value) = try field()
            if entry.fields[name] == nil { entry.fields[name] = value }
            skipSpace()
            guard i < bytes.count, bytes[i] == UInt8(ascii: ",") || bytes[i] == close else { throw Broken() }
        }
    }

    private mutating func field() throws -> (String, String) {
        skipSpace()
        let name = word().lowercased()
        skipSpace()
        guard !name.isEmpty, consume(UInt8(ascii: "=")) else { throw Broken() }
        var value = ""
        repeat {
            skipSpace()
            if consume(UInt8(ascii: "{")) {
                value += try text(until: UInt8(ascii: "}"))
            } else if consume(UInt8(ascii: "\"")) {
                value += try text(until: UInt8(ascii: "\""))
            } else {
                let token = word()
                guard !token.isEmpty else { throw Broken() }
                value += strings[token.lowercased()] ?? token
            }
            skipSpace()
        } while consume(UInt8(ascii: "#"))
        return (name, value)
    }

    /// 중괄호의 짝을 세며 `end`까지 읽는다. 값 안에서 새 항목이 시작되면 닫는 괄호가 빠진 것으로 본다.
    private mutating func text(until end: UInt8, allowsEntries: Bool = false) throws -> String {
        let start = i
        var depth = 0
        while i < bytes.count {
            let byte = bytes[i]
            if byte == end, depth == 0, !(end == UInt8(ascii: "\"") && bytes[i - 1] == UInt8(ascii: "\\")) {
                i += 1
                return string(start..<i - 1)
            }
            if byte == UInt8(ascii: "{") { depth += 1 }
            if byte == UInt8(ascii: "}") { depth -= 1 }
            if depth < 0 || (!allowsEntries && isLineStart(i) && startsEntry(at: i)) { throw Broken() }
            i += 1
        }
        throw Broken()
    }

    // MARK: 글자

    private func startsEntry(at index: Int) -> Bool {
        guard bytes[index] == UInt8(ascii: "@") else { return false }
        var next = index + 1
        while next < bytes.count, Self.isLetter(bytes[next]) { next += 1 }
        guard next > index + 1 else { return false }
        while next < bytes.count, Self.isSpace(bytes[next]) { next += 1 }
        return next < bytes.count && (bytes[next] == UInt8(ascii: "{") || bytes[next] == UInt8(ascii: "("))
    }

    private func isLineStart(_ index: Int) -> Bool {
        var previous = index - 1
        while previous >= 0, bytes[previous] == UInt8(ascii: " ") || bytes[previous] == UInt8(ascii: "\t") { previous -= 1 }
        return previous < 0 || bytes[previous] == UInt8(ascii: "\n") || bytes[previous] == UInt8(ascii: "\r")
    }

    private static func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }
    private static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
    private func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    private mutating func skipSpace() { while i < bytes.count, Self.isSpace(bytes[i]) { i += 1 } }

    private mutating func consume(_ byte: UInt8) -> Bool {
        guard i < bytes.count, bytes[i] == byte else { return false }
        i += 1
        return true
    }

    private mutating func word() -> String {
        let start = i
        while i < bytes.count, !Self.isSpace(bytes[i]), !"{}()\"=,#@".utf8.contains(bytes[i]) { i += 1 }
        return string(start..<i)
    }

    // MARK: 이름

    /// `Last, First and {Research Group}` 형식의 저자를 보통 이름으로 바꾼다.
    static func names(_ text: String) -> [String] {
        var names = [""], depth = 0
        for word in text.split(whereSeparator: \.isWhitespace) {
            if word.lowercased() == "and", depth == 0 {
                names.append("")
            } else {
                names[names.count - 1] += (names[names.count - 1].isEmpty ? "" : " ") + word
            }
            depth += word.count { $0 == "{" } - word.count { $0 == "}" }
        }
        return names.map { name in
            if name.lowercased() == "others" { return L10n.tr("외") }
            let isGroup = name.hasPrefix("{") && name.hasSuffix("}")
            let parts = isGroup ? [] : name.split(separator: ",").map { LaTeXText.plain(String($0)) }
            return parts.count > 1 ? Citation.fullName(given: parts.last!, family: parts[0]) : LaTeXText.plain(name)
        }.filter { !$0.isEmpty }
    }
}

/// 참고문헌에 흔한 LaTeX 표기를 보통 글자로 바꾼다. 모르는 명령은 이름만 지우고 내용은 남긴다.
nonisolated enum LaTeXText {
    private static let accents: [String: String] = [
        "\"": "\u{308}", "'": "\u{301}", "`": "\u{300}", "^": "\u{302}", "~": "\u{303}", "=": "\u{304}", ".": "\u{307}",
        "c": "\u{327}", "v": "\u{30C}", "u": "\u{306}", "H": "\u{30B}", "r": "\u{30A}", "k": "\u{328}", "d": "\u{323}", "b": "\u{331}",
    ]
    private static let symbols = [
        "o": "ø", "O": "Ø", "l": "ł", "L": "Ł", "ss": "ß", "ae": "æ", "AE": "Æ", "oe": "œ", "OE": "Œ", "aa": "å", "AA": "Å",
        "i": "ı", "j": "ȷ", "textendash": "–", "textemdash": "—", "textquoteright": "’", "textquoteleft": "‘", "textasciitilde": "~",
        "textbackslash": "\\", "textbar": "|", "textless": "<", "textgreater": ">", "ldots": "…", "dots": "…", "times": "×", "LaTeX": "LaTeX", "TeX": "TeX",
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "lambda": "λ", "mu": "μ", "pi": "π", "sigma": "σ",
    ]

    static func plain(_ text: String) -> String {
        let letters = Array(text)
        var result = "", i = 0
        while i < letters.count {
            let letter = letters[i]
            i += 1
            switch letter {
            case "{", "}", "$": continue
            case "~": result += " "
            case "\\" where i < letters.count:
                var name = String(letters[i])
                i += 1
                if letters[i - 1].isASCII, letters[i - 1].isLetter {
                    while i < letters.count, letters[i].isASCII, letters[i].isLetter {
                        name.append(letters[i])
                        i += 1
                    }
                    while i < letters.count, letters[i].isWhitespace { i += 1 }
                }
                if let accent = accents[name] {
                    var next = i
                    while next < letters.count, letters[next] == "{" || letters[next] == " " || letters[next] == "\\" { next += 1 }
                    if next < letters.count, letters[next].isLetter {
                        result += (String(letters[next]) + accent).precomposedStringWithCanonicalMapping
                        i = next + 1
                    } else if name == "~" || name == "^" {
                        result += name
                    }
                } else if let symbol = symbols[name] {
                    result += symbol
                } else if name == "\\" {
                    result += " "
                } else if name.count == 1, name.first?.isLetter == false {
                    result += name
                }
            default: result.append(letter)
            }
        }
        for (from, to) in [("---", "—"), ("--", "–"), ("``", "“"), ("''", "”")] { result = result.replacing(from, with: to) }
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
