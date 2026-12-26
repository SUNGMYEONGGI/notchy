import Foundation
import Synchronization
import Testing
@testable import MyNotch

private nonisolated final class FakeArXivServer: URLProtocol {
    static let requests = Mutex<[URLRequest]>([])
    static let answer = Mutex<Result<(status: Int, body: Data), URLError>>(.success((200, Data())))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests.withLock { $0.append(request) }
        switch Self.answer.withLock({ $0 }) {
        case .failure(let error): client?.urlProtocol(self, didFailWithError: error)
        case .success(let (status, body)):
            let location = "https://arxiv.org.evil.com/api"
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: status == 302 ? ["Location": location] : [:])!
            if status == 302 { client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: location)!), redirectResponse: response) }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

@Suite(.serialized)
struct ArXivTests {
    /// 2026-12-26에 받은 실제 응답의 모양. 제목의 줄바꿈과 특수문자만 더했다.
    static func feed(_ entry: String) -> Data {
        Data("""
            <?xml version='1.0' encoding='UTF-8'?>
            <feed xmlns:opensearch="http://a9.com/-/spec/opensearch/1.1/" xmlns:arxiv="http://arxiv.org/schemas/atom" xmlns="http://www.w3.org/2005/Atom">
              <id>https://arxiv.org/api/zUwBFJ</id>
              <title>arXiv Query: search_query=&amp;id_list=hep-th/9711200</title>
              \(entry)
            </feed>
            """.utf8)
    }

    static let entry = """
        <entry>
          <id>http://arxiv.org/abs/hep-th/9711200v3</id>
          <title>The Large $N$ Limit of
            Field Theories &amp; 100% Supergravity</title>
          <published>1997-11-27T23:53:13Z</published>
          <summary>Not the title</summary>
          <category term="gr-qc" scheme="http://arxiv.org/schemas/atom"/>
          <arxiv:primary_category term="hep-th"/>
          <author><name>Juan M. Maldacena</name><arxiv:affiliation>Harvard</arxiv:affiliation></author>
          <author><name>ATLAS and CMS Collaborations</name></author>
          <arxiv:doi>10.1023/A:1026654312961</arxiv:doi>
        </entry>
        """
    static let error = """
        <entry><id>https://arxiv.org/api/errors#incorrect_id_format_for_foo/0301012</id><title>Error</title><published>2026-12-26T08:10:41Z</published></entry>
        """

    @Test(arguments: [
        ("2401.01234", "2401.01234", ""), (" 2401.01234v2\n", "2401.01234", "v2"), ("arXiv:2401.01234", "2401.01234", ""),
        ("arxiv: 0704.0001v1 [cs.CL]", "0704.0001", "v1"), ("cs.CL/0301012", "cs/0301012", ""), ("hep-th/9711200v3", "hep-th/9711200", "v3"),
        ("https://arxiv.org/abs/2401.01234", "2401.01234", ""), ("http://www.arxiv.org/abs/math.GT/0309136?context=math", "math/0309136", ""),
        ("https://arxiv.org/pdf/2401.01234v2.pdf#page=3", "2401.01234", "v2"), ("https://arxiv.org/pdf/cs/0301012", "cs/0301012", ""),
        ("arxiv.org/abs/2401.01234/", "2401.01234", ""),
    ]) func readsIDsAndLinks(text: String, id: String, version: String) throws {
        let parsed = try #require(ArXiv.parse(text))
        #expect(parsed.id == id && parsed.version == version)
    }

    @Test(arguments: [
        "", "2401", "2413.01234", "2401.123", "2401.01234v0", "2401.01234x", "２４０１.01234", "https://arxiv.org.evil.com/abs/2401.01234",
        "https://evil.com/arxiv.org/abs/2401.01234", "https://arxiv.org@evil.com/abs/2401.01234", "https://me:pw@arxiv.org/abs/2401.01234",
        "https://arxiv.org:8443/abs/2401.01234", "ftp://arxiv.org/abs/2401.01234", "https://arxiv.org/list/cs.CL", "https://arxiv.org/abs/../2401.01234",
        "2401.01234,2401.01235", "2401.01234&start=1", "10.1000/xyz",
    ]) func refusesAnythingElse(text: String) {
        #expect(ArXiv.parse(text) == nil)
    }

