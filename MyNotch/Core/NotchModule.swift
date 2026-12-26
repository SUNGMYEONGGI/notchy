import SwiftUI

/// 노치에 들어가는 기능 하나.
/// 모듈은 다른 모듈의 상태를 직접 바꾸지 않고, 알릴 일이 있으면 `NoticeCenter`에 보낸다.
/// `init`에서는 아무 일도 시작하지 않는다. 관찰, 타이머, 파일 읽기는 `start()`부터 한다.
protocol NotchModule: AnyObject {
    /// 켜짐 여부와 순서를 저장하는 키. 출시 후 바꾸지 않는다.
    var id: String { get }
    var title: String { get }
    /// SF Symbol 이름.
    var symbol: String { get }
    /// 접힌 노치 옆에 표시할 내용. 지금 보여 줄 것이 없으면 `nil`.
    var compact: CompactContent? { get }
    /// 펼친 노치의 내용. 주어진 영역을 채운다. 영역은 `NotchLayout.moduleContentSize`보다 작아지지 않고, 배경은 항상 어둡다.
    var expandedView: AnyView { get }
    /// 홈 탭에 넣을 요약. 제목과 카드 바탕은 홈이 그린다. 요약할 것이 없는 모듈은 `nil`.
    var homeCard: AnyView? { get }
    /// 설정 창의 모듈별 화면. 설정할 것이 없으면 `nil`.
    var settingsView: AnyView? { get }

    /// 모듈이 켜질 때 호출된다. `stop()` 뒤에 다시 불릴 수 있다.
    func start()
    /// 모듈이 꺼지거나 앱이 끝날 때 호출된다. 관찰과 타이머를 모두 멈춘다.
    func stop()
    /// 사용자가 노치를 펼치거나 탭을 바꿔 이 모듈이 보이기 직전에 호출된다. 화면의 `onAppear`와 `task`보다 항상 먼저다.
    /// 숨긴 상태나 전체화면이라 실제로 보이지 않으면 호출되지 않는다. 시스템 권한은 여기나 버튼 동작에서만 묻는다.
    func didOpen()
    /// 홈 탭이 보이게 됐을 때 호출된다. 내용을 새로 읽되 권한은 묻지 않는다.
    func willShowHomeCard()
    /// 전역 단축키를 눌렀을 때 켜진 모듈 모두에 호출된다. 자기 것이 아니면 무시한다.
    func handle(_ action: HotKeys.Action)
}

extension NotchModule {
    var compact: CompactContent? { nil }
    var homeCard: AnyView? { nil }
    func willShowHomeCard() {}
    var settingsView: AnyView? { nil }
    func didOpen() {}
    func handle(_ action: HotKeys.Action) {}
}

/// 노치에 놓은 파일을 받는 모듈.
protocol FileDropModule: NotchModule {
    func receive(_ urls: [URL])
}

/// 노치 한쪽에 들어가는 짧은 정보. 글자는 `maxWidth`를 넘으면 말줄임으로 자른다.
struct CompactContent: Equatable {
    var symbol: String
    var text: String
    /// 0에서 1 사이의 양. 있으면 글자 앞에 짧은 막대를 그린다.
    var level: Double?
    /// 있으면 기호 자리에 작은 그림을 그린다.
    var image: CGImage?
    /// 있으면 기호 대신 노치 캐릭터의 표정을 그린다. 설정에서 캐릭터를 끄면 기호로 돌아간다.
    var mood: FaceMood?
    /// 글자 뒤에 움직이는 이퀄라이저 막대를 그린다.
    var isPlaying = false
    /// 메뉴 막대를 가리므로 이보다 넓히지 않는다. 기본값에는 글자가 8자 안팎까지 들어간다.
    var maxWidth: CGFloat = 110
}

enum NotchLayout {
    static let expandedSize = CGSize(width: 720, height: 332)
    /// 모듈 화면의 최소 크기. 패널이 크면 모듈 화면도 함께 커진다.
    static let moduleContentSize = CGSize(width: 608, height: 212)
    /// 펼친 패널의 위쪽 양끝이 화면 가장자리로 부드럽게 이어지는 폭.
    static let ear: CGFloat = 12
    private static let inset: CGFloat = 14
    /// 탭이 있는 윗줄은 노치보다 이만큼 아래까지 내려온다.
    private static let headerOverhang: CGFloat = 12

    static func headerHeight(notchHeight: CGFloat) -> CGFloat { notchHeight + headerOverhang }

    /// 패널 좌표(좌상단 원점)에서 모듈 화면이 놓이는 자리.
    static func content(in panel: CGSize, notchHeight: CGFloat) -> CGRect {
        let top = headerHeight(notchHeight: notchHeight), side = ear + inset
        return CGRect(x: side, y: top, width: panel.width - side * 2, height: panel.height - top - inset)
    }

    static func panel(content: CGSize, notchHeight: CGFloat) -> CGSize {
        CGSize(width: content.width + (ear + inset) * 2, height: headerHeight(notchHeight: notchHeight) + content.height + inset)
    }
}
