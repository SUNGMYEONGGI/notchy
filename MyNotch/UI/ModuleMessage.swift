import SwiftUI

/// 내용이 없거나 권한이 필요할 때 모듈 화면 가운데에 보여 주는 안내.
struct ModuleMessage<Actions: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 6) {
            Text(verbatim: title).font(.headline)
            if let detail {
                Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary)
            }
            actions.controlSize(.small).padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension ModuleMessage where Actions == EmptyView {
    init(title: String, detail: String? = nil) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}
