import Foundation
import Synchronization
import Testing
@testable import MyNotch

private nonisolated let table = """
[{"date":"2026-12-24","base":"EUR","quote":"USD","rate":1.25},{"date":"2026-12-24","base":"EUR","quote":"KRW","rate":1600},
{"date":"2026-12-23","base":"EUR","quote":"JPY","rate":200},{"date":"2026-12-24","base":"EUR","quote":"GBP","rate":0.83718}]
"""

struct LauncherAnswerTests {
    /// 2026-12-26 12:00 KST
    private let now = Date(timeIntervalSince1970: 1_798_254_000)

    private func answer(_ query: String, rates: ExchangeRateStatus = .off) -> LauncherAnswer? {
        LauncherAnswer.answer(query, now: now, zone: TimeZone(identifier: "Asia/Seoul")!, rates: rates)
    }

    @Test(arguments: [
        ("150*1.1", "165"), ("0.1+0.2", "0.3"), ("1/3", "0.3333333333"), ("1/3*3", "1"), ("2 + 3 * 4", "14"), ("(2+3)*4", "20"), ("10-4-3", "3"), ("100-20-30", "50"),
        ("7-3", "4"), ("24/7", "3.4285714286"), ("1,234.5 + 1", "1,235.5"), ("1,000,000 / 4", "250,000"), ("6 × 7", "42"), ("9 ÷ 2", "4.5"), ("5 − 7", "-2"),
        ("-2^2", "-4"), ("(-2)^2", "4"), ("2^3^2", "512"), ("2^-1", "0.5"), ("2^64", "18,446,744,073,709,551,616"), ("2^100", "1.2676506002E30"),
        ("2^0.5", "1.4142135624"), ("0^0", "1"), ("0.5^40", "9.0949470177E-13"), ("3 - -2", "5"), ("2*-3", "-6"), (".5+.5", "1"), ("0*-5", "0"),
        // 백분율은 100으로 나눈 값, 더하고 뺄 때는 왼쪽 값의 비율, 뒤에 수가 오면 나머지다.
        ("200*10%", "20"), ("200+10%", "220"), ("200-10%", "180"), ("100+10%+10%", "121"), ("10%+5%", "0.15"), ("50%*50%", "0.25"), ("200+10%*2", "200.2"),
        ("10%3", "1"), ("10 % 3", "1"), ("-7%3", "-1"), ("5.5%2", "1.5"), ("0.3%0.1", "0"),
        ("sqrt(16)", "4"), ("sqrt(2)^2", "2"), ("sqrt(2)*1000000000", "1,414,213,562.3730950488"), ("SQRT(pi)", "1.7724538509"), ("2*pi", "6.2831853072"), ("e*1", "2.7182818285"),
        // 띄어 쓰면 날짜가 아니라 계산이다.
        ("2026 - 12 - 26", "1,988"), ("2000/10", "200"), ("100/5/2", "10"),
    ]) func calculates(query: String, expected: String) {
        #expect(answer(query)?.text == expected, "\(query)")
        #expect(answer(query)?.copy == expected.replacing(",", with: ""), "\(query)")
    }

    @Test(arguments: [
        "", " ", "5", "-5", "1,234", "50%", "pi", "e", "(3)", "sqrt", "sqrt 4", "sqrt()", "()", "+", "-", "*",
        "1/0", "1%0", "0^-1", "5/(3-3)", "sqrt(-1)", "(-8)^0.5",
        "1+", "(1+2", "1+2)", "2*(", "1++", "3**2", "1 2", "1 000+1", "2(3)", "2pi", "5.+1", "1.2.3", "1,23+1", "1234,567+1", "1,2345+1", ",5+1",
        "9^9999", "9^99999", "10^200", "10^100*10^100", "9^9^9^9", "0.1^500", "0.1^256", "0.1^70*0.1^70", "10^-90/10^90", "99999999999999999999999999999999999999999+1",
        // 앱 이름, 날짜, 전화번호, 버전, 주소
        "1password", "7-zip", "7-z", "2026-12-26", "2026-12", "2026/12/26", "12/26/2026", "12/26/26", "26-12-25", "+1-800-555-1234", "2026.12.26", "2026-12-26+3", "010-1234-5678", "02-123-4567",
        "+82-10-1234-5678", "123-45-67890", "978-3-16-148410-0", "v1.2-3", "1.2.3-4", "192.168.0.1", "192.168.0.1/24", "12:30", "12:30-1", "007+1",
        "xcode", "c++", "c-3po", "3d", "4k", "a/b", "Safari", "카카오톡", "3 d s", "Now Playing", "지금 뭐해", "now", "0x10+1", "1e5+1", "９+１", "9️⃣+1",
    ]) func staysQuiet(query: String) {
        #expect(answer(query) == nil, "\(query)")
        #expect(answer(query, rates: .loading) == nil, "\(query)")
    }

