import AppKit
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum FileOperation: Equatable, Sendable {
    case mergePDF
    case rotatePDF(Int)
    case extractPDF(String)
    /// `nil`이면 한 쪽씩 나눈다.
    case splitPDF(String?)
    case convertImage(UTType)
    case resizeImage(Int)
    case zip
    case unzip
    /// 세로 픽셀 수. 720이나 1080이다.
    case convertVideo(Int)
    case convertAudio
    case makeGIF(MediaTools.GIF)

    /// 작업마다 새로 쓰는 임시 폴더의 위치.
    static func workFolder(in parent: URL = FileManager.default.temporaryDirectory) -> URL {
        parent.appending(path: "MyNotch-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    /// 원본은 읽기만 하고 새 파일을 만든다. 실패하거나 취소되면 아무것도 남기지 않는다.
    /// `skipped`는 할 일이 없어 건너뛴 파일의 수다. 모두 건너뛰면 결과가 없으므로 실패다.
    @concurrent func run(
        on urls: [URL], fallback: URL, in folder: URL = workFolder(), progress: @escaping @Sendable (Double) -> Void
    ) async throws -> (results: [URL], skipped: Int, firstFrameOnly: Int) {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { ToolOutput.remove(folder) }

        if self == .mergePDF {
            return (try ToolOutput.publish([PDFTools.merge(urls, in: folder, progress: progress)], fallback: fallback), 0, 0)
        }
        if self == .zip {
            return (try ToolOutput.publish([await ArchiveTools.zip(urls, in: folder)], fallback: fallback), 0, 0)
        }
        var skipped = 0, firstFrameOnly = 0
        var outputs: [ToolOutput] = []
        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            let done = Double(index), total = Double(urls.count)
            let step: @Sendable (Double) -> Void = { progress((done + $0) / total) }
            defer { step(1) }
            do {
                switch self {
                case .mergePDF, .zip: preconditionFailure()
                case .unzip: outputs.append(try await ArchiveTools.unzip(url, in: folder))
                case .convertVideo(let height):
                    outputs.append(try await MediaTools.convertVideo(url, height: height, in: folder, progress: step))
                case .convertAudio: outputs.append(try await MediaTools.convertAudio(url, in: folder, progress: step))
                case .makeGIF(let options): outputs.append(try await MediaTools.makeGIF(url, options, in: folder, progress: step))
                case .rotatePDF(let degrees):
                    try autoreleasepool { outputs.append(try PDFTools.rotate(url, by: degrees, in: folder, progress: step)) }
                case .extractPDF(let pages):
                    try autoreleasepool { outputs.append(try PDFTools.extract(url, pages: pages, in: folder, progress: step)) }
                case .splitPDF(let ranges):
                    try autoreleasepool { outputs.append(try PDFTools.split(url, ranges: ranges, in: folder, progress: step)) }
                case .convertImage(let type):
                    try autoreleasepool { outputs += try ImageTools.convert(url, to: type, in: folder) }
                    firstFrameOnly += ImageTools.usesFirstFrameOnly(url) ? 1 : 0
                case .resizeImage(let edge):
                    try autoreleasepool { outputs += try ImageTools.resize(url, longestEdge: edge, in: folder) }
                    firstFrameOnly += ImageTools.usesFirstFrameOnly(url) ? 1 : 0
                }
            } catch let error as ToolError where error.isSkippable && urls.count > 1 {
                skipped += 1
            }
        }
        guard !outputs.isEmpty else { throw ToolError(L10n.tr("이미지 %lld개가 모두 이미 그 크기 이하입니다. 더 작은 값을 입력해 주세요", skipped)) }
        return (try ToolOutput.publish(outputs, fallback: fallback), skipped, firstFrameOnly)
    }
}

/// 선택한 파일로 하는 작업 하나의 진행 상태. 노치를 닫아도 작업과 입력값은 유지된다.
@Observable
final class FileTools {
    enum Phase: Equatable {
        case idle
        case running(progress: Double)
        /// 저장 중에는 바로 멈출 수 없어 잠시 이 상태로 있는다.
        case cancelling
        /// `firstFrameOnly`는 여러 장면 중 첫 장면만 쓴 이미지의 수다.
        case finished([URL], skipped: Int = 0, firstFrameOnly: Int = 0)
        case recognized(String, firstFrameOnly: Bool = false)
        case failed(String)
    }

    var phase = Phase.idle
    var pageRanges = ""
    var longestEdge = "1600"
    /// GIF로 만들 구간. 초 단위다.
    var gifStart = "0"
    var gifLength = "5"

    @ObservationIgnored private let notices: NoticeCenter?
    @ObservationIgnored private let fallback: URL
    @ObservationIgnored private let temporary: URL
    @ObservationIgnored private let copyText: (String) -> Void
    @ObservationIgnored private let recognize: @Sendable (URL) async throws -> String
    @ObservationIgnored private var task: Task<Void, Never>?
    /// 마지막 작업의 대상.
    @ObservationIgnored private var target: [URL]?
    /// 실행 중인 파일 작업의 임시 폴더. 작업은 다른 것을 모두 치운 뒤 마지막으로 이 폴더를 지운다.
    @ObservationIgnored private var workFolder: URL?

    init(
        notices: NoticeCenter? = nil,
        fallback: URL = .downloadsDirectory,
        temporary: URL = FileManager.default.temporaryDirectory,
        copy: @escaping (String) -> Void = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString($0, forType: .string)
        },
        recognize: @escaping @Sendable (URL) async throws -> String = { try await ImageTools.recognizeText($0) }
    ) {
        self.notices = notices
        self.fallback = fallback
        self.temporary = temporary
        copyText = copy
        self.recognize = recognize
    }

    var isBusy: Bool { task != nil }

    /// `completion`은 결과 파일이 생겼을 때만 불린다.
    func run(_ operation: FileOperation, on urls: [URL], completion: @escaping ([URL]) -> Void) {
        let folder = FileOperation.workFolder(in: temporary)
        start(isOCR: false, on: urls, workFolder: folder) { [fallback] in
            let (results, skipped, firstFrameOnly) = try await operation.run(on: urls, fallback: fallback, in: folder) { value in
                Task { @MainActor in self.advance(to: value) }
            }
            completion(results)
            return .finished(results, skipped: skipped, firstFrameOnly: firstFrameOnly)
        }
    }

    func recognizeText(in url: URL) {
        start(isOCR: true, on: [url]) { [recognize] in
            let text = try await recognize(url)
            let firstFrameOnly = await Self.usesFirstFrameOnly(url)
            guard text.isEmpty else { return .recognized(text, firstFrameOnly: firstFrameOnly) }
            return .failed(firstFrameOnly ? L10n.tr("이미지의 첫 장면에서 글자를 찾지 못했습니다") : L10n.tr("이미지에서 글자를 찾지 못했습니다"))
        }
    }

    func cancel() {
        guard let task else { return }
        phase = .cancelling
        task.cancel()
    }

    /// 취소하고, 만들던 파일이 치워질 때까지 기다린다. 앱은 이 함수가 끝나면 바로 종료된다.
    /// 바로 멈추지 않는 작업(PDF 저장, 응답 없는 볼륨)은 `timeout`까지만 기다리고 임시 폴더를 직접 지운다.
    func stop(timeout: Duration = .seconds(2)) {
        cancel()
        guard let workFolder else { return }
        let deadline = ContinuousClock.now + timeout
        while FileManager.default.fileExists(atPath: workFolder.path), ContinuousClock.now < deadline { usleep(5_000) }
        ToolOutput.remove(workFolder)
    }

    /// `urls`를 골랐을 때 보여 줄 상태. 다른 파일의 결과나 오류는 보이지 않는다.
    func phase(for urls: [URL]) -> Phase { isBusy || target == nil || target == urls ? phase : .idle }

    /// 결과나 오류를 지우고 작업을 고르는 화면으로 돌아간다.
    func reset() {
        if task == nil { phase = .idle }
    }

    func copy(_ text: String) { copyText(text) }

    @concurrent private static func usesFirstFrameOnly(_ url: URL) async -> Bool { ImageTools.usesFirstFrameOnly(url) }

    private func start(isOCR: Bool, on urls: [URL], workFolder: URL? = nil, _ work: @escaping () async throws -> Phase) {
        guard task == nil else { return }
        target = urls
        self.workFolder = workFolder
        phase = .running(progress: 0)
        task = Task {
            do {
                phase = try await work()
            } catch {
                // Vision은 취소를 자체 오류로 바꿔 던지기도 한다.
                phase = Task.isCancelled ? .idle : .failed(Self.describe(error))
            }
            task = nil
            self.workFolder = nil
            switch phase {
            case .failed(let reason):
                let text = isOCR ? L10n.tr("글자 읽기 실패: %@", reason) : L10n.tr("파일 작업 실패: %@", reason)
                notify("exclamationmark.triangle", text, .alert)
            case .finished(_, let skipped, let firstFrameOnly):
                let notes = (skipped > 0 ? L10n.tr(", %lld개 건너뜀", skipped) : "") + (firstFrameOnly > 0 ? L10n.tr(", %lld개는 첫 장면만 사용", firstFrameOnly) : "")
                notify("checkmark.circle", L10n.tr("파일 작업 완료%@", notes), .status)
            case .recognized(_, let firstFrameOnly):
                notify("checkmark.circle", L10n.tr("글자 읽기 완료%@", firstFrameOnly ? L10n.tr(", 첫 장면만 사용") : ""), .status)
            default: break
            }
        }
    }

    private func advance(to value: Double) {
        guard case .running(let current) = phase, value - current >= 0.01 else { return }
        phase = .running(progress: value)
    }

    private func notify(_ symbol: String, _ text: String, _ priority: Notice.Priority) {
        notices?.post(Notice(id: "shelf.tools", symbol: symbol, text: text, priority: priority))
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? ToolError { return error.message }
        return switch (error as? POSIXError)?.code {
        case .ENOSPC, .EDQUOT: L10n.tr("저장 공간이 부족합니다")
        case .EACCES, .EPERM, .EROFS: L10n.tr("원본 폴더와 다운로드 폴더에 저장할 권한이 없습니다")
        default: L10n.tr("작업을 마치지 못했습니다 (오류 코드 %lld)", (error as NSError).code)
        }
    }
}

extension ShelfModule {
    /// 파일 도구가 붙은 보관함.
    static func withTools(notices: NoticeCenter) -> ShelfModule {
        let tools = FileTools(notices: notices)
        return ShelfModule(tools: (view: { AnyView(ToolsView(shelf: $0, tools: tools)) }, stop: { tools.stop() }))
    }
}
