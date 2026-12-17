@testable import CurrencyConverter
import Testing
import Foundation

struct CurrencyConverterTests {
    @Test func converterFetch() async throws {
        let testXMLURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("xml")
        try testXMLData.write(to: testXMLURL)
        defer {
            try? FileManager.default.removeItem(at: testXMLURL)
        }

        let converter = CurrencyConverter(contentsOf: testXMLURL)
        let referenceRates = try await converter.fetch()

        #expect(referenceRates.date == "2021-05-07")
        #expect(referenceRates.rates(baseCurrencyCode: "USD").count == referenceRates.rates(baseCurrencyCode: "JPY").count)
        #expect(referenceRates.rates(baseCurrencyCode: "XXX").count == 0)
    }

    @Test @MainActor func mainActorCanFetchWithStoredConverter() async throws {
        @MainActor final class RatesModel {
            let converter: CurrencyConverter

            init(data: Data) {
                converter = CurrencyConverter(data: data)
            }

            func refresh() async throws -> ReferenceRates {
                try await converter.fetch()
            }
        }

        let model = RatesModel(data: testXMLData)
        let snapshot = try await model.refresh()
        #expect(snapshot.date == "2021-05-07")
    }

    @Test func referenceRatesRate() async throws {
        let converter = CurrencyConverter(data: testXMLData)
        let referenceRates = try await converter.fetch()
        #expect(referenceRates.rate(amount: 6, fromCurrencyCode: "EUR", toCurrencyCode: "JPY") == 131.76 * 6)
        #expect(referenceRates.rate(amount: 10, fromCurrencyCode: "USD", toCurrencyCode: "JPY") == 131.76 / 1.2059 * 10)
        #expect(referenceRates.rate(amount: 100, fromCurrencyCode: "BRL", toCurrencyCode: "NZD") == 1.6730 / 6.3801 * 100)
        #expect(referenceRates.rate(amount: 2, fromCurrencyCode: "USD", toCurrencyCode: "EUR") == 1 / 1.2059 * 2)
        #expect(referenceRates.rate(amount: 2, fromCurrencyCode: "USD", toCurrencyCode: "USD") == 2)
        #expect(referenceRates.rate(amount: 2, fromCurrencyCode: "USD", toCurrencyCode: "XXX") == nil)
        #expect(referenceRates.rate(amount: 2, fromCurrencyCode: "XXX", toCurrencyCode: "USD") == nil)
        #expect(referenceRates.rate(amount: 2, fromCurrencyCode: "XXX", toCurrencyCode: "XXX") == nil)
    }

    @Test func referenceRatesRates() async throws {
        let converter = CurrencyConverter(data: testXMLData)
        let referenceRates = try await converter.fetch()
        #expect(referenceRates.rates(amount: 1, baseCurrencyCode: "EUR").first(where: { $0.currencyCode == "USD" })?.rate == 1.2059)
        #expect(referenceRates.rates(amount: 1, baseCurrencyCode: "USD").first(where: { $0.currencyCode == "EUR" })?.rate == 1 / 1.2059)
        #expect(referenceRates.rates(amount: 1, baseCurrencyCode: "JPY").first(where: { $0.currencyCode == "USD" })?.rate == 1.2059 / 131.76)
        #expect(referenceRates.rates(amount: 1, baseCurrencyCode: "XXX") == [])
    }

    @Test func referenceRatesRatesScalesAmountForEURBase() async throws {
        let converter = CurrencyConverter(data: testXMLData)
        let referenceRates = try await converter.fetch()
        let scaledRates = referenceRates.rates(amount: 2, baseCurrencyCode: "EUR")
        #expect(scaledRates.first(where: { $0.currencyCode == "USD" })?.rate == 1.2059 * 2)
        #expect(scaledRates.first(where: { $0.currencyCode == "JPY" })?.rate == 131.76 * 2)
    }

