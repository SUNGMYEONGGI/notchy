import Foundation

/// 집중 시간, 완료한 할 일, 앱 사용 시간을 날짜별로 모은다. 타이머, 할 일, 사용 기록 모듈이 하나를 함께 쓴다.
/// 할 일 제목과 앱 이름은 저장하지 않는다. 앱은 Bundle ID와 하루 합계만 남긴다.
@Observable
final class ActivityLog {
    struct Record: Codable, Equatable {
        enum Kind: String, Codable { case focus, task }

        var kind: Kind
        var date: CalendarDay
        var seconds: TimeInterval = 0
        /// 할 일은 항목의 id를 그대로 써서 완료를 취소하면 찾아 지운다.
        var id = UUID()
    }

    struct Summary {
        var focus: TimeInterval = 0
        var tasks = 0
        var apps: [String: TimeInterval] = [:]

        var appTime: TimeInterval { apps.values.reduce(0, +) }
        var topApps: [(id: String, seconds: TimeInterval)] {
            apps.map { (id: $0.key, seconds: $0.value) }.sorted { ($1.seconds, $0.id) < ($0.seconds, $1.id) }
        }
    }

    private struct Saved: Codable {
        var records: [Record] = []
        var apps: [CalendarDay: [String: TimeInterval]] = [:]
    }

    /// 화면에 보여 줄 저장 문제.
    private(set) var problem: String?
    var retentionDays: Int {
        didSet {
            defaults.set(retentionDays, forKey: "usage.retentionDays")
            save()
        }
    }
    private var saved = Saved()

    @ObservationIgnored private let store: JSONStore<Saved>
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored let timeZone: () -> TimeZone
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var isDirty = false

    init(
        directory: URL = .myNotchData, defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init, timeZone: @escaping () -> TimeZone = { .current }
    ) {
        store = JSONStore("activity", directory: directory)
        self.defaults = defaults
        self.now = now
        self.timeZone = timeZone
        retentionDays = defaults.object(forKey: "usage.retentionDays") as? Int ?? 90
    }

    var today: CalendarDay { CalendarDay(now(), in: timeZone()) }

    // MARK: 기록

    /// `end`까지 쉬지 않고 이어진 집중 시간. 자정을 넘으면 날짜별로 나눈다.
    func addFocus(seconds: TimeInterval, endingAt end: Date) {
        // 시작하자마자 멈춘 것은 세지 않는다.
        guard seconds >= 1 else { return }
        saved.records += split(seconds, endingAt: end).map { Record(kind: .focus, date: $0.day, seconds: $0.seconds) }
        isDirty = true
        save()
    }

    /// 완료하면 남기고, 완료를 취소해 `date`가 `nil`이면 지운다.
    func setTask(_ id: UUID, completedAt date: Date?) {
        // 읽기 전에 지우면 파일에 있던 기록이 되살아난다.
        load()
        saved.records.removeAll { $0.kind == .task && $0.id == id }
        if let date { saved.records.append(Record(kind: .task, date: CalendarDay(date, in: timeZone()), id: id)) }
        isDirty = true
        save()
    }

    /// 앱을 바꿀 때마다 불리므로 메모리에만 더한다. 부르는 쪽이 `save()`를 부른다.
    func addUsage(_ app: String, seconds: TimeInterval, endingAt end: Date) {
        for part in split(seconds, endingAt: end) { saved.apps[part.day, default: [:]][app, default: 0] += part.seconds }
        isDirty = true
    }

    private func split(_ seconds: TimeInterval, endingAt end: Date) -> [(day: CalendarDay, seconds: TimeInterval)] {
        let zone = timeZone()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var parts: [(CalendarDay, TimeInterval)] = []
        var start = end - seconds
        while start < end, let midnight = calendar.dateInterval(of: .day, for: start)?.end {
            let stop = min(end, midnight)
            parts.append((CalendarDay(start, in: zone), stop.timeIntervalSince(start)))
            start = stop
        }
        return parts
    }

    // MARK: 읽기

