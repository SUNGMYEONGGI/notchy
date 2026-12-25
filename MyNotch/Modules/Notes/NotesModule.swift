import SwiftUI

struct Note: Codable, Identifiable, Equatable {
    var id = UUID()
    var text = ""
    var editedAt: Date
    var pinned = false

    var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }
    var title: String { lines.first ?? "새 메모" }
    /// 제목 다음 줄. 없으면 빈 문자열.
    var preview: String { lines.dropFirst().first ?? "" }

    /// 비어 있지 않은 줄. 목록에는 앞부분만 보이므로 긴 메모를 끝까지 나누지 않는다.
    private var lines: [String] {
        text.drop(while: \.isWhitespace).prefix(400).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

extension Note {
    /// 고정 기능이 없던 때 저장한 메모도 읽는다.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: values.decode(UUID.self, forKey: .id), text: values.decode(String.self, forKey: .text),
            editedAt: values.decode(Date.self, forKey: .editedAt),
            pinned: values.decodeIfPresent(Bool.self, forKey: .pinned) ?? false)
    }
}

@Observable
final class NotesModule: NotchModule {
    enum Problem {
        /// 파일은 있지만 읽을 수 없다. 덮어쓰지 않도록 읽힐 때까지 저장하지 않는다.
        case unreadable
        /// 깨진 파일을 옆에 보관하고 빈 목록으로 시작했다.
        case corrupt
        case saveFailed

        var text: String {
            switch self {
            case .unreadable: "메모 파일을 읽지 못했습니다. 지금 쓴 글은 저장되지 않습니다"
            case .corrupt: "메모 파일이 손상되어 따로 보관하고 새로 시작했습니다"
            case .saveFailed: "저장하지 못했습니다. 앱을 끄면 바뀐 내용이 사라집니다"
            }
        }
    }

    let id = "notes"
    let title = "메모"
    let symbol = "note.text"

    /// 화면에 보이는 순서. 입력 중에는 바꾸지 않고 `arrange()`에서만 다시 정렬한다.
    private(set) var notes: [Note] = []
    private(set) var selection: Note.ID?
    /// 실행 취소할 수 있는 메모.
    private(set) var deleted: [Note] = []
    private(set) var problem: Problem?
    var query = "" {
        didSet { if query != oldValue { arrange() } }
    }
    /// 검색 중이 아니면 `nil`. 검색된 메모를 고쳐 쓰는 동안 목록에서 사라지지 않게 따로 둔다.
    private var matches: Set<Note.ID>?

    @ObservationIgnored private let store: JSONStore<[Note]>
    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let saveDelay: Duration
    @ObservationIgnored private let undoTime: Duration
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var isDirty = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var undoTask: Task<Void, Never>?

    init(
        notices: NoticeCenter, directory: URL = .myNotchData, now: @escaping () -> Date = Date.init,
        saveDelay: Duration = .seconds(1), undoTime: Duration = .seconds(6)
    ) {
        self.notices = notices
        self.now = now
        self.saveDelay = saveDelay
        self.undoTime = undoTime
        store = JSONStore("notes", directory: directory)
    }

    var visibleNotes: [Note] { matches.map { ids in notes.filter { ids.contains($0.id) } } ?? notes }
    var expandedView: AnyView { AnyView(NotesView(module: self)) }
    var settingsView: AnyView? { AnyView(NotesSettingsView(module: self)) }

    func start() { _ = loadIfNeeded() }

    func stop() {
        close()
        undoTask?.cancel()
        deleted = []
    }

    /// 화면이 닫힐 때 호출된다. 빈 메모를 정리하고 바로 저장한다.
    func close() {
        if selectedNote?.isEmpty == true { selection = nil }
        arrange()
        flush()
    }

    /// 큰 편집 칸을 비워 두지 않고 맨 위 메모를 보여 준다.
    func didOpen() {
        if selection == nil, let first = notes.first { select(first.id) }
    }

    // MARK: 편집

    var selectedNote: Note? { notes.first { $0.id == selection } }

    func select(_ id: Note.ID) {
        guard selection != id else { return }
        selection = id
        arrange()
    }

    func create() {
        query = ""
        if selectedNote?.isEmpty == true { return }
        let note = Note(editedAt: now())
        notes.append(note)
        select(note.id)
    }

