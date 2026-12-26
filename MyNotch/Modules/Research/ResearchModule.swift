import AppKit
import SwiftUI
import UniformTypeIdentifiers

@Observable
final class ResearchModule: NotchModule {
    enum Part: String, CaseIterable, Identifiable {
        case projects, papers, latex

        var id: Self { self }
        var title: String {
            switch self {
            case .projects: L10n.tr("프로젝트")
            case .papers: L10n.tr("논문")
            case .latex: "LaTeX"
            }
        }
    }

    let id = "research"
    var title: String { L10n.tr("연구") }
    let symbol = "books.vertical.fill"

    private(set) var isRunning = false
    private(set) var data = ResearchData()
    private(set) var isUnreadable = false
    private(set) var isUnsaved = false
    private(set) var loadProblem: String?
    private(set) var problem: String?
    private(set) var feedback: String?
    private(set) var isBusy = false

    var part: Part = .projects
    var selectedProjectID: UUID?
    var selectedTexID: UUID?
    var statusFilter: Paper.Status?
    var projectFilter: UUID?
    var query = ""
    var showsBoxIssues = false
    var showsArXivField = false
    /// 등록하지 못하면 고쳐서 다시 시도할 수 있게 남겨 둔다.
    var arXivText = ""

    let tex: TexBuilder
    let now: () -> Date
    let timeZone: () -> TimeZone

