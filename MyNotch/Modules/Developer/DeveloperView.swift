import SwiftUI

struct DeveloperView: View {
    @Bindable var module: DeveloperModule

    var body: some View {
        VStack(spacing: 10) {
            header
            if let text = module.message ?? module.loadProblem {
                PlanNotice(text) {
                    Button(L10n.tr("안내 닫기"), systemImage: "xmark") { module.dismissMessage() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                }
                .help(text)
            }
            Group {
                switch module.part {
                case .repositories: RepositoriesView(module: module)
                case .ports: PortsView(module: module)
                case .terminal: TerminalView(module: module)
                case .docker: DockerView(module: module)
                case .jobs: JobsView(module: module)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Segments(label: L10n.tr("개발 도구"), options: DeveloperModule.Part.allCases.map { ($0, $0.title) }, selection: $module.part)
            Spacer(minLength: 8)
            if let summary {
                Text(verbatim: summary).font(.notchLabel).foregroundStyle(Theme.secondary).lineLimit(1).padding(.trailing, 4)
            }
            if module.part == .repositories, !module.saved.repositories.isEmpty {
                Button(L10n.tr("저장소 추가"), systemImage: "plus") { module.addFolders(to: \.repositories) }.help(L10n.tr("저장소 추가"))
            }
            if module.part != .terminal {
                let isLoading = module.loading.contains(module.part)
                Button(L10n.tr("새로고침"), systemImage: "arrow.clockwise") { module.refresh() }
                    .opacity(isLoading ? 0.35 : 1)
                    .help(L10n.tr("새로고침"))
                    .accessibilityValue(isLoading ? L10n.tr("읽는 중", en: "Loading") : "")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(IconButtonStyle())
        .frame(height: 28)
    }

    private var summary: String? {
        switch module.part {
        case .ports:
            if case .success(let ports) = module.ports, !ports.isEmpty { return L10n.tr("%lld개 열림", ports.count) }
        case .docker:
            if case .success(.containers(let context, let items)) = module.docker {
                return L10n.tr("%@ · 실행 중 %lld개", context, items.count(where: \.isRunning))
            }
        case .jobs:
            if !module.watched.isEmpty { return L10n.tr("감시 중 %lld개", en: "Watching %lld", module.watched.count) }
        default: break
        }
        return nil
    }
}

/// 목록 한 줄. 마우스를 올리거나 키보드로 옮겨 오면 끝의 정보 자리에 버튼이 나온다.
private struct HoverRow<Content: View, Detail: View, Actions: View>: View {
    var isSelected = false
    @ViewBuilder let content: Content
    @ViewBuilder let detail: Detail
    @ViewBuilder let actions: Actions
    @State private var isHovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let showsActions = isHovering || focused
        HStack(spacing: 10) {
            content.frame(maxWidth: .infinity, alignment: .leading)
            ZStack(alignment: .trailing) {
                detail.opacity(showsActions ? 0 : 1)
                // 0이면 VoiceOver와 키보드로 갈 수 없다.
                HStack(spacing: 2) { actions }
                    .labelStyle(.iconOnly)
                    .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                    .focused($focused)
                    .opacity(showsActions ? 1 : 0.01)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(isSelected ? Theme.selected : isHovering ? Theme.surface : .clear, in: .rect(cornerRadius: 10, style: .continuous))
        .contentShape(.rect)
        .onHover { isHovering = $0 }
    }
}

private struct RowText: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).font(.notchBody.weight(.medium))
            Text(verbatim: detail).font(.notchLabel).foregroundStyle(Theme.secondary)
        }
        .truncationMode(.middle)
    }
}

private struct RowIcon: View {
    let symbol: String
    var isActive = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
            .frame(width: 30, height: 30)
            .background(Theme.raised, in: .circle)
            .accessibilityHidden(true)
    }
}

/// 카드 하나를 채우는 목록.
private struct ListCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) { content }.padding(6)
        }
        .scrollIndicators(.never)
        .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .card()
    }
}

