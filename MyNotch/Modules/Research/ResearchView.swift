import AppKit
import SwiftUI

struct ResearchView: View {
    @Bindable var module: ResearchModule
    @State private var isAddingProject = false
    @State private var newProjectName = ""

    var body: some View {
        VStack(spacing: 8) {
            toolbar
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            if let banner = activeBanner { banner }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 위쪽 막대

    private var toolbar: some View {
        HStack(spacing: 8) {
            Segments(
                label: L10n.tr("연구 보기"),
                options: ResearchModule.Part.allCases.map { ($0, $0.title) },
                selection: $module.part)
            switch module.part {
            case .projects:
                Spacer(minLength: 0)
                iconButton(L10n.tr("새 프로젝트"), "plus", prominent: !module.data.projects.isEmpty) {
                    newProjectName = ""
                    isAddingProject = true
                }
                .disabled(module.isUnreadable)
            case .papers:
                ResearchQueryField(prompt: L10n.tr("제목·저자 검색"), text: $module.query)
                iconButton(L10n.tr("PDF 추가"), "doc.badge.plus", prominent: !module.data.papers.isEmpty) {
                    module.choosePDFs()
                }
                .disabled(module.isUnreadable || module.isBusy)
                iconButton(L10n.tr("arXiv로 추가", en: "Add from arXiv"), "link.badge.plus") { module.showsArXivField.toggle() }
                    .disabled(module.isUnreadable)
                iconButton(L10n.tr("BibTeX/Zotero 가져오기"), "square.and.arrow.down") {
                    module.chooseCitations()
                }
                .disabled(module.isUnreadable || module.isBusy)
            case .latex:
                Spacer(minLength: 0)
                iconButton(L10n.tr(".tex 추가"), "plus") { module.chooseTexFiles() }
                    .disabled(module.isUnreadable || module.isBusy)
                iconButton(L10n.tr("로그 새로고침"), "arrow.clockwise", quiet: true) { module.reloadLogs() }
                    .disabled(module.data.texFiles.isEmpty)
                latexPrimaryButton
            }
        }
        .frame(height: 28)
    }

    @ViewBuilder
    private var latexPrimaryButton: some View {
        if let file = module.selectedTexFile {
            let isBuilding = module.tex.building.contains(file.id)
            if isBuilding {
                Button(L10n.tr("취소")) { module.cancelBuild(file.id) }
                    .buttonStyle(PillButtonStyle())
            } else {
                let canBuild = !file.isMissing && module.tex.tool != nil
                Button(L10n.tr("빌드")) { module.build(file) }
                    .buttonStyle(PillButtonStyle(prominent: canBuild))
                    .disabled(!canBuild)
                    .help(module.tex.tool == nil ? L10n.tr("latexmk나 tectonic이 필요합니다") : L10n.tr("캐시 폴더에서 빌드합니다"))
            }
        } else {
            Button(L10n.tr("추가")) { module.chooseTexFiles() }
                .buttonStyle(PillButtonStyle(prominent: true))
                .disabled(module.isUnreadable || module.isBusy)
        }
    }

    private func iconButton(
        _ label: String, _ symbol: String, prominent: Bool = false, quiet: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(IconButtonStyle(prominent: prominent, quiet: quiet))
            .help(label)
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private var content: some View {
        switch module.part {
        case .projects:
            ProjectsPart(module: module, isAddingProject: $isAddingProject, newProjectName: $newProjectName)
        case .papers:
            PapersPart(module: module)
        case .latex:
            LatexPart(module: module)
        }
    }

    // MARK: 하단 상태 띠

    private var activeBanner: AnyView? {
        if let loadProblem = module.loadProblem {
            return AnyView(StatusStrip(loadProblem, symbol: "exclamationmark.triangle.fill", isWarning: true) {
                if module.isUnreadable {
                    Button(L10n.tr("다시 읽기")) { module.retryLoad() }
                } else {
                    Button(L10n.tr("닫기")) { module.dismissLoadProblem() }
                }
            })
        }
        if module.isUnsaved {
            return AnyView(StatusStrip(L10n.tr("저장하지 못했습니다. 앱을 끄면 변경 내용이 사라집니다"), symbol: "exclamationmark.triangle.fill", isWarning: true) {
                Button(L10n.tr("다시 저장")) { module.retrySave() }
            })
        }
        if let problem = module.problem {
            return AnyView(StatusStrip(problem, symbol: "exclamationmark.triangle.fill", isWarning: true) {
                Button(L10n.tr("닫기")) { module.dismissProblem() }
            })
        }
        if let feedback = module.feedback {
            return AnyView(StatusStrip(feedback, symbol: "checkmark.circle.fill", isWarning: false) {
                Button(L10n.tr("닫기")) { module.dismissFeedback() }
            })
        }
        return nil
    }
}

// MARK: 프로젝트

private struct ProjectsPart: View {
    let module: ResearchModule
    @Binding var isAddingProject: Bool
    @Binding var newProjectName: String

    var body: some View {
        if module.data.projects.isEmpty && !isAddingProject {
            ModuleMessage(
                symbol: "books.vertical.fill",
                title: L10n.tr("연구 프로젝트가 없습니다"),
                detail: L10n.tr("마감일, 폴더·문서 링크, 메모를 한곳에 모으세요")
            ) {
                Button(L10n.tr("프로젝트 추가")) {
                    newProjectName = ""
                    isAddingProject = true
                }
                .buttonStyle(PillButtonStyle(prominent: !module.isUnreadable))
                .disabled(module.isUnreadable)
            }
            .card()
        } else {
            HStack(spacing: 10) {
                projectList
                    .frame(width: 200)
                projectDetail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var projectList: some View {
        VStack(spacing: 6) {
            if isAddingProject {
                HStack(spacing: 4) {
                    TextField(L10n.tr("프로젝트 이름"), text: $newProjectName, prompt: Text(L10n.tr("프로젝트 이름")).foregroundStyle(Theme.tertiary))
                        .notchField()
                        .onSubmit(submitNewProject)
                    Button {
                        finishComposing()
                        submitNewProject()
                    } label: { Image(systemName: "checkmark") }
                        .buttonStyle(IconButtonStyle(size: 26, prominent: true))
                        .accessibilityLabel(L10n.tr("프로젝트 추가"))
                    Button { isAddingProject = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                        .accessibilityLabel(L10n.tr("취소"))
                }
            }
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(module.data.projects) { project in
                        projectRow(project)
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private func projectRow(_ project: ResearchProject) -> some View {
        let isSelected = module.selectedProject?.id == project.id
        let now = module.now()
        let next = project.nextDeadline(now: now)
        return Button {
            finishComposing()
            module.selectProject(project.id)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: project.displayName)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let next {
                        Text(verbatim: next.title.isEmpty ? L10n.tr("마감") : next.title)
                            .font(.notchLabel)
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let next {
                    let dDay = next.dDay(now: now, in: module.timeZone())
                    Text(verbatim: dDay)
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(isUrgent(next, now: now) ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                        .padding(.horizontal, 6)
                        .frame(height: 19)
                        .background(isUrgent(next, now: now) ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Theme.raised), in: .capsule)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Theme.selected : .clear, in: .rect(cornerRadius: 10, style: .continuous))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.tint.opacity(0.45))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var projectDetail: some View {
        if let project = module.selectedProject {
            ProjectDetailCard(module: module, project: project)
        } else {
            ModuleMessage(title: L10n.tr("프로젝트를 선택하세요"), detail: L10n.tr("왼쪽에서 새 프로젝트 이름을 입력하고 저장하세요"))
                .card()
        }
    }

    private func isUrgent(_ deadline: Deadline, now: Date) -> Bool {
        deadline.date >= now && deadline.date.timeIntervalSince(now) <= 7 * 86_400
    }

    private func submitNewProject() {
        let trimmed = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isAddingProject = false
            return
        }
        if module.saveProject(ResearchProject(name: trimmed)) {
            newProjectName = ""
            isAddingProject = false
        }
    }
}

private struct ProjectDetailCard: View {
    let module: ResearchModule
    let project: ResearchProject
    @State private var memoDraft = ""
    @State private var loadedProjectID: UUID?
    @State private var isAddingLink = false
    @State private var linkText = ""
    @State private var isAddingDeadline = false
    @State private var deadlineTitle = ""
    @State private var deadlineDate = Date()
    @State private var deadlineZone = Deadline.aoe

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    if isAddingDeadline { inlineDeadlineForm }
                    if isAddingLink { inlineLinkForm }
                    linksSection
                    deadlinesSection
                    memoSection
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
        .onAppear { syncDraft() }
        .onChange(of: project.id) { _, _ in
            saveDraft()
            syncDraft()
        }
        .onDisappear(perform: saveDraft)
        .onChange(of: project.memo) { _, newMemo in
            if loadedProjectID == project.id && memoDraft != newMemo {
                memoDraft = newMemo
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(verbatim: project.displayName)
                .font(.notchTitle)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                deadlineTitle = ""
                deadlineDate = module.now().addingTimeInterval(7 * 86_400)
                deadlineZone = Deadline.aoe
                isAddingLink = false
                isAddingDeadline.toggle()
            } label: { Image(systemName: "calendar.badge.plus") }
                .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                .help(L10n.tr("마감일 추가"))
                .accessibilityLabel(L10n.tr("마감일 추가"))
                .disabled(module.isUnreadable)
            Button {
                module.chooseLinks(for: project.id)
            } label: { Image(systemName: "folder.badge.plus") }
                .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                .help(L10n.tr("폴더·파일 연결"))
                .accessibilityLabel(L10n.tr("폴더·파일 연결"))
                .disabled(module.isUnreadable)
            Button {
                linkText = ""
                isAddingDeadline = false
                isAddingLink.toggle()
            } label: { Image(systemName: "link.badge.plus") }
                .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                .help(L10n.tr("웹·Zotero 링크 추가"))
                .accessibilityLabel(L10n.tr("웹·Zotero 링크 추가"))
                .disabled(module.isUnreadable)
        }
        .frame(height: 22)
    }

    private var inlineDeadlineForm: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                TextField(L10n.tr("마감 이름"), text: $deadlineTitle, prompt: Text(L10n.tr("마감 이름 (예: 논문 제출)")).foregroundStyle(Theme.tertiary))
                    .notchField()
                    .onSubmit(submitDeadline)
                Button {
                    finishComposing()
                    submitDeadline()
                } label: { Image(systemName: "checkmark") }
                    .buttonStyle(IconButtonStyle(size: 26, prominent: true))
                    .accessibilityLabel(L10n.tr("마감일 저장"))
                Button { isAddingDeadline = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                    .accessibilityLabel(L10n.tr("취소"))
            }
            HStack(spacing: 6) {
                DatePicker(L10n.tr("마감 시각"), selection: $deadlineDate, displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.stepperField)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                Picker(L10n.tr("시간대"), selection: $deadlineZone) {
                    ForEach(Deadline.zones, id: \.0) { code, name in
                        Text(verbatim: name).tag(code)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 108)
                Spacer(minLength: 0)
            }
        }
        .padding(8)
        .background(Theme.surface, in: .rect(cornerRadius: 11, style: .continuous))
    }

    private var inlineLinkForm: some View {
        HStack(spacing: 6) {
            TextField(L10n.tr("링크 주소"), text: $linkText, prompt: Text(L10n.tr("https:// 또는 zotero://")).foregroundStyle(Theme.tertiary))
                .notchField()
                .onSubmit(submitLink)
            Button {
                finishComposing()
                submitLink()
            } label: { Image(systemName: "checkmark") }
                .buttonStyle(IconButtonStyle(size: 26, prominent: true))
                .accessibilityLabel(L10n.tr("링크 저장"))
            Button { isAddingLink = false } label: { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                .accessibilityLabel(L10n.tr("취소"))
        }
    }

    @ViewBuilder
    private var deadlinesSection: some View {
        let now = module.now()
        let localZone = module.timeZone()
        let deadlines = project.sortedDeadlines(now: now)
        if !deadlines.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(deadlines) { deadline in
                    let isPast = deadline.date < now
                    let dDay = deadline.dDay(now: now, in: localZone)
                    let originText = "\(Deadline.zoneName(deadline.zone)) \(Deadline.text(deadline.date, in: deadline.timeZone, now: now))"
                    let isDifferentZone = deadline.timeZone.secondsFromGMT(for: deadline.date) != localZone.secondsFromGMT(for: deadline.date)
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: deadline.title.isEmpty ? L10n.tr("마감") : deadline.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(isPast ? Theme.secondary : .white)
                                .lineLimit(1)
                            Text(verbatim: isDifferentZone
                                ? L10n.tr("%@ · 현지 %@", originText, Deadline.text(deadline.date, in: localZone, now: now))
                                : originText)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: dDay)
                            .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(isPast ? AnyShapeStyle(.orange) : deadline.date.timeIntervalSince(now) <= 7 * 86_400 ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                            .fixedSize()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Theme.surface, in: .rect(cornerRadius: 9, style: .continuous))
                }
            }
        }
    }

    @ViewBuilder
    private var linksSection: some View {
        if !project.links.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(project.links) { link in
                        Button {
                            module.openLink(link)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: linkSymbol(link))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Theme.secondary)
                                    .accessibilityHidden(true)
                                Text(verbatim: link.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .frame(height: 22)
                            .background(Theme.raised, in: .capsule)
                            .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .help(link.value)
                        .contextMenu {
                            Button(L10n.tr("열기"), systemImage: "arrow.up.right.square") { module.openLink(link) }
                            Button(L10n.tr("링크 제거"), systemImage: "trash", role: .destructive) {
                                module.removeLink(link.id, from: project.id)
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private var memoSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            if memoDraft != project.memo {
                HStack(spacing: 6) {
                    sectionHeader(L10n.tr("아이디어 메모"), symbol: "note.text")
                    Spacer(minLength: 0)
                    Button(L10n.tr("저장")) {
                        finishComposing()
                        module.updateMemo(memoDraft, for: project.id)
                    }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .controlSize(.small)
                    .frame(height: 20)
                    .disabled(module.isUnreadable)
                }
            }
            TextField(L10n.tr("아이디어 메모"), text: $memoDraft, prompt: Text(L10n.tr("아이디어 메모를 적어 두세요")).foregroundStyle(Theme.tertiary), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .lineLimit(1...3)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Theme.surface, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
                .disabled(module.isUnreadable)
                .onSubmit {
                    finishComposing()
                    module.updateMemo(memoDraft, for: project.id)
                }
        }
    }

    private func sectionHeader(_ title: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10, weight: .medium)).accessibilityHidden(true)
            Text(verbatim: title).font(.notchLabel).accessibilityAddTraits(.isHeader)
        }
        .foregroundStyle(Theme.secondary)
    }

    private func linkSymbol(_ target: OpenTarget) -> String {
        switch target.kind {
        case .app: "app"
        case .path: target.value.hasSuffix("/") || (target.name as NSString).pathExtension.isEmpty ? "folder" : "doc"
        case .url: target.value.hasPrefix("zotero:") ? "book.closed" : "globe"
        }
    }

    /// 저장을 누르지 않고 다른 프로젝트로 가거나 노치가 닫혀도 쓰던 메모를 잃지 않는다.
    private func saveDraft() {
        if let loadedProjectID { module.updateMemo(memoDraft, for: loadedProjectID) }
    }

    private func syncDraft() {
        loadedProjectID = project.id
        memoDraft = project.memo
        isAddingDeadline = false
        isAddingLink = false
    }

    private func submitDeadline() {
        var deadline = Deadline(title: deadlineTitle.trimmingCharacters(in: .whitespacesAndNewlines), date: deadlineDate, zone: module.timeZone().identifier)
        deadline.move(to: deadlineZone)
        module.addDeadline(deadline, to: project.id)
        isAddingDeadline = false
    }

    private func submitLink() {
        if module.addWebLink(linkText, to: project.id) {
            linkText = ""
            isAddingLink = false
        }
    }
}

// MARK: 논문

private struct PapersPart: View {
    @Bindable var module: ResearchModule
    @FocusState private var isArXivFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if module.showsArXivField { arXivForm.padding([.top, .horizontal], 8) }
            papers
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .card()
    }

    private var arXivForm: some View {
        let label = L10n.tr("arXiv 번호나 주소", en: "arXiv ID or link")
        return HStack(spacing: 6) {
            TextField(label, text: $module.arXivText, prompt: Text(verbatim: label + " · 2401.01234").foregroundStyle(Theme.secondary))
                .notchField()
                .focused($isArXivFocused)
                .onSubmit(module.addArXiv)
                .help(L10n.tr("추가를 누를 때만 arxiv.org에 번호를 보냅니다", en: "Sends the ID to arxiv.org only when you add it"))
            Button {
                finishComposing()
                module.addArXiv()
            } label: {
                if module.isBusy { ProgressView().controlSize(.mini) } else { Text(L10n.tr("추가")) }
            }
            .buttonStyle(PillButtonStyle(prominent: true))
            .disabled(module.isBusy || module.isUnreadable || module.arXivText.allSatisfy(\.isWhitespace))
            .accessibilityLabel(L10n.tr("arXiv로 추가", en: "Add from arXiv"))
            Button { module.showsArXivField = false } label: { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                .accessibilityLabel(L10n.tr("닫기"))
        }
        .onAppear { isArXivFocused = true }
    }

    private var papers: some View {
        Group {
            if module.data.papers.isEmpty {
                ModuleMessage(
                    symbol: module.showsArXivField ? nil : "doc.text.fill",
                    title: L10n.tr("등록한 논문이 없습니다"),
                    detail: L10n.tr("PDF 원본은 옮기거나 복사하지 않고 북마크만 저장합니다")
                ) {
                    Button(L10n.tr("PDF 추가")) { module.choosePDFs() }
                        .disabled(module.isUnreadable || module.isBusy)
                    Button(L10n.tr("BibTeX/Zotero 가져오기")) { module.chooseCitations() }
                        .buttonStyle(PillButtonStyle())
                        .disabled(module.isUnreadable || module.isBusy)
                }
            } else {
                VStack(spacing: 6) {
                    filterBar
                    paperList
                }
                .padding(8)
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    filterChip(L10n.tr("전체"), count: module.data.papers.count, isSelected: module.statusFilter == nil) {
                        module.statusFilter = nil
                    }
                    ForEach(Paper.Status.allCases, id: \.self) { status in
                        let count = module.data.papers.count { $0.status == status }
                        filterChip(status.title, count: count, isSelected: module.statusFilter == status) {
                            module.statusFilter = module.statusFilter == status ? nil : status
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            Spacer(minLength: 4)
            if !module.data.projects.isEmpty {
                Menu {
                    Button(L10n.tr("모든 프로젝트")) { module.projectFilter = nil }
                    ForEach(module.data.projects) { project in
                        Button(project.displayName) { module.projectFilter = project.id }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder").font(.system(size: 10)).accessibilityHidden(true)
                        Text(verbatim: module.projectName(for: module.projectFilter) ?? L10n.tr("프로젝트", en: "Project"))
                            .lineLimit(1)
                    }
                    .font(.notchLabel)
                    .foregroundStyle(module.projectFilter == nil ? AnyShapeStyle(Theme.secondary) : AnyShapeStyle(.tint))
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(module.projectFilter == nil ? AnyShapeStyle(Theme.surface) : AnyShapeStyle(.tint.opacity(0.16)), in: .capsule)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .tint(module.projectFilter == nil ? .white : Theme.hue("research"))
                .fixedSize()
                .accessibilityLabel(L10n.tr("프로젝트 필터"))
            }
        }
        .frame(height: 24)
    }

    private func filterChip(_ title: String, count: Int, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(verbatim: title)
                Text(verbatim: "\(count)").monospacedDigit().foregroundStyle(isSelected ? AnyShapeStyle(.black.opacity(0.65)) : AnyShapeStyle(Theme.secondary))
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(isSelected ? .black : Theme.secondary)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(isSelected ? .white : Theme.surface, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var paperList: some View {
        let papers = module.filteredPapers
        if papers.isEmpty {
            ModuleMessage(symbol: "magnifyingglass", title: L10n.tr("조건에 맞는 논문이 없습니다"), detail: L10n.tr("검색어나 필터를 바꿔 보세요"))
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(papers) { paper in
                        PaperRow(module: module, paper: paper)
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

private struct PaperRow: View {
    let module: ResearchModule
    let paper: Paper
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    private var hasMissingPDF: Bool { paper.file?.isMissing == true }
    private var hasValidPDF: Bool { paper.file != nil && !hasMissingPDF }
    private var isZoteroLink: Bool { paper.link?.hasPrefix("zotero:") == true }

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: paper.title)
                    .font(.notchBody)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                subtitle
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailingControls
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
        .background(isHovering || isFocused ? Theme.surface : .clear, in: .rect(cornerRadius: 10, style: .continuous))
        .onHover { isHovering = $0 }
        .contextMenu { menuItems }
        .accessibilityActions { menuItems }
    }

    private var icon: some View {
        Image(systemName: hasMissingPDF ? "exclamationmark.triangle.fill" : hasValidPDF ? "doc.text.fill" : "link")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(hasMissingPDF ? AnyShapeStyle(.orange) : AnyShapeStyle(.white))
            .frame(width: 28, height: 28)
            .background(hasMissingPDF ? .orange.opacity(0.16) : Theme.raised, in: .circle)
            .accessibilityHidden(true)
    }

    private var subtitle: some View {
        HStack(spacing: 5) {
            if !paper.author.isEmpty {
                Text(verbatim: paper.author)
                    .lineLimit(1)
            }
            if let projectName = module.projectName(for: paper.project) {
                if !paper.author.isEmpty { Text(verbatim: "·") }
                Text(verbatim: projectName)
                    .padding(.horizontal, 5)
                    .frame(height: 14)
                    .background(Theme.raised, in: .capsule)
                    .fixedSize()
            }
            if hasMissingPDF {
                Text(verbatim: "· " + L10n.tr("PDF 없음")).foregroundStyle(.orange).fixedSize()
            } else if paper.file == nil, paper.link == nil {
                Text(verbatim: "· " + L10n.tr("참고문헌")).fixedSize()
            }
        }
        .font(.notchLabel)
        .foregroundStyle(Theme.secondary)
        .lineLimit(1)
    }

    private var trailingControls: some View {
        HStack(spacing: 4) {
            Button {
                module.cycleStatus(paper.id)
            } label: {
                HStack(spacing: 4) {
                    if paper.status == .read {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                    } else if paper.status == .reading {
                        Circle().fill(.tint).frame(width: 5, height: 5)
                    }
                    Text(verbatim: paper.status.title)
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(paper.status == .reading ? AnyShapeStyle(.tint) : paper.status == .read ? AnyShapeStyle(Theme.secondary) : AnyShapeStyle(.white))
                .padding(.horizontal, 8)
                .frame(height: 21)
                .background(paper.status == .reading ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(paper.status == .toRead ? Theme.raised : Theme.surface), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .focused($isFocused)
            .help(L10n.tr("눌러서 읽기 상태 변경"))
            .accessibilityLabel(L10n.tr("%@ 상태: %@", paper.title, paper.status.title))
            .disabled(module.isUnreadable)

            if hasValidPDF {
                Button { module.openPDF(paper) } label: { Image(systemName: "doc") }
                    .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                    .focused($isFocused)
                    .help(L10n.tr("PDF 열기"))
                    .accessibilityLabel(L10n.tr("PDF 열기"))
            }
            if paper.link != nil {
                Button { module.openPaperLink(paper) } label: { Image(systemName: isZoteroLink ? "book.closed" : "arrow.up.right.square") }
                    .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                    .focused($isFocused)
                    .help(isZoteroLink ? L10n.tr("Zotero에서 열기") : L10n.tr("링크 열기"))
                    .accessibilityLabel(isZoteroLink ? L10n.tr("Zotero에서 열기") : L10n.tr("링크 열기"))
            }
            if hasValidPDF {
                Button { module.revealPDF(paper) } label: { Image(systemName: "folder") }
                    .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                    .focused($isFocused)
                    .opacity(isHovering || isFocused ? 1 : 0.01)
                    .frame(width: isHovering || isFocused ? 24 : 0)
                    .clipped()
                    .help(L10n.tr("Finder에서 보기"))
                    .accessibilityLabel(L10n.tr("Finder에서 보기"))
            }
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        if hasValidPDF {
            Button(L10n.tr("PDF 열기"), systemImage: "doc") { module.openPDF(paper) }
            Button(L10n.tr("Finder에서 보기"), systemImage: "folder") { module.revealPDF(paper) }
        }
        if paper.link != nil {
            Button(isZoteroLink ? L10n.tr("Zotero에서 열기") : L10n.tr("링크 열기"), systemImage: "arrow.up.right.square") {
                module.openPaperLink(paper)
            }
        }
        if paper.arXiv != nil {
            Button(L10n.tr("BibTeX 복사", en: "Copy BibTeX"), systemImage: "doc.on.doc") { module.copyBibTeX(paper) }
        }
        Menu(L10n.tr("읽기 상태")) {
            ForEach(Paper.Status.allCases, id: \.self) { status in
                Button(status.title) { module.setStatus(status, for: paper.id) }
            }
        }
        if !module.data.projects.isEmpty {
            Menu(L10n.tr("프로젝트 지정")) {
                Button(L10n.tr("지정 안 함")) { module.setProject(nil, for: paper.id) }
                ForEach(module.data.projects) { project in
                    Button(project.displayName) { module.setProject(project.id, for: paper.id) }
                }
            }
        }
        Button(L10n.tr("목록에서 제거"), systemImage: "trash", role: .destructive) { module.deletePaper(paper.id) }
    }
}

// MARK: LaTeX

private struct LatexPart: View {
    let module: ResearchModule
    @State private var confirmsRemove: UUID?

    var body: some View {
        VStack(spacing: 8) {
            if module.tex.tool == nil {
                StatusStrip(L10n.tr("latexmk나 tectonic이 설치되어 있지 않습니다 · 기존 .log 파일만 읽을 수 있습니다"), symbol: "wrench.and.screwdriver", isWarning: true)
            }
            Group {
                if module.data.texFiles.isEmpty {
                    compactMessage(
                        symbol: "doc.plaintext.fill",
                        title: L10n.tr("등록한 .tex 파일이 없습니다"),
                        detail: L10n.tr("원본 폴더는 바꾸지 않고 캐시에서만 빌드합니다"),
                        actionTitle: L10n.tr(".tex 파일 추가")
                    ) { module.chooseTexFiles() }
                } else if let file = module.selectedTexFile {
                    texDetail(file)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
            .card()
        }
    }

    private func texDetail(_ file: ShelfItem) -> some View {
        let report = module.tex.reports[file.id]
        let isBuilding = module.tex.building.contains(file.id)
        let texProblem = module.tex.problems[file.id]
        let issues = module.visibleIssues(for: file.id)

        return VStack(alignment: .leading, spacing: 6) {
            fileHeader(file, report: report)
            if confirmsRemove == file.id {
                confirmRemoveStrip(file)
            } else {
                summaryBar(file, report: report, isBuilding: isBuilding)
            }
            if let texProblem {
                StatusStrip(texProblem, symbol: "exclamationmark.triangle.fill", isWarning: true)
            }
            issueArea(file, report: report, isBuilding: isBuilding, issues: issues)
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }

    private func compactMessage(
        symbol: String, title: String, detail: String? = nil, tint: Bool = true,
        actionTitle: String? = nil, action: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tint ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                .frame(width: 36, height: 36)
                .background(tint ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(Theme.raised), in: .circle)
                .padding(.bottom, 2)
                .accessibilityHidden(true)
            Text(verbatim: title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
            if let detail {
                Text(verbatim: detail).font(.notchLabel).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PillButtonStyle(prominent: !module.isUnreadable))
                    .disabled(module.isUnreadable || module.isBusy)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    }

    private func fileHeader(_ selected: ShelfItem, report: TexReport?) -> some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(module.data.texFiles) { file in
                        let isActive = file.id == selected.id
                        let errors = module.tex.reports[file.id]?.count(.error) ?? 0
                        let building = module.tex.building.contains(file.id)
                        Button {
                            module.selectedTexID = file.id
                            confirmsRemove = nil
                        } label: {
                            HStack(spacing: 5) {
                                if building {
                                    ProgressView().controlSize(.mini).scaleEffect(0.75)
                                } else if file.isMissing {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                } else if errors > 0 {
                                    Circle().fill(.red).frame(width: 5, height: 5)
                                }
                                Text(verbatim: file.name).lineLimit(1).truncationMode(.middle)
                            }
                            .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                            .foregroundStyle(isActive ? .white : Theme.secondary)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(isActive ? Theme.selected : Theme.surface, in: .capsule)
                            .overlay {
                                if isActive { Capsule().strokeBorder(.tint.opacity(0.45)).allowsHitTesting(false) }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isActive ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.never)
            Spacer(minLength: 4)
            if let report, report.pdf != nil {
                Button(report.isPDFOld ? L10n.tr("이전 PDF 열기") : L10n.tr("PDF 열기")) {
                    module.openTexPDF(selected)
                }
                .buttonStyle(PillButtonStyle())
                .controlSize(.small)
                .help(report.isPDFOld ? L10n.tr("이번 빌드가 PDF를 새로 만들지 못해 이전 PDF가 남아 있습니다") : L10n.tr("컴파일된 PDF 열기"))
            }
            Button {
                confirmsRemove = confirmsRemove == selected.id ? nil : selected.id
            } label: { Image(systemName: "trash") }
                .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                .help(L10n.tr("목록에서 제거"))
                .accessibilityLabel(L10n.tr("%@ 목록에서 제거", selected.name))
                .disabled(module.isUnreadable)
        }
        .frame(height: 26)
    }

    private func confirmRemoveStrip(_ file: ShelfItem) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: L10n.tr("%@을(를) 목록에서 뺄까요? 원본은 남습니다", file.name)).font(.notchLabel).lineLimit(1)
            Spacer(minLength: 0)
            Button(L10n.tr("취소")) { confirmsRemove = nil }.buttonStyle(PillButtonStyle())
            Button(L10n.tr("제거"), role: .destructive) {
                confirmsRemove = nil
                module.removeTexFile(file.id)
            }
            .buttonStyle(PillButtonStyle(prominent: true))
        }
        .padding(.leading, 10)
        .frame(height: 26)
        .background(Theme.surface, in: .capsule)
    }

    private func summaryBar(_ file: ShelfItem, report: TexReport?, isBuilding: Bool) -> some View {
        HStack(spacing: 6) {
            let errors = report?.count(.error) ?? 0
            let warnings = report?.count(.warning) ?? 0
            let boxes = report?.count(.box) ?? 0
            countBadge(L10n.tr("오류"), errors, symbol: "xmark.octagon.fill", tone: errors > 0 ? .red : nil)
            countBadge(L10n.tr("경고"), warnings, symbol: "exclamationmark.triangle.fill", tone: warnings > 0 ? .orange : nil)
            Button {
                module.showsBoxIssues.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "text.alignleft").font(.system(size: 9.5)).accessibilityHidden(true)
                    Text(verbatim: L10n.tr("조판 %lld", boxes)).monospacedDigit()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(module.showsBoxIssues ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(module.showsBoxIssues ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Theme.surface), in: .capsule)
            }
            .buttonStyle(.plain)
            .help(L10n.tr("Overfull/Underfull 조판 알림 표시 전환"))
            .accessibilityLabel(module.showsBoxIssues ? L10n.tr("조판 알림 %lld개 숨기기", boxes) : L10n.tr("조판 알림 %lld개 보기", boxes))
            Spacer(minLength: 4)
            if isBuilding {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(verbatim: L10n.tr("빌드 중")).font(.notchLabel).foregroundStyle(.tint)
                }
            } else if file.isMissing {
                Text(verbatim: L10n.tr("원본 파일 없음")).font(.notchLabel).foregroundStyle(.orange)
            } else if let report {
                Text(verbatim: [report.isBuilt ? (module.tex.toolName ?? L10n.tr("빌드")) : L10n.tr("기존 로그"),
                                report.isPDFOld ? L10n.tr("이전 PDF") : nil,
                                report.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())].compactMap(\.self).joined(separator: " · "))
                    .font(.notchLabel)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            } else if let toolName = module.tex.toolName {
                Text(verbatim: toolName).font(.notchLabel).foregroundStyle(Theme.secondary)
            }
        }
        .frame(height: 24)
    }

    private func countBadge(_ title: String, _ count: Int, symbol: String, tone: Color?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9.5))
                .foregroundStyle(tone ?? Theme.secondary)
                .accessibilityHidden(true)
            Text(verbatim: "\(title) \(count)").monospacedDigit()
                .foregroundStyle(tone != nil ? .white : Theme.secondary)
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(tone?.opacity(0.16) ?? Theme.surface, in: .capsule)
    }

    @ViewBuilder
    private func issueArea(_ file: ShelfItem, report: TexReport?, isBuilding: Bool, issues: [TexIssue]) -> some View {
        if isBuilding && issues.isEmpty {
            VStack(spacing: 6) {
                ProgressView()
                Text(verbatim: L10n.tr("%@ 빌드하는 중", file.name)).font(.notchBody).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        } else if report == nil {
            compactMessage(
                symbol: "doc.text.magnifyingglass",
                title: L10n.tr("빌드 로그가 없습니다"),
                detail: module.tex.tool == nil ? L10n.tr("도구가 없어 기존 .log 파일만 읽을 수 있습니다") : L10n.tr("빌드하면 오류와 경고를 여기에 표시합니다"),
                tint: false)
        } else if issues.isEmpty, let report {
            compactMessage(
                symbol: report.count(.error) == 0 ? "checkmark.circle.fill" : "info.circle",
                title: report.count(.error) == 0 ? (report.count(.warning) == 0 ? L10n.tr("문제가 없습니다") : L10n.tr("오류와 경고가 없습니다")) : L10n.tr("표시할 항목이 없습니다"),
                detail: report.count(.box) > 0 && !module.showsBoxIssues ? L10n.tr("조판 알림 %lld개가 숨겨져 있습니다", report.count(.box)) : nil)
        } else {
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(issues) { issue in
                        issueRow(issue)
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func issueRow(_ issue: TexIssue) -> some View {
        let (symbol, tone): (String, Color) = switch issue.kind {
        case .error: ("xmark.octagon.fill", .red)
        case .warning: ("exclamationmark.triangle.fill", .orange)
        case .box: ("text.alignleft", Theme.secondary)
        }
        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tone)
                .frame(width: 16)
                .accessibilityLabel(issue.kind.title)
            Text(verbatim: issue.text)
                .font(.notchBody)
                .foregroundStyle(issue.kind == .box ? Theme.secondary : .white)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(issue.text)
            if let file = issue.file {
                let loc = issue.line.map { "\(file):\($0)" } ?? file
                Text(verbatim: loc)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 190, alignment: .trailing)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(issue.kind == .error ? Color.red.opacity(0.08) : Theme.surface, in: .rect(cornerRadius: 8, style: .continuous))
    }
}

// MARK: 공용 보조 뷰

private struct StatusStrip<Action: View>: View {
    let text: String
    let symbol: String
    let isWarning: Bool
    let action: Action

    init(_ text: String, symbol: String, isWarning: Bool, @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.text = text
        self.symbol = symbol
        self.isWarning = isWarning
        self.action = action()
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            action.buttonStyle(PillButtonStyle()).controlSize(.small)
        }
        .padding(.leading, 10)
        .padding(.trailing, 3)
        .frame(height: 28)
        .background(isWarning ? AnyShapeStyle(Color.orange.opacity(0.14)) : AnyShapeStyle(.tint.opacity(0.14)), in: .capsule)
    }
}

private struct ResearchQueryField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(verbatim: prompt).foregroundStyle(Theme.secondary))
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.tr("검색어 지우기"))
            }
        }
        .notchField()
    }
}

/// 버튼을 눌러도 한글 조합이 끝나지 않으므로 제출 전에 먼저 포커스를 내려 조합을 확정한다.
private func finishComposing() {
    NSApp.keyWindow?.makeFirstResponder(nil)
}
