import AppKit
import Foundation

/// 시스템 및 기기 상태 변화 이벤트.
nonisolated enum DeviceEvent: String, Codable, CaseIterable, Hashable, Sendable {
    case powerConnected
    case powerDisconnected
    case didWake
    case screenUnlocked
    case volumeMounted

    var title: String {
        switch self {
        case .powerConnected: L10n.tr("전원 연결됨", en: "Power Connected")
        case .powerDisconnected: L10n.tr("전원 분리됨")
        case .didWake: L10n.tr("잠자기 해제됨")
        case .screenUnlocked: L10n.tr("화면 잠금 해제됨")
        case .volumeMounted: L10n.tr("외장 볼륨 연결됨")
        }
    }

    var symbol: String {
        switch self {
        case .powerConnected: "bolt.circle.fill"
        case .powerDisconnected: "battery.75percent"
        case .didWake: "sun.max.fill"
        case .screenUnlocked: "lock.open.fill"
        case .volumeMounted: "externaldrive.fill"
        }
    }
}

/// 자동화 규칙을 실행하는 조건.
nonisolated enum AutomationTrigger: Codable, Hashable, Sendable {
    /// `weekdays`가 비어 있으면 매일 실행한다. 1=일요일 ... 7=토요일.
    case schedule(hour: Int, minute: Int, weekdays: [Int])
    case appActivated(bundleID: String)
    /// `extensions`가 비어 있으면 모든 파일 변경을 감지한다.
    case folderChanged(path: String, extensions: [String])
    case device(DeviceEvent)

    var symbol: String {
        switch self {
        case .schedule: "clock.fill"
        case .appActivated: "app.fill"
        case .folderChanged: "folder.fill"
        case .device(let event): event.symbol
        }
    }

    var kindTitle: String {
        switch self {
        case .schedule: L10n.tr("일정", en: "Schedule")
        case .appActivated: L10n.tr("앱 실행")
        case .folderChanged: L10n.tr("폴더 변경")
        case .device: L10n.tr("기기 이벤트")
        }
    }

    var shortSummary: String {
        switch self {
        case .schedule(let hour, let minute, let weekdays):
            let time = String(format: "%02d:%02d", min(max(hour, 0), 23), min(max(minute, 0), 59))
            return "\(Self.weekdaySummary(weekdays)) \(time)"
        case .appActivated(let bundleID):
            return bundleID.isEmpty ? L10n.tr("앱 미지정") : L10n.tr("%@ 전환", AutomationAppName.displayName(for: bundleID))
        case .folderChanged(let path, let extensions):
            let name = URL(filePath: path).lastPathComponent
            let folder = name.isEmpty ? path : name
            let cleaned = Self.normalizedExtensions(extensions)
            if cleaned.isEmpty { return L10n.tr("%@ 변경", folder) }
            return "\(folder) (\(cleaned.joined(separator: ", ")))"
        case .device(let event):
            return event.title
        }
    }

    /// 1~7 범위만 남기고 정렬하며 중복을 뺀다.
    static func normalizedWeekdays(_ days: [Int]) -> [Int] {
        Set(days.filter { (1...7).contains($0) }).sorted()
    }

    static func weekdayTitle(_ weekday: Int) -> String {
        switch weekday {
        case 1: L10n.tr("일")
        case 2: L10n.tr("월")
        case 3: L10n.tr("화")
        case 4: L10n.tr("수")
        case 5: L10n.tr("목")
        case 6: L10n.tr("금")
        case 7: L10n.tr("토")
        default: ""
        }
    }

    static func weekdaySummary(_ days: [Int]) -> String {
        let valid = normalizedWeekdays(days)
        if valid.isEmpty || valid.count == 7 { return L10n.tr("매일") }
        if valid == [2, 3, 4, 5, 6] { return L10n.tr("평일") }
        if valid == [1, 7] { return L10n.tr("주말") }
        return valid.map(weekdayTitle).joined(separator: "·")
    }

    /// 쉼표, 공백, 줄바꿈으로 나눈 확장자 목록을 정규화한다.
    static func extensions(from text: String) -> [String] {
        let parts = text.split { $0 == "," || $0.isWhitespace || $0.isNewline }.map(String.init)
        return normalizedExtensions(parts)
    }

    static func normalizedExtensions(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in values {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                .lowercased()
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}

/// 조건이 맞았을 때 실행할 동작.
nonisolated enum AutomationAction: Codable, Hashable, Sendable {
    case notice(text: String)
    case open(OpenTarget)
    case runScript(scriptID: UUID)
    /// 분류와 기간은 파일 보관함의 정리 화면에서 정한 값을 따른다.
    case tidyFolder(path: String)

    var symbol: String {
        switch self {
        case .notice: "bell.fill"
        case .open(let target):
            switch target.kind {
            case .app: "macwindow"
            case .path: "doc.fill"
            case .url: "link"
            }
        case .runScript: "terminal.fill"
        case .tidyFolder: "folder.badge.gearshape"
        }
    }

    var kindTitle: String {
        switch self {
        case .notice: L10n.tr("알림 표시")
        case .open: L10n.tr("대상 열기")
        case .runScript: L10n.tr("스크립트 실행")
        case .tidyFolder: L10n.tr("폴더 정리", en: "Tidy Folder")
        }
    }

    func summary(scripts: [RegisteredScript]) -> String {
        switch self {
        case .notice(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? L10n.tr("알림 문구 없음") : L10n.tr("알림 · %@", trimmed)
        case .open(let target):
            let label = target.name.isEmpty ? target.value : target.name
            return L10n.tr("열기 · %@", label)
        case .runScript(let scriptID):
            guard let script = scripts.first(where: { $0.id == scriptID }) else { return L10n.tr("스크립트 없음") }
            return L10n.tr("실행 · %@", script.name)
        case .tidyFolder(let path):
            return L10n.tr("폴더 정리 · %@", en: "Tidy · %@", (path as NSString).lastPathComponent)
        }
    }
}

/// 자동화 규칙 하나.
nonisolated struct AutomationRule: Codable, Hashable, Identifiable, Sendable {
    static let cooldownRange = 0...86_400
    static let maxConsecutiveFailures = 3

    var id = UUID()
    var name: String
    var isEnabled = true
    var trigger: AutomationTrigger
    var action: AutomationAction
    var cooldownSeconds = 60
    var requiresConfirmation = false
    /// 연속 3회 실패하면 규칙을 자동으로 끄고 사용자의 재활성화를 기다린다.
    var consecutiveFailures = 0

    init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        trigger: AutomationTrigger,
        action: AutomationAction,
        cooldownSeconds: Int = 60,
        requiresConfirmation: Bool = false,
        consecutiveFailures: Int = 0
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.trigger = trigger
        self.action = action
        self.cooldownSeconds = min(max(cooldownSeconds, Self.cooldownRange.lowerBound), Self.cooldownRange.upperBound)
        self.requiresConfirmation = requiresConfirmation
        self.consecutiveFailures = max(0, consecutiveFailures)
    }

    var isAutoPaused: Bool { !isEnabled && consecutiveFailures >= Self.maxConsecutiveFailures }

    var cooldownText: String {
        if cooldownSeconds <= 0 { return L10n.tr("제한 없음") }
        if cooldownSeconds >= 3600, cooldownSeconds % 3600 == 0 { return L10n.tr("%lld시간", cooldownSeconds / 3600) }
        if cooldownSeconds >= 60, cooldownSeconds % 60 == 0 { return L10n.tr("%lld분", cooldownSeconds / 60) }
        return L10n.tr("%lld초", cooldownSeconds)
    }
}

/// 자동화 실행/건너뜀/확인/오류 기록. `detail`은 항상 비밀 가림 처리를 거친다.
nonisolated struct AutomationLog: Codable, Hashable, Identifiable, Sendable {
    enum Status: String, Codable, Hashable, Sendable {
        case success
        case dryRun
        case skippedCooldown
        case skippedDuplicate
        case waitingConfirmation
        case cancelled
        case failed
        case autoPaused

        var title: String {
            switch self {
            case .success: L10n.tr("성공")
            case .dryRun: L10n.tr("테스트")
            case .skippedCooldown: L10n.tr("쿨다운 건너뜀")
            case .skippedDuplicate: L10n.tr("중복 건너뜀")
            case .waitingConfirmation: L10n.tr("확인 대기")
            case .cancelled: L10n.tr("취소됨")
            case .failed: L10n.tr("실패")
            case .autoPaused: L10n.tr("자동 중지")
            }
        }

        var symbol: String {
            switch self {
            case .success: "checkmark.circle.fill"
            case .dryRun: "checkmark.shield.fill"
            case .skippedCooldown: "hourglass"
            case .skippedDuplicate: "arrow.triangle.2.circlepath"
            case .waitingConfirmation: "exclamationmark.triangle.fill"
            case .cancelled: "xmark.circle.fill"
            case .failed: "exclamationmark.circle.fill"
            case .autoPaused: "pause.circle.fill"
            }
        }
    }

    var id = UUID()
    var ruleID: UUID?
    var ruleName: String
    var triggerSummary: String
    var startedAt: Date
    var endedAt: Date?
    var status: Status
    var detail: String

    init(
        id: UUID = UUID(),
        ruleID: UUID? = nil,
        ruleName: String,
        triggerSummary: String,
        startedAt: Date,
        endedAt: Date? = nil,
        status: Status,
        detail: String
    ) {
        self.id = id
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.triggerSummary = triggerSummary
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.status = status
        self.detail = Redactor.redact(detail)
    }
}

/// 실행 전 사용자 확인을 기다리는 항목.
nonisolated struct PendingConfirmation: Equatable, Identifiable, Sendable {
    var id = UUID()
    var ruleID: UUID
    var ruleName: String
    var triggerSummary: String
    var detail: String
    var triggeredAt: Date
}

/// 실제 부작용 없이 규칙을 점검한 결과.
nonisolated struct DryRunResult: Equatable, Sendable {
    var isReady: Bool
    var summary: String
    var warnings: [String]
}

/// 일정 트리거의 다음 실행 시각 계산.
nonisolated enum ScheduleMath {
    static func nextFireDate(
        hour: Int,
        minute: Int,
        weekdays: [Int],
        after date: Date,
        in calendar: Calendar = .current
    ) -> Date? {
        let clampedHour = min(max(hour, 0), 23)
        let clampedMinute = min(max(minute, 0), 59)
        let validDays = AutomationTrigger.normalizedWeekdays(weekdays)

        if validDays.isEmpty {
            let components = DateComponents(hour: clampedHour, minute: clampedMinute, second: 0)
            return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTimePreservingSmallerComponents)
        }

        return validDays.compactMap { weekday in
            let components = DateComponents(hour: clampedHour, minute: clampedMinute, second: 0, weekday: weekday)
            return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTimePreservingSmallerComponents)
        }.min()
    }
}

/// Bundle ID에서 표시 이름을 얻는 내부 보조 도구. 다른 모듈의 타입에 의존하지 않는다.
nonisolated enum AutomationAppName {
    static func displayName(for bundleID: String) -> String {
        guard !bundleID.isEmpty else { return L10n.tr("알 수 없는 앱") }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: url.path)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        return bundleID
    }
}
