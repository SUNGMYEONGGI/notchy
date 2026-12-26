import SwiftUI

struct NotchView: View {
    let controller: NotchController

    private var state: NotchState { controller.state }
    private var isPill: Bool { controller.geometry?.isPill == true }

    var body: some View {
        ZStack(alignment: .topLeading) {
            background
                .contentShape(.rect)
                // 버튼이 먼저 클릭을 가져가므로 여기에는 빈 곳을 누른 클릭만 온다.
                .onTapGesture { controller.click() }
            content
                .frame(width: controller.frame.width, height: controller.frame.height, alignment: .top)
                .offset(x: controller.frame.minX - controller.windowFrame.minX)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .tint(controller.settings.accent.color(for: state.isExpanded ? controller.registry.selected?.id : nil))
        .environment(\.colorScheme, .dark)
        .environment(\.locale, controller.settings.language.locale)
        .environment(controller)
        .id(controller.settings.language)
        // 도형만 움직이고 내용은 제자리에 둔다.
        .animation(controller.animation) {
            let shape = NotchShape(
                frame: controller.frame, radius: state.isExpanded ? 32 : isPill ? controller.frame.height / 2 : 9,
                ear: state.isExpanded && !isPill ? NotchLayout.ear : 0, isPill: isPill, window: controller.windowFrame)
            $0.clipShape(shape).overlay {
                // 어두운 화면 위에서도 아래쪽 경계가 보이게 한다. 떠 있는 알약은 둘레 전체가 보여야 한다.
                let top = Color.white.opacity(isPill ? 0.22 : 0)
                shape.stroke(LinearGradient(colors: [top, top, .white.opacity(0.22)], startPoint: .top, endPoint: .bottom))
                    .opacity(state.isExpanded || isPill ? 1 : 0)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("MyNotch")
        .accessibilityAction(named: L10n.tr("펼치기")) { controller.click() }
    }

    /// 위쪽은 노치와 이어지는 검은색이고 아래로 갈수록 밝아져 카드가 떠 보인다.
    private var background: some View {
        LinearGradient(
            stops: state.isExpanded
                ? [.init(color: .black, location: 0.08), .init(color: Theme.floor.mix(with: .black, by: 0.3), location: 0.45), .init(color: Theme.floor, location: 1)]
                : [.init(color: .black, location: 0)],
            startPoint: .top, endPoint: .bottom)
    }

    private var notchHeight: CGFloat { controller.geometry?.idleFrame.height ?? 0 }

    @ViewBuilder
    private var content: some View {
        if state.isExpanded {
            let area = NotchLayout.content(in: controller.frame.size, notchHeight: notchHeight)
            VStack(spacing: 0) {
                header.frame(height: area.minY)
                Group {
                    if state.isDropping { dropTarget } else { moduleContent }
                }
                .frame(width: area.width, height: area.height)
                .clipped()
            }
            .transition(.opacity)
        } else {
            HStack(spacing: 0) {
                if let left = controller.wings.first { wing(left) }
                if !isPill { Color.clear.frame(width: controller.geometry?.idleFrame.width).allowsHitTesting(false) }
                if let right = controller.wings.dropFirst().first { wing(right) }
            }
        }
    }

    @ViewBuilder
    private var moduleContent: some View {
        if let module = controller.registry.selected {
            module.expandedView.id(module.id)
        } else {
            ModuleMessage(
                symbol: "square.grid.2x2", title: L10n.tr("켜진 모듈이 없습니다"),
                detail: L10n.tr("메뉴 막대의 MyNotch 메뉴 > 설정… > 모듈에서 켜 주세요"))
        }
    }

    // MARK: 노치 양옆

    /// 노치에 가려지지 않는 양옆을 쓴다. 왼쪽은 탭, 오른쪽은 지금 보는 모듈 이름이나 알림과 고정 버튼.
    private var header: some View {
        HStack(spacing: 0) {
            tabs.frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: (isPill ? 0 : controller.geometry?.idleFrame.width ?? 0) + 16).allowsHitTesting(false)
            HStack(spacing: 8) {
                headline.frame(maxWidth: .infinity, alignment: .leading)
                pinButton
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, NotchLayout.ear + 10)
    }

    /// 펼친 동안에도 타이머 완료 같은 알림을 놓치지 않게 한다.
    @ViewBuilder
    private var headline: some View {
        if let notice = controller.notices.current {
            HStack(spacing: 5) {
                if controller.settings.showsCharacter, let mood = notice.mood {
                    NotchFace(mood: mood, width: Wing.faceWidth, gaze: CGSize(width: 0.8, height: 0))
                        .accessibilityRepresentation { Image(systemName: notice.symbol) }
                } else {
                    Image(systemName: notice.symbol).foregroundStyle(notice.priority == .alert ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                }
                if let level = notice.level { Meter(progress: level).frame(width: Wing.meterWidth) }
                Text(verbatim: notice.text)
            }
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Theme.raised, in: .capsule)
            .accessibilityElement(children: .combine)
        } else {
            Text(verbatim: state.isDropping ? L10n.tr("파일 놓기") : controller.registry.selected?.title ?? "MyNotch")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var pinButton: some View {
        let isPinned = state == .pinned || state == .dropping(from: .pinned)
        return Button { isPinned ? controller.dismiss() : controller.click() } label: {
            Image(systemName: isPinned ? "pin.fill" : "pin")
        }
        .buttonStyle(IconButtonStyle(size: 28))
        .help(isPinned ? L10n.tr("닫기 (Esc)") : L10n.tr("펼친 채로 고정"))
        .accessibilityLabel(isPinned ? L10n.tr("고정 해제하고 닫기") : L10n.tr("펼친 채로 고정"))
    }

    // MARK: 탭

    /// 노치 왼쪽에 들어가는 탭은 열 개까지다. 넘치면 아홉 개와 나머지를 담은 메뉴를 보여 준다.
    static func split<T>(_ tabs: [T], selected: (T) -> Bool) -> (shown: [T], more: [T]) {
        guard tabs.count > 10 else { return (tabs, []) }
        var shown = Array(tabs.prefix(9)), more = Array(tabs.dropFirst(9))
        // 메뉴에서 고른 탭은 마지막 자리에 보여 준다. 밀려난 탭은 메뉴 맨 앞으로 간다.
        if let current = more.first(where: selected) { shown[8] = current; more.insert(tabs[8], at: 0); more.removeAll(where: selected) }
        return (shown, more)
    }

    /// 자리가 남으면 고른 탭에 이름을 붙이고, 모듈이 많으면 아이콘을 좁힌다.
    private var tabs: some View {
        ViewThatFits(in: .horizontal) {
            tabBar(width: 30, showsTitle: true)
            tabBar(width: 26, showsTitle: true)
            tabBar(width: 26, showsTitle: false)
            tabBar(width: 23, showsTitle: false)
            tabBar(width: 20, showsTitle: false)
        }
        .animation(controller.animation == nil ? nil : .spring(duration: 0.25), value: controller.registry.selected?.id)
        .background { shortcuts }
    }

    private func tabBar(width: CGFloat, showsTitle: Bool) -> some View {
        let enabled = controller.registry.enabled
        let (shown, more) = Self.split(enabled) { $0.id == controller.registry.selected?.id }
        return HStack(spacing: 0) {
            ForEach(shown, id: \.id) { module in
                tab(module, key: key(for: module, in: enabled), width: width, showsTitle: showsTitle)
            }
            if !more.isEmpty { moreMenu(more, width: width) }
        }
        .padding(2)
        .background(Theme.surface, in: .capsule)
        .overlay { Capsule().strokeBorder(Theme.hairline).allowsHitTesting(false) }
    }

    /// ⌘1부터 ⌘9, ⌘0까지 앞의 열 개에만 붙인다.
    private func key(for module: any NotchModule, in enabled: [any NotchModule]) -> Int? {
        enabled.prefix(10).firstIndex { $0.id == module.id }.map { ($0 + 1) % 10 }
    }

    /// 메뉴 안에 숨은 탭도 단축키로 열 수 있게 버튼과 따로 둔다.
    private var shortcuts: some View {
        ForEach(Array(controller.registry.enabled.prefix(10).enumerated()), id: \.element.id) { index, module in
            Button("") { controller.select(module.id) }
                .keyboardShortcut(KeyEquivalent(Character(String((index + 1) % 10))))
        }
        .buttonStyle(.plain)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func moreMenu(_ modules: [any NotchModule], width: CGFloat) -> some View {
        Menu {
            ForEach(modules, id: \.id) { module in
                Button { controller.select(module.id) } label: { Label(module.title, systemImage: module.symbol) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondary)
                .frame(width: width, height: 26)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.tr("다른 탭"))
        .accessibilityLabel(L10n.tr("다른 탭"))
    }

    private func tab(_ module: any NotchModule, key: Int?, width: CGFloat, showsTitle: Bool) -> some View {
        let isSelected = controller.registry.selected?.id == module.id
        return Button { controller.select(module.id) } label: {
            HStack(spacing: 5) {
                Image(systemName: module.symbol)
                    .foregroundStyle(isSelected ? controller.settings.accent.color(for: module.id) : Theme.secondary)
                    // 여러 겹으로 된 기호도 한 가지 색으로 그린다.
                    .drawingGroup()
                if isSelected, showsTitle { Text(verbatim: module.title).fixedSize() }
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, isSelected && showsTitle ? 11 : 0)
            .frame(minWidth: width, minHeight: 26, maxHeight: 26)
            .background(isSelected ? Theme.selected : .clear, in: .capsule)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let context = controller.context {
                let isPinned = context.pinnedID == module.id
                Button(isPinned ? L10n.tr("탭 고정 해제") : L10n.tr("항상 이 탭으로 열기")) { context.pinnedID = isPinned ? nil : module.id }
            }
        }
        .help(key.map { "\(module.title) (⌘\($0))" } ?? module.title)
        .accessibilityLabel(module.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: 드롭과 접힌 상태

    private var dropTarget: some View {
        VStack(spacing: 12) {
            let showsFace = controller.settings.showsCharacter
            if showsFace { DropFace(controller: controller) }
            ModuleMessage(
                symbol: showsFace ? nil : "tray.and.arrow.down.fill", title: L10n.tr("여기에 놓기"),
                detail: L10n.tr("%@에 추가되고, 원본은 제자리에 그대로 있습니다", controller.registry.fileDropModule?.title ?? ""))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.tint.opacity(0.10), in: .rect(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.tint.opacity(0.7), style: .init(lineWidth: 1.5, dash: [6, 5]))
            }
            .tint(Theme.hue(controller.registry.fileDropModule?.id))
            .accessibilityElement(children: .combine)
    }

    private func wing(_ wing: Wing) -> some View {
        HStack(spacing: Wing.spacing) {
            if let image = wing.content.image {
                Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFill()
                    .frame(width: Wing.imageWidth, height: Wing.imageWidth)
                    .clipShape(.rect(cornerRadius: 4.5, style: .continuous))
            } else if let mood = wing.content.mood {
                NotchFace(mood: mood, width: Wing.faceWidth, gaze: CGSize(width: 0.8, height: 0))
                    .accessibilityRepresentation { Image(systemName: wing.content.symbol) }
            } else {
                Image(systemName: wing.content.symbol)
                    .foregroundStyle(.tint)
                    .frame(width: Wing.symbolWidth)
            }
            if let level = wing.content.level { Meter(progress: level).frame(width: Wing.meterWidth) }
            if !wing.content.text.isEmpty {
                Text(verbatim: wing.content.text).font(Font(Wing.font)).lineLimit(1).minimumScaleFactor(0.85)
            }
            if wing.content.isPlaying { Equalizer(color: controller.settings.accent.color(for: nil)) }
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
    /// 위쪽 양끝에서 바깥으로 휘어 화면 가장자리에 붙는 폭.
    var ear: CGFloat
    /// 화면 위쪽에 붙지 않고 네 모서리가 모두 둥근 모양.
    let isPill: Bool
    let window: CGRect

    var animatableData: AnimatablePair<CGRect.AnimatableData, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(frame.animatableData, .init(radius, ear)) }
        set { (frame.animatableData, radius, ear) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    func path(in _: CGRect) -> Path {
        let rect = CGRect(x: frame.minX - window.minX, y: window.maxY - frame.maxY, width: frame.width, height: frame.height)
        if isPill { return Path(roundedRect: rect, cornerRadius: min(radius, rect.height / 2, rect.width / 2)) }
        let left = rect.minX + ear, right = rect.maxX - ear
        return Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: left, y: rect.minY + ear), control: CGPoint(x: left, y: rect.minY))
            path.addArc(tangent1End: CGPoint(x: left, y: rect.maxY), tangent2End: CGPoint(x: right, y: rect.maxY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: right, y: rect.maxY), tangent2End: CGPoint(x: right, y: rect.minY), radius: radius)
            path.addLine(to: CGPoint(x: right, y: rect.minY + ear))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
            path.closeSubpath()
        }
    }
}
