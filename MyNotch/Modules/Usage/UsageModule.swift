import AppKit
import SwiftUI

/// 앱별 사용 시간을 재고, 집중 시간과 완료한 할 일을 함께 보여 준다.
///
/// 앱이 바뀐 때는 알림으로 안다. 자리를 비웠는지는 마지막 입력 뒤로 지난 시간만 보고, 무엇을 입력했는지는 읽지 않는다.
/// 구간 길이는 단조 시계로 재므로 시스템 시계를 바꿔도 음수가 되거나 부풀지 않는다.
@Observable
final class UsageModule: NSObject, NotchModule {
    enum Period { case day, week }
    enum Subject: String { case apps, ai }

    static let idleChoices = [2, 5, 10, 15, 30]
    static let retentionChoices = [30, 90, 180, 365]
    /// 앱이 갑자기 끝나면 잃을 수 있는 가장 긴 시간.
    static let saveInterval: TimeInterval = 300
    /// AI 기록은 파일을 열어 봐야 첫날을 알 수 있어 이만큼만 거슬러 올라간다.
    static let tokenDays = 90
    /// AI 탭을 보고 있는 동안 새 기록을 다시 읽는 간격.
    static let tokenInterval: TimeInterval = 30
    /// 계정 한도를 다시 물어보는 간격.
    static let limitInterval: TimeInterval = 300
    /// 돌아왔는지는 알려 주는 알림이 없어 자리를 비운 동안에만 이 간격으로 확인한다.
    static let idleInterval: TimeInterval = 30
    /// 화면을 잠그면 맨 앞에 오는 시스템 앱.
    private static let lockScreens: Set = ["com.apple.loginwindow", "com.apple.ScreenSaver.Engine"]
    /// 돌아옴과 떠남 알림의 짝. 잠금 알림이 오지 않아도 `lockScreens`와 유휴 시간으로 걸러진다.
    private static let absences: [Notification.Name: Notification.Name] = [
        NSWorkspace.didWakeNotification: NSWorkspace.willSleepNotification,
        NSWorkspace.screensDidWakeNotification: NSWorkspace.screensDidSleepNotification,
        NSWorkspace.sessionDidBecomeActiveNotification: NSWorkspace.sessionDidResignActiveNotification,
        .screenUnlocked: .screenLocked,
    ]

    let id = "usage"
    var title: String { L10n.tr("사용 기록") }
    let symbol = "chart.bar.fill"
    let log: ActivityLog

    var isRecording: Bool {
        didSet {
            defaults.set(isRecording, forKey: "usage.recording")
            if isRecording { resume() } else { suspend() }
        }
    }
    var idleMinutes: Int {
        didSet {
            defaults.set(idleMinutes, forKey: "usage.idleMinutes")
            suspend()
            resume()
        }
    }
    var excludedApps: [String] {
        didSet {
            defaults.set(excludedApps, forKey: "usage.excludedApps")
            suspend()
            resume()
        }
    }

    // MARK: AI 토큰

    /// 마지막으로 본 화면을 기억한다.
    var subject: Subject { didSet { defaults.set(subject.rawValue, forKey: "usage.subject") } }
    /// Claude Code와 Codex의 기록 파일을 읽어도 되는지. 켜기 전에는 폴더를 열지 않는다.
    var readsTokens: Bool {
        didSet {
            defaults.set(readsTokens, forKey: "usage.readsTokens")
            if !readsTokens { tokens = nil }
        }
    }
    /// 읽기 전에는 `nil`.
    private(set) var tokens: TokenSummary?
    @ObservationIgnored private let tokenReader: TokenReader

    /// AI 탭이 보이는 동안에만 불린다.
    func loadTokens() async {
        guard readsTokens else { return }
        today = log.today
        guard let summary = try? await tokenReader.read(since: shownDays[0], in: log.timeZone()), readsTokens else { return }
        if summary != tokens { tokens = summary }
    }

    // MARK: AI 계정 한도

    struct Account: Equatable {
        var limits: [AccountLimit] = []
        /// `limits`를 받은 때. 한 번도 받지 못했으면 `nil`.
        var readAt: Date?
        /// 마지막에 받지 못했는지. 먼저 받은 값은 남겨 둔다.
        var isFailed = false
    }

