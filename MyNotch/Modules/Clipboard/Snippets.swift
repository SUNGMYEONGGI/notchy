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
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                TextField("이름 (비우면 내용 앞부분)", text: $draft.name)
                TextField("그룹 (선택)", text: $draft.group).frame(width: 150)
                Menu("그룹 선택", systemImage: "folder") {
                    ForEach(store.groups.map(\.name).filter { !$0.isEmpty }, id: \.self) { group in
                        Button(group) { draft.group = group }
                    }
                }
                .labelStyle(.iconOnly)
                .fixedSize()
                .disabled(store.groups.allSatisfy(\.name.isEmpty))
            }
            .textFieldStyle(.roundedBorder)
            TextEditor(text: $draft.text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(.white.opacity(0.1), in: .rect(cornerRadius: 6))
                .accessibilityLabel("스니펫 내용")
            HStack {
                Spacer()
                Button("취소") { store.draft = nil }
                Button("저장") { store.saveDraft() }
                    .disabled(!draft.text.contains { !$0.isWhitespace })
            }
        }
        .controlSize(.small)
    }
}

struct SnippetRow: View {
    let snippet: Snippet
    let module: ClipboardModule
    @State private var confirmsDelete = false

    var body: some View {
        HStack(spacing: 4) {
            Button { Task { await module.copy(snippet) } } label: {
                HStack(spacing: 8) {
                    Image(systemName: module.copiedID == snippet.id ? "checkmark" : "star")
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    Text(verbatim: snippet.name).layoutPriority(1)
                    Text(verbatim: snippet.text.oneLine).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .frame(height: 24)
                .contentShape(.rect)
            }
            .accessibilityLabel(snippet.name)
            .accessibilityValue(module.copiedID == snippet.id ? "복사됨" : "")
            .accessibilityHint("누르면 복사합니다")

            if confirmsDelete {
                Group {
                    Button("취소") { confirmsDelete = false }
                    Button("삭제", role: .destructive) { module.snippets.delete(snippet) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                RowIcon("편집", "pencil") { module.snippets.draft = snippet }
                RowIcon("삭제", "xmark") { confirmsDelete = true }
            }
        }
        .buttonStyle(.plain)
    }
}
