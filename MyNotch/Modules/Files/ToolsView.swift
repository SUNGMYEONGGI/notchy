import SwiftUI
import UniformTypeIdentifiers

/// 선택한 파일의 종류에 맞는 작업을 보여 준다. 왼쪽은 대상, 오른쪽은 작업이나 결과다.
struct ToolsView: View {
    let shelf: ShelfModule
    @Bindable var tools: FileTools

    var body: some View {
        HStack(spacing: 10) {
            source.frame(width: 164)
            Group {
                switch tools.phase(for: urls) {
                case .idle: menu(error: nil)
                case .failed(let message): menu(error: message)
                case .running(let progress): running(progress)
                case .cancelling: running(nil)
                case .finished(let urls, let skipped, let firstFrameOnly):
                    finished(urls, skipped: skipped, firstFrameOnly: firstFrameOnly)
                case .recognized(let text, let firstFrameOnly): recognized(text, firstFrameOnly: firstFrameOnly)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(PillButtonStyle())
    }

    private var urls: [URL] { shelf.selectedURLs }

    // MARK: 대상

    private var source: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { shelf.isShowingTools = false } label: {
                Label(L10n.tr("목록"), systemImage: "chevron.left")
            }
            let items = shelf.selectedItems.filter { !$0.isMissing }
            if items.count == 1 {
                VStack(spacing: 6) {
                    FileIcon(url: items[0].url, size: CGSize(width: 140, height: 84))
                    Text(verbatim: items[0].name)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                    Text(verbatim: items[0].detail).font(.notchLabel).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // 합칠 때 이 순서를 따르므로 번호를 함께 보여 준다.
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            HStack(spacing: 6) {
                                Text(verbatim: "\(index + 1)").font(.notchNumber).foregroundStyle(Theme.secondary)
                                FileIcon(url: item.url, size: CGSize(width: 22, height: 22)).frame(width: 22, height: 22)
                                Text(verbatim: item.name).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .fadesCutEdges()
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    // MARK: 작업 선택

    @ViewBuilder
    private func menu(error: String?) -> some View {
        VStack(spacing: 8) {
            if urls.isEmpty {
                ModuleMessage(
                    symbol: "wrench.and.screwdriver.fill", title: L10n.tr("선택한 파일이 없습니다"),
                    detail: L10n.tr("목록에서 파일을 골라 주세요", en: "Select files in the list"))
                    .card()
            } else if let kind = [UTType.pdf, .image, .movie, .audio, .zip].first(where: { kind in urls.allSatisfy { $0.conforms(to: kind) } }) {
                switch kind {
                case .pdf: pdfMenu
                case .image: imageMenu
                case .movie: videoMenu
                case .audio: audioMenu
                default: archiveMenu
                }
                row(L10n.tr("압축", en: "Compress"), L10n.tr("ZIP 파일 하나로", en: "Into one ZIP file"), symbol: "archivebox.fill") {
                    Button("ZIP") { run(.zip) }.accessibilityLabel(L10n.tr("ZIP으로 압축하기", en: "Compress to ZIP"))
                }
            } else {
                ModuleMessage(
                    symbol: "archivebox.fill", showsFace: false, title: L10n.tr("ZIP 파일 하나로 압축", en: "Compress into one ZIP"),
                    detail: L10n.tr("같은 종류끼리 고르면 다른 도구도 보입니다", en: "Select files of the same kind to see more tools")
                ) {
                    Button(L10n.tr("압축하기", en: "Compress")) { run(.zip) }
                }
                .card()
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.notchLabel)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .card(.orange.opacity(0.12), radius: 12)
                    .help(error)
            }
        }
    }

    @ViewBuilder
    private var pdfMenu: some View {
        if urls.count > 1 {
            row(L10n.tr("합치기"), L10n.tr("왼쪽에 적힌 순서대로"), symbol: "doc.on.doc.fill") {
                Button(L10n.tr("%lld개 합치기", urls.count)) { run(.mergePDF) }.buttonStyle(PillButtonStyle(prominent: true))
            }
        } else {
            row(L10n.tr("쪽 범위"), nil, symbol: "scissors") {
                TextField(L10n.tr("예: 1-3, 5"), text: $tools.pageRanges)
                    .notchField()
                    .frame(maxWidth: 160)
                    .accessibilityLabel(L10n.tr("쪽 범위"))
                    .onSubmit { run(.extractPDF(tools.pageRanges)) }
                Button(L10n.tr("추출")) { run(.extractPDF(tools.pageRanges)) }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .help(L10n.tr("적은 쪽을 새 파일 하나로 만듭니다"))
                Button(L10n.tr("범위마다 나누기")) { run(.splitPDF(tools.pageRanges)) }
                    .help(L10n.tr("범위 하나를 파일 하나로 만들어 새 폴더에 담습니다"))
            }
            row(L10n.tr("한 쪽씩 나누기"), L10n.tr("새 폴더에 담습니다"), symbol: "square.split.2x1.fill") {
                Button(L10n.tr("나누기")) { run(.splitPDF(nil)) }
            }
        }
        row(L10n.tr("회전"), L10n.tr("모든 쪽을 돌립니다"), symbol: "rotate.right.fill") {
            Button(L10n.tr("왼쪽 90°")) { run(.rotatePDF(-90)) }
            Button(L10n.tr("오른쪽 90°")) { run(.rotatePDF(90)) }
            Button("180°") { run(.rotatePDF(180)) }
        }
    }

    @ViewBuilder
    private var imageMenu: some View {
        row(L10n.tr("크기 줄이기"), L10n.tr("긴 변 기준"), symbol: "arrow.down.right.and.arrow.up.left") {
            TextField("1600", text: $tools.longestEdge)
                .notchField()
                .frame(width: 68)
                .accessibilityLabel(L10n.tr("긴 변의 픽셀 수"))
                .onSubmit(resize)
            Text("px").font(.notchBody).foregroundStyle(Theme.secondary)
            Button(L10n.tr("줄이기"), action: resize).buttonStyle(PillButtonStyle(prominent: true)).disabled(edge == nil)
        }
        row(L10n.tr("형식 바꾸기"), L10n.tr("새 파일로 저장합니다"), symbol: "photo.fill") {
            Button("PNG") { run(.convertImage(.png)) }.accessibilityLabel(L10n.tr("PNG로 바꾸기"))
            Button("JPEG") { run(.convertImage(.jpeg)) }.accessibilityLabel(L10n.tr("JPEG로 바꾸기"))
        }
        if urls.count == 1 {
            row(L10n.tr("글자 읽기"), L10n.tr("이미지 속 한글과 영어"), symbol: "text.viewfinder") {
                Button(L10n.tr("읽기")) { tools.recognizeText(in: urls[0]) }.accessibilityLabel(L10n.tr("이미지에서 글자 읽기"))
            }
        }
    }

    @ViewBuilder
    private var videoMenu: some View {
        row(L10n.tr("영상 바꾸기", en: "Convert"), "MP4 (H.264)", symbol: "film.fill") {
            Button("1080p") { run(.convertVideo(1080)) }
                .buttonStyle(PillButtonStyle(prominent: true))
                .accessibilityLabel(L10n.tr("1080p MP4로 바꾸기", en: "Convert to 1080p MP4"))
            Button("720p") { run(.convertVideo(720)) }.accessibilityLabel(L10n.tr("720p MP4로 바꾸기", en: "Convert to 720p MP4"))
        }
        row(L10n.tr("GIF 만들기", en: "Make GIF"), L10n.tr("최대 15초", en: "Up to 15 s"), symbol: "photo.stack.fill") {
            seconds(L10n.tr("시작", en: "Start"), $tools.gifStart, label: L10n.tr("GIF 시작 시간(초)", en: "GIF start time in seconds"))
            seconds(L10n.tr("길이", en: "Length"), $tools.gifLength, label: L10n.tr("GIF 길이(초)", en: "GIF length in seconds"))
            ForEach(MediaTools.GIF.widths, id: \.self) { width in
                Button("\(width)px") {
                    if let gif = gif(width: width) { run(.makeGIF(gif)) }
                }
                .disabled(gif(width: width) == nil)
                .accessibilityLabel(L10n.tr("너비 %lld픽셀 GIF 만들기", en: "Make a GIF %lld pixels wide", width))
            }
        }
        row(L10n.tr("소리만 저장", en: "Extract audio"), L10n.tr("새 파일로 저장합니다"), symbol: "waveform") {
            Button("M4A") { run(.convertAudio) }.accessibilityLabel(L10n.tr("소리를 M4A로 저장하기", en: "Save audio as M4A"))
        }
    }

    private func seconds(_ title: String, _ text: Binding<String>, label: String) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: title).font(.notchLabel).foregroundStyle(Theme.secondary).fixedSize()
            TextField("0", text: text).notchField().frame(width: 40).accessibilityLabel(label)
        }
    }

    /// 입력값이 숫자가 아니거나 길이가 한도를 넘으면 `nil`.
    private func gif(width: Int) -> MediaTools.GIF? {
        guard let start = Double(tools.gifStart), let length = Double(tools.gifLength), start >= 0, start.isFinite,
              length > 0, length <= MediaTools.GIF.maxLength else { return nil }
        return MediaTools.GIF(start: start, length: length, width: width)
    }

    private var audioMenu: some View {
        row(L10n.tr("형식 바꾸기"), L10n.tr("새 파일로 저장합니다"), symbol: "waveform") {
            Button("M4A") { run(.convertAudio) }
                .buttonStyle(PillButtonStyle(prominent: true))
                .accessibilityLabel(L10n.tr("M4A로 바꾸기", en: "Convert to M4A"))
        }
    }

    private var archiveMenu: some View {
        row(L10n.tr("압축 풀기", en: "Unzip"), L10n.tr("새 폴더에 담습니다"), symbol: "shippingbox.fill") {
            Button(L10n.tr("풀기", en: "Unzip")) { run(.unzip) }.buttonStyle(PillButtonStyle(prominent: true))
        }
    }

    private func row(_ title: String, _ detail: String?, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 30)
                .background(Theme.raised, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.system(size: 12.5, weight: .semibold))
                if let detail { Text(verbatim: detail).font(.notchLabel).foregroundStyle(Theme.secondary) }
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, 2)
            Spacer(minLength: 0)
            content()
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .card()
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
        VStack(spacing: 12) {
            if let progress, progress > 0 {
                Ring(progress: progress, lineWidth: 7)
                    .frame(width: 104, height: 104)
                    .overlay {
                        Text(verbatim: "\(Int(min(progress, 1) * 100))%").font(.hero(24))
                    }
            } else {
                ProgressView().frame(height: 60)
            }
            Text(verbatim: progress == nil ? L10n.tr("취소하는 중") : L10n.tr("작업 중")).font(.notchBody).foregroundStyle(Theme.secondary)
            Button(L10n.tr("취소")) { tools.cancel() }.disabled(progress == nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private func finished(_ urls: [URL], skipped: Int, firstFrameOnly: Int) -> some View {
        VStack(spacing: 4) {
            if let first = urls.first {
                FileIcon(url: first, size: CGSize(width: 160, height: 84)).padding(.bottom, 4)
                Label(
                    first.lastPathComponent + (urls.count > 1 ? L10n.tr(" 외 %lld개", urls.count - 1) : ""),
                    systemImage: "checkmark.circle.fill")
                    .font(.notchTitle)
                    .truncationMode(.middle)
                Text(verbatim: L10n.tr("저장 위치: %@", (first.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath))
                    .font(.notchLabel)
                    .foregroundStyle(Theme.secondary)
                    .truncationMode(.middle)
            }
            let notes = [
                skipped > 0 ? L10n.tr("이미 작은 이미지 %lld개는 건너뜀", skipped) : nil,
                firstFrameOnly > 0 ? L10n.tr("장면이 여럿인 이미지 %lld개는 첫 장면만 사용", firstFrameOnly) : nil,
                shelf.message.map { L10n.tr("보관함: %@", $0) },
            ].compactMap(\.self).joined(separator: " · ")
            if !notes.isEmpty {
                Text(verbatim: notes).font(.notchLabel).foregroundStyle(Theme.secondary).help(notes)
            }
            HStack(spacing: 8) {
                Button(L10n.tr("열기")) { shelf.open(urls) }.buttonStyle(PillButtonStyle(prominent: true))
                Button(L10n.tr("Finder에서 보기")) { shelf.reveal(urls) }
                Button(L10n.tr("다른 작업")) { tools.reset() }
            }
            .padding(.top, 8)
        }
        .lineLimit(1)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private func recognized(_ text: String, firstFrameOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                Text(verbatim: text)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fadesCutEdges()
            HStack(spacing: 8) {
                Button(L10n.tr("모두 복사")) { tools.copy(text) }.buttonStyle(PillButtonStyle(prominent: true))
                Button(L10n.tr("다른 작업")) { tools.reset() }
                if firstFrameOnly {
                    Text(verbatim: L10n.tr("첫 장면의 글자만 읽었습니다")).font(.notchLabel).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
        }
        .padding(12)
        .card()
    }
}

private extension URL {
    /// 확장자로 판단해 디스크를 읽지 않는다.
    func conforms(to type: UTType) -> Bool { UTType(filenameExtension: pathExtension)?.conforms(to: type) ?? false }
}
