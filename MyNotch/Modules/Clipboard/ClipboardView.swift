import SwiftUI

struct ClipboardView: View {
    @Bindable var module: ClipboardModule
    @State private var query = ""
    @State private var showsSnippets = false
    @State private var confirmsClear = false

    var body: some View {
        VStack(spacing: 6) {
            if let draft = module.snippets.draft {
                if let problem = module.problem { warning(problem) }
                SnippetEditor(store: module.snippets, draft: Binding { module.snippets.draft ?? draft } set: { module.snippets.draft = $0 })
            } else {
                if confirmsClear { clearConfirmation } else { toolbar }
                banner
                content
            }
        }
    }

    // MARK: 위쪽 막대

    private var toolbar: some View {
        HStack(spacing: 8) {
            Picker("보기", selection: $showsSnippets) {
                Text("기록").tag(false)
                Text("스니펫").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            TextField("검색", text: $query)
                .textFieldStyle(.roundedBorder)
            Button { module.isPaused.toggle() } label: {
                Label(module.isPaused ? "기록 다시 시작" : "기록 일시 중지", systemImage: module.isPaused ? "play.fill" : "pause.fill")
            }
            Group {
                if showsSnippets {
                    Button("새 스니펫", systemImage: "plus") { module.snippets.draft = Snippet() }
                } else {
                    Button("기록 지우기", systemImage: "trash") { confirmsClear = true }
                        .disabled(module.items.isEmpty)
                }
            }
            .labelStyle(.iconOnly)
        }
        .controlSize(.small)
    }

    private var clearConfirmation: some View {
        HStack(spacing: 8) {
            Text("기록을 지울까요? 되돌릴 수 없습니다").font(.subheadline).lineLimit(1)
            Spacer()
            Button("취소") { confirmsClear = false }
            if module.items.contains(where: \.pinned) {
                Button("고정 항목 남기기") { clear(keepingPinned: true) }
            }
            Button("모두 지우기", role: .destructive) { clear(keepingPinned: false) }
        }
        .controlSize(.small)
    }

    private func clear(keepingPinned: Bool) {
        module.clear(keepingPinned: keepingPinned)
        confirmsClear = false
    }

    @ViewBuilder
    private var banner: some View {
        if module.isPaused {
            line("기록이 일시 중지되었습니다. 지금 복사하는 내용은 저장하지 않습니다", symbol: "pause.circle.fill")
        } else if let title = module.access.problemTitle, !module.items.isEmpty {
            HStack {
                line(title, symbol: "lock.fill")
                accessButton.controlSize(.small)
            }
        }
        if let problem = module.problem {
            warning(problem)
        }
    }

    private func warning(_ text: String) -> some View {
        line(text, symbol: "exclamationmark.triangle.fill")
    }

    private func line(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(.orange)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var accessButton: some View {
        if module.access == .needsConsent {
            Button("기록 시작") { Task { await module.consent() } }
        } else {
            Button("시스템 설정 열기") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard")!)
            }
        }
    }

    // MARK: 목록

    @ViewBuilder
    private var content: some View {
        if !query.isEmpty {
            searchResults
        } else if showsSnippets {
            snippetList
        } else if module.items.isEmpty, let title = module.access.problemTitle {
            ModuleMessage(title: title, detail: module.access.problemDetail) { accessButton }
        } else if module.items.isEmpty {
            ModuleMessage(title: "아직 기록이 없습니다", detail: "텍스트를 복사하면 여기에 쌓입니다")
        } else {
            list {
                ForEach(module.items) { ClipboardRow(item: $0, module: module) }
            }
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        let snippets = module.snippets.snippets.filter { $0.matches(query) }
        let items = module.items.filter { $0.text.localizedStandardContains(query) }
        if snippets.isEmpty, items.isEmpty {
            ModuleMessage(title: "검색 결과가 없습니다")
        } else {
            list {
                if !snippets.isEmpty {
                    header("스니펫")
                    ForEach(snippets) { SnippetRow(snippet: $0, module: module) }
                }
                if !items.isEmpty {
                    header("기록")
                    ForEach(items) { ClipboardRow(item: $0, module: module) }
                }
            }
        }
    }

    @ViewBuilder
    private var snippetList: some View {
        if module.snippets.snippets.isEmpty {
            ModuleMessage(title: "스니펫이 없습니다", detail: "자주 쓰는 문구를 저장해 두면 한 번에 복사할 수 있습니다") {
                Button("새 스니펫") { module.snippets.draft = Snippet() }
            }
        } else {
            list {
                ForEach(module.snippets.groups, id: \.name) { group in
                    if !group.name.isEmpty { header(group.name) }
                    ForEach(group.snippets) { SnippetRow(snippet: $0, module: module) }
                }
            }
        }
    }

    private func list(@ViewBuilder _ rows: () -> some View) -> some View {
        ScrollView { LazyVStack(spacing: 2, content: rows) }
    }

    private func header(_ title: String) -> some View {
        Text(verbatim: title)
            .font(.caption.bold())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct ClipboardRow: View {
    let item: ClipboardItem
    let module: ClipboardModule

    var body: some View {
        HStack(spacing: 4) {
            Button { Task { await module.copy(item) } } label: {
                HStack(spacing: 8) {
                    Image(systemName: module.copiedID == item.id ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    if let image = item.image { ClipboardThumbnail(name: image, folder: module.images) }
                    Text(verbatim: item.text.oneLine)
                    Spacer(minLength: 8)
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).layoutPriority(1)
                }
                .lineLimit(1)
                .frame(height: item.image == nil ? 24 : 38)
                .contentShape(.rect)
            }
            .accessibilityLabel(item.text.oneLine)
            .accessibilityValue(module.copiedID == item.id ? "복사됨" : detail)
            .accessibilityHint("누르면 복사합니다")

            if item.image == nil {
                RowIcon("스니펫으로 저장", "star") { module.snippets.draft = Snippet(text: item.text) }
            }
            RowIcon(item.pinned ? "고정 해제" : "고정", item.pinned ? "pin.fill" : "pin") { module.togglePin(item) }
            RowIcon("삭제", "xmark") { module.delete(item) }
        }
        .buttonStyle(.plain)
    }

    private var detail: String {
        let time = item.date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(Locale(identifier: "ko_KR")))
        guard let app = item.sourceApp else { return time }
        return "\(AppName.of(app)) · \(time)"
    }
}

struct RowIcon: View {
    let label: String
    let symbol: String
    let action: () -> Void

    init(_ label: String, _ symbol: String, _ action: @escaping () -> Void) {
        self.label = label
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.caption).frame(width: 24, height: 24).contentShape(.rect)
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel(label)
        .help(label)
    }
}

extension String {
    /// 긴 텍스트를 그대로 그리면 느리므로 앞부분만 한 줄로 만든다.
    var oneLine: String {
        drop(while: \.isWhitespace).prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension ClipboardModule.Access {
    var problemTitle: String? {
        switch self {
        case .unknown, .allowed: nil
        case .needsConsent: "클립보드 기록이 아직 꺼져 있습니다"
        case .asksEveryTime: "클립보드 접근이 '묻기'로 되어 있어 기록하지 않습니다"
        case .denied: "클립보드 접근이 거부되어 있습니다"
        }
    }

    var problemDetail: String? {
        switch self {
        case .unknown, .allowed: nil
        case .needsConsent: "복사한 텍스트를 이 Mac에만 저장합니다.\n시작하면 macOS가 접근을 허용할지 한 번 물을 수 있습니다"
        case .asksEveryTime, .denied: "시스템 설정에서 MyNotch의 클립보드 접근을 항상 허용으로 바꿔 주세요"
        }
    }
}

enum AppName {
    private static var cache: [String: String] = [:]

    /// 설치된 앱의 이름. 찾지 못하면 Bundle ID.
    static func of(_ bundleID: String) -> String {
        if let name = cache[bundleID] { return name }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacing(/\.app$/, with: "") } ?? bundleID
        cache[bundleID] = name
        return name
    }
}
