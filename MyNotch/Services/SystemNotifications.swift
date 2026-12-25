import Foundation
import UserNotifications

/// macOS 알림 센터로 보내는 알림. 노치가 보이지 않을 때도 닿는다.
/// 테스트에서 실제 권한 창이 뜨지 않도록 클로저로 받는다.
struct SystemNotifications {
    /// 묻지 않고 확인만 한다. 아직 물은 적이 없으면 `nil`.
    let isAllowed: @MainActor () async -> Bool?
    /// 처음 부를 때만 권한 창이 뜬다. 허용되지 않았으면 `false`.
    let authorize: @MainActor () async -> Bool
    /// 같은 `id`로 다시 보내면 이전 알림을 대체한다. 소리는 내지 않는다.
    let notify: @MainActor (_ id: String, _ title: String, _ body: String) async throws -> Void

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!

    /// 테스트 호스트는 실제 앱과 번들 ID가 같아 사용자의 권한을 건드리므로 아무 일도 하지 않는다.
    static let live = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        ? system : SystemNotifications(isAllowed: { false }, authorize: { false }, notify: { _, _, _ in })

    private static let system = SystemNotifications(
        isAllowed: {
            switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
            case .notDetermined: nil
            case .denied: false
            default: true
            }
        },
        authorize: { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false },
        notify: { id, title, body in
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let center = UNUserNotificationCenter.current()
            center.delegate = presenter
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        })

    private nonisolated static let presenter = Presenter()

    /// 이 앱이 활성 상태면 macOS가 배너를 숨긴다. 설정 창을 보고 있을 때도 알림이 보이게 한다.
    private nonisolated final class Presenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
        func userNotificationCenter(
            _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
        ) {
            completionHandler([.banner, .list])
        }
    }
}
