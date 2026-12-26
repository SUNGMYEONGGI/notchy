import SwiftUI

/// 복사한 글자 전체가 CSS 색 하나일 때의 값. 모두 0에서 1 사이.
nonisolated struct ClipColor: Equatable {
    var red: Double, green: Double, blue: Double
    var alpha = 1.0

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
    }

    /// 앞뒤 공백을 뺀 글자. 범위를 벗어난 값은 추측해서 맞추지 않고 색이 아닌 것으로 본다.
    init?(_ text: String) {
        if text.hasPrefix("#") { self.init(hex: text.dropFirst()) } else { self.init(function: text) }
    }

    private init?(hex: Substring) {
        guard hex.wholeMatch(of: /[0-9a-fA-F]+/) != nil else { return nil }
        var digits = hex.compactMap(\.hexDigitValue)
        if digits.count == 3 || digits.count == 4 {
            // `#123`, `#1234`는 이슈 번호일 때가 많다. 이슈 번호는 0으로 시작하지 않으므로 `#000`은 색이다.
            if hex.first != "0", hex.allSatisfy(\.isNumber) { return nil }
            digits = digits.flatMap { [$0, $0] }
        }
        guard digits.count == 6 || digits.count == 8 else { return nil }
        let parts = stride(from: 0, to: digits.count, by: 2).map { Double(digits[$0] * 16 + digits[$0 + 1]) / 255 }
        self.init(red: parts[0], green: parts[1], blue: parts[2], alpha: parts.count == 4 ? parts[3] : 1)
    }

    /// 쉼표를 쓰는 예전 문법과 공백과 `/`를 쓰는 새 문법을 모두 읽는다.
    private init?(function text: String) {
        let pattern = /(rgb|hsl)a?\(\s*([+-]?\d*\.?\d+)(deg|%)?(?:\s*,\s*|\s+)(\d*\.?\d+)(%)?(?:\s*,\s*|\s+)(\d*\.?\d+)(%)?(?:\s*[,\/]\s*(\d*\.?\d+)(%)?)?\s*\)/
        guard let match = text.wholeMatch(of: pattern.ignoresCase())?.output,
              let first = Double(match.2), let second = Double(match.4), let third = Double(match.6) else { return nil }
        let alpha = match.8.flatMap { Double($0) }.map { match.9 == nil ? $0 : $0 / 100 } ?? 1
        let isUnit = { (value: Double) in (0...1).contains(value) }
        guard isUnit(alpha) else { return nil }

        if match.1.lowercased() == "rgb" {
            guard match.3?.lowercased() != "deg" else { return nil }
            let parts = [(first, match.3), (second, match.5), (third, match.7)].map { $0.0 / ($0.1 == nil ? 255 : 100) }
            guard parts.allSatisfy(isUnit) else { return nil }
            self.init(red: parts[0], green: parts[1], blue: parts[2], alpha: alpha)
        } else {
            guard match.3 != "%", match.5 != nil, match.7 != nil, isUnit(second / 100), isUnit(third / 100) else { return nil }
            let turn = first.truncatingRemainder(dividingBy: 360), hue = turn < 0 ? turn + 360 : turn
            let lightness = third / 100, reach = second / 100 * min(lightness, 1 - lightness)
            let channel = { (offset: Double) in
                let k = (offset + hue / 30).truncatingRemainder(dividingBy: 12)
                return min(max(lightness - reach * max(-1, min(k - 3, 9 - k, 1)), 0), 1)
            }
            self.init(red: channel(0), green: channel(8), blue: channel(4), alpha: alpha)
        }
    }

    var color: Color { Color(red: red, green: green, blue: blue, opacity: alpha) }

    /// 다른 형식으로 바꿔 복사할 때 쓰는 이름과 글자.
    var formats: [(name: String, text: String)] {
        let isOpaque = alpha == 1
        let bytes = (isOpaque ? [red, green, blue] : [red, green, blue, alpha]).map { Int(($0 * 255).rounded()) }
        let suffix = isOpaque ? "" : ", \(Self.number(alpha, 3))", a = isOpaque ? "" : "a"
        let (hue, saturation, lightness) = hsl
        return [
            ("HEX", "#" + bytes.map { String(format: "%02X", $0) }.joined()),
            ("RGB", "rgb\(a)(\(bytes[0]), \(bytes[1]), \(bytes[2])\(suffix))"),
            ("HSL", "hsl\(a)(\(Self.number(hue, 1)), \(Self.number(saturation * 100, 1))%, \(Self.number(lightness * 100, 1))%\(suffix))"),
            ("SwiftUI", "Color(red: \(Self.number(red, 3)), green: \(Self.number(green, 3)), blue: \(Self.number(blue, 3))"
                + (isOpaque ? ")" : ", opacity: \(Self.number(alpha, 3)))")),
        ]
    }

    private var hsl: (Double, Double, Double) {
        let high = max(red, green, blue), low = min(red, green, blue), range = high - low, lightness = (high + low) / 2
        guard range > 0 else { return (0, 0, lightness) }
        let sector = high == red ? (green - blue) / range : high == green ? (blue - red) / range + 2 : (red - green) / range + 4
        return ((sector * 60 + 360).truncatingRemainder(dividingBy: 360), range / (1 - abs(2 * lightness - 1)), lightness)
    }

    /// 코드에 붙여 넣을 숫자라 지역 설정과 관계없이 소수점은 항상 점이다.
    private static func number(_ value: Double, _ digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
}
