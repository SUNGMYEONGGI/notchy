import SwiftUI

enum PanelSize: String, CaseIterable {
    case small, standard, large

    var title: String {
        switch self {
        case .small: L10n.tr("작게")
        case .standard: L10n.tr("기본")
        case .large: L10n.tr("크게")
        }
    }

    /// 노치가 더 높은 화면에서도 모듈이 잘리지 않도록 필요한 크기를 보장한다.
    func expandedSize(notchHeight: CGFloat) -> CGSize {
        let minimum = NotchLayout.panel(content: NotchLayout.moduleContentSize, notchHeight: notchHeight)
        let wanted: CGSize = switch self {
        case .small: minimum
        case .standard: NotchLayout.expandedSize
        case .large: CGSize(width: 800, height: 380)
        }
        return CGSize(width: wanted.width, height: max(wanted.height, minimum.height))
    }
}

/// 노치를 표시할 화면. 고른 화면에 노치가 없으면 알약으로 보인다.
enum ScreenChoice: String, CaseIterable {
    /// 노치가 있는 화면이 없으면 표시하지 않는다.
    case notch
    case main, pointer

    var title: String {
        switch self {
        case .notch: L10n.tr("노치가 있는 화면", en: "Screen with a notch")
        case .main: L10n.tr("주 화면", en: "Main screen")
        case .pointer: L10n.tr("포인터가 있는 화면", en: "Screen with the pointer")
        }
    }
}

enum AccentChoice: String, CaseIterable {
    case module, system, blue, purple, pink, red, orange, yellow, green, white

    var title: String {
        switch self {
        case .module: L10n.tr("모듈마다 다르게")
        case .system: L10n.tr("시스템 설정과 같게")
        case .blue: L10n.tr("파랑")
        case .purple: L10n.tr("보라")
        case .pink: L10n.tr("분홍")
        case .red: L10n.tr("빨강")
        case .orange: L10n.tr("주황")
        case .yellow: L10n.tr("노랑")
        case .green: L10n.tr("초록")
        case .white: L10n.tr("흰색")
        }
    }

    func color(for moduleID: String?) -> Color {
        switch self {
        case .module: Theme.hue(moduleID)
        case .system: .accentColor
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .white: .white
        }
    }
}

enum AnimationSpeed: String, CaseIterable {
    case off, fast, normal, slow

    var title: String {
        switch self {
        case .off: L10n.tr("끄기")
        case .fast: L10n.tr("빠르게")
        case .normal: L10n.tr("보통")
        case .slow: L10n.tr("느리게")
        }
    }

    var duration: TimeInterval {
        switch self {
        case .off: 0
        case .fast: 0.12
        case .normal: 0.22
        case .slow: 0.4
        }
    }
}

/// 설정 창에서 바꾸는 값. 바꾸는 즉시 저장하고, 노치는 관찰로 바로 반영한다.
@Observable
final class AppSettings {
    static let delayRange = 0.0...1.0

    var showsInDock: Bool { didSet { defaults.set(showsInDock, forKey: "showsInDock") } }
    var showsCompact: Bool { didSet { defaults.set(showsCompact, forKey: "showsCompact") } }
    /// 포인터를 올린 뒤 펼치기까지의 시간(초).
    var openDelay: Double { didSet { defaults.set(openDelay, forKey: "openDelay") } }
    /// 포인터가 나간 뒤 닫기까지의 시간(초).
    var closeDelay: Double { didSet { defaults.set(closeDelay, forKey: "closeDelay") } }
    var hidesInFullScreen: Bool { didSet { defaults.set(hidesInFullScreen, forKey: "hidesInFullScreen") } }
    var hidesFromCapture: Bool { didSet { defaults.set(hidesFromCapture, forKey: "hidesFromCapture") } }
    var screenChoice: ScreenChoice { didSet { defaults.set(screenChoice.rawValue, forKey: "screenChoice") } }
    var panelSize: PanelSize { didSet { defaults.set(panelSize.rawValue, forKey: "panelSize") } }
    var accent: AccentChoice { didSet { defaults.set(accent.rawValue, forKey: "accent") } }
    /// 알림, 타이머, 파일 놓기, 빈 화면에 기호 대신 노치 캐릭터의 눈을 보일지.
    var showsCharacter: Bool { didSet { defaults.set(showsCharacter, forKey: "showsCharacter") } }
    var animationSpeed: AnimationSpeed { didSet { defaults.set(animationSpeed.rawValue, forKey: "animationSpeed") } }
    var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: "language")
            L10n.language = language
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        func delay(_ key: String, _ fallback: Double) -> Double {
            guard let value = defaults.object(forKey: key) as? Double, value.isFinite else { return fallback }
            return min(max(value, Self.delayRange.lowerBound), Self.delayRange.upperBound)
        }
        func choice<T: RawRepresentable<String>>(_ key: String, _ fallback: T) -> T {
            defaults.string(forKey: key).flatMap { T(rawValue: $0) } ?? fallback
        }
        showsInDock = bool("showsInDock", false)
        showsCompact = bool("showsCompact", true)
        openDelay = delay("openDelay", 0.1)
        closeDelay = delay("closeDelay", 0.2)
        hidesInFullScreen = bool("hidesInFullScreen", false)
        hidesFromCapture = bool("hidesFromCapture", false)
        screenChoice = choice("screenChoice", .notch)
        panelSize = choice("panelSize", .standard)
        accent = choice("accent", .module)
        showsCharacter = bool("showsCharacter", true)
        animationSpeed = choice("animationSpeed", .normal)
        language = choice("language", .system)
    }
}
