import AppKit

/// 접힌 노치 한쪽에 붙는 정보와 그 너비.
/// 메뉴 막대를 가리므로 글자 길이만큼만 넓히고, 넘치면 말줄임으로 자른다.
struct Wing: Equatable {
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    static let symbolWidth: CGFloat = 16
    static let imageWidth: CGFloat = 18
    static let faceWidth: CGFloat = 26
    static let spacing: CGFloat = 4
    static let padding: CGFloat = 8
    static let meterWidth: CGFloat = 56

    let content: CompactContent
    let width: CGFloat

    init(_ content: CompactContent, maxWidth: CGFloat) {
        self.content = content
        let text = content.text.isEmpty
            ? 0 : Self.spacing + (content.text as NSString).size(withAttributes: [.font: Self.font]).width
        let meter = content.level == nil ? 0 : Self.spacing + Self.meterWidth
        let icon = content.image != nil ? Self.imageWidth : content.mood != nil ? Self.faceWidth : Self.symbolWidth
        let equalizer = Self.equalizerWidth(content)
        width = min((Self.padding * 2 + icon + meter + text + equalizer).rounded(.up), maxWidth)
    }

    private static func equalizerWidth(_ content: CompactContent) -> CGFloat {
        content.isPlaying ? spacing + Equalizer.size.width : 0
    }

    /// 첫 번째가 왼쪽, 두 번째가 오른쪽. 알림이 있으면 알림만 보여 준다.
    static func choose(notice: Notice?, modules: [CompactContent], showsCharacter: Bool = true) -> [Wing] {
        // 표정이 기호보다 넓은 만큼 더 넓혀 글자 자리를 지킨다.
        func wing(_ content: CompactContent, maxWidth: CGFloat) -> Wing {
            var content = content
            if !showsCharacter { content.mood = nil }
            return Wing(content, maxWidth: maxWidth + (content.mood == nil ? 0 : faceWidth - symbolWidth))
        }
        if let notice {
            return [wing(CompactContent(symbol: notice.symbol, text: notice.text, level: notice.level, mood: notice.mood), maxWidth: 170)]
        }
        return modules.prefix(2).map { wing($0, maxWidth: $0.maxWidth + equalizerWidth($0)) }
    }
}