    @Test func converterFetchResetsStateBetweenParses() async throws {
        let converter = CurrencyConverter(data: testXMLData)
        let first = try await converter.fetch()
        let second = try await converter.fetch()
        let firstRates = first.rates(baseCurrencyCode: "EUR")
        let secondRates = second.rates(baseCurrencyCode: "EUR")
        #expect(firstRates.count == secondRates.count)
        #expect(Set(secondRates.map(\.currencyCode)).count == secondRates.count)
    }

    @Test func parserErrorsWhenXMLParserInitFails() {
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        #expect(FileManager.default.fileExists(atPath: missingURL.path) == false)
        let parser = ReferenceRatesXMLParser(contentsOf: missingURL)
        var receivedError: XMLParserError?
        parser.callbacks.parseErrorOccurred = { error in
            receivedError = error
        }
        parser.callbacks.parseSucceeded = { _ in
            receivedError = .custom("Unexpected success")
        }
        parser.parse()
        #expect(receivedError != nil)
    }

    @Test func olderCurrencyTablesSupportNewerFeedCurrencies() {
        let codes = CurrencyCodeValidator.supportedCurrencyCodes(from: ["EUR", "USD", "XTS", "XXX"])
        #expect(codes == ["EUR", "USD", "SLE", "XCG", "ZWG"])
    }

    @Test func parserAcceptsNewerFeedCurrencies() async throws {
        let xml = """
        <Cube time="2026-12-16">
            <Cube currency="USD" rate="2"/>
            <Cube currency="SLE" rate="24"/>
            <Cube currency="XCG" rate="1.5"/>
            <Cube currency="ZWG" rate="30"/>
        </Cube>
        """
        let snapshot = try await CurrencyConverter(data: Data(xml.utf8)).fetch()
        #expect(snapshot.rates().map(\.currencyCode) == ["USD", "SLE", "XCG", "ZWG"])
        #expect(snapshot.rate(fromCurrencyCode: "SLE", toCurrencyCode: "XCG") == 0.0625)
        #expect(snapshot.rate(fromCurrencyCode: "USD", toCurrencyCode: "ZWG") == 15)
        #expect(snapshot.rates(baseCurrencyCode: "XCG").map(\.currencyCode) == ["USD", "SLE", "ZWG", "EUR"])
    }

