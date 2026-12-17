import Foundation

/// Represents the reference rates that has the date code and rates.
public struct ReferenceRates: Codable, Hashable, Sendable {
    private static let defaultCurrencyCode = "EUR"

    /// The date string, e.g. 2021-05-13.
    public let date: String
    private let rates: [CurrencyRate]

    /// Keeps positive, finite rates in input order. Explicit EUR rows and all
    /// entries for repeated currency codes are omitted.
    public init(date: String, rates: [CurrencyRate]) {
        self.date = date
        let counts = rates.reduce(into: [String: Int]()) { counts, entry in
            counts[entry.currencyCode, default: 0] += 1
        }
        self.rates = rates.filter { entry in
            entry.currencyCode != Self.defaultCurrencyCode
                && counts[entry.currencyCode] == 1
                && entry.rate.isFinite
                && entry.rate > 0
        }
    }

    /// Applies the same currency rules to stored snapshots as to directly supplied rates.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            date: container.decode(String.self, forKey: .date),
            rates: container.decode([CurrencyRate].self, forKey: .rates)
        )
    }

    /// Returns array of currency rates from the given parameters.
    /// Omits invalid rates and results outside the range of `Double`.
    /// Nonfinite amounts return an empty array.
    ///
    /// - Parameters:
    ///     - amount: The amount of the currency. The default is 1.
    ///     - baseCurrencyCode: The base currency code for the currency rates. The default is "EUR".
    public func rates(amount: Double = 1, baseCurrencyCode: String = "EUR") -> [CurrencyRate] {
        guard amount.isFinite,
              CurrencyCodeValidator.isValidCurrencyCode(baseCurrencyCode) else {
            return []
        }

        if baseCurrencyCode == Self.defaultCurrencyCode {
            return rates.compactMap { entry in
                guard CurrencyCodeValidator.isValidCurrencyCode(entry.currencyCode),
                      let converted = Self.convert(amount, fromRate: 1, toRate: entry.rate) else {
                    return nil
                }
                return CurrencyRate(currencyCode: entry.currencyCode, rate: converted)
            }
        }
        var currencyCodes = rates.map(\.currencyCode).filter { $0 != baseCurrencyCode }
        currencyCodes.append(Self.defaultCurrencyCode)
        return currencyCodes.compactMap { currencyCode in
            guard let converted = rate(
                amount: amount,
                fromCurrencyCode: baseCurrencyCode,
                toCurrencyCode: currencyCode
            ) else {
                return nil
            }
            return CurrencyRate(currencyCode: currencyCode, rate: converted)
        }
    }

    /// Returns the rate from the given parameters.
    /// Returns nil for nonfinite amounts, invalid rates, overflow, or a nonzero result that rounds to zero.
    ///
    /// - Parameters:
    ///     - amount: The amount of the currency. The default is 1.
    ///     - fromCurrencyCode: The currency code that you'd like to converted from.
    ///     - toCurrencyCode: The currency code that you'd like to converted to.
    public func rate(amount: Double = 1, fromCurrencyCode: String, toCurrencyCode: String) -> Double? {
        guard amount.isFinite,
              CurrencyCodeValidator.isValidCurrencyCode(fromCurrencyCode),
              CurrencyCodeValidator.isValidCurrencyCode(toCurrencyCode) else {
            return nil
        }

        guard fromCurrencyCode != toCurrencyCode else {
            return amount
        }

        guard let fromRate = referenceRate(for: fromCurrencyCode),
              let toRate = referenceRate(for: toCurrencyCode) else {
            return nil
        }
        return Self.convert(amount, fromRate: fromRate, toRate: toRate)
    }

    private static func convert(_ amount: Double, fromRate: Double, toRate: Double) -> Double? {
        guard !amount.isZero else { return amount }

        let ratio = toRate / fromRate
        var converted = amount * ratio
        if fromRate != 1 && (!ratio.isNormal || !converted.isNormal) {
            // An extreme ratio can overflow or lose precision before the amount scales it.
            // Keep the arithmetic near 1 and apply the combined power of two only once.
            let significand = (amount.significand / fromRate.significand) * toRate.significand
            let exponent = amount.exponent - fromRate.exponent + toRate.exponent
            converted = Double(sign: amount.sign, exponent: exponent, significand: significand)
        }
        return converted.isFinite && !converted.isZero ? converted : nil
    }

    private func referenceRate(for currencyCode: String) -> Double? {
        if currencyCode == Self.defaultCurrencyCode {
            return 1
        }
        return rates.first(where: { $0.currencyCode == currencyCode })?.rate
    }
}
