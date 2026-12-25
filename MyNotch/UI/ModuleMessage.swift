import SwiftUI

/// 내용이 없거나 권한이 필요할 때 모듈 화면 가운데에 보여 주는 안내.
struct ModuleMessage<Actions: View>: View {
    var symbol: String?
    let title: String
    var detail: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 5) {
            if let symbol {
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
    init(symbol: String? = nil, title: String, detail: String? = nil) {
        self.init(symbol: symbol, title: title, detail: detail) { EmptyView() }
    }
}
