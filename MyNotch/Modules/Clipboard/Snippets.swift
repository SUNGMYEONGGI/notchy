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
    /// 편집 중인 내용. 노치가 닫혀도 잃지 않도록 화면이 아니라 여기에 둔다.
    var draft: Snippet?

    @ObservationIgnored private let store: JSONStore<[Snippet]>
    @ObservationIgnored private let fail: (String) -> Void

    init(directory: URL, fail: @escaping (String) -> Void) {
        store = JSONStore("clipboard-snippets", directory: directory)
        self.fail = fail
    }

    var groups: [(name: String, snippets: [Snippet])] {
        Dictionary(grouping: snippets, by: \.group).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    func load() {
        let hadFile = FileManager.default.fileExists(atPath: store.url.path)
        let saved = store.load()
        if hadFile, saved == nil { fail("스니펫 파일을 읽지 못해 따로 보관했습니다") }
        snippets = saved ?? []
    }

    /// 같은 id가 있으면 바꾸고 없으면 추가한다. 저장하지 못하면 편집 내용을 그대로 둔다.
    func saveDraft() {
        guard var snippet = draft, snippet.text.contains(where: { !$0.isWhitespace }) else { return }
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
            fail("스니펫을 저장하지 못했습니다. 디스크 공간을 확인해 주세요")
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
                TextField("이름", text: $draft.name, prompt: prompt("이름 (비우면 내용 앞부분)")).notchField()
                TextField("그룹", text: $draft.group, prompt: prompt("그룹 (선택)")).notchField().frame(width: 130)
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
                    .help("있는 그룹에서 고르기")
                    .accessibilityLabel("그룹 선택")
                }
                Button("취소") { store.draft = nil }.buttonStyle(PillButtonStyle())
                Button("저장") { store.saveDraft() }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .disabled(!draft.text.contains { !$0.isWhitespace })
            }
            TextEditor(text: $draft.text)
                .font(.system(size: 13.5))
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(10)
                .overlay(alignment: .topLeading) {
                    if draft.text.isEmpty {
                        Text("자주 쓰는 문구를 입력하세요")
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.tertiary)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .card()
                .accessibilityLabel("스니펫 내용")
        }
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
                Text(verbatim: "'\(snippet.name)' 스니펫을 삭제할까요?").font(.notchBody).lineLimit(1)
                Spacer(minLength: 0)
                Button("취소") { confirmsDelete = false }.buttonStyle(PillButtonStyle())
                Button("삭제", role: .destructive) { module.snippets.delete(snippet) }.buttonStyle(PillButtonStyle(prominent: true))
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 38)
            .background(Theme.surface, in: .rect(cornerRadius: 11, style: .continuous))
        } else {
            ClipRow(
                symbol: "quote.opening", title: snippet.name, subtitle: snippet.text.oneLine, isCopied: module.copiedID == snippet.id,
                actions: [
                    ClipRowAction(label: "편집", symbol: "pencil") { module.snippets.draft = snippet },
                    ClipRowAction(label: "삭제", symbol: "trash") { confirmsDelete = true },
                ]
            ) {
                Task { await module.copy(snippet) }
            } thumbnail: {
                EmptyView()
            }
        }
    }
}
