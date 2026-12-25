import SwiftUI

struct NotchView: View {
    static let tabBarHeight: CGFloat = 32

    let controller: NotchController

    private var state: NotchState { controller.state }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
                .contentShape(.rect)
                // 버튼이 먼저 클릭을 가져가므로 여기에는 빈 곳을 누른 클릭만 온다.
                .onTapGesture { controller.click() }
            content
                .frame(width: controller.frame.width, height: controller.frame.height, alignment: .top)
                .offset(x: controller.frame.minX - controller.windowFrame.minX)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .tint(controller.settings.accent.color)
        .environment(\.colorScheme, .dark)
        // 도형만 움직이고 내용은 제자리에 둔다.
        .animation(controller.animation) {
            $0.clipShape(NotchShape(
                frame: controller.frame, radius: state.isExpanded ? 20 : 8, window: controller.windowFrame))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("MyNotch")
        .accessibilityAction(named: "펼치기") { controller.click() }
    }

    @ViewBuilder
    private var content: some View {
        if state.isExpanded {
            Group {
                if state.isDropping {
                    dropTarget
                } else {
                    VStack(spacing: 0) {
                        tabBar
                        moduleContent
                            .frame(
                                width: NotchLayout.moduleContentSize.width,
                                height: NotchLayout.moduleContentSize.height)
                            .clipped()
                    }
                }
            }
            .padding(.top, controller.geometry?.idleFrame.height)
        } else {
            HStack(spacing: 0) {
                if let left = controller.wings.first { wing(left) }
                Color.clear.frame(width: controller.geometry?.idleFrame.width).allowsHitTesting(false)
                if let right = controller.wings.dropFirst().first { wing(right) }
            }
        }
    }

    @ViewBuilder
    private var moduleContent: some View {
        if let module = controller.registry.selected {
            module.expandedView.id(module.id)
        } else {
            ModuleMessage(title: "켜진 모듈이 없습니다", detail: "메뉴 막대의 MyNotch 메뉴 > 설정… > 모듈에서 켜 주세요")
        }
    }

    // MARK: 탭 막대

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(Array(controller.registry.enabled.enumerated()), id: \.element.id) { index, module in
                // 단축키는 ⌘1부터 ⌘9, ⌘0까지 열 개만 붙인다.
                tab(module, key: index < 10 ? String((index + 1) % 10) : nil)
            }
            Spacer(minLength: 8)
            // 펼친 동안에도 타이머 완료 같은 알림을 놓치지 않게 한다.
            if let notice = controller.notices.current {
                Label(notice.text, systemImage: notice.symbol).font(.caption)
            } else {
                Text(state == .pinned ? "Esc 또는 바깥 클릭으로 닫기" : "빈 곳을 클릭하면 고정")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .lineLimit(1)
        .frame(width: NotchLayout.moduleContentSize.width, height: Self.tabBarHeight)
    }

    private func tab(_ module: any NotchModule, key: String?) -> some View {
        let isSelected = controller.registry.selected?.id == module.id
        return Button { controller.select(module.id) } label: {
            Image(systemName: module.symbol)
                .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(0.6)))
                .frame(width: 34, height: 24)
                .background(.white.opacity(isSelected ? 0.15 : 0), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key.map { KeyboardShortcut(KeyEquivalent(Character($0))) })
        .help(key.map { "\(module.title) (⌘\($0))" } ?? module.title)
        .accessibilityLabel(module.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: 드롭과 접힌 상태

    private var dropTarget: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down").font(.largeTitle).foregroundStyle(.tint)
            Text("여기에 놓으면 \(controller.registry.fileDropModule?.title ?? "")에 추가됩니다").font(.headline)
            Text("원본 파일은 옮기거나 지우지 않습니다").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(.tint, style: .init(lineWidth: 2, dash: [8, 6]))
        }
        .padding([.horizontal, .bottom], 16)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private func wing(_ wing: Wing) -> some View {
        HStack(spacing: Wing.spacing) {
            Image(systemName: wing.content.symbol)
                .foregroundStyle(.tint)
                .frame(width: Wing.symbolWidth)
            if !wing.content.text.isEmpty {
                Text(verbatim: wing.content.text).font(Font(Wing.font)).lineLimit(1)
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, Wing.padding)
        .frame(width: wing.width)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        // 클릭은 바탕이 받아 노치를 펼친다.
        .allowsHitTesting(false)
    }
}

/// 화면 좌표로 움직이는 노치 모양. 창 크기는 즉시 바뀌므로, 창 좌표로 움직이면 시작 위치가 어긋난다.
private nonisolated struct NotchShape: Shape {
    var frame: CGRect
    var radius: CGFloat
    let window: CGRect

    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { .init(frame.animatableData, radius) }
        set { (frame.animatableData, radius) = (newValue.first, newValue.second) }
    }

    func path(in _: CGRect) -> Path {
        UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius).path(in: CGRect(
            x: frame.minX - window.minX, y: window.maxY - frame.maxY, width: frame.width, height: frame.height))
    }
}
