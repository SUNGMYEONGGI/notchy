import Foundation
import Testing
@testable import MyNotch

/// 임시 폴더를 만들고 테스트가 끝나면 지운다.
private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "MyNotchResearch-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func writeExecutable(_ url: URL, script: String) throws {
    try Data(script.utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
}

// MARK: 마감일

struct DeadlineTests {
    @Test func movePreservesWallClockTimeAcrossAoEAndSeoul() {
        // 2026-05-01 23:59 KST (UTC+9) -> 2026-05-01 14:59 UTC
        var deadline = Deadline(title: "NeurIPS", date: utcDate(2026, 5, 1, 14, 59), zone: "Asia/Seoul")
        // AoE(UTC-12)로 옮기면 같은 벽시계(2026-05-01 23:59 AoE)인 2026-05-02 11:59 UTC가 된다.
        deadline.move(to: Deadline.aoe)
        #expect(deadline.zone == Deadline.aoe)
        #expect(deadline.date == utcDate(2026, 5, 2, 11, 59))
        #expect(Deadline.zoneName(deadline.zone) == "AoE")
    }

    @Test func dDayHandlesPastSameDayTodayAndFuture() {
        let seoul = TimeZone(identifier: "Asia/Seoul")!
        // 2026-05-01 15:00 KST = 06:00 UTC
        let now = utcDate(2026, 5, 1, 6, 0)
        let earlierToday = Deadline(title: "오전", date: utcDate(2026, 5, 1, 5, 0), zone: "Asia/Seoul")
        let laterToday = Deadline(title: "자정 전", date: utcDate(2026, 5, 1, 14, 0), zone: "Asia/Seoul")
        let threeDays = Deadline(title: "사흘 뒤", date: utcDate(2026, 5, 4, 14, 0), zone: "Asia/Seoul")
        #expect(earlierToday.dDay(now: now, in: seoul) == "지남")
        #expect(laterToday.dDay(now: now, in: seoul) == "D-DAY")
        #expect(threeDays.dDay(now: now, in: seoul) == "D-3")
        #expect(Deadline.text(utcDate(2027, 1, 5, 3, 0), in: seoul, now: now).contains("2027"))
        #expect(!Deadline.text(utcDate(2026, 5, 4, 3, 0), in: seoul, now: now).contains("2026"))
        // 오후 시각이 12시간제(04:14)가 아닌 24시간제(16:14)로 표시돼야 한다.
        #expect(Deadline.text(utcDate(2026, 5, 4, 7, 14), in: seoul, now: now).contains("16:14"))
    }
}

// MARK: 참고문헌 파싱 및 병합

struct CitationTests {
    @Test func parsesBibTeXWithLaTeXTextBrokenEntryAndEastAsianNames() {
        let bib = """
        @string{venue = "NeurIPS"}
        @article{kim2026,
          title = {A {Study} on \\"Uber-fast \\LaTeX{} Parsing -- ``Part 1''},
          author = {Kim, 철수 and {Open Research Lab} and M{\\"u}ller, Hans},
          doi = {https://doi.org/10.1234/abc?x=1},
          url = {javascript:alert(1)}
        }
        @article{broken
          title = {닫히지 않음
        @inproceedings{lee2025,
          title = {한글 제목 테스트},
          author = {이, 영희},
          url = {https://example.org/paper}
        }
        @article{notitle,
          author = {Nobody}
        }
        """
        let contents = CitationFile.bibTeX(bib)
        #expect(contents.citations.count == 2)
        #expect(contents.skipped == 2)

        let first = contents.citations[0]
        #expect(first.title == "A Study on Über-fast LaTeX Parsing – “Part 1”")
        #expect(first.author == "Kim철수, Open Research Lab, Hans Müller")
        #expect(first.ids.contains("doi:10.1234/abc?x=1"))
        #expect(first.ids.contains("bib:kim2026"))
        // javascript: 주소는 무시하고 DOI 링크를 만든다.
        #expect(first.link == "https://doi.org/10.1234/abc%3Fx=1")

        let second = contents.citations[1]
        #expect(second.title == "한글 제목 테스트")
        #expect(second.author == "이영희")
        #expect(second.link == "https://example.org/paper")
    }