    func edit(_ id: Note.ID, text: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].text != text else { return }
        notes[index].text = text
        notes[index].editedAt = now()
        scheduleSave()
    }

    func togglePin(_ id: Note.ID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].pinned.toggle()
        arrange()
        isDirty = true
        flush()
    }

    func delete(_ id: Note.ID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let note = notes.remove(at: index)
        if selection == id { selection = nil }
        isDirty = true
        flush()

        guard !note.isEmpty else { return }
        deleted.append(note)
        undoTask?.cancel()
        undoTask = Task { [weak self, undoTime] in
            try? await Task.sleep(for: undoTime)
            if !Task.isCancelled { self?.deleted = [] }
        }
    }

    func undoDelete() {
        guard let last = deleted.last else { return }
        undoTask?.cancel()
        notes += deleted
        deleted = []
        query = ""
        selection = last.id
        arrange()
        isDirty = true
        flush()
    }

    /// 고르지 않은 빈 메모를 버리고, 고정한 것부터 최근에 고친 순서로 정렬하고, 검색을 다시 한다.
    private func arrange() {
        notes.removeAll { $0.isEmpty && $0.id != selection }
        notes.sort { $0.pinned == $1.pinned ? $0.editedAt > $1.editedAt : $0.pinned }
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = words.isEmpty ? nil : Set(notes.filter { $0.text.localizedStandardContains(words) }.map(\.id))
    }

    // MARK: 저장

    /// 첫 변경 뒤 `saveDelay`에 한 번 저장한다. 쉬지 않고 입력해도 그보다 오래 밀리지 않는다.
    private func scheduleSave() {
        isDirty = true
        guard saveTask == nil else { return }
        saveTask = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            if !Task.isCancelled { self?.flush() }
        }
    }

    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard loadIfNeeded(), isDirty else { return }
        do {
            try store.save(notes.filter { !$0.isEmpty })
            isDirty = false
            if problem == .saveFailed { problem = nil }
        } catch {
            report(.saveFailed)
        }
    }

    func dismissProblem() {
        if problem == .corrupt { problem = nil } else { flush() }
    }

    private func loadIfNeeded() -> Bool {
        guard !isLoaded else { return true }
        let exists = { [store] in FileManager.default.fileExists(atPath: store.url.path) }
        let existed = exists()
        if let stored = store.load() {
            notes += stored
            problem = nil
        } else if exists() {
            report(.unreadable)
            return false
        } else {
            // 읽지 못하던 파일을 사용자가 치웠으면 다시 저장할 수 있다.
            problem = nil
            if existed { report(.corrupt) }
        }
        isLoaded = true
        arrange()
        return true
    }

    /// 화면이 닫히면서 실패할 수도 있어 노치에도 알린다. 같은 문제를 반복해서 알리지는 않는다.
    private func report(_ new: Problem) {
        guard problem != new else { return }
        problem = new
        notices.post(Notice(
            id: id, symbol: "exclamationmark.triangle.fill",
            text: new == .saveFailed ? "메모 저장 실패" : "메모 읽기 실패", priority: .alert))
    }

    // MARK: 내보내기

    var exportText: String {
        notes.filter { !$0.isEmpty }
            .map { "[\($0.editedAt.formatted(date: .numeric, time: .shortened))]\n\($0.text)" }
            .joined(separator: "\n\n---\n\n") + "\n"
    }

    /// `note`를 생략하면 전체를 내보낸다. 고른 위치가 느린 디스크일 수 있어 메인 스레드 밖에서 쓴다.
    func export(_ note: Note? = nil, to url: URL) async throws {
        let text = note?.text ?? exportText
        try await Task.detached { try text.write(to: url, atomically: true, encoding: .utf8) }.value
    }

    /// 저장 창이 열리면 노치가 닫힐 수 있어 결과는 알림으로 보여 준다.
    func exportFromNotch(_ note: Note, to url: URL) async {
        do {
            try await export(note, to: url)
            notices.post(Notice(id: id, symbol: "checkmark.circle.fill", text: "메모 내보냄"))
        } catch {
            notices.post(Notice(id: id, symbol: "exclamationmark.triangle.fill", text: "메모 내보내기 실패", priority: .alert))
        }
    }
}
