import Foundation

/// 실행기에 입력한 식이나 질문의 답. 계산, 단위, 시간대, 환율 순서로 본다.
nonisolated struct LauncherAnswer: Equatable, Sendable {
    /// 화면에 보이는 결과나 안내.
    var text: String
    /// 결과를 읽는 데 필요한 지역이나 날짜.
    var note: String?
    /// 클립보드에 넣을 글. 답이 아니라 안내면 `nil`.
    var copy: String?

    /// 입력할 때마다 불린다. 확실하지 않으면 답하지 않는다.
    static func answer(_ query: String, now: Date, zone: TimeZone, rates: ExchangeRateStatus) -> LauncherAnswer? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.utf8.count <= 200 else { return nil }
        if let value = Calculator.value(of: query) {
            return LauncherAnswer(text: text(value, decimals: 10), copy: text(value, decimals: 10, groups: false))
        }
        return time(query, now: now, zone: zone) ?? conversion(query, rates: rates)
    }

    /// 1보다 크면 소수 자리를, 작으면 유효 숫자를 제한한다. 너무 크거나 작은 수는 지수로 쓴다.
    static func text(_ value: Decimal, decimals: Int, groups: Bool = true) -> String {
        let style = Decimal.FormatStyle(locale: Locale(identifier: "en_US")).grouping(groups ? .automatic : .never).rounded(rule: .toNearestOrAwayFromZero)
        let size = value.magnitude
        if size >= Decimal(sign: .plus, exponent: 21, significand: 1) || (size > 0 && size < Decimal(sign: .plus, exponent: -9, significand: 1)) {
            return value.formatted(style.notation(.scientific).precision(.significantDigits(1...11)))
        }
        return value.formatted(size > 0 && size < 1 ? style.precision(.significantDigits(1...decimals)) : style.precision(.fractionLength(0...decimals)))
    }

    // MARK: 단위와 환율

    private static func conversion(_ query: String, rates: ExchangeRateStatus) -> LauncherAnswer? {
        var rest = query.replacing("−", with: "-")[...]
        let isNegative = rest.first == "-"
        if isNegative { rest.removeFirst() }
        var symbol = ""
        if let first = rest.first, !first.isLetter, let code = currencies[String(first)] {
            symbol = code + " "
            rest = rest.dropFirst().drop(while: \.isWhitespace)
        }
        guard let amount = Calculator.number(&rest) else { return nil }
        let pairs = pairs(symbol + rest, allowsPlain: query.contains { !$0.isASCII })
        for (from, to) in pairs {
            guard let from = lookup(from, in: MeasureUnit.all), let to = lookup(to, in: MeasureUnit.all),
                  from.kind == to.kind, from != to, !isNegative || from.kind == .temperature else { continue }
            let base = ((isNegative ? -amount : amount) + from.offset) * from.scale
            // 절대 영도보다 낮은 온도는 없다.
            guard from.kind != .temperature || base >= 0 else { return nil }
            var exact = base / to.scale - to.offset, value = exact
            // 화씨의 5/9는 끝없는 소수라 0도가 -3E-36처럼 남는다.
            if from.kind == .temperature { NSDecimalRound(&value, &exact, 20, .plain) }
            guard value.isFinite else { return nil }
            return LauncherAnswer(text: "\(text(value, decimals: 6)) \(to.title)", copy: "\(text(value, decimals: 6, groups: false)) \(to.title)")
        }
        guard !isNegative else { return nil }
        for (from, to) in pairs {
            guard let from = lookup(from, in: currencies), let to = lookup(to, in: currencies), from != to else { continue }
            switch rates {
            case .off:
                return LauncherAnswer(
                    text: L10n.tr("환율 답하기가 꺼져 있습니다", en: "Currency answers are off"),
                    note: L10n.tr("설정 > 작업 공간에서 켜세요", en: "Turn them on in Settings > Workspace"))
            case .loading:
                return LauncherAnswer(text: L10n.tr("환율을 받는 중입니다", en: "Getting exchange rates"))
            case .failed:
                return LauncherAnswer(
                    text: L10n.tr("환율을 받지 못했습니다", en: "Could not get exchange rates"),
                    note: L10n.tr("인터넷 연결을 확인하고 노치를 다시 열어 주세요", en: "Check your connection and reopen the notch"))
            case .ready(let table):
                guard let value = table.convert(amount, from: from, to: to) else { return nil }
                return LauncherAnswer(
                    text: "\(text(value, decimals: 2)) \(to)", note: L10n.tr("ECB %@ 기준", en: "ECB, %@", table.date),
                    copy: "\(text(value, decimals: 2, groups: false)) \(to)")
            }
        }
        return nil
    }

    /// "A to B"에서 나올 수 있는 (A, B). 구분하는 말이 없으면 `allowsPlain`일 때만 띄어쓰기마다 나눠 본다.
    private static func pairs(_ text: String, allowsPlain: Bool) -> [(String, String)] {
        let words = text.replacing("->", with: " to ").replacing("→", with: " to ").split(whereSeparator: \.isWhitespace).map(String.init)
        guard (2...8).contains(words.count) else { return [] }
        func split(_ left: Int, _ right: Int) -> (String, String) {
            (words[..<left].joined(separator: " "), words[right...].joined(separator: " "))
        }
        // "in"은 인치이기도 해서 맨 앞과 맨 뒤는 구분하는 말로 보지 않는다.
        for separator in ["to", "as", "in"] {
            if let index = words.indices.dropFirst().dropLast().first(where: { words[$0].lowercased() == separator }) { return [split(index, index + 1)] }
        }
        return allowsPlain ? (1..<words.count).map { split($0, $0) } : []
    }

    /// 대소문자까지 같은 것을 먼저 찾는다. Mb와 MB는 다르다. "km를", "마일로"처럼 조사가 붙어도 찾는다.
    private static func lookup<Value>(_ word: String, in table: [String: Value]) -> Value? {
        for particle in ["", "으로", "로", "를", "을", "는", "은"] where particle.isEmpty || word.hasSuffix(particle) {
            let key = String(word.dropLast(particle.count))
            if let value = table[key] ?? table[key.lowercased()] { return value }
        }
        return nil
    }

    private static let currencies: [String: String] = {
        // ECB가 고시하는 통화와 유로.
        let codes = "AUD BRL CAD CHF CNY CZK DKK EUR GBP HKD HUF IDR ILS INR ISK JPY KRW MXN MYR NOK NZD PHP PLN RON SEK SGD THB TRY USD ZAR"
        var table = Dictionary(uniqueKeysWithValues: codes.split(separator: " ").map { ($0.lowercased(), String($0)) })
        let names = [
            "USD": "$ 달러 미국달러 dollar dollars", "KRW": "₩ 원 원화 won", "JPY": "¥ 엔 엔화 yen", "EUR": "€ 유로 euro euros",
            "GBP": "£ 파운드 pound pounds", "CNY": "위안 위안화 yuan", "HKD": "홍콩달러", "SGD": "싱가포르달러", "AUD": "호주달러", "CAD": "캐나다달러",
            "CHF": "프랑 스위스프랑", "THB": "바트 baht",
        ]
        for (code, aliases) in names { for alias in aliases.split(separator: " ") { table[String(alias)] = code } }
        return table
    }()

    // MARK: 시간대

    private struct Place {
        var zone: TimeZone
        var name: String

        func label(at date: Date) -> String {
            let minutes = zone.secondsFromGMT(for: date) / 60
            let offset = minutes == 0 ? "" : (minutes < 0 ? "-" : "+") + "\(abs(minutes) / 60)" + (minutes % 60 == 0 ? "" : ":\(abs(minutes) % 60)")
            return name == "UTC" ? name : "\(name) UTC\(offset)"
        }
    }

    private static func time(_ query: String, now: Date, zone: TimeZone) -> LauncherAnswer? {
        let lowered = query.lowercased()
        if let word = ["now ", "지금 "].first(where: lowered.hasPrefix) {
            var name = lowered.dropFirst(word.count).drop(while: \.isWhitespace)
            if name.hasPrefix("in ") { name = name.dropFirst(3).drop(while: \.isWhitespace) }
            guard let place = place(String(name)) else { return nil }
            return time(now, from: Place(zone: zone, name: ""), to: place)
        }
        guard let match = lowered.wholeMatch(of: /(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s+(.+)/), match.2 != nil || match.3 != nil,
              var hour = Int(match.1), let minute = Int(match.2 ?? "0"), minute < 60 else { return nil }
        if let half = match.3 {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (half == "pm" ? 12 : 0)
        }
        guard hour < 24 else { return nil }
        for (from, to) in pairs(String(match.4), allowsPlain: true) {
            guard let from = place(from), let to = place(to) else { continue }
            let calendar = calendar(from.zone)
            var parts = calendar.dateComponents([.year, .month, .day], from: now)
            (parts.hour, parts.minute) = (hour, minute)
            // 서머타임이 시작하는 날의 없는 시각은 답하지 않는다.
            guard let date = calendar.date(from: parts), calendar.component(.hour, from: date) == hour, calendar.component(.minute, from: date) == minute else { return nil }
            return time(date, from: from, to: to)
        }
        return nil
    }

    private static func time(_ date: Date, from: Place, to: Place) -> LauncherAnswer? {
        func day(_ zone: TimeZone) -> Date? { calendar(.gmt).date(from: calendar(zone).dateComponents([.year, .month, .day], from: date)) }
        guard let start = day(from.zone), let end = day(to.zone) else { return nil }
        let days = Int((end.timeIntervalSince(start) / 86_400).rounded())
        var style = Date.FormatStyle(locale: L10n.locale, calendar: calendar(to.zone), timeZone: to.zone)
        style = style.hour().minute()
        // 영어 형식은 AM 앞에 좁은 공백을 넣는다.
        var text = date.formatted(style).replacing("\u{202F}", with: " ")
        switch days {
        case 0: break
        case 1: text += L10n.tr(" (다음 날)", en: " (next day)")
        case -1: text += L10n.tr(" (전날)", en: " (previous day)")
        default: text += L10n.tr(" (%+lld일)", en: " (%+lld days)", days)
        }
        let labels = [from, to].filter { !$0.name.isEmpty }.map { $0.label(at: date) }
        return LauncherAnswer(text: text, note: labels.joined(separator: " → "), copy: text)
    }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private static func place(_ name: String) -> Place? {
        if let (minutes, korean, english) = lookup(name, in: abbreviations), let zone = TimeZone(secondsFromGMT: minutes * 60) {
            return Place(zone: zone, name: L10n.tr(korean, en: english))
        }
        guard let id = lookup(name, in: cities) ?? (name.contains { !$0.isASCII } ? lookup(name, in: koreanCities) : nil),
              let zone = TimeZone(identifier: id) else { return nil }
        return Place(zone: zone, name: cityName(L10n.locale)(zone))
    }

    /// 약어는 나라마다 겹치므로 여기 있는 뜻으로만 읽는다. 서머타임 여부는 쓴 그대로 따른다.
    private static let abbreviations: [String: (minutes: Int, korean: String, english: String)] = [
        "pst": (-480, "미국 서부", "US Pacific"), "pdt": (-420, "미국 서부 서머타임", "US Pacific DST"),
        "cst": (-360, "미국 중부", "US Central"), "cdt": (-300, "미국 중부 서머타임", "US Central DST"),
        "est": (-300, "미국 동부", "US Eastern"), "edt": (-240, "미국 동부 서머타임", "US Eastern DST"),
        "kst": (540, "한국", "Korea"), "jst": (540, "일본", "Japan"), "ist": (330, "인도", "India"),
        "cet": (60, "중부 유럽", "Central Europe"), "cest": (120, "중부 유럽 서머타임", "Central Europe DST"),
        "utc": (0, "UTC", "UTC"), "gmt": (0, "UTC", "UTC"),
    ]

    /// "America/New_York"은 "new york"으로 찾는다.
    private static let cities: [String: String] = Dictionary(
        TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") }.map { id in
            (id.split(separator: "/").last!.replacing("_", with: " ").lowercased(), id)
        }, uniquingKeysWith: { first, _ in first })

    /// 이름 400여 개를 만드는 데 수십 ms가 걸려, 한글 도시를 처음 물을 때만 만든다.
    private static let koreanCities: [String: String] = {
        let name = cityName(Locale(identifier: "ko_KR"))
        return Dictionary(cities.values.sorted().compactMap { id in TimeZone(identifier: id).map { (name($0), id) } }, uniquingKeysWith: { first, _ in first })
    }()

    private static func cityName(_ locale: Locale) -> (TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = "VVV"
        return { zone in
            formatter.timeZone = zone
            return formatter.string(from: .distantPast)
        }
    }
}