    @Test func fetchesOnePaperWithoutPersonalData() async throws {
        FakeArXivServer.requests.withLock { $0 = [] }
        FakeArXivServer.answer.withLock { $0 = .success((200, Self.feed(Self.entry))) }
        let record = try await ArXiv.fetch("hep-th/9711200v3", session: ArXiv.makeSession(protocolClasses: [FakeArXivServer.self]))
        #expect(record == ArXivRecord(
            id: "hep-th/9711200", title: "The Large $N$ Limit of Field Theories & 100% Supergravity",
            authors: ["Juan M. Maldacena", "ATLAS and CMS Collaborations"], year: 1997, category: "hep-th", doi: "10.1023/A:1026654312961"))
        let requests = FakeArXivServer.requests.withLock { $0 }
        #expect(requests.map { $0.url?.absoluteString } == ["https://export.arxiv.org/api/query?id_list=hep-th/9711200v3"])
        #expect(requests[0].value(forHTTPHeaderField: "User-Agent") == "MyNotch" && requests[0].value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test func explainsEveryFailure() async throws {
        let session = ArXiv.makeSession(protocolClasses: [FakeArXivServer.self])
        let mismatched = String(decoding: Self.feed(Self.entry), as: UTF8.self).replacing("hep-th/9711200v3", with: "hep-th/9711201v3")
        let cases: [(Result<(status: Int, body: Data), URLError>, ArXiv.Failure)] = [
            (.success((200, Self.feed(""))), .notFound), (.success((200, Self.feed(Self.error))), .notFound), (.success((400, Self.feed(Self.error))), .notFound),
            (.success((200, Data(mismatched.utf8))), .unreadable), (.success((200, Data("<html><p>".utf8))), .unreadable), (.success((200, Data())), .unreadable),
            (.success((500, Data())), .unreadable), (.success((429, Data())), .busy), (.success((302, Data())), .unreadable),
            (.success((200, Data(repeating: 32, count: ArXiv.maxBytes + 1))), .tooLarge),
            (.failure(URLError(.notConnectedToInternet)), .offline), (.failure(URLError(.timedOut)), .timedOut),
        ]
        for (answer, failure) in cases {
            FakeArXivServer.requests.withLock { $0 = [] }
            FakeArXivServer.answer.withLock { $0 = answer }
            await #expect(throws: failure) { try await ArXiv.fetch("hep-th/9711200", session: session) }
            #expect(FakeArXivServer.requests.withLock { $0.allSatisfy { $0.url?.host() == "export.arxiv.org" } }, "다른 서버로 넘어가지 않는다")
        }
    }

    /// 외부 파일을 가리키는 엔티티는 내용으로 들어오지 않는다.
    @Test func ignoresExternalEntities() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("SECRET".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let text = String(decoding: Self.feed(Self.entry), as: UTF8.self)
            .replacing("<feed ", with: "<!DOCTYPE feed [<!ENTITY x SYSTEM \"\(file.absoluteString)\">]><feed ", maxReplacements: 1)
            .replacing("The Large", with: "The &x; Large")
        let record = try? ArXiv.record(from: Data(text.utf8), id: "hep-th/9711200")
        #expect(record?.title.contains("SECRET") != true)
    }

    @Test func writesBibTeXThatReadsBack() throws {
        let record = try ArXiv.record(from: Self.feed(Self.entry), id: "hep-th/9711200")
        #expect(record.bibTeX == #"""
            @misc{maldacena1997large,
              title={The Large $N$ Limit of Field Theories \& 100\% Supergravity},
              author={Juan M. Maldacena and {ATLAS and CMS Collaborations}},
              year={1997},
              eprint={hep-th/9711200},
              archivePrefix={arXiv},
              primaryClass={hep-th},
              doi={10.1023/A:1026654312961},
              url={https://arxiv.org/abs/hep-th/9711200}
            }

            """#)
        let contents = CitationFile.bibTeX(record.bibTeX)
        #expect(contents.skipped == 0 && contents.citations.first?.author == "Juan M. Maldacena, ATLAS and CMS Collaborations")
        #expect(contents.citations.first?.title == "The Large N Limit of Field Theories & 100% Supergravity")
    }

    @Test(arguments: [
        ("50% of $x_1^2$ & a_b #1", ##"50\% of $x_1^2$ \& a\_b \#1"##), (#"Caf\'e \& {\em x}"#, #"Caf\'e \& {\em x}"#), ("costs $5", #"costs \$5"#),
        ("open {brace", #"open \textbraceleft{}brace"#), ("a } b { c", #"a \textbraceright{} b \textbraceleft{} c"#), (#"set \{1\}"#, #"set \textbraceleft{}1\textbraceright{}"#),
        (#"ends with \"#, #"ends with \textbackslash{}"#), ("~10^2", #"\textasciitilde{}10\textasciicircum{}2"#), ("한글 제목", "한글 제목"),
    ]) func escapesWhatBreaksBibTeX(text: String, expected: String) {
        #expect(ArXivRecord.escaped(text) == expected)
        #expect(BibTeX.parse("@misc{k, title={\(ArXivRecord.escaped(text))}, year={1}}").entries.first?.fields["year"] == "1")
    }

    @Test func mergesWithTheSamePaperFromAFile() throws {
        let record = ArXivRecord(id: "2401.01234", title: "A Title", authors: ["Ann Lee"], year: 2024, category: "cs.CL")
        let citation = try #require(Citation(record))
        #expect(citation.link == "https://arxiv.org/abs/2401.01234")
        for bib in [
            "@misc{x, title={A title}, url={https://arxiv.org/abs/2401.01234v1}}",
            "@misc{x, title={A title}, doi={10.48550/arXiv.2401.01234}}",
        ] {
            let imported = CitationFile.bibTeX(bib).citations
            var data = ResearchData()
            #expect(data.merge(imported) == (1, 0) && data.merge([citation]) == (0, 1) && data.papers.count == 1)
            #expect(data.papers[0].arXiv == record)
            #expect(data.merge(imported) == (0, 1) && data.papers[0].arXiv == record, "파일을 다시 가져와도 BibTeX을 만들 수 있다")
        }
        // 이 기능이 생기기 전에 가져온 논문에는 주소만 있다.
        var old = ResearchData(papers: [Paper(title: "A title", link: "https://arxiv.org/abs/2401.01234", source: .init(ids: ["bib:x"], title: "A title", author: ""))])
        #expect(old.merge([citation]) == (0, 1) && old.papers.count == 1)
    }

    @Test func addsOnlyWhenAskedAndKeepsTheTextOnFailure() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let asked = Mutex<[String]>([])
        var copied: [String] = []
        let module = ResearchModule(
            notices: NoticeCenter(), directory: folder, texOutput: folder.appending(path: "tex"), texTools: [],
            fetchArXiv: { text in
                asked.withLock { $0.append(text) }
                if text == "2401.00000" { throw ArXiv.Failure.notFound }
                return ArXivRecord(id: "2401.01234", title: "A Title", authors: ["Ann Lee"], year: 2024, category: "cs.CL")
            },
            copy: { copied.append($0) })
        module.start()
        defer { module.stop() }
        module.didOpen()
        module.arXivText = "https://arxiv.org.evil.com/abs/2401.01234"
        module.addArXiv()
        #expect(module.problem != nil && !module.isBusy && asked.withLock { $0.isEmpty })
        module.arXivText = "2401.00000"
        module.addArXiv()
        try await waitUntil { !module.isBusy }
        #expect(module.problem == ArXiv.Failure.notFound.localizedDescription && module.arXivText == "2401.00000" && module.data.papers.isEmpty)
        for _ in 0..<2 {
            module.arXivText = "2401.01234"
            module.addArXiv()
            #expect(module.isBusy)
            module.addArXiv()
            try await waitUntil { !module.isBusy }
        }
        #expect(module.problem == nil && module.arXivText.isEmpty && module.data.papers.map(\.title) == ["A Title"])
        #expect(asked.withLock { $0.count } == 3, "누른 만큼만 요청한다")
        module.copyBibTeX(module.data.papers[0])
        #expect(copied.first?.hasPrefix("@misc{lee2024title,") == true)
    }
}
