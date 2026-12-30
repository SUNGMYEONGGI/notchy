import AppKit
import SwiftUI

/// macOS 공유 메뉴. 고르는 동안 노치가 닫히지 않도록 열려 있는지를 함께 알린다.
/// 공유 화면이 자식 창으로 뜬다는 보장은 없어서 창 목록 대신 delegate로 확인한다.
final class SharePicker: NSObject, NSSharingServicePickerDelegate {
    static let shared = SharePicker()

    /// 서비스를 고르거나 취소하면 `false`. 고른 뒤의 전송 창은 노치와 상관없는 별도 창이다.
    var isOpen: Bool { picker != nil }
    /// 화면에 떠 있는 동안 붙잡아 둔다.
    private var picker: NSSharingServicePicker?

    func show(_ urls: [URL], from anchor: NSView) {
        guard !urls.isEmpty, anchor.window != nil else { return }
        picker?.close()
        let picker = NSSharingServicePicker(items: urls)
        picker.delegate = self
        self.picker = picker
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    func close() {
        picker?.close()
        picker = nil
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        // 새로 연 뒤에 늦게 온 이전 메뉴의 취소는 무시한다.
        if sharingServicePicker === picker { picker = nil }
    }
}

/// 공유 메뉴가 붙을 자리. 버튼 뒤에 깐다.
struct ShareAnchor: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}