    @Test func parsesZoteroCSLJSONAndExtractsSelectLinks() throws {
        let json = """
        [
          {
            "id": "http://zotero.org/users/12345/items/ABCD2345",
            "title": "<i>Attention</i> Is All You Need",
            "author": [{"given": "Ashish", "family": "Vaswani"}, {"given": "지민", "family": "박"}],
            "DOI": "10.5555/3295222.3295349"
          },
          {
            "id": "https://zotero.org/groups/99/items/GRP01",
            "title": "Group Paper",
            "author": [{"literal": "연구팀"}]
          },
          {
            "id": "bad-item"
          }
        ]
        """
        let contents = try CitationFile.cslJSON(Data(json.utf8))
        #expect(contents.citations.count == 2)
        #expect(contents.skipped == 1)
        #expect(contents.citations[0].title == "Attention Is All You Need")
        #expect(contents.citations[0].author == "Ashish Vaswani, 박지민")
        #expect(contents.citations[0].link == "zotero://select/library/items/ABCD2345")
        #expect(contents.citations[0].ids.contains("zotero:users/12345/ABCD2345"))
        #expect(contents.citations[1].link == "zotero://select/groups/99/items/GRP01")
    }

    @Test func rejectsTooLargeAndNonCitationFiles() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let large = dir.appending(path: "huge.bib")
        FileManager.default.createFile(atPath: large.path, contents: nil)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: 50_000_001)
        try handle.close()
        #expect(throws: CitationFile.Failure.self) { _ = try CitationFile.read(large) }

        let junk = dir.appending(path: "notes.bib")
        try Data("just plain text without entries".utf8).write(to: junk)
        #expect(throws: CitationFile.Failure.self) { _ = try CitationFile.read(junk) }

        let badJSON = dir.appending(path: "broken.json")
        try Data("{\"not\": \"array\"}".utf8).write(to: badJSON)
        #expect(throws: CitationFile.Failure.self) { _ = try CitationFile.read(badJSON) }
    }

    @Test func mergeDeduplicatesAndPreservesUserEditsAndZoteroLink() throws {
        var data = ResearchData()
        let projectID = UUID()
        let zotero = try #require(Citation(
            key: "vaswani2017", zotero: ("zotero:users/1/ABCD", "zotero://select/library/items/ABCD"),
            title: "Original Title", author: "A. Vaswani", doi: "10.1000/xyz", url: nil))
        let first = data.merge([zotero])
        #expect(first == (added: 1, updated: 0))

        // 사용자가 제목, 상태, 프로젝트를 직접 수정한다.
        data.papers[0].title = "내 요약 제목"
        data.papers[0].status = .reading
        data.papers[0].project = projectID

        // 같은 논문을 BibTeX(DOI만 있고 Zotero 주소 없음, 저자 수정됨)로 다시 가져온다.
        let bib = try #require(Citation(
            key: "otherkey", title: "Changed Title", author: "Ashish Vaswani", doi: "10.1000/XYZ", url: nil))
        let second = data.merge([bib])
        #expect(second == (added: 0, updated: 1))
        #expect(data.papers.count == 1)
        #expect(data.papers[0].title == "내 요약 제목")
        #expect(data.papers[0].author == "Ashish Vaswani")
        #expect(data.papers[0].status == .reading)
        #expect(data.papers[0].project == projectID)
        #expect(data.papers[0].link == "zotero://select/library/items/ABCD")

        // 같은 인용 키라도 DOI가 다르면 다른 논문으로 추가된다.
        let unrelated = try #require(Citation(
            key: "vaswani2017", title: "Different Work", author: "Someone Else", doi: "10.2000/other", url: nil))
        let third = data.merge([unrelated])
        #expect(third == (added: 1, updated: 0))
        #expect(data.papers.count == 2)
    }

    @Test func latexTextConvertsSymbolsAndAccents() {
        #expect(LaTeXText.plain(#"Caf\'e {\em na\"ive} --- a~b"#) == "Café naïve — a b")
    }
}

// MARK: LaTeX 로그 및 빌더

struct TexLogAndBuilderTests {
    @Test func unwrapHandlesKoreanSplitAt79BytesAndCharacters() {
        let longKorean = "오류: " + String(repeating: "가", count: 40) + " 끝"
        let bytes = Array(longKorean.utf8)
        let part1 = Data(bytes.prefix(79))
        let part2 = Data(bytes.dropFirst(79))
        let wrapped = part1 + Data([UInt8(ascii: "\n")]) + part2 + Data([UInt8(ascii: "\n")])
        #expect(TexLog.unwrap(wrapped) == [longKorean, ""])

        let charPrefix = String(repeating: "한", count: 79)
        let charWrapped = Data((charPrefix + "글\n").utf8)
        #expect(TexLog.unwrap(charWrapped) == [charPrefix + "글", ""])

        let exact79 = String(repeating: "a", count: 79)
        let nextMsg = "! Undefined control sequence.\n"
        #expect(TexLog.unwrap(Data((exact79 + "\n" + nextMsg).utf8)) == [exact79, "! Undefined control sequence.", ""])
    }

