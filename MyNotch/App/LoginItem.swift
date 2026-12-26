import ServiceManagement
import SwiftUI

/// 시스템의 로그인 항목과 주고받는 부분. 테스트에서 실제 설정을 바꾸지 않도록 클로저로 받는다.
struct LoginItemService {
    let status: () -> SMAppService.Status
    let register: () throws -> Void
    let unregister: () throws -> Void

    static let live = LoginItemService(
        status: { SMAppService.mainApp.status },
        register: { try SMAppService.mainApp.register() },
        unregister: { try SMAppService.mainApp.unregister() })
}

/// 상태는 시스템에만 있고, 여기에는 메뉴를 마지막으로 열었을 때 읽은 값만 둔다.
@Observable
final class LoginItem: NSObject {
    private var status = SMAppService.Status.notRegistered
    private(set) var errorCode: Int?

    @ObservationIgnored private let service: LoginItemService

    init(service: LoginItemService) {
        self.service = service
        super.init()
        // 메뉴 안의 onAppear는 처음 열 때만, onReceive는 두 번째부터만 불려서 여기서 직접 받는다.
        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh), name: NSMenu.didBeginTrackingNotification, object: nil)
    }

    /// 등록은 됐지만 시스템 설정에서 허용하지 않아 실행되지 않는 상태.
    var needsApproval: Bool { status == .requiresApproval }

    /// 허용 대기 중에도 등록은 되어 있으므로 켜짐으로 보고, 끄면 등록을 해제한다.
    /// 한 번도 등록하지 않은 앱의 상태는 `notRegistered`가 아니라 `notFound`로 온다.
    var isOn: Bool {
        get { status == .enabled || needsApproval }
        set {
            var failure: Int?
            do {
                try newValue ? service.register() : service.unregister()
            } catch {
                failure = (error as NSError).code
            }
            status = service.status()
            // 허용 대기나 중복 등록처럼 오류가 와도 원하는 상태가 됐으면 실패가 아니다.
            errorCode = isOn == newValue ? nil : failure
        }
    }

    @objc func refresh() {
        let current = service.status()
        // 토글을 누르면 메뉴가 닫히므로, 다시 열었을 때 보이도록 상태가 그대로면 오류를 남겨 둔다.
        guard current != status else { return }
        status = current
        errorCode = nil
    }
}

struct LoginItemMenu: View {
    @Bindable var loginItem: LoginItem

    var body: some View {
        Toggle(L10n.tr("로그인 시 실행"), isOn: $loginItem.isOn)
        if loginItem.needsApproval {
            Button(L10n.tr("시스템 설정에서 허용 필요…")) { SMAppService.openSystemSettingsLoginItems() }
        }
        if let code = loginItem.errorCode {
            Text(verbatim: L10n.tr("변경하지 못했습니다 (오류 코드 %lld)", code))
        }
    }
}