    @Test func survivesHugeInput() {
        for text in ["(", "-", "2^", "sqrt(", "1+(", "9^", "1,", "%"] {
            #expect(answer(String(repeating: text, count: 100_000)) == nil)
            #expect(answer(String(String(repeating: text, count: 100).prefix(199)) + "1") == nil)
        }
        #expect(answer(String(repeating: "(", count: 90) + "1+1" + String(repeating: ")", count: 90)) == nil)
        #expect(answer(String(repeating: "(", count: 10) + "1+1" + String(repeating: ")", count: 10))?.text == "2")
        #expect(answer(Array(repeating: "9", count: 90).joined(separator: "*"))?.text == "7.6177348046E85")
    }

    @Test(arguments: [
        ("10 km to mi", "6.213712 mi"), ("10km를 마일로", "6.213712 mi"), ("10km 마일", "6.213712 mi"), ("10km -> mi", "6.213712 mi"), ("10 in in cm", "25.4 cm"), ("10 in to cm", "25.4 cm"),
        ("5 ft in in", "60 in"), ("1 mi to m", "1,609.344 m"), ("100 lb to kg", "45.359237 kg"), ("100파운드를 kg으로", "45.359237 kg"), ("1 kg in lbs", "2.204623 lb"),
        ("72F in C", "22.222222 °C"), ("32F to C", "0 °C"), ("0 C to F", "32 °F"), ("-40F to C", "-40 °C"), ("212 °F to ℃", "100 °C"), ("0 C to K", "273.15 K"), ("36.5 섭씨 화씨", "97.7 °F"),
        ("30평 to m2", "99.173554 m²"), ("100㎡ 평", "30.25 평"), ("1 ha to m²", "10,000 m²"), ("1000 sq ft to m2", "92.90304 m²"), ("1 acre to sqm", "4,046.856422 m²"),
        ("1 cup to ml", "236.588237 mL"), ("1 gal to L", "3.785412 L"), ("8 fl oz to ml", "236.588237 mL"), ("100 km/h to mph", "62.137119 mph"), ("36 kph to m/s", "10 m/s"),
        ("1 GB to MB", "1,000 MB"), ("1 GiB to MiB", "1,024 MiB"), ("500 MB to MiB", "476.837158 MiB"), ("100 Mb to MB", "12.5 MB"), ("1 mb to kb", "1,000 KB"), ("1TB in GiB", "931.322575 GiB"),
        ("90 min to h", "1.5 시간"), ("90분 시간", "1.5 시간"), ("1일을 초로", "86,400 초"), ("1 mm to km", "0.000001 km"), ("0 km to mi", "0 mi"),
    ]) func convertsUnits(query: String, expected: String) {
        #expect(answer(query)?.text == expected, "\(query)")
        #expect(answer(query)?.copy == expected.replacing(",", with: ""), "\(query)")
    }

    @Test(arguments: [
        "10 km to kg", "10 km to km", "km to mi", "10 km", "10 km to", "10 to mi", "-5 km to mi", "-1 K to C", "-500 F to C", "10 foo to bar", "10km 사과", "10 mi to", "1,0 km to mi", "10 km mi",
        "3 am to kst", "to in to in", "10 in", "2 in 1", "10 pounds to kst",
    ]) func rejectsConversions(query: String) {
        #expect(answer(query) == nil, "\(query)")
    }