    func summary(_ days: [CalendarDay]) -> Summary {
        let days = Set(days)
        var summary = Summary()
        for record in saved.records where days.contains(record.date) {
            switch record.kind {
            case .focus: summary.focus += record.seconds
            case .task: summary.tasks += 1
            }
        }
        for day in days { summary.apps.merge(saved.apps[day] ?? [:], uniquingKeysWith: +) }
        return summary
    }

    /// 기록이 있는 날. 오래된 날부터.
    var days: [CalendarDay] { Set(saved.records.map(\.date)).union(saved.apps.keys).sorted() }
    var hasApps: Bool { !saved.apps.isEmpty }

    // MARK: 삭제

    func delete(_ day: CalendarDay) {
        load()
        saved.records.removeAll { $0.date == day }
        saved.apps[day] = nil
        isDirty = true
        save()
    }

    /// 읽지 못해 따로 보관한 파일까지 모두 지운다.
    func eraseAll() {
        saved = Saved()
        isDirty = false
        var failed = false
        do { try FileManager.default.removeItem(at: store.url) } catch CocoaError.fileNoSuchFile {} catch { failed = true }
        if !removeBackups(before: .distantFuture) { failed = true }
        isLoaded = !failed
        problem = failed ? L10n.tr("사용 기록 파일을 지우지 못했습니다") : nil
    }

    /// 보존 기간이 지난 기록. 오늘을 포함해 `retentionDays`일을 남긴다.
    func isExpired(_ day: CalendarDay, keeping days: Int) -> Bool { day.days(until: today) >= days }

    private func prune() {
        let old = days.filter { isExpired($0, keeping: retentionDays) }
        if !old.isEmpty {
            saved.records.removeAll { old.contains($0.date) }
            for day in old { saved.apps[day] = nil }
            isDirty = true
        }
        let cutoff = now() - Double(retentionDays) * 86_400
        if !removeBackups(before: cutoff) { problem = L10n.tr("손상되어 보관한 이전 사용 기록을 지우지 못했습니다") }
    }

    /// 손상된 파일에도 기록이 남아 있다. 보관한 때는 파일 이름에 있다.
    private func removeBackups(before date: Date) -> Bool {
        let folder = store.url.deletingLastPathComponent(), prefix = "activity.corrupt-"
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var succeeded = true
        for file in files where file.lastPathComponent.hasPrefix(prefix) {
            let time = Double(file.lastPathComponent.dropFirst(prefix.count).prefix(while: \.isNumber)) ?? 0
            guard Date(timeIntervalSince1970: time) < date else { continue }
            do { try FileManager.default.removeItem(at: file) } catch { succeeded = false }
        }
        return succeeded
    }

    // MARK: 저장

    /// 처음 쓸 때 읽는다. 파일을 열 수 없으면 저장할 때마다 다시 시도하고, 그동안 쌓은 기록은 읽은 뒤에 합친다.
    private func load() {
        guard !isLoaded else { return }
        let stored = store.load()
        switch store.problem {
        case .unreadable:
            problem = L10n.tr("사용 기록 파일을 열 수 없어 저장을 멈췄습니다. 앱을 끄면 새 기록은 사라집니다")
            return
        case .corrupt: problem = L10n.tr("사용 기록 파일이 손상되어 따로 보관하고 새로 시작했습니다")
        case nil: problem = nil
        }
        isLoaded = true
        guard let stored else { return }
        let known = Set(saved.records.map(\.id))
        saved.records = stored.records.filter { !known.contains($0.id) } + saved.records
        saved.apps.merge(stored.apps) { $0.merging($1, uniquingKeysWith: +) }
    }

    /// 읽지 않았으면 읽고, 기간이 지난 기록을 지운 뒤, 바뀐 것이 있으면 저장한다.
    func save() {
        load()
        guard isLoaded else { return }
        prune()
        guard isDirty else { return }
        do {
            try store.save(saved)
            isDirty = false
            if problem == Self.saveFailed { problem = nil }
        } catch {
            problem = Self.saveFailed
        }
    }

    func dismissProblem() { problem = nil }

    private static var saveFailed: String { L10n.tr("사용 기록을 저장하지 못했습니다. 디스크 공간을 확인해 주세요") }
}
