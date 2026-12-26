import SwiftUI

/// 내용이 없거나 권한이 필요할 때 모듈 화면 가운데에 보여 주는 안내.
struct ModuleMessage<Actions: View>: View {
    var symbol: String?
    /// 빈 화면이 아니라 할 일을 안내할 때는 끈다.
    var showsFace = true
    let title: String
    var detail: String?
    @ViewBuilder var actions: Actions
    /// 노치 밖에서 그릴 때는 없다.
    @Environment(NotchController.self) private var controller: NotchController?

    private var mood: FaceMood {
        ["exclamationmark", "lock", "video.slash", "calendar.badge.lock", "questionmark"].contains { symbol?.hasPrefix($0) == true } ? .worried : .open
    }

    var body: some View {
        VStack(spacing: 5) {
            if symbol != nil, showsFace, controller?.settings.showsCharacter == true {
                NotchFace(mood: mood, width: 64, gaze: CGSize(width: 0, height: 0.6))
                    .frame(height: 44)
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 52, height: 52)
                    .background(.tint.opacity(0.14), in: .circle)
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
            }
            Text(verbatim: title).font(.notchTitle)
            if let detail {
                Text(verbatim: detail).font(.notchBody).foregroundStyle(Theme.secondary)
            }
            HStack(spacing: 8) { actions }.buttonStyle(PillButtonStyle(prominent: true)).padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension ModuleMessage where Actions == EmptyView {
    init(symbol: String? = nil, showsFace: Bool = true, title: String, detail: String? = nil) {
        self.init(symbol: symbol, showsFace: showsFace, title: title, detail: detail) { EmptyView() }
    }
}
