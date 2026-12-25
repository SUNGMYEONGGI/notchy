import Foundation

/// 일정에 적힌 글에서 화상 회의 주소를 찾는다. 누르면 바로 열리므로 아는 서비스의 주소만 돌려준다.
nonisolated enum MeetingLink {
    /// 같은 서비스라도 도움말이나 회의 설정 주소가 함께 적혀 있어 경로까지 확인한다.
    private static let services: [(host: String, subdomains: Bool, paths: [String])] = [
        ("zoom.us", true, ["/j/", "/my/", "/s/", "/w/", "/wc/"]),
        ("zoomgov.com", true, ["/j/", "/my/", "/s/", "/w/", "/wc/"]),
        ("meet.google.com", false, ["/"]),
        ("teams.microsoft.com", false, ["/l/meetup-join/", "/meet/"]),
        ("teams.live.com", false, ["/meet/"]),
        ("teams.cloud.microsoft", false, ["/l/meetup-join/", "/meet/"]),
        ("webex.com", true, ["/meet/", "/join/", "/wbxmjs/", "/j.php"]),
        ("facetime.apple.com", false, ["/join"]),
        ("meet.goto.com", false, ["/"]),
        ("whereby.com", true, ["/"]),
        ("meet.jit.si", false, ["/"]),
    ]

    static func find(url: URL?, texts: [String?]) -> URL? {
        if let url, let link = meeting(url) { return link }
        for case let text? in texts {
            if let link = urls(in: text).lazy.compactMap(meeting).first { return link }
        }
        return nil
    }

    /// 장소 칸에 적힌 글에서 주소 링크를 뺀 한 줄. 남는 것이 없으면 `nil`.
    static func place(_ location: String?) -> String? {
        let words = location?.split(whereSeparator: \.isWhitespace).filter { !$0.contains("://") } ?? []
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    private static func urls(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        // Google 캘린더의 설명은 HTML로 온다.
        let text = text.replacing("&amp;", with: "&")
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            // "https://…/123에서"처럼 붙여 쓴 한글은 주소에서 뗀다.
            let ascii = text[range].prefix { $0.isASCII }
            if ascii.endIndex == range.upperBound { return match.url }
            return URL(string: ascii.contains("://") ? String(ascii) : "https://\(ascii)")
        }
    }

    private static func meeting(_ url: URL) -> URL? {
        if isMeeting(url) { return url }
        guard let target = redirectTarget(url), isMeeting(target) else { return nil }
        return target
    }

    private static func isMeeting(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, let host = parts.host?.lowercased() else { return false }
        return services.contains { service in
            guard host == service.host || service.subdomains && host.hasSuffix("." + service.host) else { return false }
            return service.paths.contains { path in
                path == "/" ? parts.path.count > 1
                    // Webex는 경로가 회사 이름으로 시작한다.
                    : service.host == "webex.com" ? parts.path.contains(path) : parts.path.hasPrefix(path)
            }
        }
    }

    /// Google과 Outlook이 원래 주소를 감싼 추적 주소를 푼다. 푼 주소도 같은 검사를 거친다.
    private static func redirectTarget(_ url: URL) -> URL? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true), let host = parts.host?.lowercased() else { return nil }
        let isGoogle = host == "www.google.com" && parts.path == "/url"
        guard isGoogle || host.hasSuffix(".safelinks.protection.outlook.com") else { return nil }
        return parts.queryItems?.first { $0.name == "q" || $0.name == "url" }?.value.flatMap(URL.init(string:))
    }
}
