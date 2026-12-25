enum NotchEvent {
    case pointerEntered
    case pointerExited
    case click
    case dismiss(pointerOverNotch: Bool)
}

enum NotchState {
    case idle
    /// hover로 펼친 상태. 키보드 포커스를 받지 않고, 포인터가 나가면 닫힌다.
    case hovering
    /// 클릭으로 고정한 상태. 키보드 포커스를 받고, Esc나 바깥 클릭으로 닫힌다.
    case pinned
    /// 포인터가 노치 위에 있을 때 닫은 상태. 포인터가 나갈 때까지 hover로 다시 펼치지 않는다.
    case suppressed

    var isExpanded: Bool { self == .hovering || self == .pinned }

    func next(_ event: NotchEvent) -> NotchState {
        switch (self, event) {
        case (.idle, .pointerEntered): .hovering
        case (.hovering, .pointerExited), (.suppressed, .pointerExited): .idle
        case (_, .click): .pinned
        case (.hovering, .dismiss(let overNotch)), (.pinned, .dismiss(let overNotch)):
            overNotch ? .suppressed : .idle
        default: self
        }
    }
}