    @Test func parseExtractsErrorsWarningsBoxesRedactsAndDropsFollowUp() throws {
        let secretPath = "\(NSHomeDirectory())/secret/paper.tex"
        let log = """
        (./main.tex (./sec/intro.tex
        ! Undefined control sequence.
        l.42 \\mybadcmd
        token=supersecret123456
        ./sec/intro.tex:50: Missing $ inserted.
        LaTeX Warning: Reference `fig:a' on input line 12 undefined.
        Package biblatex Warning: Please rerun Biber
        (biblatex)                on input line 88.
        Overfull \\hbox (12.3pt too wide) in paragraph at lines 20--25
        sample text (unbalanced

        ./sec/intro.tex:99: ==> Fatal error occurred, no output PDF file produced!
        ! Emergency stop.
        \(secretPath):7: api_key=abcd1234efgh
        ) )
        """
        let issues = TexLog.parse(Data(log.utf8), main: "main.tex")
        // 오류 -> 경고 -> 조판 순서.
        let kinds = issues.map(\.kind)
        #expect(kinds == kinds.sorted { $0.rawValue < $1.rawValue })
        // 다른 오류가 있으므로 Fatal error / Emergency stop은 제거된다.
        #expect(!issues.contains { $0.text.contains("Fatal error") || $0.text.contains("Emergency stop") })
        #expect(issues.contains { $0.kind == .error && $0.line == 42 && $0.text.contains("\\mybadcmd") })
        #expect(issues.contains { $0.kind == .error && $0.file == "sec/intro.tex" && $0.line == 50 })
        #expect(issues.contains { $0.kind == .warning && $0.text.contains("biblatex:") && $0.line == 88 })
        #expect(issues.contains { $0.kind == .box && $0.line == 20 })
        let redacted = try #require(issues.first { $0.line == 7 })
        #expect(redacted.file?.hasPrefix("~/") == true)
        #expect(redacted.text.contains("abcd1234efgh") == false)
    }

    @Test func builderArgumentsUseSafeFlagsAndDetectProgram() {
        let xelatex = TexBuilder.arguments(
            tool: "/Library/TeX/texbin/latexmk", file: "./main.tex",
            head: "% !TEX program = xelatex\n\\documentclass{article}", output: "/tmp/out")
        #expect(xelatex.contains("-norc"))
        #expect(xelatex.contains("-no-shell-escape"))
        #expect(xelatex.contains("-xelatex"))
        #expect(xelatex.contains("-outdir=/tmp/out"))

        let lualatex = TexBuilder.arguments(
            tool: "/opt/homebrew/bin/latexmk", file: "./main.tex",
            head: "% !TEX TS-program = lualatex", output: "/tmp/out")
        #expect(lualatex.contains("-lualatex"))

        let tectonic = TexBuilder.arguments(
            tool: "/opt/homebrew/bin/tectonic", file: "./main.tex", head: "", output: "/tmp/out")
        #expect(tectonic.contains("--only-cached"))
        #expect(tectonic.contains("--untrusted"))
        #expect(tectonic.contains("--keep-logs"))
    }

    @Test func builderRunsFakeToolParsesErrorsAndForgetOnlyCleansCache() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let texURL = dir.appending(path: "paper.tex")
        try Data("\\documentclass{article}\n".utf8).write(to: texURL)
        let texItem = try #require(ShelfItem(texURL))
        let cache = dir.appending(path: "cache", directoryHint: .isDirectory)
        let fakeTool = dir.appending(path: "latexmk")
        try writeExecutable(fakeTool, script: """
        #!/bin/sh
        outdir=""
        for arg in "$@"; do
          case "$arg" in
            -outdir=*) outdir="${arg#-outdir=}" ;;
          esac
        done
        echo "./paper.tex:7: Missing } inserted." > "$outdir/paper.log"
        exit 1
        """)

        let builder = TexBuilder(notices: NoticeCenter(), output: cache, tools: [fakeTool.path], timeout: .seconds(5))
        builder.build(texItem)
        try await waitUntil { !builder.building.contains(texItem.id) }