    @ObservationIgnored private let store: JSONStore<ResearchData>
    @ObservationIgnored private let openTarget: (OpenTarget) async throws -> Void
    @ObservationIgnored private let openFileURL: (URL) async throws -> Void
    @ObservationIgnored private let revealFiles: ([URL]) -> Void
    @ObservationIgnored private let chooseFiles: @MainActor ([UTType], Bool, Bool, String) async -> [URL]
    @ObservationIgnored private let fetchArXiv: @Sendable (String) async throws -> ArXivRecord
    @ObservationIgnored private let copyText: (String) -> Void
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]

    init(
        notices: NoticeCenter,
        directory: URL = .myNotchData,
        now: @escaping () -> Date = Date.init,
        timeZone: @escaping () -> TimeZone = { .current },
        open: @escaping (OpenTarget) async throws -> Void = { try await OpenTarget.open($0) },
        openURL: @escaping (URL) async throws -> Void = { _ = try await NSWorkspace.shared.open($0, configuration: .init()) },
        reveal: @escaping ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) },
        texOutput: URL = .myNotchTex,
        texTools: [String] = TexBuilder.knownTools,
        texTimeout: Duration = .seconds(60),
        fetchArXiv: @escaping @Sendable (String) async throws -> ArXivRecord = { try await ArXiv.fetch($0) },
        copy: @escaping (String) -> Void = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString($0, forType: .string)
        },
        chooseFiles: @MainActor @escaping (_ types: [UTType], _ directories: Bool, _ multiple: Bool, _ message: String) async -> [URL] = ResearchModule.defaultChooseFiles
    ) {
        store = JSONStore("research", directory: directory)
        self.now = now
        self.timeZone = timeZone
        openTarget = open
        openFileURL = openURL
        revealFiles = reveal
        self.chooseFiles = chooseFiles
        self.fetchArXiv = fetchArXiv
        copyText = copy
        tex = TexBuilder(notices: notices, output: texOutput, tools: texTools, timeout: texTimeout)
    }

    var expandedView: AnyView { AnyView(ResearchView(module: self)) }
    var settingsView: AnyView? { AnyView(ResearchSettings(module: self)) }

    var selectedProject: ResearchProject? {
        data.projects.first { $0.id == selectedProjectID } ?? data.projects.first
    }

    var selectedTexFile: ShelfItem? {
        data.texFiles.first { $0.id == selectedTexID } ?? data.texFiles.first
    }

    var filteredPapers: [Paper] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return data.papers.filter { paper in
            if let statusFilter, paper.status != statusFilter { return false }
            if let projectFilter, paper.project != projectFilter { return false }
            guard !trimmed.isEmpty else { return true }
            return paper.title.localizedStandardContains(trimmed) || paper.author.localizedStandardContains(trimmed)
        }
    }

    func visibleIssues(for id: UUID) -> [TexIssue] {
        (tex.reports[id]?.issues ?? []).filter { showsBoxIssues || $0.kind != .box }
    }

    func projectName(for id: UUID?) -> String? {
        guard let id else { return nil }
        return data.projects.first { $0.id == id }?.displayName
    }

    // MARK: 생명주기

    func start() {
        guard !isRunning else { return }
        isRunning = true
        if isUnsaved && !isUnreadable {
            save()
        } else {
            load()
        }
        tex.findTool()
    }

    func stop() {
        if isUnsaved && !isUnreadable { save() }
        isRunning = false
        tex.stop()
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        isBusy = false
    }

    func didOpen() {
        guard isRunning else { return }
        if !isUnreadable {
            refreshBookmarks()
        }
        reloadLogs()
    }

    func dismissProblem() { problem = nil }
    func dismissFeedback() { feedback = nil }
    func dismissLoadProblem() { if !isUnreadable { loadProblem = nil } }

    func retryLoad() {
        load()
        if !isUnreadable {
            refreshBookmarks()
            reloadLogs()
        }
    }

    func retrySave() {
        guard !isUnreadable else { return }
        save()
    }

    // MARK: 프로젝트

    func selectProject(_ id: UUID) {
        selectedProjectID = id
    }

    @discardableResult
    func saveProject(_ project: ResearchProject) -> Bool {
        guard guardWritable() else { return false }
        var next = data
        let index = next.projects.firstIndex { $0.id == project.id }
        if let index {
            next.projects[index] = project
        } else {
            next.projects.append(project)
        }
        guard commit(next) else { return false }
        // 다른 프로젝트를 고른 뒤에 쓰던 메모가 저장되기도 하므로, 고친 것만으로는 선택을 바꾸지 않는다.
        if index == nil { selectedProjectID = project.id }
        return true
    }

    func deleteProject(_ id: UUID) {
        var next = data
        next.projects.removeAll { $0.id == id }
        for index in next.papers.indices where next.papers[index].project == id {
            next.papers[index].project = nil
        }
        guard commit(next) else { return }
        if projectFilter == id { projectFilter = nil }
        if selectedProjectID == id { selectedProjectID = data.projects.first?.id }
    }

    func addDeadline(_ deadline: Deadline, to projectID: UUID) {
        guard var project = data.projects.first(where: { $0.id == projectID }) else { return }
        project.deadlines.append(deadline)
        saveProject(project)
    }

    func updateDeadline(_ deadline: Deadline, in projectID: UUID) {
        guard var project = data.projects.first(where: { $0.id == projectID }),
              let index = project.deadlines.firstIndex(where: { $0.id == deadline.id })
        else { return }
        project.deadlines[index] = deadline
        saveProject(project)
    }

    func deleteDeadline(_ deadlineID: UUID, from projectID: UUID) {
        guard var project = data.projects.first(where: { $0.id == projectID }) else { return }
        project.deadlines.removeAll { $0.id == deadlineID }
        saveProject(project)
    }

    @discardableResult
    func addLink(_ target: OpenTarget, to projectID: UUID) -> Bool {
        guard var project = data.projects.first(where: { $0.id == projectID }) else { return false }
        guard !project.links.contains(where: { $0.kind == target.kind && $0.value == target.value }) else {
            feedback = L10n.tr("이미 등록된 링크입니다")
            return false
        }
        project.links.append(target)
        problem = nil
        return saveProject(project)
    }

    @discardableResult
    func addWebLink(_ text: String, to projectID: UUID) -> Bool {
        guard let target = OpenTarget.web(text) else {
            problem = L10n.tr("열 수 없는 주소입니다")
            return false
        }
        return addLink(target, to: projectID)
    }

    func chooseLinks(for projectID: UUID) {
        track { [weak self] in
            guard let self else { return }
            let urls = await self.chooseFiles([], true, true, L10n.tr("프로젝트에 연결할 폴더나 파일을 선택하세요"))
            guard !Task.isCancelled, !urls.isEmpty else { return }
            self.addFileLinks(urls, to: projectID)
        }
    }

    func addFileLinks(_ urls: [URL], to projectID: UUID) {
        guard var project = data.projects.first(where: { $0.id == projectID }) else { return }
        var added = 0, duplicates = 0
        for url in urls {
            let target = OpenTarget.file(url)
            if project.links.contains(where: { $0.kind == target.kind && $0.value == target.value }) {
                duplicates += 1
            } else {
                project.links.append(target)
                added += 1
            }
        }
        if added > 0 { _ = saveProject(project) }
        feedback = [
            added > 0 ? L10n.tr("링크 %lld개 추가", added) : nil,
            duplicates > 0 ? L10n.tr("%lld개는 이미 있음", duplicates) : nil,
        ].compactMap(\.self).joined(separator: " · ")
    }

    func removeLink(_ linkID: UUID, from projectID: UUID) {
        guard var project = data.projects.first(where: { $0.id == projectID }) else { return }
        project.links.removeAll { $0.id == linkID }
        saveProject(project)
    }

    func updateMemo(_ memo: String, for projectID: UUID) {
        guard var project = data.projects.first(where: { $0.id == projectID }), project.memo != memo else { return }
        project.memo = memo
        saveProject(project)
    }

    func openLink(_ target: OpenTarget) {
        problem = nil
        track { [weak self] in
            guard let self else { return }
            do {
                try await self.openTarget(target)
            } catch {
                guard !Task.isCancelled else { return }
                self.problem = Redactor.redact(error.localizedDescription, limit: 200)
            }
        }
    }

    // MARK: 논문

    func choosePDFs() {
        track { [weak self] in
            guard let self else { return }
            let urls = await self.chooseFiles([.pdf], false, true, L10n.tr("등록할 논문 PDF를 선택하세요"))
            guard !Task.isCancelled, !urls.isEmpty else { return }
            await self.addPDFs(from: urls)
        }
    }

    func addPDFs(from urls: [URL]) async {
        guard guardWritable() else { return }
        isBusy = true
        defer { isBusy = false }
        let items = await background { urls.map { ShelfItem($0) } }
        guard !Task.isCancelled, !isUnreadable else { return }
        var next = data
        var existingPaths = Set(next.papers.compactMap { $0.file?.isMissing == false ? $0.file?.path : nil })
        var added = 0, duplicates = 0, failed = 0
        for item in items {
            guard let item else {
                failed += 1
                continue
            }
            if existingPaths.contains(item.path) {
                duplicates += 1
            } else {
                existingPaths.insert(item.path)
                let title = item.url.deletingPathExtension().lastPathComponent
                next.papers.append(Paper(title: title, file: item))
                added += 1
            }
        }
        if added > 0, !commit(next) { return }
        problem = nil
        feedback = [
            added > 0 ? L10n.tr("PDF %lld개 추가", added) : nil,
            duplicates > 0 ? L10n.tr("%lld개는 이미 있음", duplicates) : nil,
            failed > 0 ? L10n.tr("%lld개는 읽을 수 없어 건너뜀", failed) : nil,
        ].compactMap(\.self).joined(separator: " · ")
    }

    func choosePDF(for paperID: UUID) {
        track { [weak self] in
            guard let self else { return }
            let urls = await self.chooseFiles([.pdf], false, false, L10n.tr("연결할 PDF 파일을 선택하세요"))
            guard !Task.isCancelled, let url = urls.first else { return }
            await self.attachPDF(url, to: paperID)
        }
    }

    func attachPDF(_ url: URL, to paperID: UUID) async {
        guard guardWritable() else { return }
        let item = await background { ShelfItem(url) }
        guard !Task.isCancelled, !isUnreadable else { return }
        guard let item else {
            problem = L10n.tr("PDF 파일을 읽을 수 없습니다")
            return
        }
        var next = data
        guard let index = next.papers.firstIndex(where: { $0.id == paperID }) else { return }
        next.papers[index].file = item
        if commit(next) {
            problem = nil
            feedback = L10n.tr("PDF를 연결했습니다. 원본 파일은 그대로 있습니다")
        }
    }

    func chooseCitations() {
        track { [weak self] in
            guard let self else { return }
            let types = [.json, UTType(filenameExtension: "bib"), UTType(filenameExtension: "bibtex")].compactMap(\.self)
            let urls = await self.chooseFiles(types, false, true, L10n.tr("가져올 BibTeX(.bib) 또는 Zotero CSL JSON(.json) 파일을 선택하세요"))
            guard !Task.isCancelled, !urls.isEmpty else { return }
            await self.importCitations(from: urls)
        }
    }

    func importCitations(from urls: [URL]) async {
        guard guardWritable() else { return }
        isBusy = true
        defer { isBusy = false }
        let results = await background {
            urls.map { url in (url, Result { try CitationFile.read(url) }) }
        }
        guard !Task.isCancelled, !isUnreadable else { return }
        var next = data
        var added = 0, updated = 0, skipped = 0
        var failures: [String] = []
        for (url, result) in results {
            switch result {
            case .success(let contents):
                let merged = next.merge(contents.citations)
                added += merged.added
                updated += merged.updated
                skipped += contents.skipped
            case .failure(let error):
                failures.append("\(url.lastPathComponent): \(Redactor.redact(error.localizedDescription, limit: 120))")
            }
        }
        if added > 0 || updated > 0 {
            guard commit(next) else { return }
        }
        if !failures.isEmpty {
            problem = failures.joined(separator: " · ")
        } else {
            problem = nil
        }
        if failures.count < results.count {
            feedback = L10n.tr("추가 %lld건, 갱신 %lld건, 건너뜀 %lld건", added, updated, skipped)
        }
    }

    /// 입력한 번호의 논문을 arXiv에서 받아 등록한다. 이 앱에서 arXiv로 요청을 보내는 곳은 여기뿐이다.
    func addArXiv() {
        let text = arXivText
        guard !isBusy, !text.allSatisfy(\.isWhitespace), guardWritable() else { return }
        problem = nil
        feedback = nil
        guard ArXiv.parse(text) != nil else { return problem = ArXiv.Failure.notAnID.localizedDescription }
        isBusy = true
        track { [weak self, fetchArXiv] in
            let result: Result<ArXivRecord, any Error>
            do { result = .success(try await fetchArXiv(text)) } catch { result = .failure(error) }
            // 멈추면서 이미 정리했다. 그 뒤 다시 시작한 작업의 상태를 건드리지 않는다.
            guard !Task.isCancelled, let self else { return }
            isBusy = false
            switch result {
            case .success(let record):
                guard let citation = Citation(record) else { return problem = ArXiv.Failure.unreadable.localizedDescription }
                var next = data
                let merged = next.merge([citation])
                guard merged == (0, 0) || commit(next) else { return }
                if arXivText == text { arXivText = "" }
                feedback = merged.added > 0
                    ? L10n.tr("추가: %@", en: "Added: %@", citation.title) : L10n.tr("이미 있는 논문입니다: %@", en: "Already in your list: %@", citation.title)
            case .failure(let error):
                problem = (error as? ArXiv.Failure ?? .unreadable).localizedDescription
            }
        }
    }

    func copyBibTeX(_ paper: Paper) {
        guard let record = paper.arXiv else { return }
        copyText(record.bibTeX)
        feedback = L10n.tr("BibTeX을 복사했습니다", en: "Copied BibTeX")
    }

    func cycleStatus(_ paperID: UUID) {
        guard let paper = data.papers.first(where: { $0.id == paperID }) else { return }
        let cases = Paper.Status.allCases
        let nextIndex = ((cases.firstIndex(of: paper.status) ?? 0) + 1) % cases.count
        setStatus(cases[nextIndex], for: paperID)
    }

    func setStatus(_ status: Paper.Status, for paperID: UUID) {
        var next = data
        guard let index = next.papers.firstIndex(where: { $0.id == paperID }), next.papers[index].status != status else { return }
        next.papers[index].status = status
        commit(next)
    }

    func setProject(_ projectID: UUID?, for paperID: UUID) {
        var next = data
        guard let index = next.papers.firstIndex(where: { $0.id == paperID }), next.papers[index].project != projectID else { return }
        next.papers[index].project = projectID
        commit(next)
    }

    func updatePaperTitle(_ title: String, for paperID: UUID) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var next = data
        guard let index = next.papers.firstIndex(where: { $0.id == paperID }), next.papers[index].title != trimmed else { return }
        next.papers[index].title = trimmed
        commit(next)
    }

    func deletePaper(_ paperID: UUID) {
        var next = data
        guard next.papers.contains(where: { $0.id == paperID }) else { return }
        next.papers.removeAll { $0.id == paperID }
        guard commit(next) else { return }
        feedback = L10n.tr("목록에서만 뺐습니다. 원본 PDF는 그대로입니다")
    }

    func openPDF(_ paper: Paper) {
        guard let file = paper.file, !file.isMissing else {
            problem = L10n.tr("연결된 PDF 파일을 찾을 수 없습니다")
            return
        }
        problem = nil
        track { [weak self] in
            guard let self else { return }
            do {
                try await self.openFileURL(file.url)
            } catch {
                guard !Task.isCancelled else { return }
                self.problem = L10n.tr("PDF를 열지 못했습니다: %@", file.name)
                self.refreshBookmarks()
            }
        }
    }

    func openPaperLink(_ paper: Paper) {
        guard let link = paper.link, Citation.isAllowedPaperLink(link), let target = OpenTarget.web(link) else {
            problem = L10n.tr("열 수 있는 링크가 없습니다")
            return
        }
        openLink(OpenTarget(kind: .url, value: target.value, name: paper.title))
    }

    func revealPDF(_ paper: Paper) {
        guard let file = paper.file, !file.isMissing else {
            problem = L10n.tr("연결된 PDF 파일을 찾을 수 없습니다")
            return
        }
        problem = nil
        revealFiles([file.url])
    }

    // MARK: LaTeX

    func chooseTexFiles() {
        track { [weak self] in
            guard let self else { return }
            let types = [UTType(filenameExtension: "tex")].compactMap(\.self)
            let urls = await self.chooseFiles(types, false, true, L10n.tr("빌드하거나 로그를 볼 .tex 파일을 선택하세요"))
            guard !Task.isCancelled, !urls.isEmpty else { return }
            await self.addTexFiles(from: urls)
        }
    }

    func addTexFiles(from urls: [URL]) async {
        guard guardWritable() else { return }
        isBusy = true
        defer { isBusy = false }
        let items = await background { urls.map { ShelfItem($0) } }
        guard !Task.isCancelled, !isUnreadable else { return }
        var next = data
        var existingPaths = Set(next.texFiles.filter { !$0.isMissing }.map(\.path))
        var addedItems: [ShelfItem] = []
        var duplicates = 0, failed = 0
        for item in items {
            guard let item else {
                failed += 1
                continue
            }
            if existingPaths.contains(item.path) {
                duplicates += 1
            } else {
                existingPaths.insert(item.path)
                next.texFiles.append(item)
                addedItems.append(item)
            }
        }
        if !addedItems.isEmpty, !commit(next) { return }
        if let first = addedItems.first, selectedTexID == nil || !data.texFiles.contains(where: { $0.id == selectedTexID }) {
            selectedTexID = first.id
        } else if let first = addedItems.first {
            selectedTexID = first.id
        }
        for item in addedItems {
            await tex.reload(item)
        }
        problem = nil
        feedback = [
            addedItems.isEmpty ? nil : L10n.tr(".tex %lld개 추가", addedItems.count),
            duplicates > 0 ? L10n.tr("%lld개는 이미 있음", duplicates) : nil,
            failed > 0 ? L10n.tr("%lld개는 읽을 수 없어 건너뜀", failed) : nil,
        ].compactMap(\.self).joined(separator: " · ")
    }

    func removeTexFile(_ id: UUID) {
        var next = data
        guard next.texFiles.contains(where: { $0.id == id }) else { return }
        next.texFiles.removeAll { $0.id == id }
        guard commit(next) else { return }
        tex.forget(id)
        if selectedTexID == id { selectedTexID = data.texFiles.first?.id }
        feedback = L10n.tr("목록과 캐시만 지웠습니다. 원본 .tex 파일은 그대로입니다")
    }

    func build(_ file: ShelfItem) {
        guard !file.isMissing else {
            problem = L10n.tr("원본 .tex 파일을 찾을 수 없습니다")
            return
        }
        problem = nil
        tex.build(file)
    }

    func cancelBuild(_ id: UUID) {
        tex.cancel(id)
    }

    func reloadLogs() {
        let files = data.texFiles
        guard !files.isEmpty else { return }
        track { [weak self] in
            guard let self else { return }
            for file in files {
                guard !Task.isCancelled else { return }
                await self.tex.reload(file)
            }
        }
    }

    func openTexPDF(_ file: ShelfItem) {
        guard let pdf = tex.reports[file.id]?.pdf else {
            problem = L10n.tr("열 수 있는 PDF가 없습니다")
            return
        }
        problem = nil
        track { [weak self] in
            guard let self else { return }
            do {
                try await self.openFileURL(pdf)
            } catch {
                guard !Task.isCancelled else { return }
                self.problem = L10n.tr("PDF를 열지 못했습니다: %@", pdf.lastPathComponent)
            }
        }
    }

    func revealTex(_ file: ShelfItem) {
        guard !file.isMissing else {
            problem = L10n.tr("원본 .tex 파일을 찾을 수 없습니다")
            return
        }
        problem = nil
        revealFiles([file.url])
    }

    // MARK: 북마크 갱신

    func refreshBookmarks() {
        guard !isUnreadable else { return }
        let paperFiles = data.papers.compactMap(\.file)
        let texFiles = data.texFiles
        guard !(paperFiles.isEmpty && texFiles.isEmpty) else { return }
        track { [weak self] in
            let (refreshedPapers, refreshedTex) = await background {
                (paperFiles.map { $0.refreshed() }, texFiles.map { $0.refreshed() })
            }
            guard !Task.isCancelled, let self, !self.isUnreadable else { return }
            // 디스크 확인 중 사용자가 항목을 지우거나 추가했을 수 있으므로 현재 목록에 id로 합친다.
            let paperMap = Dictionary(uniqueKeysWithValues: refreshedPapers.map { ($0.id, $0) })
            let texMap = Dictionary(uniqueKeysWithValues: refreshedTex.map { ($0.id, $0) })
            var next = self.data
            var changed = false
            for index in next.papers.indices {
                guard let old = next.papers[index].file, let updated = paperMap[old.id] else { continue }
                if old.bookmark != updated.bookmark || old.path != updated.path { changed = true }
                next.papers[index].file = updated
            }
            for index in next.texFiles.indices {
                let old = next.texFiles[index]
                guard let updated = texMap[old.id] else { continue }
                if old.bookmark != updated.bookmark || old.path != updated.path { changed = true }
                next.texFiles[index] = updated
            }
            if changed {
                _ = self.commit(next)
            } else {
                self.data = next
            }
        }
    }

    // MARK: 저장 (한 곳에서만 읽고 쓴다)

    private func load() {
        let saved = store.load()
        if let saved {
            data = saved
            isUnreadable = false
            loadProblem = nil
            isLoaded = true
        } else {
            switch store.problem {
            case .unreadable:
                isUnreadable = true
                isLoaded = false
                loadProblem = L10n.tr("연구 데이터 파일을 열 수 없습니다. 원본 보호를 위해 저장을 멈췄습니다")
            case .corrupt:
                isUnreadable = false
                isLoaded = true
                loadProblem = L10n.tr("연구 데이터 파일이 손상되어 따로 보관하고 새로 시작했습니다")
            case nil:
                isUnreadable = false
                isLoaded = true
                loadProblem = nil
            }
        }
        if !data.projects.contains(where: { $0.id == selectedProjectID }) {
            selectedProjectID = data.projects.first?.id
        }
        if !data.texFiles.contains(where: { $0.id == selectedTexID }) {
            selectedTexID = data.texFiles.first?.id
        }
    }

    @discardableResult
    private func commit(_ next: ResearchData) -> Bool {
        // 여기서 파일을 처음 읽었다면 `next`는 빈 데이터로 만든 것이라 저장된 내용을 덮어쓴다.
        let isStale = !isLoaded
        guard guardWritable(), !isStale else { return false }
        data = next
        return save()
    }

    @discardableResult
    private func save() -> Bool {
        do {
            try store.save(data)
            isUnsaved = false
            return true
        } catch {
            isUnsaved = true
            problem = L10n.tr("저장하지 못했습니다. 앱을 다시 켜면 이전 내용이 보입니다")
            return false
        }
    }

    private func guardWritable() -> Bool {
        if !isLoaded { load() }
        guard !isUnreadable else {
            problem = L10n.tr("저장된 파일을 읽을 수 없어 변경하지 않았습니다")
            return false
        }
        return true
    }

    private func track(_ work: @escaping @MainActor () async -> Void) {
        let key = UUID()
        tasks[key] = Task { [weak self] in
            await work()
            self?.tasks[key] = nil
        }
    }

    @MainActor
    static func defaultChooseFiles(types: [UTType], directories: Bool, multiple: Bool, message: String) async -> [URL] {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.message = message
        panel.canChooseFiles = true
        panel.canChooseDirectories = directories
        panel.allowsMultipleSelection = multiple
        if !types.isEmpty { panel.allowedContentTypes = types }
        return await withCheckedContinuation { continuation in
            panel.begin { response in
                continuation.resume(returning: response == .OK ? panel.urls : [])
            }
        }
    }
}
