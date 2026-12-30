import SwiftUI

struct ClipboardView: View {
    @Bindable var module: ClipboardModule
    @State var showsSnippets = false
    @State var query = ""
    @State var confirmsClear = false
    /// QR 코드로 보고 있는 글자. 노치를 닫으면 함께 사라진다.
    @State var qrText: String?

    var body: some View {
        VStack(spacing: 8) {
            if let draft = module.snippets.draft {
                SnippetEditor(store: module.snippets, draft: Binding {
                    module.snippets.draft ?? draft
                } set: {
                    // 저장하거나 취소한 뒤 사라지는 입력 칸이 값을 한 번 더 써도 끝난 편집을 되살리지 않는다.
                    if module.snippets.draft?.id == $0.id { module.snippets.draft = $0 }
                })
            } else if let qrText {
                ClipQRView(text: qrText, module: module) { self.qrText = nil }
            } else {
                if confirmsClear { clearConfirmation } else { toolbar }
                if !showsSnippets, !module.items.isEmpty { recordingStatus }
            }
            if let problem = module.problem { strip(problem, symbol: "exclamationmark.triangle.fill") }
            if module.snippets.draft == nil, qrText == nil {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
                    .card()
            }
        }
    }

    // MARK: 위쪽 막대

    private var toolbar: some View {
        HStack(spacing: 8) {
            Segments(label: L10n.tr("보기"), options: [(false, L10n.tr("기록", en: "History")), (true, L10n.tr("스니펫"))], selection: $showsSnippets)
            QueryField(prompt: L10n.tr("기록과 스니펫 검색"), text: $query)
            icon(HotKeys.Action.plainText.title, "textformat") { Task { await module.stripFormatting() } }
            if showsSnippets {
                icon(L10n.tr("새 스니펫"), "plus", prominent: true) { module.snippets.draft = Snippet() }
            } else {
                icon(module.isPaused ? L10n.tr("기록 다시 시작") : L10n.tr("기록 일시 중지"), module.isPaused ? "play.fill" : "pause.fill",
                     prominent: module.isPaused && !module.items.isEmpty) { module.isPaused.toggle() }
                icon(L10n.tr("기록 지우기"), "trash") { confirmsClear = true }.disabled(!module.canClear)
            }
        }
    }

    private func icon(_ label: String, _ symbol: String, prominent: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(IconButtonStyle(prominent: prominent))
            .help(label)
            .accessibilityLabel(label)
    }

    private var clearConfirmation: some View {
        HStack(spacing: 8) {
            Text(verbatim: L10n.tr("기록을 지울까요?")).font(.system(size: 12.5, weight: .semibold))
            Text(verbatim: L10n.tr("되돌릴 수 없습니다")).font(.notchBody).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
            Button(L10n.tr("취소")) { confirmsClear = false }
            if module.items.contains(where: \.pinned) {
                Button(L10n.tr("고정 항목 남기기")) { clear(keepingPinned: true) }
            }
            Button(L10n.tr("모두 지우기"), role: .destructive) { clear(keepingPinned: false) }
                .buttonStyle(PillButtonStyle(prominent: true))
        }
        .lineLimit(1)
        .buttonStyle(PillButtonStyle())
        .padding(.leading, 6)
        .frame(height: 28)
    }

    private func clear(keepingPinned: Bool) {
        module.clear(keepingPinned: keepingPinned)
        confirmsClear = false
    }

    /// 목록이 비어 있으면 같은 내용을 가운데에 크게 보여 준다.
    @ViewBuilder
    private var recordingStatus: some View {
        if module.isPaused {
            strip(L10n.tr("일시 중지됨. 지금 복사하는 내용은 저장하지 않습니다"), symbol: "pause.circle.fill")
        } else if let title = module.access.problemTitle {
            strip(title, symbol: "lock.fill") { accessButton.buttonStyle(PillButtonStyle()) }
        }
    }

