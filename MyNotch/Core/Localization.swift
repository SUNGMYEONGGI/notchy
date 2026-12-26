import Foundation
import os

private nonisolated final class BundleLocator: Sendable {}

nonisolated enum AppLanguage: String, CaseIterable, Codable, Sendable {
    case system, ko, en

    var effectiveCode: String {
        switch self {
        case .ko:
            return "ko"
        case .en:
            return "en"
        case .system:
            let env = ProcessInfo.processInfo.environment
            if let override = env["MYNOTCH_LANG"], override == "en" || override == "ko" {
                return override
            }
            if env["XCTestConfigurationFilePath"] != nil {
                return "ko"
            }
            return Locale.preferredLanguages.first?.hasPrefix("ko") == true ? "ko" : "en"
        }
    }

    var locale: Locale {
        Locale(identifier: effectiveCode == "ko" ? "ko_KR" : "en_US")
    }

    var title: String {
        switch self {
        case .system: L10n.tr("시스템 설정과 같게")
        case .ko: "한국어"
        case .en: "English"
        }
    }
}

nonisolated enum L10n {
    @TaskLocal private static var state = OSAllocatedUnfairLock<AppLanguage>(initialState: .system)

    private static let enBundle: Bundle? = {
        let host = Bundle(for: BundleLocator.self)
        if let path = host.path(forResource: "en", ofType: "lproj"), let bundle = Bundle(path: path) {
            return bundle
        }
        return nil
    }()

    static var language: AppLanguage {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    static var locale: Locale { language.locale }
    static var isEnglish: Bool { language.effectiveCode == "en" }

    static func tr(_ key: String) -> String {
        guard isEnglish, let bundle = enBundle else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func tr(_ key: String, _ args: CVarArg...) -> String {
        String(format: tr(key), locale: nil, arguments: args)
    }

    static func tr(_ key: String, en: String) -> String {
        isEnglish ? en : key
    }

    static func tr(_ key: String, en: String, _ args: CVarArg...) -> String {
        String(format: isEnglish ? en : key, locale: nil, arguments: args)
    }

    /// 이 작업 안에서만 언어를 바꾼다. 동시에 도는 다른 작업에는 영향이 없다.
    static func withLanguage<T>(_ next: AppLanguage, _ body: () throws -> T) rethrows -> T {
        try $state.withValue(OSAllocatedUnfairLock(initialState: next), operation: body)
    }
}
