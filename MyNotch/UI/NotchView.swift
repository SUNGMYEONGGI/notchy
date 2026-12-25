import SwiftUI

struct NotchView: View {
    let controller: NotchController
    let notchHeight: CGFloat

    var body: some View {
        UnevenRoundedRectangle(
            bottomLeadingRadius: controller.state.isExpanded ? 20 : 8,
            bottomTrailingRadius: controller.state.isExpanded ? 20 : 8
        )
        .fill(.black)
        .overlay {
            if controller.state.isExpanded {
                VStack(spacing: 8) {
                    MediaView(player: controller.player)
                    Text(controller.state == .pinned ? "Esc 또는 바깥 클릭으로 닫기" : "빈 곳을 클릭하면 고정")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.5))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.top, notchHeight)
            }
        }
        .contentShape(.rect)
        // 버튼이 먼저 클릭을 가져가므로 여기에는 빈 곳을 누른 클릭만 온다.
        .onTapGesture { controller.click() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("MyNotch")
    }
}
