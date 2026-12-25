import AppKit
import SwiftUI

struct ResearchSettings: View {
    @Bindable var module: ResearchModule
    @State private var newProjectName = ""
    @State private var newLinkText = ""
    @State private var pendingDeleteProject: ResearchProject?
    @State private var pendingDeletePaper: Paper?
    @State private var pendingDeleteTex: ShelfItem?

    var body: some View {
        Form {
            if let loadProblem = module.loadProblem {
                Section {
                    HStack {
                        Text(verbatim: loadProblem).foregroundStyle(.orange)
                        Spacer()
                        if module.isUnreadable {
                            Button("다시 읽기") { module.retryLoad() }
                        }
                    }
                }
            }
            if let feedback = module.feedback {
                Section {
                    HStack {
                        Text(verbatim: feedback).foregroundStyle(.secondary)
                        Spacer()
                        Button("닫기") { module.dismissFeedback() }
                    }
                }
            }
            projectsSection
            papersSection
            latexSection
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "프로젝트를 삭제할까요?",
            isPresented: Binding(get: { pendingDeleteProject != nil }, set: { if !$0 { pendingDeleteProject = nil } }),
            titleVisibility: .visible
        ) {
            Button("삭제", role: .destructive) {
                if let project = pendingDeleteProject { module.deleteProject(project.id) }
                pendingDeleteProject = nil
            }
            Button("취소", role: .cancel) { pendingDeleteProject = nil }
        } message: {
            Text("연결된 논문의 프로젝트 지정만 해제됩니다. 원본 파일은 그대로입니다.")
        }
        .confirmationDialog(
            "논문을 목록에서 뺄까요?",
            isPresented: Binding(get: { pendingDeletePaper != nil }, set: { if !$0 { pendingDeletePaper = nil } }),
            titleVisibility: .visible
        ) {
            Button("제거", role: .destructive) {
                if let paper = pendingDeletePaper { module.deletePaper(paper.id) }
                pendingDeletePaper = nil
            }
            Button("취소", role: .cancel) { pendingDeletePaper = nil }
        } message: {
            Text("원본 PDF 파일은 삭제되지 않습니다.")
        }
        .confirmationDialog(
            ".tex 파일을 목록에서 뺄까요?",
            isPresented: Binding(get: { pendingDeleteTex != nil }, set: { if !$0 { pendingDeleteTex = nil } }),
            titleVisibility: .visible
        ) {
            Button("제거", role: .destructive) {
                if let file = pendingDeleteTex { module.removeTexFile(file.id) }
                pendingDeleteTex = nil
            }
            Button("취소", role: .cancel) { pendingDeleteTex = nil }
        } message: {
            Text("앱이 만든 빌드 캐시만 지웁니다. 원본 .tex 파일은 그대로입니다.")
        }
    }

    // MARK: 프로젝트

    private var projectsSection: some View {
        Section {
            HStack {
                TextField("새 프로젝트 이름", text: $newProjectName)
                    .onSubmit(addProject)
                Button("추가") {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    addProject()
                }
                .disabled(module.isUnreadable)
            }
            if !module.data.projects.isEmpty {
                Picker("편집할 프로젝트", selection: Binding(
                    get: { module.selectedProject?.id ?? module.data.projects[0].id },
                    set: { module.selectProject($0) }
                )) {
                    ForEach(module.data.projects) { project in
                        Text(verbatim: project.displayName).tag(project.id)
                    }
                }
            }
            if let project = module.selectedProject {
                projectEditor(project)
            }
        } header: {
            Text("프로젝트")
        } footer: {
            Text("원본 PDF, .tex 파일, Zotero 데이터베이스는 수정·이동·삭제하지 않습니다.")
        }
    }

