import SwiftUI
import UniformTypeIdentifiers

struct NotesView: View {
    @Bindable var module: NotesModule

    var body: some View {
        VStack(spacing: 8) {
            if module.notes.isEmpty {
                ModuleMessage(symbol: "square.and.pencil", title: L10n.tr("메모가 없습니다"), detail: L10n.tr("떠오른 생각을 적어 두면 이 Mac에만 저장합니다")) {
                    Button(L10n.tr("새 메모"), action: module.create)
                    if !module.deleted.isEmpty { undoButton }
                }
                .card()
            } else {
                HStack(spacing: 10) {
                    sidebar.frame(width: 208).card()
                    editor.frame(maxWidth: .infinity, maxHeight: .infinity).card()
                }
            }
            if let problem = module.problem { warning(problem) }
        }
        .onDisappear { module.close() }
    }

    // MARK: 목록

    private var sidebar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                QueryField(prompt: L10n.tr("메모 검색"), text: $module.query)
                Button(action: module.create) { Image(systemName: "plus") }
                    .buttonStyle(IconButtonStyle(prominent: true))
                    .help(L10n.tr("새 메모"))
                    .accessibilityLabel(L10n.tr("새 메모"))
            }
            .padding([.horizontal, .top], 8)
            if module.visibleNotes.isEmpty {
                ModuleMessage(title: L10n.tr("검색 결과가 없습니다"), detail: L10n.tr("다른 단어로 찾아보세요"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(module.visibleNotes) { row($0) }
                    }
                    .padding([.horizontal, .bottom], 6)
                }
            }
            if !module.deleted.isEmpty {
                HStack {
                    Text(verbatim: L10n.tr("%lld개 삭제함", module.deleted.count)).font(.notchLabel).foregroundStyle(Theme.secondary)
                    Spacer(minLength: 4)
                    undoButton
                }
                .padding([.horizontal, .bottom], 8)
            }
        }
        .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    private var undoButton: some View {
        Button(L10n.tr("삭제 취소"), action: module.undoDelete).buttonStyle(PillButtonStyle())
    }

    private func row(_ note: Note) -> some View {
        let isSelected = note.id == module.selection
        return Button { module.select(note.id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(verbatim: note.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(note.isEmpty ? Theme.secondary : .white)
                    Spacer(minLength: 0)
                    if note.pinned {
                        Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.tint)
                            .accessibilityLabel(L10n.tr("고정됨"))
                    }
                }
                Text(verbatim: [note.editedAt.noteDate, note.preview].filter { !$0.isEmpty }.joined(separator: "  "))
                    .font(.notchLabel)
                    .foregroundStyle(Theme.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .frame(height: 42)
            .background(isSelected ? Theme.selected : .clear, in: .rect(cornerRadius: 11, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: 편집

    @ViewBuilder
    private var editor: some View {
        if let note = module.selectedNote {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(verbatim: note.isEmpty ? L10n.tr("새 메모") : L10n.tr("%@에 고침", note.editedAt.noteDate)).font(.notchLabel).foregroundStyle(Theme.secondary).lineLimit(1)
                    Spacer(minLength: 8)
                    icon(note.pinned ? L10n.tr("고정 해제") : L10n.tr("고정"), note.pinned ? "pin.fill" : "pin") { module.togglePin(note.id) }
                    icon(L10n.tr("텍스트 파일로 내보내기"), "square.and.arrow.up") { export(note) }.disabled(note.isEmpty)
                    icon(L10n.tr("메모 삭제"), "trash") { module.delete(note.id) }
                }
                .padding(.leading, 14)
                .padding([.trailing, .top], 8)
                NoteEditor(text: note.text, label: L10n.tr("메모 내용"), prompt: L10n.tr("메모를 입력하세요")) { module.edit(note.id, text: $0) }
                    // 메모마다 새 편집기를 써서 ⌘Z가 다른 메모의 내용을 되살리지 않게 한다.
                    .id(note.id)
                    .padding(.bottom, 8)
            }
        } else {
            ModuleMessage(symbol: "sidebar.left", title: L10n.tr("메모를 선택하세요"))
        }
    }

    private func icon(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(IconButtonStyle(size: 26))
            .help(label)
            .accessibilityLabel(label)
    }

    private func export(_ note: Note) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(note.title.prefix(40).replacing(/[\/:]/, with: "-")).txt"
        NSApp.activate()
        panel.begin { [module] response in
            guard response == .OK, let url = panel.url else { return }
            Task { await module.exportFromNotch(note, to: url) }
        }
    }

    private func warning(_ problem: NotesModule.Problem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.tint).accessibilityHidden(true)
            Text(verbatim: problem.text)
            Spacer(minLength: 0)
            Button(problem == .corrupt ? L10n.tr("확인") : L10n.tr("다시 시도"), action: module.dismissProblem).buttonStyle(PillButtonStyle())
        }
        .font(.system(size: 11.5, weight: .medium))
        .lineLimit(1)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: 34)
        .background(.tint.opacity(0.14), in: .capsule)
    }
}

/// 돋보기와 지우기 버튼이 있는 검색 칸. 메모와 클립보드가 함께 쓴다.
struct QueryField: View {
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

private extension Date {
    /// 오늘이면 시각, 아니면 날짜.
    var noteDate: String {
        let style: Date.FormatStyle = Calendar.current.isDateInToday(self)
            ? .dateTime.hour().minute()
            : Calendar.current.isDate(self, equalTo: .now, toGranularity: .year) ? .dateTime.month().day() : .dateTime.year().month().day()
        return formatted(style.locale(L10n.locale))
    }
}

/// `TextEditor`는 조합 중인 한글을 바인딩에 알리지 않고, 그때 화면이 갱신되면 조합을 끊어 글자를 잃는다.
/// 그래서 NSTextView를 직접 쓴다. 글은 처음 한 번만 넣고, 이후에는 편집기에서 `onEdit`으로만 보낸다.
/// 다른 글을 열 때는 `id`를 바꿔 새로 만든다. 메모와 클립보드가 함께 쓴다.
struct NoteEditor: View {
    let text: String
    let label: String
    let prompt: String
    let onEdit: (String) -> Void

    var body: some View {
        NoteTextView(text: text, label: label, onEdit: onEdit)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(verbatim: prompt)
                        .font(Font(NoteTextView.font))
                        .foregroundStyle(Theme.tertiary)
                        .padding(.leading, NoteTextView.inset.width)
                        .padding(.top, NoteTextView.inset.height)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

private struct NoteTextView: NSViewRepresentable {
    let text: String
    let label: String
    let onEdit: (String) -> Void

    static let font = NSFont.systemFont(ofSize: 14)
    static let inset = CGSize(width: 14, height: 6)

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

    func makeCoordinator() -> Coordinator { Coordinator(onEdit: onEdit) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.isRichText = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.font = Self.font
        let spacing = NSMutableParagraphStyle()
        spacing.lineSpacing = 4
        editor.defaultParagraphStyle = spacing
        editor.typingAttributes[.paragraphStyle] = spacing
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = Self.inset
        editor.textColor = .white
        editor.insertionPointColor = .white
        editor.setAccessibilityLabel(label)
        editor.string = text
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
            Button(L10n.tr("텍스트로 내보내기…"), action: export).disabled(module.notes.allSatisfy(\.isEmpty))
            if let result { Text(verbatim: result).font(.caption).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = L10n.tr("MyNotch 메모.txt")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await module.export(to: url)
                    result = L10n.tr("내보냈습니다")
                } catch {
                    result = L10n.tr("내보내지 못했습니다: %@", error.localizedDescription)
                }
            }
        }
    }
}