/// 같은 종류끼리 `(값 + offset) * scale`로 바꾼다.
/// Foundation의 `Measurement`는 파운드와 컵 등의 환산 값을 반올림해 두어(1 lb = 0.453592 kg) 정의된 값을 직접 쓴다.
private nonisolated struct MeasureUnit: Equatable, Sendable {
    enum Kind { case length, mass, temperature, volume, area, speed, data, time }

    var kind: Kind
    var korean: String
    var english: String
    var scale: Decimal
    var offset: Decimal = 0

    var title: String { L10n.tr(korean, en: english) }

    /// (기호, 환산 값, 찾을 때 쓰는 이름). 이름 속 공백은 `_`로 쓴다. 기호가 언어마다 다르면 `|`로 나눈다.
    private static let table: [(Kind, [(String, String, String)])] = [
        (.length, [
            ("mm", "0.001", "mm millimeter millimeters 밀리미터"), ("cm", "0.01", "cm centimeter centimeters 센티미터 센티"),
            ("m", "1", "m meter meters metre metres 미터"), ("km", "1000", "km kilometer kilometers kilometre kilometres 킬로미터"),
            ("in", "0.0254", "in inch inches 인치"), ("ft", "0.3048", "ft foot feet 피트"), ("yd", "0.9144", "yd yard yards 야드"),
            ("mi", "1609.344", "mi mile miles 마일"), ("nmi", "1852", "nmi 해리"),
        ]),
        (.mass, [
            ("mg", "0.000001", "mg milligram milligrams 밀리그램"), ("g", "0.001", "g gram grams 그램"), ("kg", "1", "kg kilogram kilograms 킬로그램"),
            ("t", "1000", "t ton tons tonne tonnes 톤"), ("oz", "0.028349523125", "oz ounce ounces 온스"),
            ("lb", "0.45359237", "lb lbs pound pounds 파운드"),
        ]),
        (.temperature, [
            ("°C", "1", "c °c ℃ celsius 섭씨"), ("°F", "5/9", "f °f ℉ fahrenheit 화씨"), ("K", "1", "k kelvin 켈빈"),
        ]),
        (.volume, [
            ("mL", "0.001", "ml cc milliliter milliliters 밀리리터"), ("L", "1", "l liter liters litre litres 리터"), ("m³", "1000", "m3 m³ 세제곱미터"),
            ("US tsp", "0.00492892159375", "tsp teaspoon teaspoons"), ("US tbsp", "0.01478676478125", "tbsp tablespoon tablespoons"),
            ("US fl oz", "0.0295735295625", "floz fl_oz"), ("US cup", "0.2365882365", "cup cups 컵"), ("US pt", "0.473176473", "pt pint pints 파인트"),
            ("US qt", "0.946352946", "qt quart quarts 쿼트"), ("US gal", "3.785411784", "gal gallon gallons 갤런"),
        ]),
        (.area, [
            ("cm²", "0.0001", "cm2 cm² 제곱센티미터"), ("m²", "1", "m2 m² ㎡ sqm sq_m 제곱미터"), ("km²", "1000000", "km2 km² ㎢ 제곱킬로미터"),
            ("in²", "0.00064516", "in2 in² sqin sq_in"), ("ft²", "0.09290304", "ft2 ft² sqft sq_ft"), ("ac", "4046.8564224", "ac acre acres 에이커"),
            ("ha", "10000", "ha hectare hectares 헥타르"), ("평|pyeong", "400/121", "평 pyeong"),
        ]),
        (.speed, [
            ("m/s", "1", "m/s mps"), ("km/h", "5/18", "km/h kph kmh"), ("mph", "0.44704", "mph mi/h"), ("kn", "1852/3600", "kn knot knots 노트"),
            ("ft/s", "0.3048", "ft/s fps"),
        ]),
        (.data, [
            ("bit", "1/8", "b bit bits 비트"), ("B", "1", "B byte bytes 바이트"),
            ("Kbit", "125", "Kb kbit kilobit kilobits"), ("Mbit", "125000", "Mb mbit megabit megabits"), ("Gbit", "125000000", "Gb gbit gigabit gigabits"),
            ("KB", "1000", "kb kilobyte kilobytes 킬로바이트"), ("MB", "1000000", "mb megabyte megabytes 메가바이트"),
            ("GB", "1000000000", "gb gigabyte gigabytes 기가바이트"), ("TB", "1000000000000", "tb terabyte terabytes 테라바이트"),
            ("PB", "1000000000000000", "pb petabyte petabytes"),
            ("KiB", "1024", "kib"), ("MiB", "1048576", "mib"), ("GiB", "1073741824", "gib"), ("TiB", "1099511627776", "tib"), ("PiB", "1125899906842624", "pib"),
        ]),
        (.time, [
            ("ms", "0.001", "ms millisecond milliseconds 밀리초"), ("초|s", "1", "s sec secs second seconds 초"), ("분|min", "60", "min mins minute minutes 분"),
            ("시간|hr", "3600", "h hr hrs hour hours 시간"), ("일|days", "86400", "d day days 일"), ("주|weeks", "604800", "week weeks 주"),
        ]),
    ]

    static let all: [String: MeasureUnit] = {
        var all: [String: MeasureUnit] = [:]
        for (kind, rows) in table {
            for (symbol, scale, names) in rows {
                let titles = symbol.split(separator: "|").map(String.init)
                let parts = scale.split(separator: "/").map { Decimal(string: String($0))! }
                var unit = MeasureUnit(kind: kind, korean: titles[0], english: titles.last!, scale: parts.count == 2 ? parts[0] / parts[1] : parts[0])
                if symbol == "°C" { unit.offset = Decimal(string: "273.15")! }
                if symbol == "°F" { unit.offset = Decimal(string: "459.67")! }
                for name in names.split(separator: " ") { all[String(name.replacing("_", with: " "))] = unit }
            }
        }
        return all
    }()
}