    private func strip(_ text: String, symbol: String, @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.tint).accessibilityHidden(true)
            Text(verbatim: text)
            Spacer(minLength: 0)
            action()
        }
        .font(.system(size: 11.5, weight: .medium))
        .lineLimit(1)
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .frame(height: 30)
        .background(.tint.opacity(0.14), in: .capsule)
    }

    @ViewBuilder
    private var accessButton: some View {
        if module.access == .needsConsent {
            Button(L10n.tr("기록 시작")) { Task { await module.consent() } }.disabled(module.isAskingAccess)
        } else {
            Button(L10n.tr("시스템 설정 열기")) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard")!)
            }
        }
    }

    // MARK: 목록

    @ViewBuilder
    private var content: some View {
        if !query.isEmpty {
            searchResults
        } else if showsSnippets {
            snippetList
        } else if !module.items.isEmpty {
            list {
                ForEach(module.items) { ClipboardRow(item: $0, module: module, qrText: $qrText) }
            }
        } else if module.isPaused {
            ModuleMessage(symbol: "pause.fill", title: L10n.tr("기록을 멈췄습니다"), detail: L10n.tr("지금 복사하는 내용은 저장하지 않습니다")) {
                Button(L10n.tr("기록 다시 시작")) { module.isPaused = false }
            }
        } else if let title = module.access.problemTitle {
            ModuleMessage(
                symbol: module.access == .needsConsent ? module.symbol : "lock.fill",
                title: title, detail: module.access.problemDetail) { accessButton }
        } else {
            ModuleMessage(symbol: module.symbol, title: L10n.tr("아직 기록이 없습니다"), detail: L10n.tr("텍스트를 복사하면 여기에 쌓입니다"))
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        let snippets = module.snippets.snippets.filter { $0.matches(query) }
        let items = module.items.filter { $0.text.localizedStandardContains(query) }
        if snippets.isEmpty, items.isEmpty {
            ModuleMessage(symbol: "magnifyingglass", title: L10n.tr("검색 결과가 없습니다"), detail: L10n.tr("기록과 스니펫을 모두 찾아봤습니다"))
        } else {
            list {
                if !snippets.isEmpty {
                    header(L10n.tr("스니펫"))
                    ForEach(snippets) { SnippetRow(snippet: $0, module: module) }
                }
                if !items.isEmpty {
                    header(L10n.tr("기록", en: "History"))
                    ForEach(items) { ClipboardRow(item: $0, module: module, qrText: $qrText) }
                }
            }
        }
    }

    @ViewBuilder
    private var snippetList: some View {
        if module.snippets.snippets.isEmpty {
            ModuleMessage(symbol: "quote.opening", title: L10n.tr("스니펫이 없습니다"), detail: L10n.tr("자주 쓰는 문구를 저장해 두면 한 번에 복사할 수 있습니다")) {
                Button(L10n.tr("새 스니펫")) { module.snippets.draft = Snippet() }
            }
        } else {
            list {
                ForEach(module.snippets.groups, id: \.name) { group in
                    if !group.name.isEmpty { header(group.name) }
                    ForEach(group.snippets) { SnippetRow(snippet: $0, module: module) }
                }
            }
        }
    }

    private func list(@ViewBuilder _ rows: () -> some View) -> some View {
        ScrollView { LazyVStack(spacing: 2, content: rows).padding(6) }.fadesCutEdges()
    }

    private func header(_ title: String) -> some View {
        Text(verbatim: title)
            .font(.notchLabel)
            .foregroundStyle(Theme.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// 복사한 텍스트의 종류. 아이콘과 쓸 수 있는 동작을 고를 때 쓴다.
enum ClipKind: Equatable {
    case text, link, file
    case color(ClipColor)

    init(_ text: String) {
        let line = text.oneLine
        // `oneLine`은 앞부분만 남기므로 긴 글은 색으로 보지 않는다.
        if text.utf8.count <= 200, let color = ClipColor(line) {
            self = .color(color)
        } else if line.prefix(4).lowercased() == "http", Self.isLink(text) {
            self = .link
        } else {
            // 공백이 있는 경로도 있지만 문장을 파일로 보이게 하는 것보다 낫다.
            self = !line.contains(" ") && ["file://", "/Users/", "~/"].contains { line.hasPrefix($0) } ? .file : .text
        }
    }

    /// 앞뒤 공백을 뺀 글자 전체가 웹 주소인지.
    private static func isLink(_ text: String) -> Bool {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.contains(where: \.isWhitespace),
              let url = URL(string: address), let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https"].contains(scheme) && url.host()?.isEmpty == false
    }
}

private struct ClipboardRow: View {
    let item: ClipboardItem
    let module: ClipboardModule
    @Binding var qrText: String?

    var body: some View {
        let kind = item.image == nil ? ClipKind(item.text) : nil
        ClipRow(
            symbol: kind?.symbol ?? "photo", swatch: kind?.swatch, title: item.text.oneLine, detail: detail,
            isPinned: item.pinned, isCopied: module.copiedID == item.id, actions: actions(for: kind)
        ) {
            Task { await module.copy(item) }
        } thumbnail: {
            if let image = item.image { ClipboardThumbnail(name: image, folder: module.images) }
        }
    }

    private func actions(for kind: ClipKind?) -> [ClipRowAction] {
        var formats: [ClipRowAction] = []
        if case .color(let color) = kind {
            formats = color.formats.map { format in
                ClipRowAction(label: L10n.tr("%@로 복사", en: "Copy as %@", format.name), symbol: "paintpalette") {
                    Task { await module.copy(format.text, from: item) }
                }
            }
        }
        return [
            formats.isEmpty ? nil : ClipRowAction(
                label: L10n.tr("다른 색 형식으로 복사", en: "Copy in Another Format"), symbol: "paintpalette", children: formats) {},
            kind.map { kind in
                ClipRowAction(label: L10n.tr("QR 코드 보기", en: "Show QR Code"), symbol: "qrcode", isMenuOnly: kind != .link) {
                    qrText = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            },
            item.image == nil ? ClipRowAction(label: L10n.tr("스니펫으로 저장"), symbol: "quote.opening") { module.snippets.draft = Snippet(text: item.text) } : nil,
            ClipRowAction(label: item.pinned ? L10n.tr("고정 해제") : L10n.tr("고정"), symbol: item.pinned ? "pin.slash" : "pin") { module.togglePin(item) },
            ClipRowAction(label: L10n.tr("삭제"), symbol: "trash") { module.delete(item) },
        ].compactMap(\.self)
    }

    private var detail: String {
        let time = item.date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(L10n.locale))
        guard let app = item.sourceApp else { return time }
        return "\(AppName.of(app)) · \(time)"
    }
}

private extension ClipKind {
    var symbol: String {
        switch self {
        case .text, .color: "text.alignleft"
        case .link: "link"
        case .file: "doc"
        }
    }

    var swatch: Color? {
        if case .color(let color) = self { color.color } else { nil }
    }
}

struct ClipRowAction {
    let label: String
    let symbol: String
    /// 줄에 아이콘으로 두지 않고 우클릭 메뉴와 VoiceOver 동작에만 넣는다.
    var isMenuOnly = false
    /// 있으면 아이콘을 눌렀을 때 이 동작들을 메뉴로 펼친다.
    var children: [ClipRowAction] = []
    let run: () -> Void
}

/// 기록과 스니펫이 함께 쓰는 한 줄. 누르면 복사한다.
/// 나머지 동작은 마우스를 올리거나 키보드 포커스가 오면 보이고, 우클릭 메뉴와 VoiceOver 동작으로도 쓸 수 있다.
struct ClipRow<Thumbnail: View>: View {
    let symbol: String
    var swatch: Color?
    let title: String
    var subtitle = ""
    var detail = ""
    var isPinned = false
    let isCopied: Bool
    let actions: [ClipRowAction]
    let copy: () -> Void
    @ViewBuilder var thumbnail: Thumbnail

    @State var isHovering = false
    /// 0은 복사, 1부터는 아이콘의 순서.
    @FocusState private var focus: Int?

    var body: some View {
        HStack(spacing: 10) {
            copyButton
            // 두 가지를 겹쳐 두어 마우스를 올려도 제목의 폭이 크게 바뀌지 않는다.
            ZStack(alignment: .trailing) {
                trailingDetail.opacity(showsActions ? 0 : 1)
                actionIcons.opacity(showsActions ? 1 : 0).allowsHitTesting(showsActions)
            }
            .layoutPriority(1)
        }
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: 38)
        .background(showsActions ? Theme.surface : .clear, in: .rect(cornerRadius: 11, style: .continuous))
        .onHover { isHovering = $0 }
        .contextMenu { buttons }
    }

    private var showsActions: Bool { isHovering || focus != nil }

    private var copyButton: some View {
        Button(action: copy) {
            HStack(spacing: 10) {
                icon
                thumbnail
                Text(verbatim: title).font(.notchBody).layoutPriority(1)
                if !subtitle.isEmpty { Text(verbatim: subtitle).font(.notchLabel).foregroundStyle(Theme.secondary) }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focused($focus, equals: 0)
        .accessibilityLabel(title)
        .accessibilityValue(spokenState)
        .accessibilityHint(L10n.tr("누르면 복사합니다"))
        .accessibilityActions { buttons }
    }

    private var spokenState: String {
        let state: [String?] = [isCopied ? L10n.tr("복사됨") : nil, isPinned ? L10n.tr("고정됨") : nil, detail.isEmpty ? nil : detail]
        return state.compactMap(\.self).joined(separator: ", ")
    }

    private var trailingDetail: some View {
        HStack(spacing: 6) {
            Text(verbatim: isCopied ? L10n.tr("복사됨") : detail)
                .foregroundStyle(isCopied ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
            if isPinned { Image(systemName: "pin.fill").foregroundStyle(.tint) }
        }
        .font(.notchLabel)
        .monospacedDigit()
        .padding(.trailing, 6)
        .accessibilityHidden(true)
    }

    private var actionIcons: some View {
        HStack(spacing: 2) {
            ForEach(Array(actions.filter { !$0.isMenuOnly }.enumerated()), id: \.offset) { index, action in
                Group {
                    if action.children.isEmpty {
                        Button(action: action.run) { Image(systemName: action.symbol) }
                    } else {
                        Menu { buttons(action.children) } label: { Image(systemName: action.symbol) }
                            .menuStyle(.button)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            // 메뉴의 아이콘은 버튼 스타일의 글자색을 따르지 않아 옆 아이콘보다 밝다.
                            .opacity(0.77)
                    }
                }
                .buttonStyle(IconButtonStyle(size: 26, quiet: true))
                .focused($focus, equals: index + 1)
                .help(action.label)
                .accessibilityLabel(action.label)
            }
        }
    }

    private var buttons: some View { buttons(actions.flatMap { $0.children.isEmpty ? [$0] : $0.children }) }

    private func buttons(_ actions: [ClipRowAction]) -> some View {
        ForEach(actions, id: \.label) { Button($0.label, systemImage: $0.symbol, action: $0.run) }
    }

    private var icon: some View {
        Image(systemName: isCopied ? "checkmark" : symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isCopied ? .black : .white)
            .opacity(swatch != nil && !isCopied ? 0 : 1)
            .frame(width: 30, height: 30)
            .background(isCopied ? AnyShapeStyle(.tint) : AnyShapeStyle(swatch ?? Theme.raised), in: .circle)
            .overlay { if swatch != nil { Circle().strokeBorder(.white.opacity(0.3)) } }
    }
}

extension String {
    /// 긴 텍스트를 그대로 그리면 느리므로 앞부분만 한 줄로 만든다.
    var oneLine: String {
        drop(while: \.isWhitespace).prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension ClipboardModule.Access {
    var problemTitle: String? {
        switch self {
        case .unknown, .allowed: nil
        case .needsConsent: L10n.tr("아직 기록하지 않습니다")
        case .asksEveryTime: L10n.tr("접근 권한이 '묻기'라서 기록하지 않습니다")
        case .denied: L10n.tr("클립보드 접근이 거부되어 기록하지 않습니다")
        }
    }

    var problemDetail: String? {
        switch self {
        case .unknown, .allowed: nil
        case .needsConsent: L10n.tr("복사한 텍스트를 이 Mac에만 저장합니다.\n시작하면 macOS가 접근을 허용할지 한 번 물을 수 있습니다")
        case .asksEveryTime, .denied: L10n.tr("시스템 설정에서 MyNotch의 클립보드 접근을 항상 허용으로 바꿔 주세요")
        }
    }
}

enum AppName {
    private static var cache: [String: String] = [:]

    /// 설치된 앱의 이름. 찾지 못하면 Bundle ID.
    static func of(_ bundleID: String) -> String {
        let key = "\(L10n.isEnglish ? "en" : "ko"):\(bundleID)"
        if let name = cache[key] { return name }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { url in
            if L10n.isEnglish {
                return url.deletingPathExtension().lastPathComponent
            }
            return FileManager.default.displayName(atPath: url.path).replacing(/\.app$/, with: "")
        } ?? bundleID
        cache[key] = name
        return name
    }
}
