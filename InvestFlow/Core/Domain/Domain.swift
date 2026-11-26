import Foundation

enum Sector: String, CaseIterable, Codable, Identifiable, Sendable {
    case technology = "Technology", financials = "Financials", healthcare = "Healthcare"
    case energy = "Energy", consumer = "Consumer", industrials = "Industrials", etfs = "ETFs", other = "Other"
    var id: String { rawValue }
}

enum Side: String, Codable, CaseIterable, Sendable {
    case buy, sell
    var title: String { rawValue.capitalized }
}

struct Stock: Identifiable, Hashable, Codable, Sendable {
    let symbol: String
    let name: String
    let sector: Sector
    var id: String { symbol }
}

struct Quote: Hashable, Sendable {
    let symbol: String
    let price: Decimal
    let previousClose: Decimal
    let timestamp: Date

    var change: Decimal { price - previousClose }
    var changePercent: Decimal { previousClose == 0 ? 0 : (change / previousClose * 100).rounded(2) }
    var isUp: Bool { change >= 0 }
}

/// Chart data point. `Double` (not `Decimal`) on purpose: it is display-only and Swift Charts plots Doubles.
struct PricePoint: Identifiable, Hashable, Sendable {
    let date: Date
    let price: Double
    var id: Date { date }
}

enum ChartRange: String, CaseIterable, Identifiable, Sendable {
    case day = "1D", week = "1W", month = "1M", threeMonths = "3M", year = "1Y"
    var id: String { rawValue }

    /// Seconds between samples and number of samples.
    var interval: TimeInterval {
        switch self {
        case .day: 900
        case .week: 7_200
        case .month: 21_600
        case .threeMonths, .year: 86_400
        }
    }
    var pointCount: Int {
        switch self {
        case .day: 96
        case .week: 84
        case .month: 120
        case .threeMonths: 90
        case .year: 365
        }
    }
}

enum AlertDirection: String, Codable, CaseIterable, Sendable {
    case above, below
    var title: String { rawValue.capitalized }
}

enum MarketError: LocalizedError, Equatable {
    case network, decoding, server(String)
    var errorDescription: String? {
        switch self {
        case .network: "Can't reach the market data service."
        case .decoding: "Received unexpected market data."
        case .server(let m): m
        }
    }
}
