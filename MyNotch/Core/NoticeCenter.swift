import Foundation

/// 노치에 잠깐 표시하는 알림. 노치를 자동으로 펼치지는 않는다.
struct Notice: Equatable {
    enum Priority: Int, Comparable {
        /// 충전 시작 같은 상태 변화.
        case status
        /// 타이머 완료나 오류처럼 놓치면 안 되는 알림.
        case alert

        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    /// 같은 id로 다시 보내면 이전 알림을 대체한다.
    var id: String
    var symbol: String
    var text: String
    var priority = Priority.status
    var duration: TimeInterval = 4
    /// 볼륨처럼 양을 보여 줄 때만 쓴다. 0에서 1 사이.
    var level: Double?
}

/// 모듈이 보낸 알림 중 지금 표시할 하나를 고른다.
@Observable
final class NoticeCenter {
    private(set) var current: Notice?

    @ObservationIgnored private var active: [(notice: Notice, expiresAt: Date)] = []
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var expiry: Task<Void, Never>?

    init(now: @escaping () -> Date = Date.init) { self.now = now }

    func post(_ notice: Notice) {
        active.removeAll { $0.notice.id == notice.id }
        active.append((notice, now().addingTimeInterval(notice.duration)))
        update()
    }

    func cancel(id: String) {
        active.removeAll { $0.notice.id == id }
        update()
    }

    /// 만료된 알림을 지우고 우선순위가 가장 높은 알림을 고른다. 같으면 나중에 온 것이 이긴다.
    func update() {
        expiry?.cancel()
        let time = now()
        active.removeAll { $0.expiresAt <= time }
        current = active.enumerated().max {
            ($0.element.notice.priority, $0.offset) < ($1.element.notice.priority, $1.offset)
        }?.element.notice

        guard let next = active.map(\.expiresAt).min() else { return }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSince(time)))
            guard !Task.isCancelled, let self else { return }
            // 기다리는 동안 시계가 뒤로 가도 정한 시간이 지났으면 지운다.
            active.removeAll { $0.expiresAt <= next }
            update()
        }
    }
}