        #expect(builder.reports[texItem.id]?.count(.error) == 1)
        #expect(builder.reports[texItem.id]?.isBuilt == true)
        #expect(builder.problems[texItem.id] == nil)

        builder.forget(texItem.id)
        try await waitUntil { !FileManager.default.fileExists(atPath: builder.folder(texItem.id).path) }
        #expect(FileManager.default.fileExists(atPath: texURL.path))
    }

    @Test func builderHandlesCancelTimeoutAndExistingLogWithoutTool() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let texURL = dir.appending(path: "sleep.tex")
        try Data("\\documentclass{article}\n".utf8).write(to: texURL)
        try Data("LaTeX Warning: Check ref on input line 3.\n".utf8).write(to: dir.appending(path: "sleep.log"))
        let item = try #require(ShelfItem(texURL))
        let cache = dir.appending(path: "cache", directoryHint: .isDirectory)

        // 도구가 없어도 .tex 옆의 기존 .log는 읽는다.
        let noTool = TexBuilder(notices: NoticeCenter(), output: cache, tools: [dir.appending(path: "missing").path], timeout: .seconds(5))
        noTool.findTool()
        #expect(noTool.tool == nil)
        await noTool.reload(item)
        #expect(noTool.reports[item.id]?.count(.warning) == 1)
        #expect(noTool.reports[item.id]?.isBuilt == false)

        let slowTool = dir.appending(path: "latexmk")
        try writeExecutable(slowTool, script: "#!/bin/sh\nsleep 30\n")

        let cancelBuilder = TexBuilder(notices: NoticeCenter(), output: cache, tools: [slowTool.path], timeout: .seconds(10))
        cancelBuilder.build(item)
        try await waitUntil { cancelBuilder.building.contains(item.id) }
        cancelBuilder.cancel(item.id)
        try await waitUntil { !cancelBuilder.building.contains(item.id) }

        let timeoutBuilder = TexBuilder(notices: NoticeCenter(), output: cache, tools: [slowTool.path], timeout: .milliseconds(300))
        timeoutBuilder.build(item)
        try await waitUntil { !timeoutBuilder.building.contains(item.id) }
        #expect(timeoutBuilder.problems[item.id]?.contains("시간 제한") == true)
    }
}

// MARK: 모듈 통합 및 안전성

struct ResearchModuleTests {
    @Test func projectsDeadlinesLinksAndMemoPersistAndCleanUpPaperProject() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        var opened: [OpenTarget] = []
        let now = utcDate(2026, 5, 1, 0, 0)
        let module = ResearchModule(
            notices: NoticeCenter(), directory: dir, now: { now }, timeZone: { TimeZone(identifier: "Asia/Seoul")! },
            open: { opened.append($0) }, openURL: { _ in }, reveal: { _ in },
            texOutput: dir.appending(path: "cache"), texTools: [], chooseFiles: { _, _, _, _ in [] })
        module.start()

        let project = ResearchProject(name: "음성 인식")
        module.saveProject(project)
        module.addDeadline(Deadline(title: "초록 마감", date: utcDate(2026, 5, 10, 12, 0), zone: Deadline.aoe), to: project.id)
        #expect(!module.addWebLink("javascript:alert(1)", to: project.id))
        #expect(module.problem != nil)
        #expect(module.addWebLink("zotero://select/library/items/ABCD", to: project.id))
        module.updateMemo("실험 A 재확인", for: project.id)

