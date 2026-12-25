import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

struct ShelfView: View {
    let shelf: ShelfModule

    var body: some View {
        if shelf.isShowingTools, let tools = shelf.tools {
            tools.view(shelf)
        } else {
            VStack(spacing: 6) {
                if shelf.items.isEmpty {
                    ModuleMessage(
                        title: "보관한 파일이 없습니다",
                        detail: "파일이나 폴더를 노치에 놓으면 목록에 보관합니다. 원본은 그대로 있습니다")
                } else {
                    header
                    list
                }
                if let message = shelf.message {
                    Text(verbatim: message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(verbatim: shelf.selection.isEmpty ? "\(shelf.items.count)개" : "\(shelf.selection.count)개 선택")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Group {
                if shelf.tools != nil {
                    Button("도구") { shelf.isShowingTools = true }
                }
                Button("열기") { shelf.open(shelf.selectedURLs) }
                Button("Finder에서 보기") { shelf.reveal(shelf.selectedURLs) }
            }
            .disabled(shelf.selectedURLs.isEmpty)
            Group {
                Button("위로 이동", systemImage: "arrow.up") { shelf.moveSelectionUp() }
                    .labelStyle(.iconOnly)
                    .help("위로 이동")
                Button("목록에서 제거") { shelf.removeSelection() }
            }
            .disabled(shelf.selection.isEmpty)
            Button("목록 비우기") { shelf.clear() }
                .help("파일은 삭제하지 않고 목록만 비웁니다")
        }
        .controlSize(.small)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shelf.items) { row($0) }
                }
            }
            .onChange(of: shelf.items.last?.id) { _, last in
                if let last, shelf.selection.contains(last) { proxy.scrollTo(last) }
            }
        }
    }

    private func row(_ item: ShelfItem) -> some View {
        let isSelected = shelf.selection.contains(item.id)
        return HStack(spacing: 8) {
            FileIcon(url: item.url, size: 20)
            Text(verbatim: item.name).truncationMode(.middle).layoutPriority(1)
            Spacer(minLength: 8)
            Text(verbatim: item.isMissing ? "찾을 수 없음" : item.folder)
                .font(.caption)
                .foregroundStyle(item.isMissing ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .truncationMode(.head)
        }
        .lineLimit(1)
        .opacity(item.isMissing ? 0.6 : 1)
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(isSelected ? AnyShapeStyle(.white.opacity(0.18)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
        .overlay { ShelfRowMouse(shelf: shelf, id: item.id) }
        .help(item.isMissing ? "삭제됐거나 휴지통에 있거나 디스크가 연결되지 않았습니다" : item.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.isMissing ? "\(item.name), 찾을 수 없음" : item.name)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { shelf.click(item.id, modifiers: .command) }
    }
}

/// 파일의 미리보기나 아이콘. 별도 프로세스에서 만들므로 큰 파일도 앱 메모리에 올리지 않는다.
struct FileIcon: View {
    let url: URL
    let size: CGFloat
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
            } else {
                Image(systemName: "doc").foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .task(id: url) { image = await Self.thumbnail(url, size: size) }
        .accessibilityHidden(true)
    }

    private nonisolated static func thumbnail(_ url: URL, size: CGFloat) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: size, height: size), scale: 2, representationTypes: .all)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }
}

/// 행의 클릭과 드래그. SwiftUI 드래그는 받는 쪽이 이동을 고를 수 있어, 복사만 허용하려고 AppKit을 쓴다.
private struct ShelfRowMouse: NSViewRepresentable {
    let shelf: ShelfModule
    let id: UUID

    func makeNSView(context: Context) -> ShelfRowMouseView { ShelfRowMouseView() }

    func updateNSView(_ view: ShelfRowMouseView, context: Context) {
        view.shelf = shelf
        view.id = id
    }
}

final class ShelfRowMouseView: NSView {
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
        guard let start = mouseDownEvent, let shelf,
              hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y) > 4
        else { return }
        mouseDownEvent = nil
        let items = shelf.dragURLs(from: id).map { url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data)
            let point = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32), contents: icon)
            return item
        }
        guard !items.isEmpty else { return }
        beginDraggingSession(with: items, event: start, source: ShelfDragSource.shared)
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

/// 끄는 동안 노치가 닫혀 행이 사라져도 남아 있도록 뷰와 분리한다.
final class ShelfDragSource: NSObject, NSDraggingSource {
    static let shared = ShelfDragSource()

    /// 이동을 허용하지 않으므로 Finder에 놓아도 원본은 제자리에 있다.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
}
