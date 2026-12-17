# currency-converter

[![CI](https://github.com/pixyzehn/currency-converter/actions/workflows/ci.yml/badge.svg)](https://github.com/pixyzehn/currency-converter/actions/workflows/ci.yml)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fpixyzehn%2Fcurrency-converter%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/pixyzehn/currency-converter)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fpixyzehn%2Fcurrency-converter%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/pixyzehn/currency-converter)

A simple currency converter library using the XML data from [expenses.cash](https://expenses.cash) (originally from [European Central Bank](https://www.ecb.europa.eu/home/html/index.en.html)). The library has been created and used for [Expenses.app](https://expenses.cash). It fetches the latest foreign exchange reference rates and returns the objects in a simple way.

Each fetch expects a single dated snapshot with one entry per currency. Duplicate currencies or multiple dated snapshots cause an `XMLParserError` instead of combining ambiguous rates.

Currency rows must be direct children of the dated snapshot. EUR is the implicit base currency, so explicit EUR rows are rejected.

The converter supports SLE, XCG, and ZWG even on systems whose currency lists predate those codes.

When you initialize or decode `ReferenceRates` directly, it discards nonpositive and nonfinite rates, explicit EUR rows, and all rows for any repeated currency code. The remaining rates keep their original order and can be saved with the default `JSONEncoder`.

`CurrencyConverter` conforms to `Sendable`, so you can store it in a `@MainActor` view model and call `fetch()` asynchronously.

Cancelling the task awaiting `fetch()` cancels any active network request and throws `CancellationError`. If synchronous XML parsing has already started, it finishes before cancellation is reported.

The completion-based API requires a `@Sendable` closure and delivers network results on the URLSession delegate queue. Dispatch UI updates to the main actor. Fetches initialized with `Data` invoke completion synchronously. Both APIs report HTTP errors and transport failures as `XMLParserError`.

Conversions return `nil` for nonfinite amounts, missing rates, and results that overflow `Double` or round a nonzero amount to zero. Lists omit invalid conversions and return an empty array for nonfinite amounts. Zero and negative amounts remain supported.