        let pdfURL = dir.appending(path: "sample.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        await module.addPDFs(from: [pdfURL])
        let paperID = try #require(module.data.papers.first?.id)
        module.setProject(project.id, for: paperID)
        module.cycleStatus(paperID)
        #expect(module.data.papers[0].status == .read)
        module.openLink(try #require(module.data.projects[0].links.first))
        try await waitUntil { opened.count == 1 }

        // 다시 시작해도 저장된 상태가 돌아온다.
        let reloaded = ResearchModule(
            notices: NoticeCenter(), directory: dir, now: { now }, texOutput: dir.appending(path: "cache"), texTools: [],
            chooseFiles: { _, _, _, _ in [] })
        reloaded.start()
        #expect(reloaded.data.projects.count == 1)
        #expect(reloaded.data.projects[0].memo == "실험 A 재확인")
        #expect(reloaded.data.projects[0].deadlines.count == 1)
        #expect(reloaded.data.papers.count == 1)
        #expect(reloaded.data.papers[0].project == project.id)

        // 프로젝트를 삭제해도 논문은 남고 프로젝트 지정만 해제된다.
        reloaded.deleteProject(project.id)
        #expect(reloaded.data.projects.isEmpty)
        #expect(reloaded.data.papers.count == 1)
        #expect(reloaded.data.papers[0].project == nil)
        // 논문을 삭제해도 원본 PDF 파일은 그대로다.
        reloaded.deletePaper(paperID)
        #expect(reloaded.data.papers.isEmpty)
        #expect(FileManager.default.fileExists(atPath: pdfURL.path))
    }

    /// 화면은 다른 프로젝트를 고른 뒤에 쓰던 메모를 저장한다.
    @Test func savingADraftDoesNotMoveTheSelectionBack() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let module = ResearchModule(
            notices: NoticeCenter(), directory: dir, texOutput: dir.appending(path: "cache"), texTools: [],
            chooseFiles: { _, _, _, _ in [] })
        module.start()
        defer { module.stop() }
        let a = ResearchProject(name: "A"), b = ResearchProject(name: "B")
        module.saveProject(b)
        module.saveProject(a)
        #expect(module.selectedProject?.id == a.id, "새로 만든 프로젝트는 바로 보여 준다")

        module.selectProject(b.id)
        module.updateMemo("쓰던 메모", for: a.id)
        #expect(module.selectedProject?.id == b.id)
        #expect(module.data.projects.first { $0.id == a.id }?.memo == "쓰던 메모")
    }

    @Test func importsCitationsAndDetectsMissingBookmarksWithoutTouchingOriginals() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let bibURL = dir.appending(path: "refs.bib")
        try Data("""
        @article{a, title={Good Paper}, author={Kim, Min}}
        @article{broken title={no comma
        """.utf8).write(to: bibURL)

        let module = ResearchModule(
            notices: NoticeCenter(), directory: dir, texOutput: dir.appending(path: "cache"), texTools: [],
            chooseFiles: { _, _, _, _ in [] })
        module.start()
        await module.importCitations(from: [bibURL])
        #expect(module.data.papers.count == 1)
        #expect(module.feedback == "추가 1건, 갱신 0건, 건너뜀 1건")

        await module.importCitations(from: [bibURL])
        #expect(module.data.papers.count == 1)
        #expect(module.feedback == "추가 0건, 갱신 0건, 건너뜀 1건")

        let pdfURL = dir.appending(path: "paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        await module.addPDFs(from: [pdfURL])
        await module.addPDFs(from: [pdfURL])
        #expect(module.data.papers.count == 2)
        // 원본 PDF가 사라지면 북마크 갱신에서 missing으로 표시된다.
        try FileManager.default.removeItem(at: pdfURL)
        module.refreshBookmarks()
        try await waitUntil { module.data.papers.last?.file?.isMissing == true }
    }

    @Test func protectsUnreadableAndCorruptStoreFiles() throws {
        let unreadableDir = try makeTempDir()
        let unreadableFile = unreadableDir.appending(path: "research.json")
        try Data("{\"projects\":[],\"papers\":[],\"texFiles\":[]}".utf8).write(to: unreadableFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadableFile.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadableFile.path)
            try? FileManager.default.removeItem(at: unreadableDir)
        }

        let protected = ResearchModule(
            notices: NoticeCenter(), directory: unreadableDir, texOutput: unreadableDir.appending(path: "cache"), texTools: [],
            chooseFiles: { _, _, _, _ in [] })
        protected.start()
        #expect(protected.isUnreadable)
        #expect(protected.loadProblem != nil)
        #expect(!protected.saveProject(ResearchProject(name: "덮어쓰면 안 됨")))
        #expect(protected.data.projects.isEmpty)

        // 권한이 복구되면 다시 읽을 수 있다.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadableFile.path)
        let kept = ResearchProject(name: "이미 있던 프로젝트")
        try JSONEncoder().encode(ResearchData(projects: [kept])).write(to: unreadableFile)
        // 다시 읽기를 누르지 않고 추가해도 파일에 있던 내용을 덮지 않는다.
        #expect(protected.saveProject(ResearchProject(name: "추가")))
        #expect(protected.data.projects.map(\.name) == ["이미 있던 프로젝트", "추가"])
        protected.retryLoad()
        #expect(!protected.isUnreadable)
        #expect(protected.saveProject(ResearchProject(name: "복구 후")))
        #expect(protected.data.projects.count == 3)

