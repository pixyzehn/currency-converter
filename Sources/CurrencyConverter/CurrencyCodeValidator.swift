import Foundation

enum CurrencyCodeValidator {
    static func isValidCurrencyCode(_ currencyCode: String) -> Bool {
        supportedCodes.contains(currencyCode)
    }

    static func supportedCurrencyCodes(from isoCurrencyCodes: Set<String>) -> Set<String> {
        // Older systems omit these codes from their ISO tables, but the feed uses them.
        isoCurrencyCodes.union(["SLE", "XCG", "ZWG"]).subtracting(["XTS", "XXX"])
    }

    private static let supportedCodes: Set<String> = {
        if #available(iOS 16, macOS 13, *) {
            return supportedCurrencyCodes(from: Set(Locale.Currency.isoCurrencies.map(\.identifier)))
        } else {
            return supportedCurrencyCodes(from: Set(Locale.isoCurrencyCodes))
        }
    }()
}
