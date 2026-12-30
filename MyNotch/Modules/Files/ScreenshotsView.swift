import SwiftUI

struct ScreenshotsView: View {
    let shelf: ShelfModule
    let screenshots: Screenshots

    var body: some View {
        Group {
            switch screenshots.state {
            case .loading:
                Color.clear
            case .shots([]):
                ModuleMessage(
                    symbol: "camera.viewfinder", title: L10n.tr("스크린샷이 없습니다", en: "No screenshots"),
                    detail: L10n.tr("⇧⌘4로 찍으면 여기에 나타납니다", en: "Press ⇧⌘4 to take one and it appears here"))
            case .shots(let shots):
                grid(shots)
            case .denied:
                ModuleMessage(
                    symbol: "lock.fill", title: L10n.tr("스크린샷 폴더를 볼 권한이 없습니다", en: "No access to the screenshot folder"),
                    detail: L10n.tr("시스템 설정의 파일 및 폴더에서 MyNotch를 허용해 주세요", en: "Allow MyNotch under Files & Folders in System Settings")
                ) {
                    FolderAccessButton()
                    retry
                }
            case .missing(let path):
                ModuleMessage(
                    symbol: "questionmark.folder.fill", title: L10n.tr("스크린샷 폴더를 찾지 못했습니다", en: "Screenshot folder not found"),
                    detail: path
                ) { retry }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { screenshots.start() }
        .onDisappear { screenshots.stop() }
    }

    private var retry: some View {
        Button(L10n.tr("다시 확인", en: "Check Again")) { screenshots.start() }.buttonStyle(PillButtonStyle())
    }

    private func grid(_ shots: [Screenshots.Shot]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 10)], spacing: 10) {
                ForEach(shots) { ScreenshotTile(shelf: shelf, shot: $0).frame(height: 112) }
            }
        }
        .scrollIndicators(.never)
        .fadesCutEdges()
        .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

/// 거부된 폴더 권한은 시스템 설정에서만 다시 켤 수 있다.
struct FolderAccessButton: View {
    var body: some View {
        Button(L10n.tr("설정 열기", en: "Open Settings")) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_FilesAndFolders")!)
        }
    }
}

struct ScreenshotTile: View {
    let shelf: ShelfModule
    let shot: Screenshots.Shot
    @State var isHovering = false
    @State private var anchor = NSView()

    var body: some View {
        let time = shot.date.formatted(.relative(presentation: .named).locale(L10n.locale))
        VStack(spacing: 5) {
            FileIcon(url: shot.url, size: CGSize(width: 128, height: 76)).frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(verbatim: time)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
        }
        .padding(8)
        .card(isHovering ? Theme.selected : Theme.surface, radius: 14)
        .overlay { ScreenshotMouse(url: shot.url) { shelf.open([$0]) } }
        .overlay(alignment: .bottom) { actions }
        .background(ShareAnchor(view: anchor))
        .onHover { isHovering = $0 }
        .help(shot.url.lastPathComponent)
        .focusable(interactions: .activate)
        .onKeyPress(.space) {
            shelf.open([shot.url])
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(shot.url.lastPathComponent), \(time)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { shelf.open([shot.url]) }
        .accessibilityAction(named: L10n.tr("보관함에 추가", en: "Add to Shelf")) { shelf.refresh(adding: [shot.url]) }
        .accessibilityAction(named: L10n.tr("Finder에서 보기")) { shelf.reveal([shot.url]) }
        .accessibilityAction(named: L10n.tr("복사")) { shelf.copy([shot.url]) }
        .accessibilityAction(named: L10n.tr("공유")) { share() }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            action(L10n.tr("보관함에 추가", en: "Add to Shelf"), "tray.and.arrow.down") { shelf.refresh(adding: [shot.url]) }
            action(L10n.tr("Finder에서 보기"), "folder") { shelf.reveal([shot.url]) }
            action(L10n.tr("복사"), "doc.on.doc") { shelf.copy([shot.url]) }
            action(L10n.tr("공유"), "square.and.arrow.up", run: share)
        }
        .padding(3)
        .background(.black.opacity(0.92), in: .capsule)
        .padding(.bottom, 5)
        .opacity(isHovering ? 1 : 0)
        .allowsHitTesting(isHovering)
    }

    private func action(_ title: String, _ symbol: String, run: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: run)
            .labelStyle(.iconOnly)
            .buttonStyle(IconButtonStyle(size: 26))
            .help(title)
    }

    private func share() { SharePicker.shared.show([shot.url], from: anchor) }
}

/// 누르면 열고, 끌면 복사본을 내준다.
private struct ScreenshotMouse: NSViewRepresentable {
    let url: URL
    let open: (URL) -> Void

    func makeNSView(context: Context) -> ScreenshotMouseView { ScreenshotMouseView() }

    func updateNSView(_ view: ScreenshotMouseView, context: Context) {
        view.url = url
        view.open = open
    }
}

private final class ScreenshotMouseView: NSView {
    var url: URL?
    var open: (URL) -> Void = { _ in }
    private var mouseDownEvent: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { mouseDownEvent = event }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownEvent, let url, event.isDrag(from: start) else { return }
        mouseDownEvent = nil
        dragFiles([url], from: start, to: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard mouseDownEvent != nil, let url else { return }
        mouseDownEvent = nil
        open(url)
    }
}
