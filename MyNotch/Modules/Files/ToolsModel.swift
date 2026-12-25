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

    /// 원본은 읽기만 하고 새 파일을 만든다. 실패하거나 취소되면 아무것도 남기지 않는다.
    /// `skipped`는 할 일이 없어 건너뛴 파일의 수다. 모두 건너뛰면 결과가 없으므로 실패다.
    @concurrent func run(
        on urls: [URL], fallback: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> (results: [URL], skipped: Int) {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "MyNotch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        if self == .mergePDF {
            return (try ToolOutput.publish([PDFTools.merge(urls, in: folder, progress: progress)], fallback: fallback), 0)
        }
        var skipped = 0
        let outputs = try urls.enumerated().compactMap { index, url -> ToolOutput? in
            try Task.checkCancellation()
            let done = Double(index), total = Double(urls.count)
            let step: @Sendable (Double) -> Void = { progress((done + $0) / total) }
            defer { step(1) }
            do {
                return try autoreleasepool {
                    switch self {
                    case .mergePDF: preconditionFailure()
                    case .rotatePDF(let degrees): try PDFTools.rotate(url, by: degrees, in: folder, progress: step)
                    case .extractPDF(let pages): try PDFTools.extract(url, pages: pages, in: folder, progress: step)
                    case .splitPDF(let ranges): try PDFTools.split(url, ranges: ranges, in: folder, progress: step)
                    case .convertImage(let type): try ImageTools.convert(url, to: type, in: folder)
                    case .resizeImage(let edge): try ImageTools.resize(url, longestEdge: edge, in: folder)
                    }
                }
            } catch let error as ToolError where error.isSkippable && urls.count > 1 {
                skipped += 1
                return nil
            }
        }
        guard !outputs.isEmpty else { throw ToolError("이미지 \(skipped)개가 모두 이미 그 크기 이하입니다. 더 작은 값을 입력해 주세요") }
        return (try ToolOutput.publish(outputs, fallback: fallback), skipped)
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
        case finished([URL], skipped: Int = 0)
        case recognized(String)
        case failed(String)
    }

    var phase = Phase.idle
    var pageRanges = ""
    var longestEdge = "1600"

    @ObservationIgnored private let notices: NoticeCenter?
    @ObservationIgnored private let fallback: URL
    @ObservationIgnored private let copyText: (String) -> Void
    @ObservationIgnored private let recognize: @Sendable (URL) async throws -> String
    @ObservationIgnored private var task: Task<Void, Never>?

    init(
        notices: NoticeCenter? = nil,
        fallback: URL = .downloadsDirectory,
        copy: @escaping (String) -> Void = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString($0, forType: .string)
        },
        recognize: @escaping @Sendable (URL) async throws -> String = { try await ImageTools.recognizeText($0) }
    ) {
        self.notices = notices
        self.fallback = fallback
        copyText = copy
        self.recognize = recognize
    }

    var isBusy: Bool { task != nil }

    /// `completion`은 결과 파일이 생겼을 때만 불린다.
    func run(_ operation: FileOperation, on urls: [URL], completion: @escaping ([URL]) -> Void) {
        start(title: "파일 작업") { [fallback] in
            let (results, skipped) = try await operation.run(on: urls, fallback: fallback) { value in
                Task { @MainActor in self.advance(to: value) }
            }
            completion(results)
            return .finished(results, skipped: skipped)
        }
    }

    func recognizeText(in url: URL) {
        start(title: "글자 읽기") { [recognize] in
            let text = try await recognize(url)
            return text.isEmpty ? .failed("이미지에서 글자를 찾지 못했습니다") : .recognized(text)
        }
    }

    func cancel() {
        guard let task else { return }
        phase = .cancelling
        task.cancel()
    }

    /// 결과나 오류를 지우고 작업을 고르는 화면으로 돌아간다.
    func reset() {
        if task == nil { phase = .idle }
    }

    func copy(_ text: String) { copyText(text) }

    private func start(title: String, _ work: @escaping () async throws -> Phase) {
        guard task == nil else { return }
        phase = .running(progress: 0)
        task = Task {
            do {
                phase = try await work()
            } catch {
                // Vision은 취소를 자체 오류로 바꿔 던지기도 한다.
                phase = Task.isCancelled ? .idle : .failed(Self.describe(error))
            }
            task = nil
            switch phase {
            case .failed(let reason): notify("exclamationmark.triangle", "\(title) 실패: \(reason)", .alert)
            case .finished(_, let skipped) where skipped > 0: notify("checkmark.circle", "\(title) 완료, \(skipped)개 건너뜀", .status)
            case .finished, .recognized: notify("checkmark.circle", "\(title) 완료", .status)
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
        case .ENOSPC, .EDQUOT: "저장 공간이 부족합니다"
        case .EACCES, .EPERM, .EROFS: "원본 폴더와 다운로드 폴더에 저장할 권한이 없습니다"
        default: "작업을 마치지 못했습니다 (오류 코드 \((error as NSError).code))"
        }
    }
}

extension ShelfModule {
    /// 파일 도구가 붙은 보관함.
    static func withTools(notices: NoticeCenter) -> ShelfModule {
        let tools = FileTools(notices: notices)
        return ShelfModule(tools: (view: { AnyView(ToolsView(shelf: $0, tools: tools)) }, stop: tools.cancel))
    }
}
