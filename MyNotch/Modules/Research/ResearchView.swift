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
                label: "연구 보기",
                options: ResearchModule.Part.allCases.map { ($0, $0.title) },
                selection: $module.part)
            switch module.part {
            case .projects:
                Spacer(minLength: 0)
                iconButton("새 프로젝트", "plus", prominent: !module.data.projects.isEmpty) {
                    newProjectName = ""
                    isAddingProject = true
                }
                .disabled(module.isUnreadable)
            case .papers:
                ResearchQueryField(prompt: "제목·저자 검색", text: $module.query)
                iconButton("PDF 추가", "doc.badge.plus", prominent: !module.data.papers.isEmpty) {
                    module.choosePDFs()
                }
                .disabled(module.isUnreadable || module.isBusy)
                iconButton("BibTeX/Zotero 가져오기", "square.and.arrow.down") {
                    module.chooseCitations()
                }
                .disabled(module.isUnreadable || module.isBusy)
            case .latex:
                Spacer(minLength: 0)
                iconButton(".tex 추가", "plus") { module.chooseTexFiles() }
                    .disabled(module.isUnreadable || module.isBusy)
                iconButton("로그 새로고침", "arrow.clockwise", quiet: true) { module.reloadLogs() }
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
                Button("취소") { module.cancelBuild(file.id) }
                    .buttonStyle(PillButtonStyle())
            } else {
                let canBuild = !file.isMissing && module.tex.tool != nil
                Button("빌드") { module.build(file) }
                    .buttonStyle(PillButtonStyle(prominent: canBuild))
                    .disabled(!canBuild)
                    .help(module.tex.tool == nil ? "latexmk나 tectonic이 필요합니다" : "캐시 폴더에서 빌드합니다")
            }
        } else {
            Button("추가") { module.chooseTexFiles() }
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
                    Button("다시 읽기") { module.retryLoad() }
                } else {
                    Button("닫기") { module.dismissLoadProblem() }
                }
            })
        }
        if module.isUnsaved {
            return AnyView(StatusStrip("저장하지 못했습니다. 앱을 끄면 변경 내용이 사라집니다", symbol: "exclamationmark.triangle.fill", isWarning: true) {
                Button("다시 저장") { module.retrySave() }
            })
        }
        if let problem = module.problem {
            return AnyView(StatusStrip(problem, symbol: "exclamationmark.triangle.fill", isWarning: true) {
                Button("닫기") { module.dismissProblem() }
            })
        }
        if let feedback = module.feedback {
            return AnyView(StatusStrip(feedback, symbol: "checkmark.circle.fill", isWarning: false) {
                Button("닫기") { module.dismissFeedback() }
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
                title: "연구 프로젝트가 없습니다",
                detail: "마감일, 폴더·문서 링크, 메모를 한곳에 모으세요"
            ) {
                Button("프로젝트 추가") {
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
                    TextField("프로젝트 이름", text: $newProjectName, prompt: Text("프로젝트 이름").foregroundStyle(Theme.tertiary))
                        .notchField()
                        .onSubmit(submitNewProject)
                    Button {
                        finishComposing()
                        submitNewProject()
                    } label: { Image(systemName: "checkmark") }
                        .buttonStyle(IconButtonStyle(size: 26, prominent: true))
                        .accessibilityLabel("프로젝트 추가")
                    Button { isAddingProject = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                        .accessibilityLabel("취소")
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
            module.selectProject(project.id)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: project.displayName)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let next {
                        Text(verbatim: next.title.isEmpty ? "마감" : next.title)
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
            ModuleMessage(title: "프로젝트를 선택하세요", detail: "왼쪽에서 새 프로젝트 이름을 입력하고 저장하세요")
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
        .onChange(of: project.id) { _, _ in syncDraft() }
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
                .help("마감일 추가")
                .accessibilityLabel("마감일 추가")
                .disabled(module.isUnreadable)
            Button {
                module.chooseLinks(for: project.id)
            } label: { Image(systemName: "folder.badge.plus") }
                .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                .help("폴더·파일 연결")
                .accessibilityLabel("폴더·파일 연결")
                .disabled(module.isUnreadable)
            Button {
                linkText = ""
                isAddingDeadline = false
                isAddingLink.toggle()
            } label: { Image(systemName: "link.badge.plus") }
                .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                .help("웹·Zotero 링크 추가")
                .accessibilityLabel("웹·Zotero 링크 추가")
                .disabled(module.isUnreadable)
        }
        .frame(height: 22)
    }

    private var inlineDeadlineForm: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                TextField("마감 이름", text: $deadlineTitle, prompt: Text("마감 이름 (예: 논문 제출)").foregroundStyle(Theme.tertiary))
                    .notchField()
                    .onSubmit(submitDeadline)
                Button {
                    finishComposing()
                    submitDeadline()
                } label: { Image(systemName: "checkmark") }
                    .buttonStyle(IconButtonStyle(size: 26, prominent: true))
                    .accessibilityLabel("마감일 저장")
                Button { isAddingDeadline = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                    .accessibilityLabel("취소")
            }
            HStack(spacing: 6) {
                DatePicker("마감 시각", selection: $deadlineDate, displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.stepperField)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                Picker("시간대", selection: $deadlineZone) {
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
            TextField("링크 주소", text: $linkText, prompt: Text("https:// 또는 zotero://").foregroundStyle(Theme.tertiary))
                .notchField()
                .onSubmit(submitLink)
            Button {
                finishComposing()
                submitLink()
            } label: { Image(systemName: "checkmark") }
                .buttonStyle(IconButtonStyle(size: 26, prominent: true))
                .accessibilityLabel("링크 저장")
            Button { isAddingLink = false } label: { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                .accessibilityLabel("취소")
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
                            Text(verbatim: deadline.title.isEmpty ? "마감" : deadline.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(isPast ? Theme.secondary : .white)
                                .lineLimit(1)
                            Text(verbatim: isDifferentZone
                                ? "\(originText) · 현지 \(Deadline.text(deadline.date, in: localZone, now: now))"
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
                            Button("열기", systemImage: "arrow.up.right.square") { module.openLink(link) }
                            Button("링크 제거", systemImage: "trash", role: .destructive) {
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
                    sectionHeader("아이디어 메모", symbol: "note.text")
                    Spacer(minLength: 0)
                    Button("저장") {
                        finishComposing()
                        module.updateMemo(memoDraft, for: project.id)
                    }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .controlSize(.small)
                    .frame(height: 20)
                    .disabled(module.isUnreadable)
                }
            }
            TextField("아이디어 메모", text: $memoDraft, prompt: Text("아이디어 메모를 적어 두세요").foregroundStyle(Theme.tertiary), axis: .vertical)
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
    let module: ResearchModule

    var body: some View {
        Group {
            if module.data.papers.isEmpty {
                ModuleMessage(
                    symbol: "doc.text.fill",
                    title: "등록한 논문이 없습니다",
                    detail: "PDF 원본은 옮기거나 복사하지 않고 북마크만 저장합니다"
                ) {
                    Button("PDF 추가") { module.choosePDFs() }
                        .disabled(module.isUnreadable || module.isBusy)
                    Button("BibTeX/Zotero 가져오기") { module.chooseCitations() }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .card()
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    filterChip("전체", count: module.data.papers.count, isSelected: module.statusFilter == nil) {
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
                    Button("모든 프로젝트") { module.projectFilter = nil }
                    ForEach(module.data.projects) { project in
                        Button(project.displayName) { module.projectFilter = project.id }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder").font(.system(size: 10)).accessibilityHidden(true)
                        Text(verbatim: module.projectName(for: module.projectFilter) ?? "프로젝트")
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
                .accessibilityLabel("프로젝트 필터")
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
            ModuleMessage(symbol: "magnifyingglass", title: "조건에 맞는 논문이 없습니다", detail: "검색어나 필터를 바꿔 보세요")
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
                Text(verbatim: "· PDF 없음").foregroundStyle(.orange).fixedSize()
            } else if paper.file == nil, paper.link == nil {
                Text(verbatim: "· 참고문헌").fixedSize()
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
            .help("눌러서 읽기 상태 변경")
            .accessibilityLabel("\(paper.title) 상태: \(paper.status.title)")
            .disabled(module.isUnreadable)

            if hasValidPDF {
                Button { module.openPDF(paper) } label: { Image(systemName: "doc") }
                    .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                    .focused($isFocused)
                    .help("PDF 열기")
                    .accessibilityLabel("PDF 열기")
            }
            if paper.link != nil {
                Button { module.openPaperLink(paper) } label: { Image(systemName: isZoteroLink ? "book.closed" : "arrow.up.right.square") }
                    .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                    .focused($isFocused)
                    .help(isZoteroLink ? "Zotero에서 열기" : "링크 열기")
                    .accessibilityLabel(isZoteroLink ? "Zotero에서 열기" : "링크 열기")
            }
            if hasValidPDF {
                Button { module.revealPDF(paper) } label: { Image(systemName: "folder") }
                    .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                    .focused($isFocused)
                    .opacity(isHovering || isFocused ? 1 : 0.01)
                    .frame(width: isHovering || isFocused ? 24 : 0)
                    .clipped()
                    .help("Finder에서 보기")
                    .accessibilityLabel("Finder에서 보기")
            }
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        if hasValidPDF {
            Button("PDF 열기", systemImage: "doc") { module.openPDF(paper) }
            Button("Finder에서 보기", systemImage: "folder") { module.revealPDF(paper) }
        }
        if paper.link != nil {
            Button(isZoteroLink ? "Zotero에서 열기" : "링크 열기", systemImage: "arrow.up.right.square") {
                module.openPaperLink(paper)
            }
        }
        Menu("읽기 상태") {
            ForEach(Paper.Status.allCases, id: \.self) { status in
                Button(status.title) { module.setStatus(status, for: paper.id) }
            }
        }
        if !module.data.projects.isEmpty {
            Menu("프로젝트 지정") {
                Button("지정 안 함") { module.setProject(nil, for: paper.id) }
                ForEach(module.data.projects) { project in
                    Button(project.displayName) { module.setProject(project.id, for: paper.id) }
                }
            }
        }
        Button("목록에서 제거", systemImage: "trash", role: .destructive) { module.deletePaper(paper.id) }
    }
}

// MARK: LaTeX

private struct LatexPart: View {
    let module: ResearchModule
    @State private var confirmsRemove: UUID?

    var body: some View {
        VStack(spacing: 8) {
            if module.tex.tool == nil {
                StatusStrip("latexmk나 tectonic이 설치되어 있지 않습니다 · 기존 .log 파일만 읽을 수 있습니다", symbol: "wrench.and.screwdriver", isWarning: true)
            }
            Group {
                if module.data.texFiles.isEmpty {
                    compactMessage(
                        symbol: "doc.plaintext.fill",
                        title: "등록한 .tex 파일이 없습니다",
                        detail: "원본 폴더는 바꾸지 않고 캐시에서만 빌드합니다",
                        actionTitle: ".tex 파일 추가"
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
                Button(report.isPDFOld ? "이전 PDF 열기" : "PDF 열기") {
                    module.openTexPDF(selected)
                }
                .buttonStyle(PillButtonStyle())
                .controlSize(.small)
                .help(report.isPDFOld ? "이번 빌드가 PDF를 새로 만들지 못해 이전 PDF가 남아 있습니다" : "컴파일된 PDF 열기")
            }
            Button {
                confirmsRemove = confirmsRemove == selected.id ? nil : selected.id
            } label: { Image(systemName: "trash") }
                .buttonStyle(IconButtonStyle(size: 24, quiet: true))
                .help("목록에서 제거")
                .accessibilityLabel("\(selected.name) 목록에서 제거")
                .disabled(module.isUnreadable)
        }
        .frame(height: 26)
    }

    private func confirmRemoveStrip(_ file: ShelfItem) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: "\(file.name)을(를) 목록에서 뺄까요? 원본은 남습니다").font(.notchLabel).lineLimit(1)
            Spacer(minLength: 0)
            Button("취소") { confirmsRemove = nil }.buttonStyle(PillButtonStyle())
            Button("제거", role: .destructive) {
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
            countBadge("오류", errors, symbol: "xmark.octagon.fill", tone: errors > 0 ? .red : nil)
            countBadge("경고", warnings, symbol: "exclamationmark.triangle.fill", tone: warnings > 0 ? .orange : nil)
            Button {
                module.showsBoxIssues.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "text.alignleft").font(.system(size: 9.5)).accessibilityHidden(true)
                    Text(verbatim: "조판 \(boxes)").monospacedDigit()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(module.showsBoxIssues ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(module.showsBoxIssues ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Theme.surface), in: .capsule)
            }
            .buttonStyle(.plain)
            .help("Overfull/Underfull 조판 알림 표시 전환")
            .accessibilityLabel("조판 알림 \(boxes)개 \(module.showsBoxIssues ? "숨기기" : "보기")")
            Spacer(minLength: 4)
            if isBuilding {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(verbatim: "빌드 중").font(.notchLabel).foregroundStyle(.tint)
                }
            } else if file.isMissing {
                Text(verbatim: "원본 파일 없음").font(.notchLabel).foregroundStyle(.orange)
            } else if let report {
                Text(verbatim: [report.isBuilt ? (module.tex.toolName ?? "빌드") : "기존 로그",
                                report.isPDFOld ? "이전 PDF" : nil,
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
                Text(verbatim: "\(file.name) 빌드하는 중").font(.notchBody).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        } else if report == nil {
            compactMessage(
                symbol: "doc.text.magnifyingglass",
                title: "빌드 로그가 없습니다",
                detail: module.tex.tool == nil ? "도구가 없어 기존 .log 파일만 읽을 수 있습니다" : "빌드하면 오류와 경고를 여기에 표시합니다",
                tint: false)
        } else if issues.isEmpty, let report {
            compactMessage(
                symbol: report.count(.error) == 0 ? "checkmark.circle.fill" : "info.circle",
                title: report.count(.error) == 0 ? (report.count(.warning) == 0 ? "문제가 없습니다" : "오류와 경고가 없습니다") : "표시할 항목이 없습니다",
                detail: report.count(.box) > 0 && !module.showsBoxIssues ? "조판 알림 \(report.count(.box))개가 숨겨져 있습니다" : nil)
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
                    .accessibilityLabel("검색어 지우기")
            }
        }
        .notchField()
    }
}

/// 버튼을 눌러도 한글 조합이 끝나지 않으므로 제출 전에 먼저 포커스를 내려 조합을 확정한다.
private func finishComposing() {
    NSApp.keyWindow?.makeFirstResponder(nil)
}
