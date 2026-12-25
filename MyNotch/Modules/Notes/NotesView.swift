import SwiftUI
import UniformTypeIdentifiers

struct NotesView: View {
    @Bindable var module: NotesModule

    var body: some View {
        VStack(spacing: 6) {
            if module.notes.isEmpty {
                ModuleMessage(title: "메모가 없습니다") {
                    Button("새 메모", action: module.create)
                }
            } else {
                HStack(spacing: 12) {
                    sidebar.frame(width: 180)
                    editor
                }
            }
            status
        }
        .controlSize(.small)
        // 입력란 테두리가 위쪽에서 잘리지 않게 한다.
        .padding(.top, 2)
        .onDisappear { module.close() }
    }

    private var sidebar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                TextField("검색", text: $module.query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("메모 검색")
                Button(action: module.create) { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("새 메모")
            }
            if module.visibleNotes.isEmpty {
                ModuleMessage(title: "검색 결과가 없습니다").font(.caption)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(module.visibleNotes) { row($0) }
                    }
                }
            }
        }
    }

    private func row(_ note: Note) -> some View {
        let isSelected = note.id == module.selection
        return Button { module.select(note.id) } label: {
            Text(verbatim: note.title)
                .lineLimit(1)
                .foregroundStyle(note.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.white.opacity(isSelected ? 0.18 : 0), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var editor: some View {
        if let note = module.selectedNote {
            NoteEditor(module: module, id: note.id)
                .padding(6)
                .padding(.trailing, 20)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 8))
                // 메모마다 새 편집기를 써서 ⌘Z가 다른 메모의 내용을 되살리지 않게 한다.
                .id(note.id)
                .overlay(alignment: .topTrailing) {
                    Button { module.delete(note.id) } label: {
                        Image(systemName: "trash").padding(6).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("메모 삭제")
                }
        } else {
            ModuleMessage(title: "메모를 선택하세요")
        }
    }

    @ViewBuilder
    private var status: some View {
        if let problem = module.problem {
            line(problem.text, action: problem == .corrupt ? "확인" : "다시 시도", module.dismissProblem)
        } else if !module.deleted.isEmpty {
            line("메모 \(module.deleted.count)개를 삭제했습니다", action: "실행 취소", module.undoDelete)
        }
    }

    private func line(_ text: String, action: String, _ perform: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Button(action, action: perform)
        }
    }
}

/// `TextEditor`는 조합 중인 한글을 바인딩에 알리지 않고, 그때 화면이 갱신되면 조합을 끊어 글자를 잃는다.
/// 그래서 NSTextView를 직접 쓴다. 글은 처음 한 번만 넣고, 이후에는 편집기에서 모듈로만 보낸다.
private struct NoteEditor: NSViewRepresentable {
    let module: NotesModule
    let id: Note.ID

    final class Coordinator: NSObject, NSTextStorageDelegate {
        let onEdit: (String) -> Void
        init(onEdit: @escaping (String) -> Void) { self.onEdit = onEdit }

        // textDidChange는 조합이 끝나야 오지만 여기에는 조합 중인 글자도 온다.
        func textStorage(
            _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
            range editedRange: NSRange, changeInLength delta: Int
        ) {
            if editedMask.contains(.editedCharacters) { onEdit(textStorage.string) }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator { [module, id] in module.edit(id, text: $0) }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.isRichText = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.font = .preferredFont(forTextStyle: .body)
        editor.textColor = .white
        editor.insertionPointColor = .white
        editor.setAccessibilityLabel("메모 내용")
        editor.string = module.notes.first { $0.id == id }?.text ?? ""
        editor.textStorage?.delegate = context.coordinator
        // 아직 창에 붙기 전이라 다음 차례에 포커스를 준다.
        DispatchQueue.main.async { editor.window?.makeFirstResponder(editor) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}

struct NotesSettingsView: View {
    let module: NotesModule
    @State private var result: String?

    var body: some View {
        Form {
            Button("텍스트로 내보내기…", action: export).disabled(module.notes.allSatisfy(\.isEmpty))
            if let result { Text(verbatim: result).font(.caption).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "MyNotch 메모.txt"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await module.export(to: url)
                    result = "내보냈습니다"
                } catch {
                    result = "내보내지 못했습니다: \(error.localizedDescription)"
                }
            }
        }
    }
}