/// 직접 만든 재귀 하강 해석기. `NSExpression`은 잘못된 식에서 잡을 수 없는 예외로 앱을 끝낸다.
/// - `^`는 오른쪽부터 묶고 단항 부호보다 먼저 계산한다. `-2^2`는 -4다.
/// - `%` 뒤에 수가 오면 나머지, 아니면 백분율이다. `200*10%`는 20, `200+10%`는 200의 10%를 더한 220, `10%3`은 1이다.
nonisolated struct Calculator {
    private struct Invalid: Error {}
    private typealias Operand = (value: Decimal, isPercent: Bool)

    private var rest: Substring
    private var depth = 0
    /// 이항 연산과 함수의 수. 없으면 계산이 아니라 수 하나를 적은 것이다.
    private var operations = 0

    /// 계산할 수 없거나 식이 아니면 `nil`.
    static func value(of text: String) -> Decimal? {
        guard text.utf8.count <= 200 else { return nil }
        let plain = text.replacing("×", with: "*").replacing("÷", with: "/").replacing("−", with: "-")
        var calculator = Calculator(rest: plain[...])
        guard let value = try? calculator.sum(), calculator.peek() == nil, calculator.operations > 0, !looksLikeNumbering(plain) else { return nil }
        return value
    }

    /// 날짜, 전화번호, 일련번호처럼 띄어쓰기 없이 이은 수가 있는지. 계산하려면 띄어 쓴다. "100-20-30"은 계산으로 본다.
    private static func looksLikeNumbering(_ text: String) -> Bool {
        text.split(whereSeparator: { $0.isWhitespace || "+*^()%".contains($0) }).contains { part in
            if part.wholeMatch(of: /(19|20)\d\d-(0[1-9]|1[0-2])/) != nil || part.wholeMatch(of: /\d\d-1[0-2]-([12]\d|3[01])/) != nil { return true }
            if part.wholeMatch(of: /\d+(-\d+){2,}/) != nil, part.contains(/\d{4}/) || part.count(where: { $0 == "-" }) > 2 { return true }
            guard let match = part.wholeMatch(of: /(\d{1,4})\/(\d{1,2})\/(\d{1,4})/), let first = Int(match.1), let last = Int(match.3) else { return false }
            let years = 1900...2100
            return years.contains(first) || years.contains(last) || (match.3.count == 2 && first <= 31)
        }
    }

    /// 맨 앞의 수를 읽는다. 쉼표는 천 단위에만, 0은 소수점 앞에만 올 수 있다.
    static func number(_ text: inout Substring) -> Decimal? {
        func digits(_ text: Substring) -> Substring { text.prefix { $0.isASCII && $0.isNumber } }
        var whole = String(digits(text))
        text = text.dropFirst(whole.count)
        if (1...3).contains(whole.count) {
            while text.first == ",", digits(text.dropFirst()).count == 3 {
                whole += text.dropFirst().prefix(3)
                text = text.dropFirst(4)
            }
        }
        guard text.first != ",", whole.count == 1 || whole.first != "0" else { return nil }
        var fraction = ""
        if text.first == "." {
            fraction = String(digits(text.dropFirst()))
            guard !fraction.isEmpty else { return nil }
            text = text.dropFirst(fraction.count + 1)
        }
        guard (1...30).contains(whole.count + fraction.count) else { return nil }
        return Decimal(string: "\(whole.isEmpty ? "0" : whole).\(fraction.isEmpty ? "0" : fraction)")
    }

    private mutating func peek() -> Character? {
        rest = rest.drop(while: \.isWhitespace)
        return rest.first
    }

    private mutating func take(_ characters: String) -> Character? {
        guard let next = peek(), characters.contains(next) else { return nil }
        return rest.removeFirst()
    }

    private mutating func sum() throws -> Decimal {
        var (left, isPercent) = try product()
        while let sign = take("+-") {
            let right = try product()
            operations += 1
            let amount = right.isPercent && !isPercent ? try Self.multiply(left, right.value) : right.value
            left = try Self.apply(sign == "+" ? NSDecimalAdd : NSDecimalSubtract, left, amount)
            isPercent = isPercent && right.isPercent
        }
        return left
    }

    private mutating func product() throws -> Operand {
        var left = try percent()
        while let sign = take("*/%") {
            let right = try percent().value
            operations += 1
            left = (sign == "*" ? try Self.multiply(left.value, right)
                : sign == "/" ? try Self.divide(left.value, right) : try Self.remainder(left.value, right), false)
        }
        return left
    }

    private mutating func percent() throws -> Operand {
        let value = try unary()
        guard peek() == "%" else { return (value, false) }
        let next = rest.dropFirst().first { !$0.isWhitespace }
        if let next, next.isLetter || next.isNumber || next == "(" || next == "." { return (value, false) }
        rest.removeFirst()
        return (try Self.divide(value, 100), true)
    }

    private mutating func unary() throws -> Decimal {
        // 괄호와 부호를 끝없이 이어 스택을 넘치게 하지 못한다.
        guard depth < 40 else { throw Invalid() }
        depth += 1
        defer { depth -= 1 }
        if let sign = take("+-") {
            let value = try unary()
            return sign == "-" ? -value : value
        }
        let base = try primary()
        guard take("^") != nil else { return base }
        operations += 1
        return try Self.power(base, unary())
    }

    private mutating func primary() throws -> Decimal {
        guard let next = peek() else { throw Invalid() }
        if next == "(" { return try group() }
        guard next.isLetter else {
            guard let value = Self.number(&rest) else { throw Invalid() }
            return value
        }
        let word = rest.prefix(while: \.isLetter)
        rest = rest.dropFirst(word.count)
        switch word.lowercased() {
        case "pi", "π": return .pi
        case "e": return Decimal(string: "2.71828182845904523536028747135266249776")!
        case "sqrt":
            guard peek() == "(" else { throw Invalid() }
            operations += 1
            return try Self.squareRoot(group())
        default: throw Invalid()
        }
    }

    private mutating func group() throws -> Decimal {
        guard take("(") != nil else { throw Invalid() }
        let value = try sum()
        guard take(")") != nil else { throw Invalid() }
        return value
    }

    // MARK: 연산

    private typealias Operation = (UnsafeMutablePointer<Decimal>, UnsafePointer<Decimal>, UnsafePointer<Decimal>, NSDecimalNumber.RoundingMode) -> NSDecimalNumber.CalculationError

    /// 넘치거나 0으로 나누면 오류를 던진다. 38자리에서 반올림하는 것은 괜찮다.
    private static func apply(_ operation: Operation, _ left: Decimal, _ right: Decimal) throws -> Decimal {
        var (left, right, result) = (left, right, Decimal())
        let error = operation(&result, &left, &right, .plain)
        guard error == .noError || error == .lossOfPrecision, result.isFinite else { throw Invalid() }
        return result
    }

    private static func multiply(_ left: Decimal, _ right: Decimal) throws -> Decimal {
        try checked(apply(NSDecimalMultiply, left, right), double(left) * double(right))
    }

    private static func divide(_ left: Decimal, _ right: Decimal) throws -> Decimal {
        try checked(apply(NSDecimalDivide, left, right), double(left) / double(right))
    }

    /// 0에 아주 가까운 값에서 `Decimal`의 지수가 한 바퀴 돌아도 오류가 나지 않는다(1e-128의 제곱이 1). Double로 어림한 값과 비교해 거른다.
    private static func checked(_ result: Decimal, _ expected: Double) throws -> Decimal {
        guard abs(double(result) - expected) <= abs(expected) * 1e-9 else { throw Invalid() }
        return result
    }

    private static func double(_ value: Decimal) -> Double { NSDecimalNumber(decimal: value).doubleValue }

    private static func rounded(_ value: Decimal, _ mode: NSDecimalNumber.RoundingMode) -> Decimal {
        var (value, result) = (value, Decimal())
        NSDecimalRound(&result, &value, 0, mode)
        return result
    }

    /// 부호는 나뉘는 수를 따른다.
    private static func remainder(_ left: Decimal, _ right: Decimal) throws -> Decimal {
        let quotient = try divide(left, right)
        // 몫이 38자리에 가까우면 나머지가 맞지 않는다.
        guard quotient.magnitude < Decimal(sign: .plus, exponent: 30, significand: 1) else { throw Invalid() }
        return try apply(NSDecimalSubtract, left, multiply(rounded(quotient, quotient < 0 ? .up : .down), right))
    }

    private static func power(_ base: Decimal, _ exponent: Decimal) throws -> Decimal {
        guard exponent.magnitude <= 10_000, rounded(exponent, .plain) == exponent else {
            let value = pow(double(base), double(exponent))
            // Double은 15자리쯤까지만 맞다.
            guard value.isFinite, value != 0, let result = Decimal(string: String(format: "%.13e", value)), result.isFinite else { throw Invalid() }
            return result
        }
        var (result, factor, left) = (Decimal(1), base, Int(abs(double(exponent))))
        while left > 0 {
            if left % 2 == 1 { result = try multiply(result, factor) }
            left /= 2
            if left > 0 { factor = try multiply(factor, factor) }
        }
        return exponent < 0 ? try divide(1, result) : result
    }

    private static func squareRoot(_ value: Decimal) throws -> Decimal {
        guard value > 0 else {
            if value == 0 { return 0 }
            throw Invalid()
        }
        var root = Decimal(double(value).squareRoot())
        // Double의 16자리에서 시작하면 뉴턴법 두 번으로 Decimal의 자릿수를 채운다.
        for _ in 0..<2 { root = try divide(apply(NSDecimalAdd, root, divide(value, root)), 2) }
        return root
    }
}
