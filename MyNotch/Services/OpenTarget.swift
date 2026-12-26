import AppKit

/// 사용자가 등록해 두고 여는 앱, 폴더·파일, 웹 주소.
nonisolated struct OpenTarget: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case app, path, url }

    var id = UUID()
    var kind: Kind
    /// 앱은 Bundle ID, 폴더·파일은 절대 경로, 웹은 주소 전체.
    var value: String
    var name: String
    /// 앱의 위치. Bundle ID가 같은 앱이 여럿일 때 하나를 가리킨다. 전에 저장한 값에는 없다.
    var path: String?

    enum Failure: LocalizedError, Equatable {
        case missing(String), notAllowed(String), replaced(String)

        var errorDescription: String? {
            switch self {
            case .missing(let name): L10n.tr("%@을(를) 찾지 못했습니다", name)
            case .notAllowed(let name): L10n.tr("%@은(는) 열 수 없는 주소입니다", name)
            case .replaced(let name): L10n.tr("%@ 자리에 다른 앱이 있어 열지 않았습니다", en: "A different app is now at the location of %@, so it was not opened", name)
            }
        }
    }

    /// 입력한 주소를 다듬는다. 열 수 없는 주소면 `nil`.
    static func web(_ text: String) -> OpenTarget? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        // 로컬 개발 서버는 대개 https가 아니다. "example.com:8080"의 앞부분은 URL이 scheme으로 읽으므로 "://"로 가린다.
        let isLocal = trimmed.hasPrefix("localhost") || trimmed.hasPrefix("127.0.0.1")
        let hasScheme = trimmed.prefixMatch(of: /[A-Za-z][A-Za-z0-9+.\-]*:\/\//) != nil || ["mailto:", "file:", "javascript:", "data:"].contains { trimmed.lowercased().hasPrefix($0) }
        let address = hasScheme ? trimmed : (isLocal ? "http://" : "https://") + trimmed
        guard let url = URL(string: address), isAllowed(url) else { return nil }
        return OpenTarget(kind: .url, value: url.absoluteString, name: url.host() ?? address)
    }

    static func file(_ url: URL) -> OpenTarget {
        if url.pathExtension == "app", let bundleID = bundleID(at: url) {
            return OpenTarget(kind: .app, value: bundleID, name: FileManager.default.displayName(atPath: url.path), path: url.path)
        }
        return OpenTarget(kind: .path, value: url.path, name: url.lastPathComponent)
    }

    /// `Bundle`은 한 번 읽은 내용을 기억해서 그 자리의 앱이 바뀐 것을 모른다. iPad 앱처럼 직접 읽지 못하는 것만 맡긴다.
    private static func bundleID(at url: URL) -> String? {
        let info = CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any]
        return info?[kCFBundleIdentifierKey as String] as? String ?? Bundle(url: url)?.bundleIdentifier
    }

    /// 저장한 위치에 앱이 없으면 Bundle ID로 찾는다. 다른 앱으로 바뀌었으면 열지 않는다.
    func appURL(find: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }) throws -> URL {
        if let path, let found = Self.bundleID(at: URL(filePath: path)) {
            guard found == value else { throw Failure.replaced(name) }
            return URL(filePath: path)
        }
        guard let url = find(value) else { throw Failure.missing(name) }
        return url
    }

    /// `file:`과 `javascript:`는 받지 않는다. zotero, obsidian 같은 앱 주소는 사용자가 직접 등록하므로 허용한다.
    private static func isAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), !["file", "javascript", "data"].contains(scheme) else { return false }
        return !["http", "https"].contains(scheme) || !(url.host() ?? "").isEmpty
    }

    /// 앱을 앞으로 가져오거나 파일, 폴더, 주소를 기본 앱으로 연다.
    @MainActor
    static func open(_ target: OpenTarget) async throws {
        let workspace = NSWorkspace.shared
        switch target.kind {
        case .app:
            _ = try await workspace.openApplication(at: target.appURL(), configuration: .init())
        case .path:
            guard FileManager.default.fileExists(atPath: target.value) else { throw Failure.missing(target.name) }
            _ = try await workspace.open(URL(filePath: target.value), configuration: .init())
        case .url:
            guard let url = URL(string: target.value), isAllowed(url) else { throw Failure.notAllowed(target.name) }
            _ = try await workspace.open(url, configuration: .init())
        }
    }
}
