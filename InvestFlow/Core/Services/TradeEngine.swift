import Foundation

struct Order: Sendable {
    let stock: Stock
    let side: Side
    let quantity: Decimal
    let price: Decimal
    var total: Decimal { (quantity * price).rounded(2) }
}

enum TradeError: LocalizedError, Equatable {
    case invalidQuantity
    case belowMinimum(Decimal)
    case insufficientFunds(required: Decimal, available: Decimal)
    case insufficientShares(owned: Decimal)
    case noPrice

    var errorDescription: String? {
        switch self {
        case .invalidQuantity: "Enter a valid amount."
        case .belowMinimum(let m): "Minimum order is \(Fmt.money(m))."
        case .insufficientFunds(let r, let a): "You need \(Fmt.money(r)) but only have \(Fmt.money(a)) available."
        case .insufficientShares(let o): "You only own \(Fmt.quantity(o)) shares."
        case .noPrice: "Waiting for a live price…"
        }
    }
}

/// Pure, side-effect-free trading rules — trivially unit-testable.
enum TradeEngine {
    static let minimumOrderValue: Decimal = 1

    static func validate(_ order: Order, cash: Decimal, owned: Decimal) throws {
        guard order.quantity > 0, order.price > 0 else { throw TradeError.invalidQuantity }
        let closesPosition = order.side == .sell && order.quantity == owned
        guard order.total >= minimumOrderValue || closesPosition else { throw TradeError.belowMinimum(minimumOrderValue) }
        switch order.side {
        case .buy:
            guard order.total <= cash else { throw TradeError.insufficientFunds(required: order.total, available: cash) }
        case .sell:
            guard order.quantity <= owned else { throw TradeError.insufficientShares(owned: owned) }
        }
    }

    /// Fractional shares, rounded *down* to 6dp so you never spend more than you entered.
    static func quantity(forAmount amount: Decimal, price: Decimal) -> Decimal {
        price > 0 ? (amount / price).rounded(6, mode: .down) : 0
    }

    static func averageCost(oldQuantity: Decimal, oldAverage: Decimal, buyQuantity: Decimal, buyPrice: Decimal) -> Decimal {
        let total = oldQuantity + buyQuantity
        guard total > 0 else { return 0 }
        return ((oldQuantity * oldAverage + buyQuantity * buyPrice) / total).rounded(4)
    }
}