    /// 설치된 `claude`와 `codex`에 계정 한도를 물어봐도 되는지. 두 프로그램이 인터넷에 연결하므로 따로 허락받는다.
    var readsLimits: Bool {
        didSet {
            defaults.set(readsLimits, forKey: "usage.readsLimits")
            if !readsLimits { (accounts, limitsTriedAt) = ([:], nil) }
        }
    }
    /// 설치된 도구만 들어 있다. 물어보기 전에는 비어 있다.
    private(set) var accounts: [AITool: Account] = [:]
    /// 한 번이라도 물어봤는지. 설치된 도구가 없는 것과 아직 읽는 중인 것을 가른다.
    var hasTriedLimits: Bool { limitsTriedAt != nil }
    private var limitsTriedAt: Date?
    @ObservationIgnored private let limitReader: LimitReader

    /// 오늘의 AI 화면이 보이는 동안에만 불린다. 프로그램을 실행하는 일이라 `limitInterval`마다 한 번만 묻는다.
    func loadLimits() async {
        guard readsLimits else { return }
        let started = now()
        if let last = limitsTriedAt, abs(started.timeIntervalSince(last)) < Self.limitInterval,
           // 그 사이에 다시 채워진 한도가 있으면 새 값을 바로 받는다.
           !accounts.values.contains(where: { $0.limits.contains { $0.resetsAt.map { $0 > last && $0 <= started } ?? false } }) { return }
        await withTaskGroup { group in
            for tool in AITool.allCases {
                group.addTask { [limitReader] in
                    do { return (tool, Result<[AccountLimit]?, any Error>.success(try await limitReader.read(tool))) } catch { return (tool, .failure(error)) }
                }
            }
            for await (tool, result) in group {
                // 화면을 닫아 멈춘 것은 실패가 아니다.
                guard !Task.isCancelled, readsLimits else { return }
                switch result {
                case .success(let limits?): accounts[tool] = Account(limits: limits, readAt: now())
                case .success(nil): accounts[tool] = nil
                case .failure: accounts[tool, default: Account()].isFailed = true
                }
            }
            if !Task.isCancelled, readsLimits { limitsTriedAt = started }
        }
    }

    /// 다시 채워진 한도의 예전 값은 보여 주지 않는다.
    func limits(_ tool: AITool) -> [AccountLimit] {
        (accounts[tool]?.limits ?? []).filter { $0.resetsAt.map { $0 > now() } ?? true }
    }

    // MARK: 보고 있는 기간

    var period = Period.day
    private(set) var today: CalendarDay
    /// 보고 있는 날. `nil`이면 오늘이라서 자정이 지나면 따라 바뀐다.
    private var chosenDay: CalendarDay?

    // MARK: 재는 중인 구간

    /// 지금 시간을 더하고 있는 앱.
    @ObservationIgnored private var current: String?
    /// 여기까지는 이미 더했다. `uptime` 기준.
    @ObservationIgnored private var countedUntil: TimeInterval = 0
    @ObservationIgnored private var isIdle = false
    /// 잠자기, 화면 꺼짐, 잠금은 겹쳐 올 수 있어 모두 끝나야 다시 잰다.
    @ObservationIgnored private var absent: Set<Notification.Name> = []
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var loop: Task<Void, Never>?

    @ObservationIgnored private let notices: NoticeCenter
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let workspace: NotificationCenter
    @ObservationIgnored private let session: NotificationCenter
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private let frontmostApp: () -> String?
    @ObservationIgnored private let idleSeconds: () -> TimeInterval
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let uptime: () -> TimeInterval
    @ObservationIgnored private let firstWeekday: Int

    init(
        notices: NoticeCenter, log: ActivityLog, defaults: UserDefaults = .standard,
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
        session: NotificationCenter = DistributedNotificationCenter.default(), center: NotificationCenter = .default,
        frontmostApp: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
        // 종류를 가리지 않은 마지막 입력 뒤로 지난 시간. 권한이 필요 없다.
        idleSeconds: @escaping () -> TimeInterval = {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        },
        now: @escaping () -> Date = Date.init,
        uptime: @escaping () -> TimeInterval = { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 },
        firstWeekday: Int = Calendar.current.firstWeekday, tokenReader: TokenReader = TokenReader(),
        limitReader: LimitReader = LimitReader()
    ) {
        self.notices = notices
        self.log = log
        self.defaults = defaults
        self.workspace = workspace
        self.session = session
        self.center = center
        self.frontmostApp = frontmostApp
        self.idleSeconds = idleSeconds
        self.now = now
        self.uptime = uptime
        self.firstWeekday = firstWeekday
        self.tokenReader = tokenReader
        self.limitReader = limitReader
        subject = defaults.string(forKey: "usage.subject").flatMap(Subject.init) ?? .apps
        readsTokens = defaults.bool(forKey: "usage.readsTokens")
        readsLimits = defaults.bool(forKey: "usage.readsLimits")
        isRecording = defaults.bool(forKey: "usage.recording")
        idleMinutes = defaults.object(forKey: "usage.idleMinutes") as? Int ?? 5
        excludedApps = defaults.stringArray(forKey: "usage.excludedApps") ?? []
        today = log.today
    }