    @Test(arguments: [
        ("2pm PST in KST", "오전 7:00 (다음 날)", "미국 서부 UTC-8 → 한국 UTC+9"),
        ("2:30 pm pdt to kst", "오전 6:30 (다음 날)", "미국 서부 서머타임 UTC-7 → 한국 UTC+9"),
        ("14:00 UTC to 서울", "오후 11:00", "UTC → 서울 UTC+9"),
        ("9:00 KST in EST", "오후 7:00 (전날)", "한국 UTC+9 → 미국 동부 UTC-5"),
        ("12am CST in UTC", "오전 6:00", "미국 중부 UTC-6 → UTC"), ("12pm CST in UTC", "오후 6:00", "미국 중부 UTC-6 → UTC"),
        ("9:00 UTC to IST", "오후 2:30", "UTC → 인도 UTC+5:30"), ("10:00 CET to CEST", "오전 11:00", "중부 유럽 UTC+1 → 중부 유럽 서머타임 UTC+2"),
        ("9am new york to los angeles", "오전 6:00", "뉴욕 UTC-5 → 로스앤젤레스 UTC-8"), ("9am 도쿄 런던", "오전 12:00", "도쿄 UTC+9 → 런던 UTC"),
        ("now in Tokyo", "오후 12:00", "도쿄 UTC+9"), ("now in New York", "오후 10:00 (전날)", "뉴욕 UTC-5"), ("지금 파리", "오전 4:00", "파리 UTC+1"), ("NOW UTC", "오전 3:00", "UTC"),
    ]) func convertsTimes(query: String, expected: String, note: String) {
        #expect(answer(query)?.text == expected, "\(query)")
        #expect(answer(query)?.note == note, "\(query)")
        #expect(answer(query)?.copy == expected, "\(query)")
    }

    @Test func timesFollowDaylightSavingAndSkipMissingHours() {
        let seoul = TimeZone(identifier: "Asia/Seoul")!
        // 2026-07-01, 뉴욕은 서머타임이지만 EST는 쓴 그대로 읽는다.
        let summer = Date(timeIntervalSince1970: 1_782_864_000)
        #expect(LauncherAnswer.answer("9am new york to utc", now: summer, zone: seoul, rates: .off)?.text == "오후 1:00")
        #expect(LauncherAnswer.answer("9am EST to utc", now: summer, zone: seoul, rates: .off)?.text == "오후 2:00")
        // 2026-03-08 02:30은 뉴욕에 없는 시각이다.
        let gap = Date(timeIntervalSince1970: 1_772_971_200)
        #expect(LauncherAnswer.answer("2:30 new york to utc", now: gap, zone: seoul, rates: .off) == nil)
        #expect(LauncherAnswer.answer("3:30 new york to utc", now: gap, zone: seoul, rates: .off)?.text == "오전 7:30")
        #expect(LauncherAnswer.answer("23:30 pago pago to kiritimati", now: now, zone: seoul, rates: .off)?.text == "오전 12:30 (+2일)")
    }

