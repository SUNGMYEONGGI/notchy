import SwiftUI
import UniformTypeIdentifiers

/// 선택한 파일의 종류에 맞는 작업을 보여 준다.
struct ToolsView: View {
    let shelf: ShelfModule
    @Bindable var tools: FileTools

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button("목록", systemImage: "chevron.left") { shelf.isShowingTools = false }
                Text(verbatim: title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            switch tools.phase {
            case .idle: menu(error: nil)
            case .failed(let message): menu(error: message)
            case .running(let progress): running(progress)
            case .cancelling: running(nil)
            case .finished(let urls): finished(urls)
            case .recognized(let text): recognized(text)
            }
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var urls: [URL] { shelf.selectedURLs }

    private var title: String {
        guard let first = urls.first else { return "선택한 파일이 없습니다" }
        return first.lastPathComponent + (urls.count > 1 ? " 외 \(urls.count - 1)개" : "")
    }

    // MARK: 작업 선택

    @ViewBuilder
    private func menu(error: String?) -> some View {
        if !urls.isEmpty, urls.allSatisfy({ $0.conforms(to: .pdf) }) {
            pdfMenu
        } else if !urls.isEmpty, urls.allSatisfy({ $0.conforms(to: .image) }) {
            imageMenu
        } else {
            ModuleMessage(title: "이 선택에 쓸 수 있는 도구가 없습니다", detail: "PDF끼리 또는 이미지끼리 선택해 주세요")
        }
        if let error {
            Text(verbatim: error).font(.caption).foregroundStyle(.orange).lineLimit(2)
        }
    }

    private var pdfMenu: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            if urls.count > 1 {
                row("합치기") {
                    Button("\(urls.count)개를 목록 순서대로 합치기") { run(.mergePDF) }
                }
            }
            row("회전") {
                Button("왼쪽 90°") { run(.rotatePDF(-90)) }
                Button("오른쪽 90°") { run(.rotatePDF(90)) }
                Button("180°") { run(.rotatePDF(180)) }
            }
            if urls.count == 1 {
                row("쪽 범위") {
                    TextField("예: 1-3, 5", text: $tools.pageRanges)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)
                        .accessibilityLabel("쪽 범위")
                        .onSubmit { run(.extractPDF(tools.pageRanges)) }
                    Button("한 파일로 추출") { run(.extractPDF(tools.pageRanges)) }
                    Button("범위마다 나누기") { run(.splitPDF(tools.pageRanges)) }
                }
                row("나누기") {
                    Button("한 쪽씩 새 폴더에 나누기") { run(.splitPDF(nil)) }
                }
            }
        }
    }

    private var imageMenu: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            row("변환") {
                Button("PNG로") { run(.convertImage(.png)) }
                Button("JPEG로") { run(.convertImage(.jpeg)) }
            }
            row("크기") {
                Text("긴 변")
                TextField("1600", text: $tools.longestEdge)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 64)
                    .accessibilityLabel("긴 변의 픽셀 수")
                    .onSubmit(resize)
                Text("px")
                Button("줄이기", action: resize).disabled(edge == nil)
            }
            if urls.count == 1 {
                row("글자") {
                    Button("이미지에서 글자 읽기") { tools.recognizeText(in: urls[0]) }
                }
            }
        }
    }

    private func row(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        GridRow {
            Text(verbatim: label).foregroundStyle(.secondary)
            HStack(spacing: 8, content: content)
        }
    }

    private var edge: Int? { Int(tools.longestEdge).flatMap { $0 > 0 ? $0 : nil } }

    private func resize() {
        if let edge { run(.resizeImage(edge)) }
    }

    private func run(_ operation: FileOperation) {
        tools.run(operation, on: urls) { shelf.refresh(adding: $0) }
    }

    // MARK: 진행과 결과

    private func running(_ progress: Double?) -> some View {
        VStack(spacing: 10) {
            if let progress, progress > 0 {
                ProgressView(value: min(progress, 1)).frame(width: 240)
            } else {
                ProgressView()
            }
            Text(progress == nil ? "취소하는 중" : "작업 중").font(.subheadline)
            Button("취소") { tools.cancel() }.disabled(progress == nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func finished(_ urls: [URL]) -> some View {
        VStack(spacing: 8) {
            if let first = urls.first {
                FileIcon(url: first, size: 80)
                Text(verbatim: first.lastPathComponent + (urls.count > 1 ? " 외 \(urls.count - 1)개" : ""))
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: "저장 위치: \((first.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack(spacing: 8) {
                Button("열기") { shelf.open(urls) }
                Button("Finder에서 보기") { shelf.reveal(urls) }
                Button("다른 작업") { tools.reset() }
            }
            if let message = shelf.message {
                Text(verbatim: "보관함: \(message)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func recognized(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                Text(verbatim: text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                Button("모두 복사") { tools.copy(text) }
                Button("다른 작업") { tools.reset() }
            }
        }
    }
}

private extension URL {
    /// 확장자로 판단해 디스크를 읽지 않는다.
    func conforms(to type: UTType) -> Bool { UTType(filenameExtension: pathExtension)?.conforms(to: type) ?? false }
}
