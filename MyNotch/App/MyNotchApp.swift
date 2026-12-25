import SwiftUI

@main
struct MyNotchApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var loginItem = LoginItem(service: .live)

    var body: some Scene {
        MenuBarExtra("MyNotch", systemImage: "macbook") {
            LoginItemMenu(loginItem: loginItem)
            Button("MyNotch 종료") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 테스트 호스트로 실행될 때 실제 Spotify에 이벤트를 보내지 않도록 한다.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        // ponytail: 실행 시점의 화면만 사용. 화면 변경 대응은 S1-01, S1-06에서 추가.
        guard let geometry = NSScreen.screens.lazy.compactMap(NotchGeometry.init(screen:)).first else {
            NSLog("MyNotch: 노치가 있는 화면을 찾지 못해 패널을 표시하지 않음")
            return
        }
        let player = SpotifyPlayer(transport: .live)
        player.startObserving()
        notch = NotchController(geometry: geometry, player: player)
    }
}
