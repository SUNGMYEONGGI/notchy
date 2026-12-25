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
    /// 펼친 노치의 내용. 영역은 `NotchLayout.moduleContentSize`이고 배경은 항상 검은색이다.
    var expandedView: AnyView { get }
    /// 설정 창의 모듈별 화면. 설정할 것이 없으면 `nil`.
    var settingsView: AnyView? { get }

    /// 모듈이 켜질 때 호출된다. `stop()` 뒤에 다시 불릴 수 있다.
    func start()
    /// 모듈이 꺼지거나 앱이 끝날 때 호출된다. 관찰과 타이머를 모두 멈춘다.
    func stop()
    /// 사용자가 노치를 펼쳐 이 모듈이 보이게 됐을 때 호출된다. 시스템 권한은 여기나 버튼 동작에서만 묻는다.
    func didOpen()
}

extension NotchModule {
    var compact: CompactContent? { nil }
    var settingsView: AnyView? { nil }
    func didOpen() {}
}

/// 노치에 놓은 파일을 받는 모듈.
protocol FileDropModule: NotchModule {
    func receive(_ urls: [URL])
}

/// 노치 한쪽에 들어가는 짧은 정보. 글자는 8자 안팎까지만 보인다.
struct CompactContent: Equatable {
    var symbol: String
    var text: String
}

enum NotchLayout {
    static let expandedSize = CGSize(width: 600, height: 300)
    /// 노치 높이, 탭 막대, 여백을 뺀 모듈 화면 크기.
    static let moduleContentSize = CGSize(width: 568, height: 212)
}