    var expandedView: AnyView { AnyView(UsageView(module: self)) }
    var settingsView: AnyView? { AnyView(UsageSettingsView(module: self)) }
    /// 앱 사용 시간을 한 번도 기록하지 않은 사람의 홈은 바꾸지 않는다.
    var homeCard: AnyView? { isRecording || log.hasApps ? AnyView(UsageHomeCard(module: self)) : nil }

    // MARK: 생명주기

    func start() {
        guard !isRunning else { return }
        isRunning = true
        absent = []
        workspace.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for (back, away) in Self.absences {
            let source = away == .screenLocked ? session : workspace
            source.observeNow(self, #selector(userLeft), away)
            source.observeNow(self, #selector(userReturned), back)
        }
        center.addObserver(self, selector: #selector(dayChanged), name: .NSCalendarDayChanged, object: nil)
        refresh()
        resume()
    }

    func stop() {
        suspend()
        isRunning = false
        for source in [workspace, session, center] { source.removeObserver(self) }
    }

    func didOpen() {
        chosenDay = nil
        refresh()
    }

    func willShowHomeCard() { refresh() }

    /// 화면에 보일 숫자를 지금까지로 맞춘다. 저장하면서 기간이 지난 기록도 지운다.
    private func refresh() {
        today = log.today
        if loop != nil { settle(untilLastInput: true) }
        log.save()
    }

    // MARK: 측정

    private var idleLimit: TimeInterval { TimeInterval(idleMinutes * 60) }

    private func resume() {
        guard isRunning, isRecording, absent.isEmpty, loop == nil else { return }
        isIdle = false
        countedUntil = uptime()
        current = countable(frontmostApp())
        var wait = tick()
        loop = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(wait / 10))
                guard !Task.isCancelled, let self else { return }
                wait = tick()
            }
        }
    }

    private func suspend() {
        guard let loop else { return }
        loop.cancel()
        self.loop = nil
        settle(untilLastInput: false)
        current = nil
        log.save()
    }

    /// 지금까지의 시간을 저장하고, 자리를 비웠다고 볼 수 있는 가장 이른 때까지 기다릴 시간을 돌려준다.
    @discardableResult
    func tick() -> TimeInterval {
        let idle = settle(untilLastInput: true)
        log.save()
        return isIdle ? Self.idleInterval : min(max(idleLimit - idle, 1), Self.saveInterval)
    }

    /// 앞에 있던 앱에 시간을 더하고, 마지막 입력 뒤로 지난 시간을 돌려준다.
    /// `untilLastInput`이면 입력이 끊긴 부분은 더하지 않고 남겨 둔다. 자리를 비운 것인지는 다음에 정해진다.
    @discardableResult
    private func settle(untilLastInput: Bool) -> TimeInterval {
        let time = uptime(), idle = max(idleSeconds(), 0), wasIdle = isIdle
        isIdle = idle >= idleLimit
        let end = untilLastInput || isIdle ? time - idle : time
        // 앱이 멈춰 있어 확인하지 못한 시간까지 사용 시간으로 세지 않는다.
        let seconds = min(end - countedUntil, idleLimit + Self.saveInterval + 60)
        if let current, !wasIdle, seconds > 0 { log.addUsage(current, seconds: seconds, endingAt: now() - (time - end)) }
        countedUntil = max(countedUntil, end)
        return idle
    }

    private func countable(_ app: String?) -> String? {
        app.flatMap { Self.lockScreens.contains($0) || excludedApps.contains($0) ? nil : $0 }
    }

    @objc private func appActivated(_ notification: Notification) {
        guard loop != nil else { return }
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        settle(untilLastInput: false)
        current = countable(app?.bundleIdentifier ?? frontmostApp())
    }

    @objc private func userLeft(_ notification: Notification) {
        absent.insert(notification.name)
        suspend()
    }

    @objc private func userReturned(_ notification: Notification) {
        if let away = Self.absences[notification.name] { absent.remove(away) }
        resume()
    }

    /// 이 알림은 메인 스레드가 아닌 곳에서도 온다.
    @objc private nonisolated func dayChanged() {
        Task { @MainActor in
            if isRunning { refresh() }
        }
    }

    // MARK: 기간 이동

    /// 보고 있는 날, 또는 그날이 든 한 주.
    var shownDays: [CalendarDay] {
        let day = chosenDay ?? today
        guard period == .week else { return [day] }
        let first = day.moved(by: -((day.weekday - firstWeekday + 7) % 7))
        return (0..<7).map(first.moved)
    }