    @Test(arguments: ["25:00 UTC to KST", "14:60 UTC to KST", "13pm UTC to KST", "0am UTC to KST", "14 UTC to KST", "2pm KST", "2pm in KST", "2pm XYZ to KST", "now in", "now in Nowhere"])
    func rejectsTimes(query: String) { #expect(answer(query) == nil, "\(query)") }

    @Test func answersCurrencyWithTheDateOfTheTable() throws {
        let rates = ExchangeRateStatus.ready(try ExchangeRates(json: Data(table.utf8)))
        for (query, expected) in [
            ("32000 KRW to USD", "25 USD"), ("$20 to 원", "25,600 KRW"), ("$20 원", "25,600 KRW"), ("100달러 엔", "16,000 JPY"), ("1,000원을 엔으로", "125 JPY"), ("1 krw to usd", "0.00078 USD"),
            ("€10 in usd", "12.5 USD"), ("100 pounds to usd", "149.31 USD"), ("₩1600 유로", "1 EUR"),
        ] {
            #expect(answer(query, rates: rates)?.text == expected, "\(query)")
            #expect(answer(query, rates: rates)?.note == "ECB 2026-12-24 기준")
            #expect(answer(query, rates: rates)?.copy == expected.replacing(",", with: ""))
        }
        // 표에 없는 통화, 같은 통화, 음수
        for query in ["10 usd to thb", "10 usd to $", "-10 usd to krw", "10 usd", "$20", "10 usd krw"] { #expect(answer(query, rates: rates) == nil, "\(query)") }

        for status in [ExchangeRateStatus.off, .loading, .failed] {
            let hint = try #require(answer("32000 KRW to USD", rates: status))
            #expect(hint.copy == nil)
        }
        #expect(answer("32000 KRW to USD")?.note?.contains("설정") == true)
    }

    @Test func englishAnswersHaveNoHangul() {
        L10n.withLanguage(.en) {
            #expect(answer("2pm PST in KST") == LauncherAnswer(text: "7:00 AM (next day)", note: "US Pacific UTC-8 → Korea UTC+9", copy: "7:00 AM (next day)"))
            #expect(answer("14:00 UTC to Seoul")?.note == "UTC → Seoul UTC+9")
            #expect(answer("100 m2 to pyeong")?.text == "30.25 pyeong")
            #expect(answer("90 min to h")?.text == "1.5 hr")
        }
    }
}

nonisolated final class FakeRateServer: URLProtocol {
    static let requests = Mutex<[URLRequest]>([])
    static let reply = Mutex<(status: Int, body: Data)>((200, Data()))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.requests.withLock { $0.append(request) }
        let (status, body) = Self.reply.withLock { $0 }
        let headers = ["Location": "https://example.com/rates", "Set-Cookie": "id=1; Domain=api.frankfurter.dev; Path=/"]
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        if status == 302 {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: "https://example.com/rates")!), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized)
struct ExchangeRateTests {
    @Test func downloadsOneFixedTableAndRefusesOddReplies() async throws {
        let session = ExchangeRateDownload.makeSession(protocolClasses: [FakeRateServer.self])
        #expect(session.configuration.httpCookieStorage == nil && !session.configuration.httpShouldSetCookies)
        FakeRateServer.requests.withLock { $0 = [] }
        FakeRateServer.reply.withLock { $0 = (200, Data(table.utf8)) }
        for _ in 0..<2 {
            let rates = try await ExchangeRateDownload.fetch(session: session)
            #expect(rates.date == "2026-12-24" && rates.rates["EUR"] == 1)
            #expect(rates.rates["GBP"] == Decimal(string: "0.83718"))
        }
        let row = #"{"date":"2026-12-24","base":"EUR","quote":"USD","rate":%}"#
        for (status, body) in [
            (302, table), (500, table), (404, table), (200, ""), (200, "[]"), (200, "{}"), (200, "[\(row.replacing("%", with: "0"))]"), (200, "[\(row.replacing("%", with: "-1"))]"),
            (200, table.replacing("2026-12-23", with: "어제")), (200, table.replacing("\"EUR\"", with: "\"USD\"")), (200, table + String(repeating: " ", count: ExchangeRateDownload.maxBytes)),
        ] {
            FakeRateServer.reply.withLock { $0 = (status, Data(body.utf8)) }
            await #expect(throws: (any Error).self, "\(status) \(body.prefix(80))") { try await ExchangeRateDownload.fetch(session: session) }
        }
        let requests = FakeRateServer.requests.withLock { $0 }
        #expect(Set(requests.compactMap(\.url)) == [ExchangeRateDownload.url])
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil && $0.httpBody == nil })
    }

    @Test func refreshesOnceADayAndKeepsTheLastTable() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let calls = Mutex(0), fails = Mutex(true)
        let rates = try ExchangeRates(json: Data(table.utf8))
        func make() -> ExchangeRateStore {
            let store = ExchangeRateStore(directory: directory, now: { clock.now }) {
                calls.withLock { $0 += 1 }
                if fails.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
                return rates
            }
            store.load()
            return store
        }
        let store = make()
        // 켜기 전에는 요청하지 않는다.
        store.refresh()
        #expect(store.status == .off && calls.withLock { $0 } == 0)

        store.setEnabled(true)
        #expect(store.status == .loading)
        try await waitUntil { store.status == .failed }
        store.refresh()
        #expect(calls.withLock { $0 } == 1, "실패한 뒤 바로 다시 요청하지 않는다")

        clock.now += 61
        fails.withLock { $0 = false }
        store.refresh()
        try await waitUntil { store.status == .ready(rates) }

        // 다시 시작해도 하루가 지나기 전에는 저장한 표를 쓴다.
        let restarted = make()
        clock.now += 86_000
        restarted.refresh()
        #expect(restarted.status == .ready(rates) && calls.withLock { $0 } == 2)

        clock.now += 500
        fails.withLock { $0 = true }
        restarted.refresh()
        try await waitUntil { calls.withLock { $0 } == 3 }
        #expect(restarted.status == .ready(rates), "오프라인이면 마지막 표를 쓴다")

        restarted.setEnabled(false)
        #expect(restarted.status == .off && make().status == .off)
    }
}
