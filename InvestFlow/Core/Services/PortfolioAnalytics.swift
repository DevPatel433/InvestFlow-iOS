import Foundation

struct HoldingSnapshot: Identifiable, Hashable {
    let stock: Stock
    let quantity: Decimal
    let averageCost: Decimal
    let price: Decimal
    let previousClose: Decimal

    var id: String { stock.symbol }
    var marketValue: Decimal { (quantity * price).rounded(2) }
    var costBasis: Decimal { (quantity * averageCost).rounded(2) }
    var pnl: Decimal { marketValue - costBasis }
    var pnlPercent: Decimal { costBasis == 0 ? 0 : (pnl / costBasis * 100).rounded(2) }
    var dayChange: Decimal { (quantity * (price - previousClose)).rounded(2) }
}

struct AllocationSlice: Identifiable, Hashable {
    let label: String
    let value: Decimal
    let weight: Double
    var id: String { label }
}

enum AllocationGrouping: String, CaseIterable, Identifiable {
    case sector = "Sector", holding = "Holding"
    var id: String { rawValue }
}

struct PortfolioSummary: Equatable {
    var holdingsValue: Decimal = 0
    var cash: Decimal = 0
    var costBasis: Decimal = 0
    var unrealisedPnL: Decimal = 0
    var unrealisedPercent: Decimal = 0
    var dayChange: Decimal = 0
    var dayChangePercent: Decimal = 0
    var bestSymbol: String?
    var worstSymbol: String?
    var totalValue: Decimal { holdingsValue + cash }
}

enum PortfolioAnalytics {
    static func summary(holdings: [HoldingSnapshot], cash: Decimal) -> PortfolioSummary {
        let value = holdings.reduce(Decimal(0)) { $0 + $1.marketValue }
        let cost = holdings.reduce(Decimal(0)) { $0 + $1.costBasis }
        let day = holdings.reduce(Decimal(0)) { $0 + $1.dayChange }
        let pnl = value - cost
        let ranked = holdings.sorted { $0.pnlPercent > $1.pnlPercent }
        return PortfolioSummary(
            holdingsValue: value, cash: cash, costBasis: cost, unrealisedPnL: pnl,
            unrealisedPercent: cost == 0 ? 0 : (pnl / cost * 100).rounded(2),
            dayChange: day,
            dayChangePercent: (value - day) == 0 ? 0 : (day / (value - day) * 100).rounded(2),
            bestSymbol: ranked.first?.stock.symbol, worstSymbol: ranked.last?.stock.symbol)
    }

    static func allocation(holdings: [HoldingSnapshot], cash: Decimal, by grouping: AllocationGrouping) -> [AllocationSlice] {
        var buckets: [String: Decimal] = [:]
        for h in holdings {
            let key = grouping == .sector ? h.stock.sector.rawValue : h.stock.symbol
            buckets[key, default: 0] += h.marketValue
        }
        if cash > 0 { buckets["Cash"] = cash }
        let total = buckets.values.reduce(0, +)
        guard total > 0 else { return [] }
        return buckets.map { AllocationSlice(label: $0.key, value: $0.value, weight: ($0.value / total).double) }
            .sorted { $0.value > $1.value }
    }

    /// Back-casts today's holdings over a historical window (like most retail apps' "performance" chart).
    static func performanceSeries(quantities: [String: Decimal], histories: [String: [PricePoint]]) -> [PricePoint] {
        let usable = quantities.filter { histories[$0.key]?.isEmpty == false }
        guard let n = usable.keys.compactMap({ histories[$0]?.count }).min(), n > 0,
              let reference = usable.keys.sorted().first.flatMap({ histories[$0] }) else { return [] }
        return (0..<n).map { i in
            let value = usable.reduce(0.0) { $0 + $1.value.double * (histories[$1.key]?[i].price ?? 0) }
            return PricePoint(date: reference[i].date, price: value)
        }
    }

    /// Standard deviation of period returns, in percent.
    static func volatility(_ series: [PricePoint]) -> Double {
        let returns = zip(series.dropFirst(), series).compactMap { cur, prev in prev.price > 0 ? cur.price / prev.price - 1 : nil }
        guard returns.count > 1 else { return 0 }
        let mean = returns.reduce(0, +) / Double(returns.count)
        let variance = returns.reduce(0) { $0 + pow($1 - mean, 2) } / Double(returns.count - 1)
        return sqrt(variance) * 100
    }

    /// Largest peak-to-trough decline, in percent (positive number).
    static func maxDrawdown(_ series: [PricePoint]) -> Double {
        var peak = 0.0, worst = 0.0
        for p in series {
            peak = max(peak, p.price)
            if peak > 0 { worst = max(worst, (peak - p.price) / peak) }
        }
        return worst * 100
    }

    static func change(_ series: [PricePoint]) -> (abs: Double, pct: Double) {
        guard let first = series.first, let last = series.last, first.price > 0 else { return (0, 0) }
        return (last.price - first.price, (last.price / first.price - 1) * 100)
    }
}

/// Fetches histories concurrently (structured concurrency) and builds a portfolio performance series.
enum PerformanceService {
    static func series(market: MarketDataService, quantities: [String: Decimal], range: ChartRange) async throws -> [PricePoint] {
        guard !quantities.isEmpty else { return [] }
        let histories = try await withThrowingTaskGroup(of: (String, [PricePoint]).self) { group in
            for symbol in quantities.keys {
                group.addTask { (symbol, try await market.history(symbol: symbol, range: range)) }
            }
            var out: [String: [PricePoint]] = [:]
            for try await (symbol, history) in group { out[symbol] = history }
            return out
        }
        return PortfolioAnalytics.performanceSeries(quantities: quantities, histories: histories)
    }
}