        // 손상된 파일은 옆으로 보관하고 새로 시작한다.
        let corruptDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: corruptDir) }
        try Data("{broken json".utf8).write(to: corruptDir.appending(path: "research.json"))
        let corrupt = ResearchModule(
            notices: NoticeCenter(), directory: corruptDir, texOutput: corruptDir.appending(path: "cache"), texTools: [],
            chooseFiles: { _, _, _, _ in [] })
        corrupt.start()
        #expect(!corrupt.isUnreadable)
        #expect(corrupt.loadProblem?.contains("손상") == true)
        let backups = try FileManager.default.contentsOfDirectory(atPath: corruptDir.path).filter { $0.contains(".corrupt-") }
        #expect(backups.count == 1)
    }

    @Test func texRemoveKeepsOriginalAndStopCancelsRunningBuild() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let texURL = dir.appending(path: "thesis.tex")
        try Data("\\documentclass{article}\n".utf8).write(to: texURL)
        let slowTool = dir.appending(path: "latexmk")
        try writeExecutable(slowTool, script: "#!/bin/sh\nsleep 30\n")

        let module = ResearchModule(
            notices: NoticeCenter(), directory: dir, texOutput: dir.appending(path: "cache"), texTools: [slowTool.path],
            texTimeout: .seconds(30), chooseFiles: { _, _, _, _ in [] })
        module.start()
        await module.addTexFiles(from: [texURL])
        let texFile = try #require(module.data.texFiles.first)
        module.build(texFile)
        try await waitUntil { module.tex.building.contains(texFile.id) }
        module.stop()
        try await waitUntil { !module.tex.building.contains(texFile.id) }

        module.start()
        module.removeTexFile(texFile.id)
        #expect(module.data.texFiles.isEmpty)
        #expect(FileManager.default.fileExists(atPath: texURL.path))
    }

    @Test func rejectsDisguisedSchemesAndTrimsCitationURLs() throws {
        let bib = """
        @article{evil1, title={Bad Scheme 1}, url={http-evil://payload}}
        @article{evil2, title={Bad Scheme 2}, url={httpcustom://x}}
        @article{evil3, title={Bad Scheme 3}, url={ssh://host}}
        """
        let bibContents = CitationFile.bibTeX(bib)
        #expect(bibContents.citations.count == 3)
        for citation in bibContents.citations {
            #expect(citation.link == nil, "Expected nil link for \(citation.title), got \(String(describing: citation.link))")
        }

        let json = """
        [
          {"title": "Bad 1", "URL": "http-evil://payload"},
          {"title": "Bad 2", "URL": "httpcustom://x"},
          {"title": "Bad 3", "URL": "ssh://host"},
          {"title": "Trimmed Web", "URL": "  https://example.org/p  "}
        ]
        """
        let jsonContents = try CitationFile.cslJSON(Data(json.utf8))
        #expect(jsonContents.citations.count == 4)
        #expect(jsonContents.citations[0].link == nil)
        #expect(jsonContents.citations[1].link == nil)
        #expect(jsonContents.citations[2].link == nil)
        #expect(jsonContents.citations[3].link == "https://example.org/p")
    }

    @Test func openPaperLinkRevalidatesAllowedSchemes() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        var opened: [OpenTarget] = []
        let module = ResearchModule(
            notices: NoticeCenter(), directory: dir, open: { opened.append($0) },
            openURL: { _ in }, reveal: { _ in }, texOutput: dir.appending(path: "cache"),
            texTools: [], chooseFiles: { _, _, _, _ in [] })

        module.openPaperLink(Paper(title: "Evil SSH", link: "ssh://evil.example"))
        #expect(module.problem != nil)
        module.openPaperLink(Paper(title: "Evil Shortcut", link: "shortcuts://run-shortcut?name=x"))
        #expect(module.problem != nil)
        try await Task.sleep(for: .milliseconds(30))
        #expect(opened.isEmpty)

        module.openPaperLink(Paper(title: "Good Web", link: "https://example.org/p"))
        try await waitUntil { opened.count == 1 }
        #expect(opened[0].value == "https://example.org/p")

        module.openPaperLink(Paper(title: "Good Zotero", link: "zotero://select/library/items/ABCD"))
        try await waitUntil { opened.count == 2 }
        #expect(opened[1].value == "zotero://select/library/items/ABCD")
    }
}