    @ViewBuilder
    private func projectEditor(_ project: ResearchProject) -> some View {
        HStack {
            TextField("이름", text: Binding(
                get: { project.name },
                set: {
                    var updated = project
                    updated.name = $0
                    module.saveProject(updated)
                }))
            Button("프로젝트 삭제", role: .destructive) {
                pendingDeleteProject = project
            }
            .disabled(module.isUnreadable)
        }
        TextField("아이디어 메모", text: Binding(
            get: { project.memo },
            set: { module.updateMemo($0, for: project.id) }
        ), axis: .vertical)
        .lineLimit(2...5)
        .disabled(module.isUnreadable)

        ForEach(project.deadlines) { deadline in
            deadlineRow(deadline, in: project.id)
        }
        Button("마감일 추가") {
            var deadline = Deadline(title: "", date: module.now().addingTimeInterval(7 * 86_400), zone: module.timeZone().identifier)
            deadline.move(to: Deadline.aoe)
            module.addDeadline(deadline, to: project.id)
        }
        .disabled(module.isUnreadable)

        ForEach(project.links) { link in
            HStack {
                VStack(alignment: .leading) {
                    Text(verbatim: link.name).lineLimit(1)
                    Text(verbatim: link.value).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("열기") { module.openLink(link) }
                Button("제거", role: .destructive) { module.removeLink(link.id, from: project.id) }
            }
        }
        HStack {
            TextField("웹·Zotero 주소 추가 (https:// 또는 zotero://)", text: $newLinkText)
                .onSubmit { addLink(to: project.id) }
            Button("추가") {
                NSApp.keyWindow?.makeFirstResponder(nil)
                addLink(to: project.id)
            }
            .disabled(module.isUnreadable)
            Button("폴더·파일") { module.chooseLinks(for: project.id) }
                .disabled(module.isUnreadable)
        }
    }

    private func deadlineRow(_ deadline: Deadline, in projectID: UUID) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("마감 이름", text: Binding(
                    get: { deadline.title },
                    set: {
                        var updated = deadline
                        updated.title = $0
                        module.updateDeadline(updated, in: projectID)
                    }))
                Button("삭제", role: .destructive) {
                    module.deleteDeadline(deadline.id, from: projectID)
                }
            }
            HStack {
                DatePicker("시각", selection: Binding(
                    get: { deadline.date },
                    set: {
                        var updated = deadline
                        updated.date = $0
                        module.updateDeadline(updated, in: projectID)
                    }
                ), displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.stepperField)
                .environment(\.timeZone, deadline.timeZone)
                .labelsHidden()
                Picker("시간대", selection: Binding(
                    get: { deadline.zone },
                    set: {
                        var updated = deadline
                        updated.move(to: $0)
                        module.updateDeadline(updated, in: projectID)
                    }
                )) {
                    ForEach(Deadline.zones, id: \.0) { code, name in
                        Text(verbatim: name).tag(code)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
                Text(verbatim: deadline.dDay(now: module.now(), in: module.timeZone()))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: 논문

    private var papersSection: some View {
        Section("논문") {
            HStack {
                Button("PDF 추가") { module.choosePDFs() }
                    .disabled(module.isUnreadable || module.isBusy)
                Button("BibTeX/Zotero 가져오기") { module.chooseCitations() }
                    .disabled(module.isUnreadable || module.isBusy)
            }
            if module.data.papers.isEmpty {
                Text("등록된 논문이 없습니다").foregroundStyle(.secondary)
            } else {
                ForEach(module.data.papers) { paper in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            TextField("제목", text: Binding(
                                get: { paper.title },
                                set: { module.updatePaperTitle($0, for: paper.id) }))
                            Button("제거", role: .destructive) {
                                pendingDeletePaper = paper
                            }
                        }
                        HStack {
                            Picker("상태", selection: Binding(
                                get: { paper.status },
                                set: { module.setStatus($0, for: paper.id) }
                            )) {
                                ForEach(Paper.Status.allCases, id: \.self) { status in
                                    Text(verbatim: status.title).tag(status)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 96)
                            if !module.data.projects.isEmpty {
                                Picker("프로젝트", selection: Binding(
                                    get: { paper.project },
                                    set: { module.setProject($0, for: paper.id) }
                                )) {
                                    Text("지정 안 함").tag(UUID?.none)
                                    ForEach(module.data.projects) { project in
                                        Text(verbatim: project.displayName).tag(UUID?.some(project.id))
                                    }
                                }
                                .labelsHidden()
                                .frame(maxWidth: 160)
                            }
                            Spacer()
                            if let file = paper.file, !file.isMissing {
                                Button("열기") { module.openPDF(paper) }
                            } else {
                                Button(paper.file == nil ? "PDF 연결" : "PDF 다시 연결") {
                                    module.choosePDF(for: paper.id)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: LaTeX

    private var latexSection: some View {
        Section("LaTeX") {
            LabeledContent("감지된 엔진") {
                HStack(spacing: 8) {
                    if let tool = module.tex.tool, let name = module.tex.toolName {
                        Text(verbatim: "\(name) (\(tool))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("설치되지 않음 (latexmk 또는 tectonic)").foregroundStyle(.orange)
                    }
                    Button("다시 확인") { module.tex.findTool() }
                }
            }
            Toggle("조판 알림(Overfull/Underfull) 기본 표시", isOn: $module.showsBoxIssues)
            Button(".tex 파일 추가") { module.chooseTexFiles() }
                .disabled(module.isUnreadable || module.isBusy)
            ForEach(module.data.texFiles) { file in
                HStack {
                    VStack(alignment: .leading) {
                        Text(verbatim: file.name).lineLimit(1)
                        Text(verbatim: file.isMissing ? "원본 파일 없음" : file.folder)
                            .font(.caption)
                            .foregroundStyle(file.isMissing ? .orange : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    if !file.isMissing {
                        Button("Finder에서 보기") { module.revealTex(file) }
                    }
                    Button("제거", role: .destructive) { pendingDeleteTex = file }
                }
            }
        }
    }

    private func addProject() {
        let trimmed = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if module.saveProject(ResearchProject(name: trimmed)) {
            newProjectName = ""
        }
    }

    private func addLink(to projectID: UUID) {
        if module.addWebLink(newLinkText, to: projectID) {
            newLinkText = ""
        }
    }
}
