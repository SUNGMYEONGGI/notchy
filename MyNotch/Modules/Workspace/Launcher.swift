import Foundation

/// 실행기가 찾아서 실행하는 항목 하나.
nonisolated struct LauncherEntry: Identifiable, Sendable {
    enum Action: Sendable, Equatable {
        case open(OpenTarget), profile(UUID), script(UUID)
        /// 답을 클립보드에 복사한다.
        case copy(String)
        /// 실행할 것이 없는 안내.
        case info
    }

    let id: String
    let name: String
    let detail: String
    let action: Action
    private let keys: [SearchKey]

    /// - Parameter aliases: 이름 말고도 검색에 걸려야 하는 말. 앱의 영어 파일 이름이나 웹 주소.
    init(id: String, name: String, detail: String, action: Action, aliases: [String] = []) {
        (self.id, self.name, self.detail, self.action) = (id, name, detail, action)
        keys = ([name] + aliases.filter { $0 != name }).map(SearchKey.init)
    }

    /// - Parameter source: 어디에 등록한 것인지. 설명 앞에 붙는다.
    init(_ target: OpenTarget, source: String? = nil) {
        let detail = switch target.kind {
        case .app: L10n.tr("앱")
        case .path: (target.value as NSString).abbreviatingWithTildeInPath
        case .url: target.value
        }
        self.init(id: Self.id(target), name: target.name, detail: [source, detail].compactMap(\.self).joined(separator: " · "), action: .open(target), aliases: target.kind == .url ? [target.value] : [])
    }

    var appPath: String? {
        if case .open(let target) = action { target.path } else { nil }
    }

    static func id(_ target: OpenTarget) -> String {
        ["\(target.kind.rawValue):\(target.value)", target.path].compactMap(\.self).joined(separator: ":")
    }

    /// 작을수록 잘 맞는다. 맞지 않으면 `nil`.
    func score(_ query: SearchKey) -> Int? { keys.compactMap { $0.score(query) }.min() }

    /// 폴더 바로 아래와 한 단계 아래 폴더에 있는 앱. 메인 스레드에서 부르지 않는다.
    static func scan(_ folders: [URL]) -> [LauncherEntry] {
        let files = FileManager.default
        func children(_ folder: URL) -> [URL] {
            ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        var found: [(target: OpenTarget, fileName: String)] = []
        var seen: Set<String> = []
        func add(_ app: URL) {
            guard !Task.isCancelled else { return }
            // 심볼릭 링크로 이어진 같은 앱은 한 번만 보여 준다.
            guard seen.insert(app.resolvingSymlinksInPath().path).inserted else { return }
            var target = OpenTarget.file(app)
            if target.name.hasSuffix(".app") { target.name.removeLast(4) }
            found.append((target, app.deletingPathExtension().lastPathComponent))
        }
        for folder in folders {
            for url in children(folder) {
                if url.pathExtension == "app" {
                    add(url)
                } else if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    children(url).filter { $0.pathExtension == "app" }.forEach(add)
                }
            }
        }
        let names = Dictionary(grouping: found, by: \.target.name)
        var bundleIDs: Set<String> = []
        return found.map { target, fileName in
            let folder = ((target.path ?? target.value) as NSString).deletingLastPathComponent
            return LauncherEntry(
                // 먼저 찾은 앱은 위치를 뺀 id를 써서, 전에 저장한 최근 항목과 이어진다.
                id: bundleIDs.insert(target.value).inserted ? "\(target.kind.rawValue):\(target.value)" : id(target), name: target.name,
                detail: names[target.name]!.count > 1 ? "\(L10n.tr("앱")) · \((folder as NSString).abbreviatingWithTildeInPath)" : L10n.tr("앱"),
                action: .open(target), aliases: [fileName])
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static let appFolders: [URL] = [
        URL(filePath: "/Applications"), URL(filePath: "/System/Applications"), .homeDirectory.appending(path: "Applications"),
    ]
}

/// 검색하기 좋게 다듬은 글. 대소문자, 악센트, 공백을 무시한다.
nonisolated struct SearchKey: Sendable {
    private var letters: [Unicode.Scalar] = []
    /// `letters`에서 단어가 시작하는 자리.
    private var starts: [Int] = []

    var isEmpty: Bool { letters.isEmpty }

    init(_ text: String) {
        var previous: Character?
        // 파일 이름의 한글은 자모로 풀려 있을 수 있어 먼저 합친다.
        for character in text.precomposedStringWithCanonicalMapping {
            defer { previous = character }
            guard !character.isWhitespace,
                  let letter = String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                    .precomposedStringWithCanonicalMapping.unicodeScalars.first else { continue }
            let isStart = previous.map { !($0.isLetter || $0.isNumber) || ($0.isLowercase && character.isUppercase) } ?? true
            if isStart, character.isLetter || character.isNumber { starts.append(letters.count) }
            letters.append(letter)
        }
    }

    /// 0 전체 일치, 1 앞부분, 2 단어 앞, 3 단어 첫 글자들, 4 중간, 5 띄엄띄엄 순서대로.
    func score(_ query: SearchKey) -> Int? {
        let wanted = query.letters
        guard !wanted.isEmpty else { return 0 }
        func isMatch(_ letters: [Unicode.Scalar], at index: Int) -> Bool {
            index + wanted.count <= letters.count && wanted.indices.allSatisfy { Self.matches(wanted[$0], letters[index + $0]) }
        }
        if isMatch(letters, at: 0) { return wanted.count == letters.count ? 0 : 1 }
        if starts.contains(where: { isMatch(letters, at: $0) }) { return 2 }
        let initials = starts.map { letters[$0] }
        if wanted.count > 1, initials.indices.contains(where: { isMatch(initials, at: $0) }) { return 3 }
        if letters.indices.contains(where: { isMatch(letters, at: $0) }) { return 4 }
        // 엉뚱한 결과가 쏟아지지 않도록 첫 글자는 단어 앞이어야 한다.
        guard wanted.count > 1, let first = starts.first(where: { Self.matches(wanted[0], letters[$0]) }) else { return nil }
        var rest = wanted.dropFirst()
        for letter in letters[(first + 1)...] { if let next = rest.first, Self.matches(next, letter) { rest.removeFirst() } }
        return rest.isEmpty ? 5 : nil
    }

    private static let initialConsonants = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".unicodeScalars)

    /// ㄱ은 가~깋과, 받침 없는 "사"는 치는 중인 "산"과도 맞는다.
    private static func matches(_ typed: Unicode.Scalar, _ letter: Unicode.Scalar) -> Bool {
        if typed == letter { return true }
        guard let syllable = syllable(letter) else { return false }
        if let typed = self.syllable(typed) { return typed % 28 == 0 && typed / 28 == syllable / 28 }
        return initialConsonants[syllable / 588] == typed
    }

    private static func syllable(_ scalar: Unicode.Scalar) -> Int? {
        (0xAC00...0xD7A3).contains(scalar.value) ? Int(scalar.value) - 0xAC00 : nil
    }
}
