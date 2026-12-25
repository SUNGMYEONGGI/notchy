import SwiftUI

struct DeveloperView: View {
    @Bindable var module: DeveloperModule

    var body: some View {
        VStack(spacing: 10) {
            header
            if let text = module.message ?? module.loadProblem {
                PlanNotice(text) {
                    Button("안내 닫기", systemImage: "xmark") { module.dismissMessage() }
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
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Segments(label: "개발 도구", options: DeveloperModule.Part.allCases.map { ($0, $0.title) }, selection: $module.part)
            Spacer(minLength: 8)
            if let summary {
                Text(verbatim: summary).font(.notchLabel).foregroundStyle(Theme.secondary).lineLimit(1).padding(.trailing, 4)
            }
            if module.part == .repositories, !module.saved.repositories.isEmpty {
                Button("저장소 추가", systemImage: "plus") { module.addFolders(to: \.repositories) }.help("저장소 추가")
            }
            if module.part != .terminal {
                let isLoading = module.loading.contains(module.part)
                Button("새로고침", systemImage: "arrow.clockwise") { module.refresh() }
                    .opacity(isLoading ? 0.35 : 1)
                    .help("새로고침")
                    .accessibilityValue(isLoading ? "읽는 중" : "")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(IconButtonStyle())
        .frame(height: 28)
    }

    private var summary: String? {
        switch module.part {
        case .ports:
            if case .success(let ports) = module.ports, !ports.isEmpty { return "\(ports.count)개 열림" }
        case .docker:
            if case .success(.containers(let context, let items)) = module.docker {
                return "\(context) · 실행 중 \(items.count(where: \.isRunning))개"
            }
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
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel("읽는 중")
    }
}

// MARK: 저장소

private struct RepositoriesView: View {
    let module: DeveloperModule

    var body: some View {
        if module.saved.repositories.isEmpty {
            ModuleMessage(
                symbol: "arrow.triangle.branch", title: "Git 저장소를 등록하세요",
                detail: "브랜치, 바뀐 파일, 최근 커밋을 읽기만 합니다"
            ) {
                Button("저장소 추가…") { module.addFolders(to: \.repositories) }
            }
        } else if module.isGitMissing {
            ModuleMessage(
                symbol: "wrench.and.screwdriver", title: "Git을 쓸 수 없습니다",
                detail: "터미널에서 xcode-select --install로 명령어 도구를 설치한 뒤 새로고침하세요")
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
                Circle().fill(.tint).frame(width: 7, height: 7).accessibilityLabel("바뀐 파일 있음")
            case .failure:
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.orange).accessibilityLabel("읽지 못함")
            default: EmptyView()
            }
        } actions: {
            Button("\(name) 목록에서 제거", systemImage: "minus") { module.remove(path, from: \.repositories) }
                .help("목록에서 제거 (폴더는 그대로 있습니다)")
        }
        .help(path)
    }

    private func caption(_ path: String) -> String {
        switch module.repositories[path] {
        case .success(let status): status.branch ?? "브랜치 없음"
        case .failure: "읽지 못함"
        case nil: "읽는 중"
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
                Text(verbatim: status.branch ?? "브랜치 없음").font(.notchTitle).truncationMode(.middle).help(status.branch ?? "")
                remote
                Spacer(minLength: 0)
                if let terminal {
                    Button(action: openTerminal) { Image(systemName: "terminal") }
                        .buttonStyle(IconButtonStyle(size: 26))
                        .accessibilityLabel("\(terminal)에서 열기")
                        .help("\(terminal)에서 열기")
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
                    Text("원격과 같음")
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
            .help("\(status.upstream ?? "원격")과 비교 (마지막으로 받아 온 때 기준)")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ahead == 0 && behind == 0 ? "원격과 같음" : "올릴 커밋 \(ahead)개, 받을 커밋 \(behind)개")
        }
    }

    @ViewBuilder
    private var counts: some View {
        if status.isClean {
            Label("바뀐 파일 없음", systemImage: "checkmark.circle.fill").font(.notchBody).foregroundStyle(Theme.secondary)
        } else {
            HStack(spacing: 18) {
                if status.conflicts > 0 { count(status.conflicts, "충돌", .orange) }
                count(status.staged, "스테이지", .white)
                count(status.changed, "수정", .white)
                count(status.untracked, "새 파일", .white)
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
            Text("아직 커밋이 없습니다").font(.notchBody).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(status.commits, id: \.hash) { commit in
                        HStack(spacing: 8) {
                            Text(verbatim: commit.hash).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.secondary)
                            Text(verbatim: commit.subject).font(.notchBody).frame(maxWidth: .infinity, alignment: .leading).help(commit.subject)
                            Text(commit.date, format: .relative(presentation: .numeric).locale(Locale(identifier: "ko_KR")))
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
            ModuleMessage(symbol: "exclamationmark.triangle.fill", title: "포트를 읽지 못했습니다", detail: problem.localizedDescription)
        case .success(let ports) where ports.isEmpty:
            ModuleMessage(symbol: "network", title: "열린 포트가 없습니다", detail: "내 프로세스가 기다리는 TCP 포트를 보여 줍니다")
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
                    RowText(title: port.name, detail: "PID \(port.pid) · \(port.addresses.joined(separator: ", "))")
                }
                .accessibilityElement(children: .combine)
            } detail: {
                // 색만으로 구분하지 않도록 글도 함께 적는다.
                Label(port.isExposed ? "네트워크에 열림" : "이 Mac만", systemImage: port.isExposed ? "network" : "lock.fill")
                    .font(.notchLabel)
                    .foregroundStyle(port.isExposed ? AnyShapeStyle(.orange) : AnyShapeStyle(Theme.secondary))
                    .fixedSize()
            } actions: {
                Button("\(port.port) 포트 브라우저로 열기", systemImage: "safari") { module.openInBrowser(port) }
                    .help(Text(verbatim: "http://localhost:\(port.port) 열기"))
                if port.canTerminate {
                    Button("\(port.name) 종료…", systemImage: "xmark") { module.askToTerminate(port) }.help("프로세스 종료…")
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
                title: request.isForced ? "\(request.port.name)이(가) 아직 실행 중입니다" : "\(request.port.name)을(를) 종료할까요?",
                detail: request.isForced ? "강제로 끝내면 저장하지 않은 내용을 잃습니다" : "PID \(request.port.pid) · 저장하지 않은 내용을 잃을 수 있습니다")
            Spacer(minLength: 8)
            Button(request.isForced ? "강제 종료" : "종료") { module.confirmTermination() }.buttonStyle(PillButtonStyle(prominent: true))
            // 종료 아이콘이 있던 자리라, 두 번 눌러도 바로 종료되지 않도록 취소를 끝에 둔다.
            Button("취소") { module.cancelTermination() }.buttonStyle(PillButtonStyle())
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
            ModuleMessage(symbol: "terminal", title: "터미널 앱을 찾지 못했습니다", detail: "터미널이나 iTerm을 설치하면 쓸 수 있습니다")
        } else {
            HStack(spacing: 10) {
                folders
                hosts
            }
        }
    }

    private var folders: some View {
        TitledCard(title: "폴더", symbol: "folder") {
            Button("폴더 추가", systemImage: "plus") { module.addFolders(to: \.folders) }
                .labelStyle(.iconOnly)
                .buttonStyle(IconButtonStyle(size: 22))
                .help("폴더 추가")
        } content: {
            if module.saved.folders.isEmpty {
                ModuleMessage(title: "등록한 폴더가 없습니다", detail: "추가하면 \(module.terminal?.name ?? "터미널")에서 바로 엽니다")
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
                    TextField("SSH 주소", text: $address, prompt: Text(verbatim: "user@host:22 또는 별칭").foregroundStyle(Theme.tertiary))
                        .notchField()
                        .onSubmit(add)
                    Button("SSH 추가", systemImage: "plus") {
                        // 버튼을 눌러도 조합 중인 글자가 입력 칸에 남아 있을 수 있다.
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        add()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(IconButtonStyle())
                    .help("SSH 추가")
                }
                if module.saved.hosts.isEmpty {
                    ModuleMessage(title: "등록한 서버가 없습니다", detail: "비밀번호는 저장하지 않습니다")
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
            .accessibilityHint("\(module.terminal?.name ?? "터미널")에서 엽니다")
        } detail: {
            EmptyView()
        } actions: {
            Button("\(title) 목록에서 제거", systemImage: "minus", action: remove).help("목록에서 제거")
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
            ModuleMessage(symbol: "exclamationmark.triangle.fill", title: "Docker 상태를 읽지 못했습니다", detail: problem.localizedDescription)
                .lineLimit(3)
        case .success(.notInstalled):
            ModuleMessage(symbol: "shippingbox", title: "Docker가 설치되지 않았습니다", detail: "설치하면 컨테이너 상태를 볼 수 있습니다")
        case .success(.notRunning(let context)):
            ModuleMessage(symbol: "shippingbox", title: "Docker가 실행 중이 아닙니다", detail: "직접 켠 뒤 새로고침하세요 (컨텍스트 \(context))")
        case .success(.remote(let context, let host)):
            ModuleMessage(
                symbol: "network", title: "원격 Docker라 조회하지 않았습니다",
                detail: "컨텍스트 \(context) · \(host)\n네트워크를 쓰지 않도록 이 Mac의 Docker만 봅니다")
        case .success(.containers(_, let items)) where items.isEmpty:
            ModuleMessage(symbol: "shippingbox", title: "컨테이너가 없습니다")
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
        ["running": "실행 중", "exited": "종료됨", "paused": "일시 정지", "restarting": "재시작 중",
         "created": "생성됨", "removing": "제거 중", "dead": "오류"][state] ?? state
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
                    Text("터미널 앱을 찾지 못했습니다").foregroundStyle(.secondary)
                } else {
                    Picker("터미널 앱", selection: Binding(get: { module.terminal }, set: { module.preferredTerminal = $0 })) {
                        ForEach(module.terminals) { Text(verbatim: $0.name).tag(Optional($0)) }
                    }
                }
            } footer: {
                note("폴더와 SSH 주소를 이 앱에서 엽니다.")
            }
            Section {
                ForEach(module.saved.hosts) { host in
                    LabeledContent {
                        Button("\(host.name) 제거", systemImage: "minus.circle") { module.remove(host) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    } label: {
                        Text(verbatim: host.name)
                        Text(verbatim: host.address)
                    }
                    .lineLimit(1)
                }
                TextField("이름", text: $name, prompt: Text("비우면 호스트 이름"))
                TextField("주소", text: $address, prompt: Text(verbatim: "user@host:22"))
                    .onSubmit(add)
                Button("추가") {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    add()
                }
                if let text = module.message ?? module.loadProblem { Text(verbatim: text).foregroundStyle(.red) }
            } header: {
                Text("SSH")
            } footer: {
                note("~/.ssh/config에 적어 둔 별칭만 넣어도 됩니다. 비밀번호와 키는 저장하지 않으며, 인증은 터미널에서 합니다.")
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
