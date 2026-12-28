import Foundation

/// 오늘 일정을 가로 막대 하나에 놓는 계산. 위치는 흐른 시간의 비율이라 23시간이나 25시간인 날에도 맞는다.
nonisolated struct DayTimeline {
    static let maxLanes = 3

    /// 막대가 보여 주는 시간. 평소에는 8시부터 20시까지다.
    let range: DateInterval
    let blocks: [(event: CalendarEvent, lane: Int)]
    let laneCount: Int
    /// 시각을 적을 자리.
    let marks: [Date]

    init(_ events: [CalendarEvent], now: Date, calendar: Calendar) {
        let day = calendar.dateInterval(of: .day, for: now)!
        let times = [now] + events.flatMap { [$0.start, $0.end] }.map { min(max($0, day.start), day.end) }
        let first = calendar.dateInterval(of: .hour, for: times.min()!)!
        let last = calendar.dateInterval(of: .hour, for: times.max()!)!
        let range = DateInterval(
            start: min(first.start, calendar.date(bySettingHour: 8, minute: 0, second: 0, of: now)!),
            end: max(times.max()! == last.start ? last.start : last.end, calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now)!))
        self.range = range

        var laneEnds: [Date] = []
        blocks = events.sorted { $0.start < $1.start }.map { event in
            // 길이가 0인 일정이 같은 시각의 다른 일정에 가려지지 않도록 1초는 차지한 것으로 본다.
            let end = max(event.end, event.start.addingTimeInterval(1))
            if let lane = laneEnds.firstIndex(where: { $0 <= event.start }) {
                laneEnds[lane] = end
                return (event, lane)
            }
            if laneEnds.count < Self.maxLanes {
                laneEnds.append(end)
            } else {
                laneEnds[Self.maxLanes - 1] = max(laneEnds[Self.maxLanes - 1], end)
            }
            return (event, laneEnds.count - 1)
        }
        laneCount = laneEnds.count

        let step = range.duration > 12 * 3600 ? 3 : 2
        marks = stride(from: 0, through: range.duration, by: 3600).reduce(into: []) { marks, offset in
            let date = range.start.addingTimeInterval(offset)
            guard calendar.component(.hour, from: date) % step == 0 else { return }
            // 서머타임으로 한 시간이 빠지거나 겹치면 간격이 좁아져 글자가 부딪친다.
            if let last = marks.last, date.timeIntervalSince(last) < Double(step) * 3600 { return }
            marks.append(date)
        }
    }

    func fraction(_ date: Date) -> Double {
        min(max(date.timeIntervalSince(range.start) / range.duration, 0), 1)
    }

    /// 길이가 0이어도 3pt로 보이고, 오른쪽 끝에서도 막대를 벗어나지 않는다.
    func frame(_ event: CalendarEvent, in width: Double) -> (x: Double, width: Double) {
        let start = fraction(event.start) * width
        let length = max(fraction(event.end) * width - start, 3)
        return (min(start, width - length), length)
    }
}
