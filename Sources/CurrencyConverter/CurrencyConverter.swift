import Foundation

/// The converter to fetch foreign exchange reference rates.
public final class CurrencyConverter: Sendable {
    private let source: ReferenceRatesXMLParser.Source
    private let session: URLSession

    public init() {
        source = .url(ReferenceRatesXMLParser.defaultXMLURL)
        session = .shared
    }

    public init(data: Data) {
        source = .data(data)
        session = .shared
    }

    init(contentsOf url: URL, session: URLSession = .shared) {
        source = .url(url)
        self.session = session
    }

    /// Fetch the latest reference rates from the source.
    ///
    /// Network requests run asynchronously and call completion on the URL session's
    /// delegate queue. Data-backed instances call completion synchronously.
    public func fetch(completion: @escaping @Sendable (Result<ReferenceRates, XMLParserError>) -> Void) {
        switch source {
        case .url(let url) where url.isFileURL:
            completion(Self.parse(ReferenceRatesXMLParser(contentsOf: url)))
        case .url(let url):
            session.dataTask(with: url) { data, response, error in
                if let error {
                    completion(.failure(.general(error)))
                    return
                }
                completion(Self.parseResponse(data: data, response: response))
            }.resume()
        case .data(let data):
            completion(Self.parse(ReferenceRatesXMLParser(data: data)))
        }
    }

    private static func parseResponse(data: Data?, response: URLResponse?) -> Result<ReferenceRates, XMLParserError> {
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode) else {
            return .failure(.custom("Unexpected HTTP response"))
        }
        guard let data else {
            return .failure(.custom("No reference rate data received"))
        }
        return parse(ReferenceRatesXMLParser(data: data))
    }

    private static func parse(_ parser: ReferenceRatesXMLParser) -> Result<ReferenceRates, XMLParserError> {
        // XMLParser delivers its delegate callbacks synchronously during parse().
        var result: Result<ReferenceRates, XMLParserError> = .failure(.custom("Parse failed"))
        parser.callbacks.parseSucceeded = { result = .success($0) }
        parser.callbacks.parseErrorOccurred = { result = .failure($0) }
        parser.parse()
        return result
    }

    /// Asynchronously fetch the latest reference rates from the source.
    /// Cancelling the calling task cancels an active network request and throws `CancellationError`.
    public func fetch() async throws -> ReferenceRates {
        try Task.checkCancellation()
        let result: Result<ReferenceRates, XMLParserError>
        switch source {
        case .url(let url) where url.isFileURL:
            result = Self.parse(ReferenceRatesXMLParser(contentsOf: url))
        case .url(let url):
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(from: url)
            } catch {
                // URLSession reports task cancellation as URLError.cancelled.
                try Task.checkCancellation()
                throw XMLParserError.general(error)
            }
            try Task.checkCancellation()
            result = Self.parseResponse(data: data, response: response)
        case .data(let data):
            result = Self.parse(ReferenceRatesXMLParser(data: data))
        }
        try Task.checkCancellation()
        return try result.get()
    }
}
