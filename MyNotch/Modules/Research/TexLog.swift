import Foundation

/// 빌드 로그에서 찾은 문제 하나.
nonisolated struct TexIssue: Identifiable, Equatable, Sendable {
    enum Kind: Int, CaseIterable, Sendable {
        case error, warning
        /// 글이 줄이나 쪽을 넘치거나 모자란다는 알림. 수가 많고 대개 급하지 않다.
        case box

        var title: String {
            switch self {
            case .error: L10n.tr("오류")
            case .warning: L10n.tr("경고")
            case .box: L10n.tr("조판")
            }
        }
    }

    var id = 0
    var kind: Kind
    var file: String?
    var line: Int?
    var text: String
}

nonisolated enum TexLog {
    /// 오류, 경고, 조판 알림 순서로 돌려준다. `main`은 파일을 알 수 없을 때 쓸 이름이다.
    static func parse(_ data: Data, main: String) -> [TexIssue] {
        let lines = unwrap(data)
        var issues: [TexIssue] = []
        /// 괄호로 표시된, 지금 읽고 있는 파일들. 파일이 아닌 괄호는 `nil`.
        /// ponytail: 메시지 속 괄호나 공백이 있는 경로에서는 어긋날 수 있다. 오류의 파일은 `-file-line-error`가 정확히 알려 준다.
        var stack: [String?] = []
        var n = 0
        while n < lines.count {
            let line = lines[n]
            n += 1
            var file: String? { stack.last { $0 != nil } ?? main }
            if var issue = error(line) {
                if let context = errorContext(lines, after: n) {
                    issue.line = issue.line ?? context.line
                    // 이 오류는 문제의 명령이 다음 줄에만 나온다.
                    if issue.text.hasPrefix("Undefined control sequence"), let command = context.command { issue.text += " " + command }
                    n = context.end
                }
                if issue.file == nil { issue.file = file }
                issues.append(issue)
            } else if line.contains("arning"), let match = line.prefixMatch(of: /(?:LaTeX Font|(?:Package|Class|Module) (\S+)|\w*TeX) [Ww]arning[^:]*: ?/) {
                var text = String(line[match.range.upperBound...])
                while n < lines.count, let more = lines[n].wholeMatch(of: /(?:\([\w-]+\)\s+|\s{10,})(\S.*)/) {
                    text += " " + more.1
                    n += 1
                }
                let number = text.firstMatch(of: /on input line (\d+)/).flatMap { Int($0.1) }
                text = text.replacing(/\ ?on input line \d+/, with: "")
                issues.append(TexIssue(
                    kind: .warning, file: number == nil ? nil : file, line: number,
                    text: (match.1.map { "\($0): " } ?? "") + text.trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("Overfull \\") || line.hasPrefix("Underfull \\") {
                let number = line.firstMatch(of: /at lines? (\d+)/).flatMap { Int($0.1) }
                issues.append(TexIssue(kind: .box, file: number == nil ? nil : file, line: number, text: line))
                // 이어지는 줄은 본문 조각이라 괄호의 짝이 맞지 않는다.
                for _ in 0..<10 where n < lines.count && !lines[n].allSatisfy(\.isWhitespace) { n += 1 }
            } else {
                track(line, &stack)
            }
        }

        // 앞의 오류 때문에 따라 나오는 말은 다른 오류가 있으면 뺀다.
        let isFollowUp = { (issue: TexIssue) in issue.text.contains("==> Fatal error") || issue.text.hasPrefix("Emergency stop") }
        if issues.contains(where: { $0.kind == .error && !isFollowUp($0) }) { issues.removeAll(where: isFollowUp) }
        var seen: [TexIssue.Kind: Set<String>] = [:]
        issues = issues.filter { seen[$0.kind, default: []].insert("\($0.file ?? "")|\($0.line ?? 0)|\($0.text)").inserted }
        return TexIssue.Kind.allCases.flatMap { kind in issues.filter { $0.kind == kind } }.enumerated().map { offset, issue in
            var issue = issue
            issue.id = offset
            issue.text = Redactor.redact(issue.text)
            issue.file = issue.file.map { Redactor.redact($0.hasPrefix("./") ? String($0.dropFirst(2)) : $0) }
            return issue
        }
    }

    /// TeX은 로그를 79자에서 끊는다. pdfTeX은 바이트로, XeTeX은 글자로 센다. 한글이 바이트 중간에서 끊길 수 있어 합친 뒤에 글자로 바꾼다.
    static func unwrap(_ data: Data) -> [String] {
        var lines: [String] = [], current: [UInt8] = []
        var continues = false
        for raw in data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
            let raw = raw.last == UInt8(ascii: "\r") ? raw.dropLast() : raw
            // 우연히 정확히 79자인 줄 뒤에 새 메시지가 왔다.
            if continues, String(decoding: raw.prefix(80), as: UTF8.self)
                .prefixMatch(of: /! |l\.\d+ |(LaTeX|LaTeX Font|(Package|Class) \S+) (Warning|Info|Error):|(Over|Under)full \\/) != nil {
                lines.append(String(decoding: current, as: UTF8.self))
                current = []
            }
            current += raw
            continues = raw.count == 79 || (raw.count > 79 && String(decoding: raw, as: UTF8.self).unicodeScalars.count == 79)
            if !continues {
                lines.append(String(decoding: current, as: UTF8.self))
                current = []
            }
        }
        if !current.isEmpty { lines.append(String(decoding: current, as: UTF8.self)) }
        return lines
    }

    /// `파일:줄: 내용` 또는 `! 내용`.
    private static func error(_ line: String) -> TexIssue? {
        if line.hasPrefix("! ") { return TexIssue(kind: .error, text: String(line.dropFirst(2))) }
        guard line.contains(":"), let match = line.wholeMatch(of: /([^(:][^:]*\.\w+):(\d+): +?(\S.*|\s*==>.*)/) else { return nil }
        return TexIssue(kind: .error, file: String(match.1), line: Int(match.2), text: match.3.trimmingCharacters(in: .whitespaces))
    }

    /// 오류 뒤의 `l.12 \foo` 줄과, 설명이 끝나는 빈 줄의 위치.
    private static func errorContext(_ lines: [String], after start: Int) -> (line: Int?, command: String?, end: Int)? {
        for index in start..<min(start + 20, lines.count) {
            if error(lines[index]) != nil { return nil }
            guard let match = lines[index].prefixMatch(of: /l\.(\d+) ?/) else { continue }
            let command = lines[index][match.range.upperBound...].split(separator: " ").last.map(String.init)
            var end = index + 1
            while end < min(index + 15, lines.count), error(lines[end]) == nil, !lines[end].isEmpty { end += 1 }
            return (Int(match.1), command, end)
        }
        return nil
    }

    private static func track(_ line: String, _ stack: inout [String?]) {
        var rest = Substring(line)
        while let index = rest.firstIndex(where: { $0 == "(" || $0 == ")" }) {
            let isOpening = rest[index] == "("
            rest = rest[rest.index(after: index)...]
            guard isOpening else {
                _ = stack.popLast()
                continue
            }
            let name = rest.first == "\""
                ? rest.dropFirst().prefix { $0 != "\"" }
                : rest.prefix { !$0.isWhitespace && !"()[]{}<>".contains($0) }
            stack.append(name.wholeMatch(of: /.*\.[A-Za-z]\w{0,5}/) == nil ? nil : String(name))
            rest = rest[name.endIndex...]
        }
    }
}

/// 디스크에 있는 마지막 빌드 결과.
nonisolated struct TexReport: Equatable, Sendable {
    var issues: [TexIssue]
    var date: Date
    /// MyNotch가 빌드한 로그인지, `.tex` 옆에 원래 있던 로그인지.
    var isBuilt: Bool
    var pdf: URL?
    /// 이번 빌드가 PDF를 만들지 못해 이전 PDF만 남아 있다.
    var isPDFOld = false

    func count(_ kind: TexIssue.Kind) -> Int { issues.count { $0.kind == kind } }

    /// 두 로그 중 새것을 읽는다. 로그가 없으면 `nil`, 있는데 읽지 못하면 오류를 던진다.
    static func load(tex: URL, output: URL) throws -> TexReport? {
        let name = tex.deletingPathExtension().lastPathComponent
        func modified(_ url: URL) -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }
        let newest = [(output, true), (tex.deletingLastPathComponent(), false)].compactMap { folder, isBuilt in
            modified(folder.appending(path: "\(name).log")).map { (folder: folder, isBuilt: isBuilt, date: $0) }
        }.max { $0.date < $1.date }
        guard let newest else { return nil }
        let data = try Data(contentsOf: newest.folder.appending(path: "\(name).log"))
        let pdf = newest.folder.appending(path: "\(name).pdf"), pdfDate = modified(pdf)
        return TexReport(
            // ponytail: 20MB 뒤는 읽지 않는다. 보통 로그는 1MB가 안 된다.
            issues: TexLog.parse(data.prefix(20_000_000), main: tex.lastPathComponent), date: newest.date, isBuilt: newest.isBuilt,
            pdf: pdfDate == nil ? nil : pdf, isPDFOld: pdfDate.map { $0 < newest.date - 10 } ?? false)
    }
}