private struct Loading: View {
    var body: some View {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel(L10n.tr("읽는 중", en: "Loading"))
    }
}

// MARK: 저장소

private struct RepositoriesView: View {
    let module: DeveloperModule

    var body: some View {
        if module.saved.repositories.isEmpty {
            ModuleMessage(
                symbol: "arrow.triangle.branch", title: L10n.tr("Git 저장소를 등록하세요"),
                detail: L10n.tr("브랜치, 바뀐 파일, 최근 커밋을 읽기만 합니다")
            ) {
                Button(L10n.tr("저장소 추가…")) { module.addFolders(to: \.repositories) }
            }
        } else if module.isGitMissing {
            ModuleMessage(
                symbol: "wrench.and.screwdriver", title: L10n.tr("Git을 쓸 수 없습니다"),
                detail: L10n.tr("터미널에서 xcode-select --install로 명령어 도구를 설치한 뒤 새로고침하세요"))
        } else {
            HStack(spacing: 10) {
                ListCard { ForEach(module.saved.repositories, id: \.self, content: row) }.frame(width: 204)
                if let path = module.selectedRepository { detail(path) }
            }
        }
    }

    private func row(_ path: String) -> some View {
        let name = (path as NSString).lastPathComponent
        let isSelected = path == module.selectedRepository
        return HoverRow(isSelected: isSelected) {
            Button { module.selectedRepository = path } label: {
                RowText(title: name, detail: caption(path)).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        } detail: {
            switch module.repositories[path] {
            case .success(let status) where !status.isClean:
                Circle().fill(.tint).frame(width: 7, height: 7).accessibilityLabel(L10n.tr("바뀐 파일 있음"))
            case .failure:
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.orange).accessibilityLabel(L10n.tr("읽지 못함"))
            default: EmptyView()
            }
        } actions: {
            Button(L10n.tr("%@ 목록에서 제거", name), systemImage: "minus") { module.remove(path, from: \.repositories) }
                .help(L10n.tr("목록에서 제거 (폴더는 그대로 있습니다)"))
        }
        .help(path)
    }

    private func caption(_ path: String) -> String {
        switch module.repositories[path] {
        case .success(let status): status.branch ?? L10n.tr("브랜치 없음")
        case .failure: L10n.tr("읽지 못함")
        case nil: L10n.tr("읽는 중", en: "Loading")
        }
    }

