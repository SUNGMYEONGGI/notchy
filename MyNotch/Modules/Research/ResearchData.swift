import Foundation

/// 마감 시각. 순간과 입력한 시간대를 함께 저장해, 여행 중에도 원래 공지와 현지 시각을 모두 보여 준다.
nonisolated struct Deadline: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title = ""
    var date: Date
    var zone: String

    /// 학회 마감에 흔한 Anywhere on Earth(UTC-12). POSIX 이름이라 부호가 반대다.
    static let aoe = "Etc/GMT+12"
    static var zones: [(String, String)] {
        [
            (aoe, "AoE"), ("Asia/Seoul", L10n.tr("한국")), ("GMT", "UTC"), ("America/Los_Angeles", L10n.tr("미국 서부")),
            ("America/New_York", L10n.tr("미국 동부")), ("Europe/London", L10n.tr("영국")), ("Europe/Paris", L10n.tr("중부 유럽")),
        ]
    }

    var timeZone: TimeZone { TimeZone(identifier: zone) ?? .gmt }
    static func zoneName(_ zone: String) -> String { zones.first { $0.0 == zone }?.1 ?? zone }

    /// 시간대를 바꿔도 적어 둔 날짜와 시각은 그대로 두고 순간만 다시 계산한다.
    mutating func move(to newZone: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        zone = newZone
        calendar.timeZone = timeZone
        date = calendar.date(from: parts) ?? date
    }

    /// `timeZone`의 날짜로 센 D-day. 당일이어도 시각이 지났으면 "지남".
    func dDay(now: Date, in timeZone: TimeZone) -> String {
        date < now ? L10n.tr("지남") : CalendarDay(date, in: timeZone).dDay(from: CalendarDay(now, in: timeZone))
    }

    static func text(_ date: Date, in timeZone: TimeZone, now: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        let sameYear = CalendarDay(date, in: timeZone).year == CalendarDay(now, in: timeZone).year
        if L10n.isEnglish {
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = sameYear ? "MMM d (EEE) HH:mm" : "yyyy MMM d (EEE) HH:mm"
        } else {
            formatter.locale = Locale(identifier: "ko_KR")
            // ko_KR의 FormatStyle은 amPM을 생략해도 12시간제로 그려 오후 4시가 04:14처럼 보이므로 24시간제를 직접 지정한다.
            formatter.dateFormat = sameYear ? "M월 d일 (E) HH:mm" : "yyyy년 M월 d일 (E) HH:mm"
        }
        return formatter.string(from: date)
    }
}

nonisolated struct ResearchProject: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var deadlines: [Deadline] = []
    var links: [OpenTarget] = []
    var memo = ""

    var displayName: String { name.allSatisfy(\.isWhitespace) ? L10n.tr("이름 없는 프로젝트") : name }

    /// 다가오는 것부터 가까운 순서로, 그다음 지난 것을 최근 순서로.
    func sortedDeadlines(now: Date) -> [Deadline] {
        deadlines.filter { $0.date >= now }.sorted { $0.date < $1.date }
            + deadlines.filter { $0.date < now }.sorted { $0.date > $1.date }
    }

    func nextDeadline(now: Date) -> Deadline? { deadlines.filter { $0.date >= now }.min { $0.date < $1.date } }
}

nonisolated struct Paper: Codable, Identifiable, Equatable, Sendable {
    enum Status: String, Codable, CaseIterable, Sendable {
        case reading, toRead, read

        var title: String {
            switch self {
            case .reading: L10n.tr("읽는 중")
            case .toRead: L10n.tr("읽을 것")
            case .read: L10n.tr("읽음")
            }
        }
    }

    /// 가져온 파일에 적혀 있던 값. 사용자가 고친 제목을 다시 가져올 때 덮어쓰지 않으려고 따로 둔다.
    struct Source: Codable, Equatable, Sendable {
        var ids: Set<String>
        var title: String
        var author: String
    }

    var id = UUID()
    var title: String
    var author = ""
    var status = Status.toRead
    var project: UUID?
    /// 원본 PDF를 가리키는 북마크. PDF 자체는 복사하지 않는다.
    var file: ShelfItem?
    /// zotero 또는 https 주소.
    var link: String?
    var source: Source?
    /// arXiv에서 등록한 논문만 있다. BibTeX을 만드는 데 쓴다.
    var arXiv: ArXivRecord?
}

nonisolated struct ResearchData: Codable, Equatable, Sendable {
    var projects: [ResearchProject] = []
    var papers: [Paper] = []
    var texFiles: [ShelfItem] = []

    /// 가져온 항목을 합친다. 같은 파일을 다시 가져와도 늘어나지 않고, 읽기 상태와 프로젝트, 직접 고친 제목은 남는다.
    mutating func merge(_ citations: [Citation]) -> (added: Int, updated: Int) {
        var index: [String: [Int]] = [:]
        for (position, paper) in papers.enumerated() {
            // 예전에 가져온 논문에는 arXiv 주소만 있고 이 값이 없다.
            let ids = (paper.source?.ids ?? []).union([ArXiv.workID(paper.link)].compactMap(\.self))
            for id in ids { index[id, default: []].append(position) }
        }
        var added = 0, updated = 0
        for citation in citations {
            let match = citation.ids.compactMap { id in
                index[id]?.first { !id.hasPrefix("bib:") || papers[$0].source.map(citation.isSameWork) == true }
            }.first
            if let match {
                let old = papers[match]
                papers[match].update(from: citation)
                if papers[match] != old { updated += 1 }
                for id in citation.ids where old.source?.ids.contains(id) != true { index[id, default: []].append(match) }
            } else {
                papers.append(Paper(
                    title: citation.title, author: citation.author, link: citation.link,
                    source: .init(ids: Set(citation.ids), title: citation.title, author: citation.author), arXiv: citation.arXiv))
                for id in citation.ids { index[id, default: []].append(papers.count - 1) }
                added += 1
            }
        }
        return (added, updated)
    }
}

private extension Paper {
    nonisolated mutating func update(from citation: Citation) {
        if title == source?.title { title = citation.title }
        if author == source?.author { author = citation.author }
        // BibTeX에는 Zotero 주소가 없다. 이미 아는 주소를 DOI로 바꾸지 않는다.
        if let new = citation.link, new.hasPrefix("zotero:") || link?.hasPrefix("zotero:") != true { link = new }
        arXiv = citation.arXiv ?? arXiv
        source = .init(ids: (source?.ids ?? []).union(citation.ids), title: citation.title, author: citation.author)
    }
}
