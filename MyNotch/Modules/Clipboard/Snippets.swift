import SwiftUI

struct Snippet: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = ""
    /// 비어 있으면 그룹 없음.
    var group = ""
    var text = ""

    func matches(_ query: String) -> Bool {
        [name, group, text].contains { $0.localizedStandardContains(query) }
    }
}

/// 사용자가 직접 만든 스니펫. 클립보드 기록의 기간, 개수, 전체 삭제와 관계없이 남는다.
@Observable
final class SnippetStore {
    /// 그룹, 이름 순서. 그룹 없는 것이 먼저 온다.
    private(set) var snippets: [Snippet] = []
    /// 편집 중인 내용. 노치가 닫혀도 잃지 않도록 화면이 아니라 여기에 둔다. 저장하거나 취소하면 파일에서도 바로 지운다.
    var draft: Snippet? {
        didSet { if draft == nil, oldValue != nil { writeDraft() } }
    }

    @ObservationIgnored private let store: JSONStore<[Snippet]>
    @ObservationIgnored private let draftStore: JSONStore<Snippet?>
    /// 화면에 보여 줄 문제. `nil`이면 해결됐다.
    @ObservationIgnored private let report: (String?) -> Void

    init(directory: URL, report: @escaping (String?) -> Void) {
        store = JSONStore("clipboard-snippets", directory: directory)
        draftStore = JSONStore("clipboard-snippet-draft", directory: directory)
        self.report = report
    }

    var groups: [(name: String, snippets: [Snippet])] {
        Dictionary(grouping: snippets, by: \.group).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    func load() {
        if draft == nil { draft = draftStore.load() ?? nil }
        if draftStore.problem != nil { report(L10n.tr("쓰던 스니펫을 불러오지 못했습니다")) }
        let wasUnreadable = store.problem == .unreadable
        snippets = store.load() ?? []
        switch store.problem {
        case .unreadable: report(L10n.tr("스니펫 파일을 열 수 없습니다. 파일을 보호하려고 저장을 멈췄습니다"))
        case .corrupt: report(L10n.tr("스니펫 파일을 읽지 못해 따로 보관했습니다"))
        case nil: if wasUnreadable { report(nil) }
        }
    }

    /// 열 수 없던 파일을 다시 읽는다.
    func retryLoading() {
        if store.problem == .unreadable { load() }
    }

    /// 노치가 닫히거나 앱이 끝날 때 부른다.
    func keepDraft() {
        if draft != nil { writeDraft() }
    }

    private func writeDraft() {
        do {
            try draftStore.save(draft)
        } catch {
            report(draft == nil ? L10n.tr("쓰던 스니펫을 파일에서 지우지 못했습니다") : L10n.tr("쓰던 스니펫을 저장하지 못했습니다. 앱을 끄면 사라집니다"))
        }
    }

    /// 같은 id가 있으면 바꾸고 없으면 추가한다. 저장하지 못하면 편집 내용을 그대로 둔다.
    func saveDraft() {
        guard var snippet = draft, snippet.text.contains(where: { !$0.isWhitespace }) else { return }
        retryLoading()
        snippet.group = snippet.group.trimmingCharacters(in: .whitespacesAndNewlines)
        snippet.name = snippet.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if snippet.name.isEmpty { snippet.name = String(snippet.text.oneLine.prefix(30)) }
        let changed = snippets.filter { $0.id != snippet.id } + [snippet]
        if commit(changed.sorted { ($0.group, $0.name) < ($1.group, $1.name) }) { draft = nil }
    }

    func delete(_ snippet: Snippet) {
        _ = commit(snippets.filter { $0.id != snippet.id })
    }

    private func commit(_ changed: [Snippet]) -> Bool {
        do {
            try store.save(changed)
            snippets = changed
            return true
        } catch {
            report(store.problem == .unreadable
                ? L10n.tr("스니펫 파일을 열 수 없어 저장하지 못했습니다") : L10n.tr("스니펫을 저장하지 못했습니다. 디스크 공간을 확인해 주세요"))
            return false
        }
    }
}

struct SnippetEditor: View {
    let store: SnippetStore
    @Binding var draft: Snippet

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField(L10n.tr("이름"), text: $draft.name, prompt: prompt(L10n.tr("이름 (비우면 내용 앞부분)"))).notchField()
                TextField(L10n.tr("그룹"), text: $draft.group, prompt: prompt(L10n.tr("그룹 (선택)"))).notchField().frame(width: 130)
                if store.groups.contains(where: { !$0.name.isEmpty }) {
                    Menu {
                        ForEach(store.groups.map(\.name).filter { !$0.isEmpty }, id: \.self) { group in
                            Button(group) { draft.group = group }
                        }
                    } label: {
                        Image(systemName: "folder")
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(IconButtonStyle())
                    .fixedSize()
                    .help(L10n.tr("있는 그룹에서 고르기"))
                    .accessibilityLabel(L10n.tr("그룹 선택"))
                }
                Button(L10n.tr("취소")) { store.draft = nil }.buttonStyle(PillButtonStyle())
                Button(L10n.tr("저장")) {
                    // 버튼을 눌러도 입력 칸의 포커스는 남는다. 조합 중인 한글을 먼저 확정한다.
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    store.saveDraft()
                }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .disabled(!draft.text.contains { !$0.isWhitespace })
            }
            NoteEditor(text: draft.text, label: L10n.tr("스니펫 내용"), prompt: L10n.tr("자주 쓰는 문구를 입력하세요")) { draft.text = $0 }
                .id(draft.id)
                .padding(.vertical, 4)
                .card()
        }
        .onDisappear { store.keepDraft() }
    }

    private func prompt(_ text: String) -> Text { Text(verbatim: text).foregroundStyle(Theme.secondary) }
}

struct SnippetRow: View {
    let snippet: Snippet
    let module: ClipboardModule
    @State private var confirmsDelete = false

    var body: some View {
        if confirmsDelete {
            HStack(spacing: 8) {
                Text(verbatim: L10n.tr("'%@' 스니펫을 삭제할까요?", snippet.name)).font(.notchBody).lineLimit(1)
                Spacer(minLength: 0)
                Button(L10n.tr("취소")) { confirmsDelete = false }.buttonStyle(PillButtonStyle())
                Button(L10n.tr("삭제"), role: .destructive) { module.snippets.delete(snippet) }.buttonStyle(PillButtonStyle(prominent: true))
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 38)
            .background(Theme.surface, in: .rect(cornerRadius: 11, style: .continuous))
        } else {
            ClipRow(
                symbol: "quote.opening", title: snippet.name, subtitle: snippet.text.oneLine, isCopied: module.copiedID == snippet.id,
                actions: [
                    ClipRowAction(label: L10n.tr("편집"), symbol: "pencil") { module.snippets.draft = snippet },
                    ClipRowAction(label: L10n.tr("삭제"), symbol: "trash") { confirmsDelete = true },
                ]
            ) {
                Task { await module.copy(snippet) }
            } thumbnail: {
                EmptyView()
            }
        }
    }
}
