import SwiftUI

extension View {
    /// 세로 목록에서 잘린 쪽 가장자리를 흐리게 해 더 있다는 것을 보여 준다. 끝까지 스크롤한 쪽은 그대로 둔다.
    func fadesCutEdges() -> some View { modifier(EdgeFade()) }
}

private struct EdgeFade: ViewModifier {
    static let height: CGFloat = 14
    @State private var cut: Edge.Set = []

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Edge.Set.self) { Edge.Set.cut(visible: $0.visibleRect, content: $0.contentSize.height) } action: { cut = $1 }
            .mask {
                VStack(spacing: 0) {
                    fade(.top, from: .top, to: .bottom)
                    Color.black
                    fade(.bottom, from: .bottom, to: .top)
                }
            }
    }

    private func fade(_ edge: Edge.Set, from: UnitPoint, to: UnitPoint) -> some View {
        LinearGradient(colors: [cut.contains(edge) ? .clear : .black, .black], startPoint: from, endPoint: to).frame(height: Self.height)
    }
}

nonisolated extension Edge.Set {
    /// 1포인트보다 적게 남은 쪽은 반올림 오차로 보고 잘리지 않은 것으로 친다.
    static func cut(visible: CGRect, content height: CGFloat) -> Edge.Set {
        var edges: Edge.Set = []
        if visible.minY > 1 { edges.insert(.top) }
        if visible.maxY < height - 1 { edges.insert(.bottom) }
        return edges
    }
}
