import SwiftUI
import Testing
@testable import MyNotch

struct FaceTests {
    @Test func resultsAndAlertsGetAFaceButDeviceNoticesKeepTheirSymbol() {
        func mood(_ symbol: String, _ priority: Notice.Priority = .status, id: String = "n", level: Double? = nil) -> FaceMood? {
            Notice(id: id, symbol: symbol, text: "", priority: priority, level: level).mood
        }
        #expect(mood("checkmark.circle.fill") == .happy)
        #expect(mood("bell.fill", .alert, id: "timer") == .happy)
        #expect(mood("exclamationmark.triangle.fill", .alert) == .worried)
        #expect(mood("xmark.circle.fill", .alert) == .worried)
        #expect(mood("calendar", .alert) == .wide)
        #expect(mood("bolt.fill") == nil)
        #expect(mood("speaker.wave.2.fill", .alert, level: 0.5) == nil)
    }

    @Test func turningTheCharacterOffRestoresTheSymbolAndWidth() {
        let timer = CompactContent(symbol: "timer", text: "24:59", mood: .focus)
        let plain = CompactContent(symbol: "timer", text: "24:59")
        #expect(Wing.choose(notice: nil, modules: [timer], showsCharacter: false) == Wing.choose(notice: nil, modules: [plain]))
        let extra = Wing.faceWidth - Wing.symbolWidth
        #expect(Wing.choose(notice: nil, modules: [timer])[0].width == Wing.choose(notice: nil, modules: [plain])[0].width + extra)
        // 긴 알림도 표정 때문에 글자 자리가 줄지 않는다.
        let long = Notice(id: "n", symbol: "calendar", text: String(repeating: "긴 알림 ", count: 20), priority: .alert)
        #expect(Wing.choose(notice: long, modules: [])[0].width == 170 + extra)
    }

    @Test func eyesPointAtTheFile() {
        let eye = CGPoint(x: 100, y: 100)
        #expect(DropFace.gaze(from: eye, to: eye) == .zero)
        #expect(DropFace.gaze(from: eye, to: CGPoint(x: 500, y: 100)) == CGSize(width: 1, height: 0))
        #expect(DropFace.gaze(from: eye, to: CGPoint(x: 100, y: 0)) == CGSize(width: 0, height: -1))
        #expect(DropFace.gaze(from: eye, to: CGPoint(x: 130, y: 100)).width == 0.5)
    }
}