    @Test func parserRejectsNonExchangeRateCurrencyCodes() async {
        let xmlData = testXMLData(replacing: #"currency="USD""#, with: #"currency="XXX""#)
        let converter = CurrencyConverter(data: xmlData)
        var didThrow = false

        do {
            _ = try await converter.fetch()
        } catch {
            didThrow = true
        }

        #expect(didThrow)
    }

    @Test func parserRejectsIncompleteCurrencyRows() async {
        let xmlData = testXMLData(replacing: #" currency="USD""#, with: "")
        let converter = CurrencyConverter(data: xmlData)
        var didThrow = false

        do {
            _ = try await converter.fetch()
        } catch {
            didThrow = true
        }

        #expect(didThrow)
    }

    @Test func parserRejectsInvalidDates() async {
        let xmlData = testXMLData(replacing: #"time="2021-05-07""#, with: #"time="2021-99-99""#)
        let converter = CurrencyConverter(data: xmlData)
        var didThrow = false

        do {
            _ = try await converter.fetch()
        } catch {
            didThrow = true
        }

        #expect(didThrow)
    }

    @Test func parserRejectsInvalidRates() async {
        let invalidRates = ["0", "-1", "nan", "inf"]

        for invalidRate in invalidRates {
            let xmlData = testXMLData(replacing: #"rate="1.2059""#, with: #"rate="\#(invalidRate)""#)
            let converter = CurrencyConverter(data: xmlData)
            var didThrow = false

            do {
                _ = try await converter.fetch()
            } catch {
                didThrow = true
            }

            #expect(didThrow)
        }
    }

    @Test func converterReleasesCompletionAfterFetch() {
        final class LifetimeToken: Sendable {}

        let converter = CurrencyConverter(data: testXMLData)
        weak var retainedToken: LifetimeToken?
        do {
            let token = LifetimeToken()
            retainedToken = token
            converter.fetch { [token] _ in
                _ = token
            }
        }
        #expect(retainedToken == nil)
        withExtendedLifetime(converter) {}
    }

    @Test func parserRejectsAmbiguousRateSnapshots() async {
        let ambiguousEntries = [
            #"<Cube currency="USD" rate="2"/>"#,
            #"</Cube><Cube time="2021-05-08">"#,
            #"</Cube><Cube time="2021-05-07">"#,
        ]

        for entry in ambiguousEntries {
            let data = testXMLData(
                replacing: #"<Cube currency="USD" rate="1.2059"/>"#,
                with: #"<Cube currency="USD" rate="1.2059"/>"# + entry
            )
            await #expect(throws: XMLParserError.self) {
                try await CurrencyConverter(data: data).fetch()
            }
        }
    }

    @Test func parserRejectsRatesOutsideSnapshot() async {
        let row = #"<Cube currency="USD" rate="2"/>"#
        let snapshots = [
            #"<Cube>\#(row)<Cube time="2026-10-15"/></Cube>"#,
            #"<Cube><Cube time="2026-10-15"/>\#(row)</Cube>"#,
            #"<Cube><Cube time="2026-10-15"><Other>\#(row)</Other></Cube></Cube>"#,
            #"<Cube time="2026-10-15" currency="USD" rate="2"/>"#,
        ]
        for xml in snapshots {
            await #expect(throws: XMLParserError.self) {
                try await CurrencyConverter(data: Data(xml.utf8)).fetch()
            }
        }
    }

    @Test func parserRejectsExplicitEUR() async {
        for rate in ["1", "5"] {
            let data = testXMLData(
                replacing: #"<Cube currency="USD" rate="1.2059"/>"#,
                with: #"<Cube currency="EUR" rate="\#(rate)"/>"#
            )
            await #expect(throws: XMLParserError.self) {
                try await CurrencyConverter(data: data).fetch()
            }
        }
    }

    private func makeRateSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RateURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    @Test func networkFetchReturnsBeforeResponse() async throws {
        let session = makeRateSession()
        defer { session.invalidateAndCancel() }
        let converter = CurrencyConverter(contentsOf: URL(string: "https://rates.invalid/success")!, session: session)
        let returned = DispatchSemaphore(value: 0)
        let result: Result<ReferenceRates, XMLParserError> = await withCheckedContinuation { continuation in
            converter.fetch { result in
                // A synchronous fetch cannot observe this signal before returning.
                #expect(returned.wait(timeout: .now() + 2) == .success)
                continuation.resume(returning: result)
            }
            returned.signal()
        }
        let rates = try result.get()
        #expect(rates.rate(fromCurrencyCode: "EUR", toCurrencyCode: "USD") == 2)
    }

    @Test func asyncNetworkFetchParsesResponse() async throws {
        let session = makeRateSession()
        defer { session.invalidateAndCancel() }
        let converter = CurrencyConverter(contentsOf: URL(string: "https://rates.invalid/success")!, session: session)
        let rates = try await converter.fetch()
        #expect(rates.rate(fromCurrencyCode: "EUR", toCurrencyCode: "USD") == 2)
    }

    @Test func cancelledFetchSkipsNetworkRequest() async {
        let session = makeRateSession()
        defer { session.invalidateAndCancel() }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let url = URL(string: "https://rates.invalid/unexpected")!
            return try await CurrencyConverter(contentsOf: url, session: session).fetch()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await waitForSignal(RateURLProtocol.unexpectedRequest, timeout: .now()) == false)
    }

