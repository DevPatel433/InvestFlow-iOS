import Foundation

extension Decimal {
    var double: Double { NSDecimalNumber(decimal: self).doubleValue }

    func rounded(_ scale: Int, mode: NSDecimalNumber.RoundingMode = .plain) -> Decimal {
        var value = self, result = Decimal()
        NSDecimalRound(&result, &value, scale, mode)
        return result
    }

    /// True when the value is smaller than one millionth (fractional-share dust).
    var isZeroish: Bool { abs(self) < Decimal(string: "0.000001")! }
}

enum Fmt {
    static func money(_ v: Decimal) -> String { v.formatted(.currency(code: AppConfig.currencyCode)) }
    static func signedMoney(_ v: Decimal) -> String { (v >= 0 ? "+" : "−") + money(abs(v)) }
    static func percent(_ v: Decimal) -> String { String(format: "%+.2f%%", v.double) }
    static func plainPercent(_ v: Double) -> String { String(format: "%.2f%%", v) }
    static func quantity(_ v: Decimal) -> String { v.formatted(.number.precision(.fractionLength(0...4))) }
}

enum Validators {
    static func isValidEmail(_ s: String) -> Bool {
        s.range(of: #"^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil
    }
    static func isStrongPassword(_ s: String) -> Bool {
        s.count >= 8 && s.rangeOfCharacter(from: .letters) != nil && s.rangeOfCharacter(from: .decimalDigits) != nil
    }
}

enum LoadState: Equatable {
    case idle, loading, loaded
    case failed(String)
}
