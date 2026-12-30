import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

struct ShelfView: View {
    let shelf: ShelfModule
    @State private var shareAnchor = NSView()

    var body: some View {
        if shelf.isShowingTools, let tools = shelf.tools {
            tools.view(shelf)
        } else {
            VStack(spacing: 10) {
                header
                switch shelf.part {
                case .files: files
                case .screenshots: ScreenshotsView(shelf: shelf, screenshots: shelf.screenshots)
                case .tidy: FolderTidyView(tidy: shelf.tidy)
                }
            }
        }
    }

    /// 화면 선택과 지금 할 일을 한 줄에 두어 목록이 차지할 높이를 남긴다.
    private var header: some View {
        @Bindable var shelf = shelf
        return HStack(spacing: 8) {
            Segments(label: L10n.tr("파일 보관함"), options: ShelfModule.Part.allCases.map { ($0, $0.title) }, selection: $shelf.part)
            switch shelf.part {
            case .files:
                if shelf.items.isEmpty || shelf.isUnreadable { Spacer(minLength: 0) } else { bar }
            case .screenshots:
                ShelfMessage(text: shelf.message).frame(maxWidth: .infinity, alignment: .trailing)
            case .tidy:
                FolderTidyControls(tidy: shelf.tidy)
            }
        }
        .frame(height: 28)
    }

    @ViewBuilder
    private var files: some View {
        if shelf.isUnreadable {
            ModuleMessage(
                symbol: "exclamationmark.triangle.fill", title: L10n.tr("저장된 목록을 읽지 못했습니다"),
                detail: shelf.message ?? L10n.tr("목록 파일은 그대로 있습니다. 다시 읽을 때까지 새 파일을 추가하지 않습니다")
            ) {
                Button(L10n.tr("다시 읽기")) { shelf.refresh() }
            }
        } else if shelf.items.isEmpty {
            ModuleMessage(
                symbol: "tray.and.arrow.down.fill", title: L10n.tr("파일이나 폴더를 여기에 놓으세요"),
                detail: shelf.message ?? L10n.tr("원본은 제자리에 그대로 있습니다"))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.white.opacity(0.28), style: .init(lineWidth: 1.5, dash: [6, 5]))
                }
                .accessibilityElement(children: .combine)
        } else {
            VStack(spacing: 6) {
                grid
                if let message = shelf.message, !message.isEmpty { ShelfMessage(text: message) }
            }
        }
    }

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // 몇 개 없으면 한 줄로 크게 보여 준다.
                if shelf.items.count <= 4 {
                    LazyVGrid(columns: Array(repeating: GridItem(spacing: 10), count: 4)) {
                        ForEach(shelf.items) {
                            ShelfTile(shelf: shelf, item: $0, preview: CGSize(width: 130, height: 160)).containerRelativeFrame(.vertical)
                        }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                        ForEach(shelf.items) {
                            ShelfTile(shelf: shelf, item: $0, preview: CGSize(width: 84, height: 50)).frame(height: 113)
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .fadesCutEdges()
            .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
            .onChange(of: shelf.items.last?.id) { _, last in
                if let last, shelf.selection.contains(last) { proxy.scrollTo(last) }
            }
        }
    }

    // MARK: 선택한 파일로 할 일

    private var bar: some View {
        HStack(spacing: 6) {
            if shelf.selection.isEmpty {
                status(shelf.items.count == 1 && L10n.isEnglish ? "1 item" : L10n.tr("%lld개", shelf.items.count))
                Button(L10n.tr("모두 선택")) { shelf.selectAll() }.buttonStyle(PillButtonStyle())
                Button(L10n.tr("목록 비우기")) { shelf.clear() }
                    .buttonStyle(PillButtonStyle())
                    .help(L10n.tr("파일은 삭제하지 않고 목록만 비웁니다"))
            } else {
                Button(L10n.tr("선택 해제"), systemImage: "xmark") { shelf.deselect() }
                    .buttonStyle(IconButtonStyle(quiet: true))
                    .help(L10n.tr("선택 해제"))
                status(L10n.tr("%lld개 선택", shelf.selection.count))
                Group { fileActions }.disabled(shelf.selectedURLs.isEmpty)
                Button(L10n.tr("앞으로 이동"), systemImage: "arrow.left") { shelf.moveSelectionUp() }
                    .help(L10n.tr("목록에서 앞으로 이동"))
                Button(L10n.tr("목록에서 제거"), systemImage: "minus") { shelf.removeSelection() }
                    .help(L10n.tr("목록에서 제거 (파일은 그대로 있습니다)"))
                if shelf.tools != nil {
                    Button(L10n.tr("도구")) { shelf.isShowingTools = true }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .disabled(shelf.selectedURLs.isEmpty)
                }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(IconButtonStyle())
    }

    @ViewBuilder
    private var fileActions: some View {
        let urls = shelf.selectedURLs
        Button(L10n.tr("열기"), systemImage: "arrow.up.forward") { shelf.open(urls) }.help(L10n.tr("열기"))
        Button(L10n.tr("Finder에서 보기"), systemImage: "folder") { shelf.reveal(urls) }.help(L10n.tr("Finder에서 보기"))
        Button(L10n.tr("복사"), systemImage: "doc.on.doc") { shelf.copy(urls) }.help(L10n.tr("파일 복사"))
        Button(L10n.tr("공유"), systemImage: "square.and.arrow.up") { SharePicker.shared.show(urls, from: shareAnchor) }
            .background(ShareAnchor(view: shareAnchor))
            .help(L10n.tr("공유 (AirDrop 등)"))
    }

    private func status(_ count: String) -> some View {
        Text(verbatim: count).font(.notchNumber).lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 4)
    }
}

/// 방금 한 일의 결과 한 줄.
struct ShelfMessage: View {
    let text: String?

    var body: some View {
        Text(verbatim: text ?? "")
            .font(.notchLabel)
            .foregroundStyle(Theme.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(text ?? "")
    }
}

private struct ShelfTile: View {
    let shelf: ShelfModule
    let item: ShelfItem
    let preview: CGSize

    var body: some View {
        let isSelected = shelf.selection.contains(item.id)
        VStack(spacing: 4) {
            FileIcon(url: item.url, size: preview)
                .frame(maxHeight: .infinity)
                .opacity(item.isMissing ? 0.35 : 1)
            Text(verbatim: item.name)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 27)
            HStack(spacing: 3) {
                if item.isMissing { Image(systemName: "exclamationmark.triangle.fill") }
                Text(verbatim: item.isMissing ? L10n.tr("찾을 수 없음") : item.detail)
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(item.isMissing ? AnyShapeStyle(.orange) : AnyShapeStyle(Theme.secondary))
            .lineLimit(1)
        }
        .padding(8)
        .card(isSelected ? Theme.selected : Theme.surface, radius: 14)
        .overlay {
            if isSelected { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.tint, lineWidth: 2) }
        }
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.black, .tint)
                    .padding(6)
            }
        }
        .overlay { ShelfTileMouse(shelf: shelf, id: item.id) }
        .help(item.isMissing ? L10n.tr("삭제됐거나 휴지통에 있거나 디스크가 연결되지 않았습니다") : item.path)
        // 키보드로 화면 전체를 조작하는 설정에서만 초점을 받는다.
        .focusable(interactions: .activate)
        .onKeyPress(.space) {
            shelf.click(item.id, modifiers: .command)
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.isMissing ? L10n.tr("%@, 찾을 수 없음", item.name) : "\(item.name), \(item.detail)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { shelf.click(item.id, modifiers: .command) }
    }
}

