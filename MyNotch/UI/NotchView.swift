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
                VStack(spacing: 6) {
                    Text("MyNotch").font(.headline)
                    Text(controller.state == .pinned ? "Esc 또는 바깥 클릭으로 닫기" : "클릭하면 고정")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .foregroundStyle(.white)
                .padding(.top, notchHeight)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("MyNotch")
    }
}
