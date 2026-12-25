enum NotchEvent: Equatable {
    /// 포인터가 노치 위에 지연 시간만큼 머물렀음.
    case pointerEntered
    case pointerExited
    /// 포인터는 가만히 있는데 노치가 넓어져 포인터를 덮음.
    case covered
    case click
    case dismiss(pointerOverNotch: Bool)
    case dragEntered
    case dragCancelled
    case dropped
}

/// 접힌 노치 옆에 정보를 표시하는 compact는 별도 상태가 아니다.
/// `idle`과 `suppressed` 모두에서 `NotchController.wings`가 있으면 표시한다.
indirect enum NotchState: Equatable {
    case idle
    /// hover로 펼친 상태. 키보드 포커스를 받지 않고, 포인터가 나가면 닫힌다.
    case hovering
    /// 클릭으로 고정한 상태. 키보드 포커스를 받고, Esc나 바깥 클릭으로 닫힌다.
    case pinned
    /// 포인터가 노치 위에 있을 때 닫은 상태. 포인터가 나갈 때까지 hover로 다시 펼치지 않는다.
    case suppressed
    /// 파일을 끌고 들어온 상태. 놓지 않고 나가면 `from`으로 돌아간다.
    case dropping(from: NotchState)

    /// 모듈 화면이 보이는 상태.
    var showsModule: Bool { self == .hovering || self == .pinned }
    var isDropping: Bool { if case .dropping = self { true } else { false } }
    var isExpanded: Bool { showsModule || isDropping }

    func next(_ event: NotchEvent) -> NotchState {
        switch (self, event) {
        case (.dropping(let previous), .dragCancelled): previous
        case (.dropping(let previous), .dropped): previous == .pinned ? .pinned : .hovering
        case (.dropping, _): self
        case (_, .dragEntered): .dropping(from: self)
        case (.idle, .pointerEntered): .hovering
        case (.idle, .covered): .suppressed
        case (.hovering, .pointerExited), (.suppressed, .pointerExited): .idle
        case (_, .click): .pinned
        case (.hovering, .dismiss(let overNotch)), (.pinned, .dismiss(let overNotch)):
            overNotch ? .suppressed : .idle
        default: self
        }
    }
}