/// 파일의 미리보기나 아이콘. 자리가 좁으면 `size`보다 작게 그린다. 별도 프로세스에서 만들므로 큰 파일도 앱 메모리에 올리지 않는다.
struct FileIcon: View {
    let url: URL
    let size: CGSize
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: 4, style: .continuous))
            } else {
                Image(systemName: "doc.fill")
                    .font(.system(size: size.height * 0.5))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .frame(maxWidth: size.width, maxHeight: size.height)
        .task(id: url) { image = await Self.thumbnail(url, size: size) }
        .accessibilityHidden(true)
    }

    private nonisolated static func thumbnail(_ url: URL, size: CGSize) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 2, representationTypes: .all)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }
}

/// 칸의 클릭과 드래그. SwiftUI 드래그는 받는 쪽이 이동을 고를 수 있어, 복사만 허용하려고 AppKit을 쓴다.
private struct ShelfTileMouse: NSViewRepresentable {
    let shelf: ShelfModule
    let id: UUID

    func makeNSView(context: Context) -> ShelfTileMouseView { ShelfTileMouseView() }

    func updateNSView(_ view: ShelfTileMouseView, context: Context) {
        view.shelf = shelf
        view.id = id
    }
}

final class ShelfTileMouseView: NSView {
    var shelf: ShelfModule?
    var id = UUID()
    private var mouseDownEvent: NSEvent?
    private var selectsOnMouseUp = false

    // hover로 펼친 패널은 key가 아니므로, 없으면 첫 클릭이 전달되지 않는다.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let shelf else { return }
        mouseDownEvent = event
        let modifiers = event.modifierFlags.intersection([.command, .shift])
        // 여러 개를 선택한 채 끌 수 있도록, 이미 선택된 항목은 손을 뗄 때 하나만 남긴다.
        selectsOnMouseUp = modifiers.isEmpty && shelf.selection.contains(id)
        if !selectsOnMouseUp { shelf.click(id, modifiers: modifiers) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownEvent, let shelf, event.isDrag(from: start) else { return }
        mouseDownEvent = nil
        dragFiles(shelf.dragURLs(from: id), from: start, to: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard mouseDownEvent != nil, let shelf else { return }
        mouseDownEvent = nil
        if event.clickCount == 2 {
            shelf.open(shelf.dragURLs(from: id))
        } else if selectsOnMouseUp {
            shelf.click(id)
        }
    }
}

extension NSEvent {
    func isDrag(from start: NSEvent) -> Bool {
        hypot(locationInWindow.x - start.locationInWindow.x, locationInWindow.y - start.locationInWindow.y) > 4
    }
}

extension NSView {
    /// 파일을 복사로만 끌어낸다.
    func dragFiles(_ urls: [URL], from start: NSEvent, to event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let items = urls.map { url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data)
            item.setDraggingFrame(CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32), contents: icon)
            return item
        }
        guard !items.isEmpty else { return }
        beginDraggingSession(with: items, event: start, source: ShelfDragSource.shared)
    }
}

/// 끄는 동안 노치가 닫혀 칸이 사라져도 남아 있도록 뷰와 분리한다.
final class ShelfDragSource: NSObject, NSDraggingSource {
    static let shared = ShelfDragSource()

    /// 이동을 허용하지 않으므로 Finder에 놓아도 원본은 제자리에 있다.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
}
