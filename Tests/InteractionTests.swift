import AppKit
import SwiftUI
import Testing
@testable import MyNotch

struct ScrollAdjustmentTests {
    typealias Input = ScrollAdjustment.Input
    let up = CGSize(width: 0, height: 40)

    @Test func trackpadScrollStartedOnTheBarMovesTheValueUntilTheFingersLift() {
        var scroll = ScrollAdjustment(hoveredAt: 0)
        #expect(scroll.read(Input(phase: .mayBegin)) == .pass)
        #expect(scroll.read(Input(phase: .began)) == .begin)
        #expect(scroll.read(Input(phase: .changed, delta: up)) == .move(0.1))
        #expect(scroll.read(Input(phase: .stationary)) == .swallow)
        #expect(scroll.read(Input(phase: .ended)) == .end)
        #expect(scroll.read(Input(momentum: .changed, delta: up)) == .swallow, "관성으로는 바꾸지 않음")
    }

    /// 목록을 스크롤하는 도중에 막대가 포인터 밑으로 들어온 경우.
    @Test func scrollStartedElsewhereIsLeftToTheList() {
        var scroll = ScrollAdjustment(hoveredAt: 10)
        #expect(scroll.read(Input(phase: .changed, delta: up)) == .pass)
        #expect(scroll.read(Input(phase: .ended)) == .pass)
        #expect(scroll.read(Input(momentum: .changed, delta: up)) == .pass)

        func wheel(_ time: TimeInterval) -> Input { Input(delta: CGSize(width: 0, height: 1), isPrecise: false, time: time) }
        #expect(scroll.read(wheel(10.1)) == .pass)
        #expect(scroll.read(wheel(10.2)) == .pass, "계속 굴리는 중")
        #expect(scroll.read(wheel(10.5)) == .tick(0.05, isFirst: true), "쉬었다 새로 굴림")
        #expect(scroll.read(wheel(10.55)) == .tick(0.05, isFirst: false), "값을 다시 읽지 않고 이어서 더함")

        // 부드러운 휠은 시작 신호 없이 조금씩 온다.
        let smooth = Input(delta: CGSize(width: 0, height: 1), time: 10.6)
        #expect(scroll.read(smooth) == .tick(1 / ScrollAdjustment.travel, isFirst: false))
    }

    /// 자연스러운 스크롤을 켜든 끄든 손을 위나 오른쪽으로 움직이면 커진다.
    @Test(arguments: [
        (CGSize(width: 1, height: 40), false, 0.1), (CGSize(width: 1, height: -40), true, 0.1),
        (CGSize(width: -40, height: 1), false, 0.1), (CGSize(width: 40, height: 1), true, 0.1),
        (CGSize(width: 0, height: -40), false, -0.1), (CGSize(width: 0, height: 40), true, -0.1),
    ])
    func followsTheHand(delta: CGSize, isInverted: Bool, expected: Double) {
        var scroll = ScrollAdjustment(hoveredAt: 0)
        _ = scroll.read(Input(phase: .began))
        #expect(scroll.read(Input(phase: .changed, delta: delta, isInverted: isInverted)) == .move(expected))
    }
}

struct QuitShortcutTests {
    /// 노치 패널에서 누른 ⌘Q는 앱의 주 메뉴로 전달된다.
    @Test func mainMenuHasQuitWithoutAShortcut() async throws {
        func items(_ menu: NSMenu) -> [NSMenuItem] {
            menu.update()
            return menu.items.flatMap { [$0] + ($0.submenu.map(items) ?? []) }
        }
        try await waitUntil { NSApp.mainMenu.map { items($0).contains { $0.title == "MyNotch 종료" } } ?? false }
        let all = items(try #require(NSApp.mainMenu))
        #expect(!all.contains { $0.keyEquivalent.lowercased() == "q" && $0.keyEquivalentModifierMask == .command })
    }
}

struct EdgeFadeTests {
    @Test(arguments: [
        (0.0, 100.0, 100.0, Edge.Set()), (0, 100, 100.6, Edge.Set()), (0, 100, 180, .bottom), (80, 100, 180, .top), (40, 100, 180, .vertical),
        // 끝을 지나 당긴 동안.
        (-20, 100, 180, .bottom), (100, 100, 180, .top),
    ] as [(Double, Double, Double, Edge.Set)])
    func fadesOnlyTheSideThatIsCut(offset: Double, height: Double, content: Double, expected: Edge.Set) {
        #expect(Edge.Set.cut(visible: CGRect(x: 0, y: offset, width: 10, height: height), content: content) == expected)
    }
}