    var canGoBack: Bool {
        let first = subject == .ai ? (readsTokens ? today.moved(by: -Self.tokenDays) : nil) : log.days.first
        return first.map { $0 < shownDays[0] } ?? false
    }
    var canGoForward: Bool { shownDays.last! < today }

    func go(_ step: Int) {
        guard step < 0 ? canGoBack : canGoForward else { return }
        let day = (chosenDay ?? today).moved(by: step * (period == .week ? 7 : 1))
        chosenDay = day < today ? day : nil
    }

    func show(_ day: CalendarDay) {
        chosenDay = day < today ? day : nil
        period = .day
    }

    // MARK: 삭제

    func delete(_ day: CalendarDay) {
        // 지금 재고 있는 시간이 지운 날에 다시 더해지지 않게 한다.
        if day == today { countedUntil = uptime() }
        log.delete(day)
    }

    func eraseAll() {
        countedUntil = uptime()
        log.eraseAll()
    }

    // MARK: 내보내기

    /// `days`를 생략하면 전체. 고른 위치가 느린 디스크일 수 있어 메인 스레드 밖에서 쓴다.
    /// 저장 창이 열리면 노치가 닫힐 수 있어 결과는 알림으로 보여 준다.
    func export(_ days: [CalendarDay]? = nil, to url: URL) async {
        let text = UsageCSV.text((days ?? log.days).map { ($0, log.summary([$0])) }, appName: AppName.of)
        do {
            try await Task.detached { try Data(text.utf8).write(to: url, options: .atomic) }.value
            notices.post(Notice(id: id, symbol: "checkmark.circle.fill", text: L10n.tr("사용 기록 내보냄")))
        } catch {
            notices.post(Notice(id: id, symbol: "exclamationmark.triangle.fill", text: L10n.tr("사용 기록 내보내기 실패"), priority: .alert))
        }
    }
}

enum UsageCSV {
    /// 엑셀이 한글을 바로 읽도록 BOM을 붙인다.
    static func text(_ days: [(day: CalendarDay, summary: ActivityLog.Summary)], appName: (String) -> String) -> String {
        var rows = [[L10n.tr("날짜"), L10n.tr("종류"), L10n.tr("앱"), L10n.tr("앱 식별자"), L10n.tr("시간(초)"), L10n.tr("개수")]]
        for (day, summary) in days {
            let date = String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
            if summary.focus > 0 { rows.append([date, L10n.tr("집중 시간"), "", "", seconds(summary.focus), ""]) }
            if summary.tasks > 0 { rows.append([date, L10n.tr("완료한 할 일"), "", "", "", "\(summary.tasks)"]) }
            rows += summary.topApps.map { [date, L10n.tr("앱 사용"), appName($0.id), $0.id, seconds($0.seconds), ""] }
        }
        return "\u{FEFF}" + rows.map { $0.map(field).joined(separator: ",") + "\r\n" }.joined()
    }

    private static func seconds(_ value: TimeInterval) -> String { String(Int(value.rounded())) }

    /// 앱 이름은 앱을 만든 사람이 정하므로, 표 계산 앱이 수식으로 실행할 수 있는 글자로 시작하면 막는다.
    static func field(_ text: String) -> String {
        let isFormula = text.unicodeScalars.first.map { "=+-@\t\r\n＝＋－＠".unicodeScalars.contains($0) } ?? false
        return "\"" + (isFormula ? "'" : "") + text.replacing("\"", with: "\"\"") + "\""
    }
}

private extension Notification.Name {
    /// 화면 잠금을 알려 주는 전용 API가 없어 loginwindow가 보내는 분산 알림을 쓴다.
    static let screenLocked = Notification.Name("com.apple.screenIsLocked")
    static let screenUnlocked = Notification.Name("com.apple.screenIsUnlocked")
}

private extension NotificationCenter {
    /// 분산 알림은 기본값으로는 앱이 활성화될 때까지 미뤄질 수 있다. 이 앱은 거의 활성화되지 않는다.
    func observeNow(_ observer: NSObject, _ selector: Selector, _ name: Notification.Name) {
        if let center = self as? DistributedNotificationCenter {
            center.addObserver(observer, selector: selector, name: name, object: nil, suspensionBehavior: .deliverImmediately)
        } else {
            addObserver(observer, selector: selector, name: name, object: nil)
        }
    }
}

extension CalendarDay {
    func moved(by days: Int) -> CalendarDay {
        CalendarDay(noon(in: .gmt).addingTimeInterval(Double(days) * 86_400), in: .gmt)
    }

    /// 1이 일요일.
    var weekday: Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.component(.weekday, from: noon(in: .gmt))
    }
}