    @Test func cancelledFetchSkipsParsing() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await CurrencyConverter(data: Data()).fetch()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func cancellingFetchStopsInFlightRequest() async throws {
        let session = makeRateSession()
        defer { session.invalidateAndCancel() }
        let task = Task {
            let url = URL(string: "https://rates.invalid/pending")!
            return try await CurrencyConverter(contentsOf: url, session: session).fetch()
        }

        try #require(await waitForSignal(RateURLProtocol.started))
        task.cancel()
        try #require(await waitForSignal(RateURLProtocol.stopped))
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    private func waitForSignal(_ signal: DispatchSemaphore, timeout: DispatchTime = .now() + 2) async -> Bool {
        // Bound the wait without blocking a Swift concurrency worker.
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: signal.wait(timeout: timeout) == .success)
            }
        }
    }

    @Test func networkFetchRejectsHTTPAndTransportErrors() async {
        let session = makeRateSession()
        defer { session.invalidateAndCancel() }
        for path in ["http-error", "transport-error", "transport-cancelled"] {
            let converter = CurrencyConverter(contentsOf: URL(string: "https://rates.invalid/" + path)!, session: session)
            await #expect(throws: XMLParserError.self) {
                try await converter.fetch()
            }
        }
    }

    @Test func safeCallbackAllowsReentry() {
        let callback = SafeCallback()
        var calls = 0
        callback.call {
            calls += 1
            callback.call { calls += 1 }
        }
        callback.call { calls += 1 }
        #expect(calls == 1)
    }

    @Test func malformedXMLCompletesExactlyOnce() {
        let malformedDocuments = [
            "",
            "not XML",
            "<Cube>",
            "<Cube/>",
            #"<Cube time="2021-05-07"><Cube currency="USD" rate="0"/></Cube>"#,
            #"<Cube time="2021-05-07"><Cube currency="USD" rate="2"/></Cube><broken>"#,
            #"<!DOCTYPE Cube [<!ENTITY rate "2">]><Cube time="2021-05-07"><Cube currency="USD" rate="&missing;"/></Cube>"#,
        ]
        for xml in malformedDocuments {
            let parser = ReferenceRatesXMLParser(data: Data(xml.utf8))
            var successes = 0
            var failures = 0
            parser.callbacks.parseSucceeded = { _ in successes += 1 }
            parser.callbacks.parseErrorOccurred = { _ in failures += 1 }
            parser.parse()
            #expect(successes == 0)
            #expect(failures == 1)
            parser.parse()
            #expect(successes == 0)
            #expect(failures == 2)
        }
    }

    @Test func conversionsRejectNonfiniteAmounts() {
        let referenceRates = ReferenceRates(date: "2021-05-07", rates: [
            CurrencyRate(currencyCode: "USD", rate: 2),
        ])
        for amount in [Double.nan, .infinity, -.infinity] {
            for base in ["EUR", "USD"] {
                #expect(referenceRates.rates(amount: amount, baseCurrencyCode: base).isEmpty)
                for target in ["EUR", "USD"] {
                    #expect(referenceRates.rate(amount: amount, fromCurrencyCode: base, toCurrencyCode: target) == nil)
                }
            }
        }
    }

    @Test func storedRatesOmitAllEntriesForDuplicateCurrencies() throws {
        let jpy = CurrencyRate(currencyCode: "JPY", rate: 100)
        for values in [[2.0, 3.0], [3.0, 2.0], [2.0, 2.0], [0.0, 2.0], [2.0, 3.0, 4.0]] {
            let rows = values.map { CurrencyRate(currencyCode: "USD", rate: $0) } + [jpy]
            for snapshot in try initializedAndDecodedSnapshots(rates: rows) {
                #expect(snapshot.rates() == [jpy])
                #expect(snapshot.rate(fromCurrencyCode: "EUR", toCurrencyCode: "USD") == nil)
                #expect(snapshot.rate(fromCurrencyCode: "USD", toCurrencyCode: "JPY") == nil)
                #expect(snapshot.rates(baseCurrencyCode: "USD").isEmpty)
                #expect(snapshot.rates(baseCurrencyCode: "JPY") == [CurrencyRate(currencyCode: "EUR", rate: 0.01)])
            }
        }
    }

    @Test func storedRatesKeepEURImplicit() throws {
        let usd = CurrencyRate(currencyCode: "USD", rate: 2)
        let rows = [CurrencyRate(currencyCode: "EUR", rate: 5), usd]
        for snapshot in try initializedAndDecodedSnapshots(rates: rows) {
            #expect(snapshot.rates() == [usd])
            #expect(snapshot.rate(amount: 100, fromCurrencyCode: "EUR", toCurrencyCode: "EUR") == 100)
            #expect(snapshot.rates(amount: 100, baseCurrencyCode: "USD") == [CurrencyRate(currencyCode: "EUR", rate: 50)])
        }
    }

    @Test func invalidRatesAreDiscardedBeforeEncoding() throws {
        let usd = CurrencyRate(currencyCode: "USD", rate: 2)
        let jpy = CurrencyRate(currencyCode: "JPY", rate: 100)
        let rows = [
            usd,
            CurrencyRate(currencyCode: "GBP", rate: .nan),
            CurrencyRate(currencyCode: "AUD", rate: .infinity),
            CurrencyRate(currencyCode: "CAD", rate: -.infinity),
            CurrencyRate(currencyCode: "CHF", rate: 0),
            CurrencyRate(currencyCode: "NZD", rate: -1),
            jpy,
        ]
        for snapshot in try initializedAndDecodedSnapshots(rates: rows) {
            #expect(snapshot == ReferenceRates(date: snapshot.date, rates: [usd, jpy]))
            let data = try JSONEncoder().encode(snapshot)
            let restored = try JSONDecoder().decode(ReferenceRates.self, from: data)
            #expect(restored.rates() == [usd, jpy])
            #expect(restored.rate(fromCurrencyCode: "USD", toCurrencyCode: "JPY") == 50)
        }
    }

    @Test func conversionsRejectInvalidStoredRates() throws {
        for invalidRate in [0, -1, Double.nan, .infinity, -.infinity] {
            let referenceRates = ReferenceRates(date: "2021-05-07", rates: [
                CurrencyRate(currencyCode: "USD", rate: invalidRate),
                CurrencyRate(currencyCode: "JPY", rate: 100),
            ])
            #expect(referenceRates.rate(fromCurrencyCode: "EUR", toCurrencyCode: "USD") == nil)
            #expect(referenceRates.rate(fromCurrencyCode: "USD", toCurrencyCode: "EUR") == nil)
            #expect(referenceRates.rate(fromCurrencyCode: "USD", toCurrencyCode: "JPY") == nil)
            #expect(referenceRates.rates().map(\.currencyCode) == ["JPY"])
            #expect(referenceRates.rates(baseCurrencyCode: "USD").isEmpty)
        }
        let data = Data(#"{"date":"2021-05-07","rates":[{"currencyCode":"USD","rate":0}]}"#.utf8)
        let decoded = try JSONDecoder().decode(ReferenceRates.self, from: data)
        #expect(decoded.rate(fromCurrencyCode: "USD", toCurrencyCode: "EUR") == nil)
    }

    @Test func conversionsRecoverFromOverflowingRateRatios() {
        let tiny = 1e-310
        let snapshot = ReferenceRates(date: "2026-12-16", rates: [
            CurrencyRate(currencyCode: "USD", rate: tiny),
            CurrencyRate(currencyCode: "JPY", rate: 1e200),
        ])
        for scale in [0.0, 1.0, -2.0] {
            let amount = scale * tiny
            #expect(snapshot.rate(amount: amount, fromCurrencyCode: "USD", toCurrencyCode: "EUR") == scale)
            #expect(snapshot.rate(amount: amount, fromCurrencyCode: "USD", toCurrencyCode: "JPY") == scale * 1e200)
            #expect(snapshot.rates(amount: amount, baseCurrencyCode: "USD") == [
                CurrencyRate(currencyCode: "JPY", rate: scale * 1e200),
                CurrencyRate(currencyCode: "EUR", rate: scale),
            ])
        }
    }

    @Test func conversionsRecoverFromUnderflowingRateRatios() {
        let snapshot = ReferenceRates(date: "2026-12-16", rates: [
            CurrencyRate(currencyCode: "USD", rate: 1e200),
            CurrencyRate(currencyCode: "JPY", rate: 1e-200),
        ])
        for amount in [1e200, -1e200] {
            let expected = amount > 0 ? 1e-200 : -1e-200
            #expect(snapshot.rate(amount: amount, fromCurrencyCode: "USD", toCurrencyCode: "JPY") == expected)
            let list = snapshot.rates(amount: amount, baseCurrencyCode: "USD")
            #expect(list.first(where: { $0.currencyCode == "JPY" })?.rate == expected)
        }
    }

    @Test func conversionsPreserveSubnormalResultsAndOmitUnrepresentableOnes() {
        let least = Double.leastNonzeroMagnitude
        let snapshot = ReferenceRates(date: "2026-12-16", rates: [
            CurrencyRate(currencyCode: "USD", rate: 2),
            CurrencyRate(currencyCode: "JPY", rate: least),
            CurrencyRate(currencyCode: "GBP", rate: 3 * least),
        ])
        #expect(snapshot.rate(amount: 2, fromCurrencyCode: "USD", toCurrencyCode: "JPY") == least)
        #expect(snapshot.rate(amount: 2, fromCurrencyCode: "USD", toCurrencyCode: "GBP") == 3 * least)
        #expect(snapshot.rate(amount: 0.25, fromCurrencyCode: "EUR", toCurrencyCode: "JPY") == nil)
        #expect(snapshot.rates(amount: 0.25).map(\.currencyCode) == ["USD", "GBP"])
        #expect(snapshot.rate(fromCurrencyCode: "USD", toCurrencyCode: "JPY") == nil)
        #expect(snapshot.rates(baseCurrencyCode: "USD").map(\.currencyCode) == ["GBP", "EUR"])
        #expect(snapshot.rate(fromCurrencyCode: "JPY", toCurrencyCode: "USD") == nil)
        #expect(snapshot.rates(baseCurrencyCode: "JPY") == [CurrencyRate(currencyCode: "GBP", rate: 3)])
    }

    @Test func conversionsRejectOverflowAndPreserveFiniteAmounts() {
        let referenceRates = ReferenceRates(date: "2021-05-07", rates: [
            CurrencyRate(currencyCode: "USD", rate: 2),
            CurrencyRate(currencyCode: "JPY", rate: Double.leastNonzeroMagnitude),
        ])
        #expect(referenceRates.rate(amount: .greatestFiniteMagnitude, fromCurrencyCode: "EUR", toCurrencyCode: "USD") == nil)
        #expect(referenceRates.rate(fromCurrencyCode: "JPY", toCurrencyCode: "EUR") == nil)
        #expect(referenceRates.rates(amount: .greatestFiniteMagnitude).allSatisfy { $0.rate.isFinite })
        for amount in [0.0, -2.0, 2.0] {
            #expect(referenceRates.rate(amount: amount, fromCurrencyCode: "EUR", toCurrencyCode: "USD") == amount * 2)
            #expect(referenceRates.rate(amount: amount, fromCurrencyCode: "USD", toCurrencyCode: "USD") == amount)
        }
    }

    private func initializedAndDecodedSnapshots(rates: [CurrencyRate]) throws -> [ReferenceRates] {
        // Encode the raw rows so the initializer can't sanitize the decoder's input.
        struct StoredSnapshot: Codable, Equatable {
            let date: String
            let rates: [CurrencyRate]
        }

        let stored = StoredSnapshot(date: "2026-12-16", rates: rates)
        // Only the input fixture needs a custom strategy for nonfinite numbers.
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN"
        )
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN"
        )
        let data = try encoder.encode(stored)
        let decoded = try decoder.decode(ReferenceRates.self, from: data)
        let initialized = ReferenceRates(date: stored.date, rates: rates)
        #expect(initialized == decoded)
        let encoded = try JSONEncoder().encode(decoded)
        let saved = try JSONDecoder().decode(StoredSnapshot.self, from: encoded)
        #expect(saved == StoredSnapshot(date: stored.date, rates: decoded.rates()))
        return [initialized, decoded]
    }

    private var testXMLData: Data {
        testXML.data(using: .utf8)!
    }

    private func testXMLData(replacing target: String, with replacement: String) -> Data {
        testXML.replacingOccurrences(of: target, with: replacement).data(using: .utf8)!
    }

    private var testXML: String {
        """
        <gesmes:Envelope xmlns:gesmes="http://www.gesmes.org/xml/2002-08-01" xmlns="https://expenses.cash/eurofxref">
        <gesmes:subject>Reference rates</gesmes:subject>
        <gesmes:Sender>
        <gesmes:name>Expenses</gesmes:name>
        </gesmes:Sender>
        <Cube>
        <Cube time="2021-05-07">
        <Cube currency="USD" rate="1.2059"/>
        <Cube currency="JPY" rate="131.76"/>
        <Cube currency="BGN" rate="1.9558"/>
        <Cube currency="CZK" rate="25.682"/>
        <Cube currency="DKK" rate="7.4361"/>
        <Cube currency="GBP" rate="0.86810"/>
        <Cube currency="HUF" rate="358.01"/>
        <Cube currency="PLN" rate="4.5754"/>
        <Cube currency="RON" rate="4.9265"/>
        <Cube currency="SEK" rate="10.1263"/>
        <Cube currency="CHF" rate="1.0963"/>
        <Cube currency="ISK" rate="150.50"/>
        <Cube currency="NOK" rate="10.0125"/>
        <Cube currency="HRK" rate="7.5345"/>
        <Cube currency="RUB" rate="89.4671"/>
        <Cube currency="TRY" rate="10.0019"/>
        <Cube currency="AUD" rate="1.5523"/>
        <Cube currency="BRL" rate="6.3801"/>
        <Cube currency="CAD" rate="1.4689"/>
        <Cube currency="CNY" rate="7.7809"/>
        <Cube currency="HKD" rate="9.3661"/>
        <Cube currency="IDR" rate="17208.37"/>
        <Cube currency="ILS" rate="3.9438"/>
        <Cube currency="INR" rate="88.6375"/>
        <Cube currency="KRW" rate="1350.52"/>
        <Cube currency="MXN" rate="24.2006"/>
        <Cube currency="MYR" rate="4.9587"/>
        <Cube currency="NZD" rate="1.6730"/>
        <Cube currency="PHP" rate="57.747"/>
        <Cube currency="SGD" rate="1.6061"/>
        <Cube currency="THB" rate="37.588"/>
        <Cube currency="ZAR" rate="17.1863"/>
        </Cube>
        </Cube>
        </gesmes:Envelope>
        """
    }
}

private final class RateURLProtocol: URLProtocol, @unchecked Sendable {
    static let unexpectedRequest = DispatchSemaphore(value: 0)
    static let started = DispatchSemaphore(value: 0)
    static let stopped = DispatchSemaphore(value: 0)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        if url.path == "/pending" {
            Self.started.signal()
            return
        }
        if url.path == "/unexpected" {
            Self.unexpectedRequest.signal()
        }
        if url.path == "/transport-error" || url.path == "/transport-cancelled" {
            let code: URLError.Code = url.path == "/transport-cancelled" ? .cancelled : .notConnectedToInternet
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: url.path == "/http-error" ? 503 : 200,
            httpVersion: nil,
            headerFields: nil
        )!
        let xml = #"<Cube><Cube time="2026-10-15"><Cube currency="USD" rate="2"/></Cube></Cube>"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(xml.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        if request.url?.path == "/pending" {
            Self.stopped.signal()
        }
    }
}