    @ViewBuilder
    private func detail(_ path: String) -> some View {
        Group {
            switch module.repositories[path] {
            case .success(let status): RepositoryDetail(status: status, terminal: module.terminal?.name) { module.openTerminal(at: path) }
            case .failure(let problem):
                ModuleMessage(title: problem.localizedDescription, detail: (path as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(2)
                    .truncationMode(.middle)
            case nil: Loading()
            }
        }
        .padding(12)
        .card()
    }
}

private struct RepositoryDetail: View {
    let status: RepositoryStatus
    let terminal: String?
    let openTerminal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                    .accessibilityHidden(true)
                Text(verbatim: status.branch ?? L10n.tr("브랜치 없음")).font(.notchTitle).truncationMode(.middle).help(status.branch ?? "")
                remote
                Spacer(minLength: 0)
                if let terminal {
                    Button(action: openTerminal) { Image(systemName: "terminal") }
                        .buttonStyle(IconButtonStyle(size: 26))
                        .accessibilityLabel(L10n.tr("%@에서 열기", terminal))
                        .help(L10n.tr("%@에서 열기", terminal))
                }
            }
            .lineLimit(1)
            .frame(height: 26)
            counts.frame(height: 26)
            commits
        }
    }

    @ViewBuilder
    private var remote: some View {
        if let ahead = status.ahead, let behind = status.behind {
            Group {
                if ahead == 0, behind == 0 {
                    Text(L10n.tr("원격과 같음"))
                } else {
                    HStack(spacing: 6) {
                        if ahead > 0 { Text(verbatim: "↑\(ahead)") }
                        if behind > 0 { Text(verbatim: "↓\(behind)") }
                    }
                    .foregroundStyle(.tint)
                }
            }
            .font(.notchLabel.monospacedDigit())
            .foregroundStyle(Theme.secondary)
            .fixedSize()
            .help(L10n.tr("%@과 비교 (마지막으로 받아 온 때 기준)", status.upstream ?? L10n.tr("원격")))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ahead == 0 && behind == 0 ? L10n.tr("원격과 같음") : L10n.tr("올릴 커밋 %lld개, 받을 커밋 %lld개", ahead, behind))
        }
    }

    @ViewBuilder
    private var counts: some View {
        if status.isClean {
            Label(L10n.tr("바뀐 파일 없음"), systemImage: "checkmark.circle.fill").font(.notchBody).foregroundStyle(Theme.secondary)
        } else {
            HStack(spacing: 18) {
                if status.conflicts > 0 { count(status.conflicts, L10n.tr("충돌"), .orange) }
                count(status.staged, L10n.tr("스테이지"), .white)
                count(status.changed, L10n.tr("수정", en: "Modified"), .white)
                count(status.untracked, L10n.tr("새 파일"), .white)
            }
        }
    }

    private func count(_ value: Int, _ label: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: "\(value)").font(.hero(21)).foregroundStyle(value > 0 ? color : Theme.tertiary)
            Text(verbatim: label).font(.notchLabel).foregroundStyle(Theme.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var commits: some View {
        if status.commits.isEmpty {
            Text(L10n.tr("아직 커밋이 없습니다")).font(.notchBody).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(status.commits, id: \.hash) { commit in
                        HStack(spacing: 8) {
                            Text(verbatim: commit.hash).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.secondary)
                            Text(verbatim: commit.subject).font(.notchBody).frame(maxWidth: .infinity, alignment: .leading).help(commit.subject)
                            Text(verbatim: commit.date.formatted(.relative(presentation: .numeric).locale(L10n.locale)))
                                .font(.notchLabel)
                                .foregroundStyle(Theme.secondary)
                                .fixedSize()
                        }
                        .lineLimit(1)
                        .frame(height: 24)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

// MARK: 포트

private struct PortsView: View {
    let module: DeveloperModule

    var body: some View {
        switch module.ports {
        case nil: Loading()
        case .failure(let problem):
            ModuleMessage(symbol: "exclamationmark.triangle.fill", title: L10n.tr("포트를 읽지 못했습니다"), detail: problem.localizedDescription)
        case .success(let ports) where ports.isEmpty:
            ModuleMessage(symbol: "network", title: L10n.tr("열린 포트가 없습니다"), detail: L10n.tr("내 프로세스가 기다리는 TCP 포트를 보여 줍니다"))
        case .success(let ports):
            ListCard { ForEach(ports, content: row) }
        }
    }

    @ViewBuilder
    private func row(_ port: ListeningPort) -> some View {
        if let request = module.confirming, request.port.id == port.id {
            confirmation(request)
        } else {
            HoverRow {
                HStack(spacing: 10) {
                    number(port)
                    RowText(title: port.name, detail: L10n.tr("PID %d · %@", port.pid, port.addresses.joined(separator: ", ")))
                }
                .accessibilityElement(children: .combine)
            } detail: {
                // 색만으로 구분하지 않도록 글도 함께 적는다.
                Label(port.isExposed ? L10n.tr("네트워크에 열림") : L10n.tr("이 Mac만"), systemImage: port.isExposed ? "network" : "lock.fill")
                    .font(.notchLabel)
                    .foregroundStyle(port.isExposed ? AnyShapeStyle(.orange) : AnyShapeStyle(Theme.secondary))
                    .fixedSize()
            } actions: {
                Button(L10n.tr("%lld 포트 브라우저로 열기", port.port), systemImage: "safari") { module.openInBrowser(port) }
                    .help(Text(verbatim: L10n.tr("http://localhost:%lld 열기", port.port)))
                if port.canTerminate {
                    Button(L10n.tr("%@ 종료…", port.name), systemImage: "xmark") { module.askToTerminate(port) }.help(L10n.tr("프로세스 종료…"))
                }
            }
        }
    }

    private func number(_ port: ListeningPort) -> some View {
        Text(verbatim: "\(port.port)").font(.hero(16)).frame(width: 54, alignment: .leading)
    }

    private func confirmation(_ request: DeveloperModule.Termination) -> some View {
        HStack(spacing: 8) {
            number(request.port).padding(.trailing, 2)
            RowText(
                title: request.isForced ? L10n.tr("%@이(가) 아직 실행 중입니다", request.port.name) : L10n.tr("%@을(를) 종료할까요?", request.port.name),
                detail: request.isForced ? L10n.tr("강제로 끝내면 저장하지 않은 내용을 잃습니다") : L10n.tr("PID %d · 저장하지 않은 내용을 잃을 수 있습니다", request.port.pid))
            Spacer(minLength: 8)
            Button(request.isForced ? L10n.tr("강제 종료") : L10n.tr("종료")) { module.confirmTermination() }.buttonStyle(PillButtonStyle(prominent: true))
            // 종료 아이콘이 있던 자리라, 두 번 눌러도 바로 종료되지 않도록 취소를 끝에 둔다.
            Button(L10n.tr("취소")) { module.cancelTermination() }.buttonStyle(PillButtonStyle())
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(Theme.selected, in: .rect(cornerRadius: 10, style: .continuous))
        .tint(.orange)
    }
}

// MARK: 터미널

private struct TerminalView: View {
    let module: DeveloperModule
    @State private var address = ""

    var body: some View {
        if module.terminals.isEmpty {
            ModuleMessage(symbol: "terminal", title: L10n.tr("터미널 앱을 찾지 못했습니다"), detail: L10n.tr("터미널이나 iTerm을 설치하면 쓸 수 있습니다"))
        } else {
            HStack(spacing: 10) {
                folders
                hosts
            }
        }
    }

    private var folders: some View {
        TitledCard(title: L10n.tr("폴더"), symbol: "folder") {
            Button(L10n.tr("폴더 추가"), systemImage: "plus") { module.addFolders(to: \.folders) }
                .labelStyle(.iconOnly)
                .buttonStyle(IconButtonStyle(size: 22))
                .help(L10n.tr("폴더 추가"))
        } content: {
            if module.saved.folders.isEmpty {
                ModuleMessage(title: L10n.tr("등록한 폴더가 없습니다"), detail: L10n.tr("추가하면 %@에서 바로 엽니다", module.terminal?.name ?? L10n.tr("터미널")))
            } else {
                list {
                    ForEach(module.saved.folders, id: \.self) { path in
                        let name = (path as NSString).lastPathComponent
                        row(name, ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath, "folder.fill") {
                            module.openTerminal(at: path)
                        } remove: {
                            module.remove(path, from: \.folders)
                        }
                        .help(path)
                    }
                }
            }
        }
    }

    private var hosts: some View {
        TitledCard("SSH", symbol: "server.rack") {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    TextField(L10n.tr("SSH 주소"), text: $address, prompt: Text(verbatim: L10n.tr("user@host:22 또는 별칭")).foregroundStyle(Theme.tertiary))
                        .notchField()
                        .onSubmit(add)
                    Button(L10n.tr("SSH 추가"), systemImage: "plus") {
                        // 버튼을 눌러도 조합 중인 글자가 입력 칸에 남아 있을 수 있다.
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        add()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(IconButtonStyle())
                    .help(L10n.tr("SSH 추가"))
                }
                if module.saved.hosts.isEmpty {
                    ModuleMessage(title: L10n.tr("등록한 서버가 없습니다"), detail: L10n.tr("비밀번호는 저장하지 않습니다"))
                } else {
                    list {
                        ForEach(module.saved.hosts) { host in
                            row(host.name, host.address, "terminal") { module.connect(host) } remove: { module.remove(host) }
                                .help(host.address)
                        }
                    }
                }
            }
        }
    }

    private func add() {
        if module.addHost(address) { address = "" }
    }

    private func list(@ViewBuilder _ rows: () -> some View) -> some View {
        ScrollView {
            LazyVStack(spacing: 2, content: rows)
        }
        .scrollIndicators(.never)
        .padding(.horizontal, -6)
    }

    private func row(_ title: String, _ detail: String, _ symbol: String, open: @escaping () -> Void, remove: @escaping () -> Void) -> some View {
        HoverRow {
            Button(action: open) {
                HStack(spacing: 10) {
                    RowIcon(symbol: symbol)
                    RowText(title: title, detail: detail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(L10n.tr("%@에서 엽니다", module.terminal?.name ?? L10n.tr("터미널")))
        } detail: {
            EmptyView()
        } actions: {
            Button(L10n.tr("%@ 목록에서 제거", title), systemImage: "minus", action: remove).help(L10n.tr("목록에서 제거"))
        }
    }
}

// MARK: Docker

private struct DockerView: View {
    let module: DeveloperModule

    var body: some View {
        switch module.docker {
        case nil: Loading()
        case .failure(let problem):
            ModuleMessage(symbol: "exclamationmark.triangle.fill", title: L10n.tr("Docker 상태를 읽지 못했습니다"), detail: problem.localizedDescription)
                .lineLimit(3)
        case .success(.notInstalled):
            ModuleMessage(symbol: "shippingbox", title: L10n.tr("Docker가 설치되지 않았습니다"), detail: L10n.tr("설치하면 컨테이너 상태를 볼 수 있습니다"))
        case .success(.notRunning(let context)):
            ModuleMessage(symbol: "shippingbox", title: L10n.tr("Docker가 실행 중이 아닙니다"), detail: L10n.tr("직접 켠 뒤 새로고침하세요 (컨텍스트 %@)", context))
        case .success(.remote(let context, let host)):
            ModuleMessage(
                symbol: "network", title: L10n.tr("원격 Docker라 조회하지 않았습니다"),
                detail: L10n.tr("컨텍스트 %@ · %@\n네트워크를 쓰지 않도록 이 Mac의 Docker만 봅니다", context, host))
        case .success(.containers(_, let items)) where items.isEmpty:
            ModuleMessage(symbol: "shippingbox", title: L10n.tr("컨테이너가 없습니다"))
        case .success(.containers(_, let items)):
            ListCard { ForEach(items, content: row) }
        }
    }

    private func row(_ item: DockerContainer) -> some View {
        HStack(spacing: 10) {
            RowIcon(symbol: item.isRunning ? "shippingbox.fill" : "shippingbox", isActive: item.isRunning)
            RowText(title: item.name, detail: item.image).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: item.mappedPorts.joined(separator: "  ")).font(.notchNumber).frame(maxWidth: 200, alignment: .trailing).help(item.ports)
            Text(verbatim: stateName(item.state))
                .font(.notchLabel)
                .foregroundStyle(item.isRunning ? AnyShapeStyle(.tint) : item.state == "dead" ? AnyShapeStyle(.orange) : AnyShapeStyle(Theme.secondary))
                .frame(width: 60, alignment: .trailing)
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: 40)
        .accessibilityElement(children: .combine)
    }

    private func stateName(_ state: String) -> String {
        ["running": L10n.tr("실행 중"), "exited": L10n.tr("종료됨"), "paused": L10n.tr("일시 정지"), "restarting": L10n.tr("재시작 중"),
         "created": L10n.tr("생성됨"), "removing": L10n.tr("제거 중"), "dead": L10n.tr("오류", en: "Dead")][state] ?? state
    }
}

// MARK: 작업

private struct JobsView: View {
    let module: DeveloperModule
    /// 숫자면 PID, 아니면 이름으로 찾는다.
    @State private var text = ""

    var body: some View {
        HStack(spacing: 10) {
            finished
            running
        }
    }

    private var finished: some View {
        TitledCard(title: L10n.tr("최근 완료", en: "Recently Finished"), symbol: "checklist") {
            if !module.jobs.isEmpty {
                Button(L10n.tr("완료 목록 비우기", en: "Clear finished jobs"), systemImage: "trash") { module.clearJobs() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(IconButtonStyle(size: 22, quiet: true))
                    .help(L10n.tr("완료 목록 비우기", en: "Clear finished jobs"))
            }
        } content: {
            if module.jobs.isEmpty {
                ModuleMessage(
                    title: L10n.tr("끝난 작업이 없습니다", en: "No finished jobs"),
                    detail: L10n.tr("설정 > 개발에서 터미널 명령의\n완료 알림을 받는 방법을 보세요", en: "See Settings > Developer to get\nnotified when a command ends"))
            } else {
                list { ForEach(module.jobs, content: row) }
            }
        }
    }

    private func row(_ job: JobReport) -> some View {
        let date = job.date.formatted(.relative(presentation: .numeric).locale(L10n.locale))
        return HStack(spacing: 10) {
            Image(systemName: job.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(job.status == .failure ? AnyShapeStyle(.orange) : job.status == .success ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                .frame(width: 22)
                .accessibilityHidden(true)
            RowText(title: job.headline, detail: [job.elapsed, date, job.detail].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: 36)
        .help(job.detail.isEmpty ? job.title : "\(job.title)\n\(job.detail)")
        .accessibilityElement(children: .combine)
    }

    private var running: some View {
        TitledCard(L10n.tr("끝나면 알림", en: "Notify When Done"), symbol: "bell") {
            VStack(spacing: 6) {
                let label = L10n.tr("PID나 프로세스 이름", en: "PID or process name")
                HStack(spacing: 6) {
                    TextField(label, text: $text, prompt: Text(verbatim: label).foregroundStyle(Theme.secondary))
                        .notchField()
                        .onSubmit(add)
                    Button(L10n.tr("PID 감시", en: "Watch PID"), systemImage: "plus") {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        add()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(IconButtonStyle())
                    .disabled(pid.isEmpty)
                    .help(L10n.tr("PID 감시", en: "Watch PID"))
                }
                let found = matches
                if module.processes == nil, module.watched.isEmpty {
                    Loading()
                } else if found.isEmpty, module.watched.isEmpty {
                    ModuleMessage(title: L10n.tr("찾는 프로세스가 없습니다", en: "No matching processes"))
                } else {
                    list {
                        ForEach(module.watched) { row($0, isWatched: true) }
                        ForEach(found) { row($0, isWatched: false) }
                    }
                }
            }
        }
    }

    private var pid: String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.allSatisfy(\.isNumber) ? trimmed : ""
    }

    private var matches: [RunningProcess] {
        let query = text.trimmingCharacters(in: .whitespaces)
        return (module.processes ?? []).filter { process in
            !module.watched.contains(process)
                && (query.isEmpty || process.name.localizedStandardContains(query) || String(process.pid).hasPrefix(query))
        }
    }

    private func add() {
        if !pid.isEmpty, module.watch(pid: pid) { text = "" }
    }

    private func row(_ process: RunningProcess, isWatched: Bool) -> some View {
        Button { if isWatched { module.stopWatching(process) } else { module.watch(process) } } label: {
            HStack(spacing: 10) {
                RowText(
                    title: process.name,
                    detail: "PID \(process.pid) · " + L10n.tr("%@ 시작", en: "started %@", process.startedAt.formatted(.relative(presentation: .numeric).locale(L10n.locale))))
                Spacer(minLength: 0)
                Image(systemName: isWatched ? "bell.fill" : "bell")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isWatched ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 36)
            .background(isWatched ? Theme.selected : .clear, in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isWatched ? L10n.tr("알리지 않기", en: "Stop watching") : L10n.tr("끝나면 알리기", en: "Notify when it ends"))
        .accessibilityHint(isWatched ? L10n.tr("알리지 않기", en: "Stop watching") : L10n.tr("끝나면 알리기", en: "Notify when it ends"))
        .accessibilityAddTraits(isWatched ? .isSelected : [])
    }

    private func list(@ViewBuilder _ rows: () -> some View) -> some View {
        ScrollView { LazyVStack(spacing: 2, content: rows) }
            .scrollIndicators(.never)
            .padding(.horizontal, -6)
    }
}

// MARK: 설정

struct DeveloperSettings: View {
    @Bindable var module: DeveloperModule
    @State private var name = ""
    @State private var address = ""

    var body: some View {
        Form {
            Section {
                if module.terminals.isEmpty {
                    Text(L10n.tr("터미널 앱을 찾지 못했습니다")).foregroundStyle(.secondary)
                } else {
                    Picker(L10n.tr("터미널 앱"), selection: Binding(get: { module.terminal }, set: { module.preferredTerminal = $0 })) {
                        ForEach(module.terminals) { Text(verbatim: $0.name).tag(Optional($0)) }
                    }
                }
            } footer: {
                note(L10n.tr("폴더와 SSH 주소를 이 앱에서 엽니다."))
            }
            Section {
                ForEach(module.saved.hosts) { host in
                    LabeledContent {
                        Button(L10n.tr("%@ 제거", host.name), systemImage: "minus.circle") { module.remove(host) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    } label: {
                        Text(verbatim: host.name)
                        Text(verbatim: host.address)
                    }
                    .lineLimit(1)
                }
                TextField(L10n.tr("이름"), text: $name, prompt: Text(L10n.tr("비우면 호스트 이름")))
                TextField(L10n.tr("주소"), text: $address, prompt: Text(verbatim: "user@host:22"))
                    .onSubmit(add)
                Button(L10n.tr("추가")) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    add()
                }
                if let text = module.message ?? module.loadProblem { Text(verbatim: text).foregroundStyle(.red) }
            } header: {
                Text("SSH")
            } footer: {
                note(L10n.tr("~/.ssh/config에 적어 둔 별칭만 넣어도 됩니다. 비밀번호와 키는 저장하지 않으며, 인증은 터미널에서 합니다."))
            }
            Section {
                Toggle(L10n.tr("macOS 알림으로도 보내기", en: "Also send macOS notifications"), isOn: Binding { module.sendsNotifications } set: { module.setSendsNotifications($0) })
                if module.isNotificationDenied {
                    LabeledContent {
                        Button(L10n.tr("시스템 설정 열기", en: "Open System Settings")) { NSWorkspace.shared.open(SystemNotifications.settingsURL) }
                    } label: {
                        Text(L10n.tr("이 앱의 알림이 꺼져 있습니다", en: "Notifications are off for this app")).foregroundStyle(.red)
                    }
                }
                LabeledContent {
                    Button(L10n.tr("경로 복사", en: "Copy Path")) { module.copyScriptPath() }
                } label: {
                    Text(verbatim: "mynotch-notify")
                    Text(L10n.tr("앱에 들어 있는 명령줄 도구", en: "Command-line tool inside the app"))
                }
            } header: {
                Text(L10n.tr("작업 완료 알림", en: "Finished Jobs"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    note(L10n.tr("터미널 명령이 끝나면 결과와 걸린 시간을 알립니다. mynotch-notify 자리에 복사한 경로를 적으세요.", en: "Tells you how a terminal command ended and how long it took. Use the copied path in place of mynotch-notify."))
                    note("mynotch-notify run make test").monospaced()
                    note(L10n.tr("Claude Code에서는 Stop 훅의 command에 적습니다.", en: "In Claude Code, set this as the command of a Stop hook."))
                    note("mynotch-notify \"Claude Code\" success").monospaced()
                    note(L10n.tr("받은 글은 보여 주기만 하고 실행하지 않습니다.", en: "Received text is only shown, never run."))
                }
                .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
    }

    private func add() {
        if module.addHost(address, name: name) { (name, address) = ("", "") }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.secondary)
    }
}
