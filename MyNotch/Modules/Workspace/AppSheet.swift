import Foundation

/// 앱 하나의 단축키 목록과 북마크. 기본 단축키는 저장하지 않고 숨긴 것만 기억한다.
nonisolated struct AppSheet: Codable, Hashable, Identifiable, Sendable {
    struct Shortcut: Codable, Hashable, Identifiable, Sendable {
        var id = UUID().uuidString
        /// 화면에 보이는 그대로의 글. 예: "⇧⌘N", "F12". 누르거나 등록하지 않는다.
        var keys: String
        var title: String
    }

    var bundleID: String
    var name: String
    /// 사용자가 추가한 단축키.
    var shortcuts: [Shortcut] = []
    var bookmarks: [OpenTarget] = []
    /// 숨긴 기본 단축키의 id.
    var hidden: Set<String> = []

    var id: String { bundleID }

    /// 화면에 보여 줄 단축키. 기본 단축키가 앞이다.
    var visibleShortcuts: [Shortcut] { Self.defaults(for: bundleID).filter { !hidden.contains($0.id) } + shortcuts }

    static func defaults(for bundleID: String) -> [Shortcut] { builtIn.first { $0.bundleID == bundleID }?.shortcuts ?? [] }

    /// 앱과 함께 오는 목록. 그 앱에서 설정을 바꾸지 않았을 때의 단축키만 넣는다.
    /// 키 조합이 id에 들어가 숨김 기록에 남으므로 출시 후 바꾸지 않는다.
    static var builtIn: [AppSheet] {
        func sheet(_ bundleID: String, _ name: String, _ shortcuts: [(String, String)]) -> AppSheet {
            AppSheet(bundleID: bundleID, name: name, shortcuts: shortcuts.map { Shortcut(id: $0.0, keys: $0.0, title: $0.1) })
        }
        return [
            sheet("com.apple.finder", "Finder", [
                ("Space", L10n.tr("훑어보기", en: "Quick Look")),
                ("⇧⌘N", L10n.tr("새 폴더", en: "New folder")),
                ("⌘⌫", L10n.tr("휴지통으로 이동", en: "Move to Trash")),
                ("⌘I", L10n.tr("정보 가져오기", en: "Get Info")),
                ("⌘↑", L10n.tr("상위 폴더", en: "Enclosing folder")),
                ("⇧⌘G", L10n.tr("폴더로 이동", en: "Go to folder")),
                ("⇧⌘.", L10n.tr("숨김 파일 보기", en: "Show hidden files")),
                ("⌥⌘L", L10n.tr("다운로드 폴더", en: "Downloads folder")),
            ]),
            sheet("com.apple.Safari", "Safari", [
                ("⌘L", L10n.tr("주소 입력", en: "Address bar")),
                ("⌘T", L10n.tr("새 탭", en: "New tab")),
                ("⇧⌘T", L10n.tr("닫은 탭 다시 열기", en: "Reopen closed tab")),
                ("⇧⌘N", L10n.tr("새 개인정보 보호 창", en: "New private window")),
                ("⇧⌘\\", L10n.tr("탭 개요", en: "Tab overview")),
                ("⌃⇥", L10n.tr("다음 탭", en: "Next tab")),
                ("⌘R", L10n.tr("새로 고침", en: "Reload")),
                ("⌘D", L10n.tr("책갈피 추가", en: "Add bookmark")),
            ]),
            sheet("com.apple.dt.Xcode", "Xcode", [
                ("⌘R", L10n.tr("실행", en: "Run")),
                ("⌘B", L10n.tr("빌드", en: "Build")),
                ("⌘U", L10n.tr("테스트", en: "Test")),
                ("⌘.", L10n.tr("중단", en: "Stop")),
                ("⇧⌘K", L10n.tr("빌드 폴더 정리", en: "Clean build folder")),
                ("⇧⌘O", L10n.tr("빠르게 열기", en: "Open Quickly")),
                ("⇧⌘F", L10n.tr("프로젝트에서 찾기", en: "Find in project")),
                ("⌘/", L10n.tr("주석 켜기·끄기", en: "Toggle comment")),
            ]),
            sheet("com.apple.Terminal", L10n.tr("터미널", en: "Terminal"), [
                ("⌘T", L10n.tr("새 탭", en: "New tab")),
                ("⌘N", L10n.tr("새 윈도우", en: "New window")),
                ("⌘K", L10n.tr("화면 비우기", en: "Clear screen")),
                ("⌃C", L10n.tr("실행 중단", en: "Interrupt")),
                ("⌃R", L10n.tr("명령 기록 검색", en: "Search history")),
                ("⌃A", L10n.tr("줄 처음으로", en: "Start of line")),
                ("⌃E", L10n.tr("줄 끝으로", en: "End of line")),
                ("⌃W", L10n.tr("앞 단어 지우기", en: "Delete previous word")),
            ]),
            sheet("com.microsoft.VSCode", "VS Code", [
                ("⇧⌘P", L10n.tr("명령 팔레트", en: "Command palette")),
                ("⌘P", L10n.tr("파일 빠르게 열기", en: "Quick open")),
                ("⇧⌘F", L10n.tr("전체에서 찾기", en: "Find in files")),
                ("⌃`", L10n.tr("터미널 보기", en: "Toggle terminal")),
                ("⌘B", L10n.tr("사이드바 보기", en: "Toggle sidebar")),
                ("⌘D", L10n.tr("같은 단어 더 선택", en: "Select next match")),
                ("⌘/", L10n.tr("주석 켜기·끄기", en: "Toggle comment")),
                ("F12", L10n.tr("정의로 이동", en: "Go to definition")),
            ]),
        ]
    }
}
