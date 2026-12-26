import AppKit
import SwiftUI
import Testing
@testable import MyNotch

@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct ResearchGallery {
    private let fixedNow = Date(timeIntervalSince1970: 1_799_025_240) // 2027-01-04 10:14 KST
    private let seoul = TimeZone(identifier: "Asia/Seoul")!

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "MyNotchResearchGallery-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeModule(dir: URL, tools: [String] = []) -> ResearchModule {
        ResearchModule(
            notices: NoticeCenter(), directory: dir, now: { self.fixedNow }, timeZone: { self.seoul },
            open: { _ in }, openURL: { _ in }, reveal: { _ in },
            texOutput: dir.appending(path: "cache"), texTools: tools, texTimeout: .seconds(30),
            fetchArXiv: { _ in
                ArXivRecord(id: "2401.01234", title: "Retrieval-Augmented Generation for Long Korean Documents", authors: ["Minsu Kim", "Hana Choi"], year: 2024, category: "cs.CL")
            },
            copy: { _ in },
            chooseFiles: { _, _, _, _ in [] })
    }

    private func seedProjects(_ module: ResearchModule) -> (ResearchProject, ResearchProject) {
        let p1 = ResearchProject(
            name: "저지연 한국어 음성 합성 모델",
            deadlines: [
                Deadline(title: "본문 제출 (Interspeech 2027)", date: fixedNow.addingTimeInterval(4 * 86_400 + 3 * 3600), zone: Deadline.aoe),
                Deadline(title: "초록 등록", date: fixedNow.addingTimeInterval(-2 * 86_400), zone: "Asia/Seoul"),
                Deadline(title: "카메라 레디", date: fixedNow.addingTimeInterval(38 * 86_400), zone: "America/Los_Angeles"),
            ],
            links: [
                OpenTarget(kind: .path, value: "/Users/me/Research/tts/", name: "tts"),
                OpenTarget(kind: .url, value: "zotero://select/library/collections/TTS", name: "Zotero 모음"),
                OpenTarget(kind: .url, value: "https://interspeech2027.org", name: "학회 사이트"),
            ],
            memo: "양자화 이후 4bit 환경에서 발음 뭉개짐 현상이 있어 prosody predictor만 fp16으로 유지해 비교해 보기")
        let p2 = ResearchProject(
            name: "장문 RAG 평가 벤치마크",
            deadlines: [Deadline(title: "데이터셋 공개", date: fixedNow.addingTimeInterval(15 * 86_400), zone: "Asia/Seoul")],
            memo: "다중 문서 인용 정확도 지표 보완")
        let p3 = ResearchProject(name: "학위논문 3장 정리")
        module.saveProject(p1)
        module.saveProject(p2)
        module.saveProject(p3)
        module.selectProject(p1.id)
        return (p1, p2)
    }

    private func seedPapers(_ module: ResearchModule, dir: URL, projects: (ResearchProject, ResearchProject)) async throws {
        let pdf1 = dir.appending(path: "FastSpeech3-한국어-음성합성.pdf")
        let pdf2 = dir.appending(path: "missing-draft.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdf1)
        try Data("%PDF-1.4\n".utf8).write(to: pdf2)
        await module.addPDFs(from: [pdf1, pdf2])
        try FileManager.default.removeItem(at: pdf2)

        let bib = dir.appending(path: "refs.bib")
        try Data("""
        @article{attention2017,
          title = {Attention Is All You Need: Scalable Sequence Transduction Without Recurrence},
          author = {Vaswani, Ashish and Shazeer, Noam and Parmar, Niki},
          doi = {10.5555/3295222.3295349}
        }
        @inproceedings{ko2026,
          title = {한국어 장문 추론 벤치마크와 검색 증강 생성 평가},
          author = {김, 민수 and 박, 지영},
          url = {https://example.org/ko-rag}
        }
        @article{unlinked2025,
          title = {Compact Acoustic Tokenizers for Edge Devices},
          author = {Lee, Junho}
        }
        """.utf8).write(to: bib)
        await module.importCitations(from: [bib])
        let csl = dir.appending(path: "zotero.json")
        try Data("""
        [{"id":"http://zotero.org/users/1/items/ZOT99","title":"Direct Preference Optimization for Speech Alignment","author":[{"given":"Hana","family":"Choi"}]}]
        """.utf8).write(to: csl)
        await module.importCitations(from: [csl])

        if module.data.papers.count >= 6 {
            module.setStatus(.reading, for: module.data.papers[0].id)
            module.setProject(projects.0.id, for: module.data.papers[0].id)
            module.setStatus(.toRead, for: module.data.papers[1].id)
            module.setProject(projects.0.id, for: module.data.papers[1].id)
            module.setStatus(.reading, for: module.data.papers[2].id)
            module.setProject(projects.1.id, for: module.data.papers[2].id)
            module.setStatus(.read, for: module.data.papers[3].id)
            module.setProject(projects.1.id, for: module.data.papers[3].id)
            module.setStatus(.toRead, for: module.data.papers[4].id)
            module.setStatus(.reading, for: module.data.papers[5].id)
            module.setProject(projects.0.id, for: module.data.papers[5].id)
        }
        module.refreshBookmarks()
        try await waitUntil { module.data.papers.count >= 2 && module.data.papers[1].file?.isMissing == true }
    }

    private func writeFakeLatexmk(_ url: URL, script: String) throws {
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    @Test func projects() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let empty = makeModule(dir: dir.appending(path: "empty"))
        empty.start()
        empty.part = .projects
        try await snapshot("research-projects-empty", [empty])

        let filled = makeModule(dir: dir.appending(path: "filled"))
        filled.start()
        filled.part = .projects
        _ = seedProjects(filled)
        try await snapshot("research-projects", [filled])
        try await snapshot("research-projects-small", [filled], size: .small)
    }

    @Test func papers() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let empty = makeModule(dir: dir.appending(path: "empty"))
        empty.start()
        empty.part = .papers
        try await snapshot("research-papers-empty", [empty])

        let filledDir = dir.appending(path: "filled")
        try FileManager.default.createDirectory(at: filledDir, withIntermediateDirectories: true)
        let filled = makeModule(dir: filledDir)
        filled.start()
        let projects = seedProjects(filled)
        try await seedPapers(filled, dir: filledDir, projects: projects)
        filled.dismissFeedback()
        filled.part = .papers
        try await snapshot("research-papers", [filled])
        try await snapshot("research-papers-small", [filled], size: .small)

        // arXiv 입력 칸: 빈 목록, 채워진 목록, 등록 결과, 영어
        empty.showsArXivField = true
        try await snapshot("research-arxiv-empty-small", [empty], size: .small)
        filled.showsArXivField = true
        filled.arXivText = "https://arxiv.org/abs/2401.01234v2"
        try await snapshot("research-arxiv-small", [filled], size: .small)
        filled.addArXiv()
        try await waitUntil { filled.feedback != nil }
        try await snapshot("research-arxiv-added-small", [filled], size: .small)
        filled.arXivText = "2401"
        defer { L10n.language = .system }
        filled.addArXiv()
        try await snapshot("research-arxiv-refused-small-en", [filled], size: .small, language: .en)
    }

    @Test func latex() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let empty = makeModule(dir: dir.appending(path: "empty"))
        empty.start()
        empty.part = .latex
        try await snapshot("research-latex-empty", [empty])
        try await snapshot("research-latex-empty-small", [empty], size: .small)

        // 도구 없음 + 기존 로그 읽기
        let missingDir = dir.appending(path: "missing")
        try FileManager.default.createDirectory(at: missingDir, withIntermediateDirectories: true)
        let mainTex = missingDir.appending(path: "paper.tex")
        try Data("\\documentclass{article}\n".utf8).write(to: mainTex)
        try Data("""
        (./paper.tex (./sections/method.tex
        ./sections/method.tex:34: Undefined control sequence.
        l.34 \\undefinedMetric
        LaTeX Warning: Citation `kim2026' on input line 18 undefined.
        Overfull \\hbox (14.2pt too wide) in paragraph at lines 41--46
        ))
        """.utf8).write(to: missingDir.appending(path: "paper.log"))
        let noTool = makeModule(dir: missingDir, tools: [missingDir.appending(path: "no-latexmk").path])
        noTool.start()
        noTool.part = .latex
        await noTool.addTexFiles(from: [mainTex])
        noTool.dismissFeedback()
        try await snapshot("research-latex-tool-missing", [noTool])

        // 도구 있음 + 오류/경고/조판 + 이전 PDF
        let errDir = dir.appending(path: "err")
        try FileManager.default.createDirectory(at: errDir, withIntermediateDirectories: true)
        let errTex = errDir.appending(path: "thesis_main.tex")
        let extraTex = errDir.appending(path: "appendix.tex")
        try Data("\\documentclass{article}\n".utf8).write(to: errTex)
        try Data("\\documentclass{article}\n".utf8).write(to: extraTex)
        let oldPDF = errDir.appending(path: "thesis_main.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: oldPDF)
        let logFile = errDir.appending(path: "thesis_main.log")
        try Data("""
        (./thesis_main.tex (./chapters/experiment.tex
        ./chapters/experiment.tex:128: Missing $ inserted.
        ./chapters/experiment.tex:142: Environment align undefined.
        Package hyperref Warning: Token not allowed in a PDF string on input line 21.
        LaTeX Warning: Reference `tab:ablation' on input line 88 undefined.
        Overfull \\hbox (9.1pt too wide) in paragraph at lines 55--60
        Underfull \\vbox (badness 10000) has occurred while \\output is active at line 90
        ))
        """.utf8).write(to: logFile)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: oldPDF.path)
        let fakeTool = errDir.appending(path: "latexmk")
        try writeFakeLatexmk(fakeTool, script: "#!/bin/sh\nsleep 15\n")
        let errored = makeModule(dir: errDir, tools: [fakeTool.path])
        errored.start()
        errored.part = .latex
        await errored.addTexFiles(from: [errTex, extraTex])
        errored.selectedTexID = errored.data.texFiles.first?.id
        errored.dismissFeedback()
        try await snapshot("research-latex-errors", [errored])
        try await snapshot("research-latex-errors-small", [errored], size: .small)
        errored.showsBoxIssues = true
        try await snapshot("research-latex-boxes", [errored])

        // 빌드 중 상태
        let building = makeModule(dir: errDir, tools: [fakeTool.path])
        building.start()
        building.part = .latex
        building.selectedTexID = building.data.texFiles.first?.id
        if let first = building.data.texFiles.first {
            Task { try? await Task.sleep(for: .milliseconds(80)); building.build(first) }
        }
        try await snapshot("research-latex-building", [building], wait: .milliseconds(450))
        building.stop()

        // 깔끔한 빌드 (small)
        let cleanDir = dir.appending(path: "clean")
        try FileManager.default.createDirectory(at: cleanDir, withIntermediateDirectories: true)
        let cleanTex = cleanDir.appending(path: "slides.tex")
        try Data("\\documentclass{beamer}\n".utf8).write(to: cleanTex)
        try Data("Overfull \\hbox (3.2pt too wide) at line 12\n".utf8).write(to: cleanDir.appending(path: "slides.log"))
        try Data("%PDF-1.4\n".utf8).write(to: cleanDir.appending(path: "slides.pdf"))
        let clean = makeModule(dir: cleanDir, tools: [fakeTool.path])
        clean.start()
        clean.part = .latex
        await clean.addTexFiles(from: [cleanTex])
        clean.dismissFeedback()
        try await snapshot("research-latex-clean-small", [clean], size: .small)
    }

    @Test func storeProblemAndSettings() async throws {
        let dir = try makeTempDir()
        let unreadableFile = dir.appending(path: "research.json")
        try Data("{\"projects\":[],\"papers\":[],\"texFiles\":[]}".utf8).write(to: unreadableFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadableFile.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadableFile.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let broken = makeModule(dir: dir)
        broken.start()
        try await snapshot("research-store-problem", [broken])

        // 설정 창 (680x460)
        let settingsDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: settingsDir) }
        let fakeTool = settingsDir.appending(path: "latexmk")
        try writeFakeLatexmk(fakeTool, script: "#!/bin/sh\nexit 0\n")
        let texFile = settingsDir.appending(path: "main.tex")
        try Data("\\documentclass{article}\n".utf8).write(to: texFile)
        let configured = makeModule(dir: settingsDir, tools: [fakeTool.path])
        configured.start()
        let projects = seedProjects(configured)
        try await seedPapers(configured, dir: settingsDir, projects: projects)
        await configured.addTexFiles(from: [texFile])
        configured.dismissFeedback()
        try await renderSettings("research-settings", configured.settingsView)
    }

    private func renderSettings(_ name: String, _ content: AnyView?) async throws {
        let size = CGSize(width: 680, height: 460)
        let view = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        view.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.setFrameOrigin(CGPoint(x: -9000, y: -9000))
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(250))
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let folder = try #require(galleryFolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appending(path: "\(name).png"))
    }
}
