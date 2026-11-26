import Foundation

/// Offline market simulator. Prices are a deterministic function of (symbol, time), so history and
/// live quotes are always consistent and tests are reproducible.
actor MockMarketService: MarketDataService {
    private static let entries: [(String, String, Sector, Double)] = [
        ("AAPL", "Apple Inc.", .technology, 190), ("MSFT", "Microsoft Corp.", .technology, 420),
        ("NVDA", "NVIDIA Corp.", .technology, 480), ("GOOGL", "Alphabet Inc.", .technology, 150),
        ("AMZN", "Amazon.com Inc.", .consumer, 180), ("TSLA", "Tesla Inc.", .consumer, 240),
        ("META", "Meta Platforms", .technology, 500), ("JPM", "JPMorgan Chase", .financials, 195),
        ("V", "Visa Inc.", .financials, 275), ("JNJ", "Johnson & Johnson", .healthcare, 155),
        ("PFE", "Pfizer Inc.", .healthcare, 28), ("XOM", "Exxon Mobil", .energy, 110),
        ("CVX", "Chevron Corp.", .energy, 150), ("DIS", "Walt Disney Co.", .consumer, 100),
        ("NFLX", "Netflix Inc.", .consumer, 600), ("KO", "Coca-Cola Co.", .consumer, 60),
        ("BA", "Boeing Co.", .industrials, 200), ("CAT", "Caterpillar Inc.", .industrials, 330),
        ("VOO", "Vanguard S&P 500 ETF", .etfs, 480), ("QQQ", "Invesco QQQ Trust", .etfs, 440),
        ("SPY", "SPDR S&P 500 ETF", .etfs, 520), ("AMD", "Advanced Micro Devices", .technology, 160),
        ("UBER", "Uber Technologies", .technology, 70), ("PYPL", "PayPal Holdings", .financials, 62),
        ("BAC", "Bank of America", .financials, 36),
    ]
    static let catalog: [Stock] = entries.map { Stock(symbol: $0.0, name: $0.1, sector: $0.2) }
    private static let bases: [String: Double] = Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.3) })

    var latency: Duration
    init(latency: Duration = .milliseconds(120)) { self.latency = latency }

    /// Deterministic multi-frequency price model (slow trend + intraday swings + tiny live jitter).
    nonisolated static func price(_ symbol: String, at date: Date) -> Decimal {
        let base = bases[symbol] ?? 100
        let t = date.timeIntervalSince1970
        let p = Double(symbol.unicodeScalars.reduce(0) { $0 + (Int($1.value) % 97) })
        let day = t / 86_400
        let trend = 0.10 * sin(day / 23 + p) + 0.05 * sin(day / 7 + 2 * p)
        let intraday = 0.012 * sin(t / 5_400 + 3 * p) + 0.004 * sin(t / 600 + p) + 0.0015 * sin(t / 17 + 5 * p)
        return Decimal(max(1, base * (1 + trend + intraday))).rounded(2)
    }

    func search(query: String) async throws -> [Stock] {
        try await Task.sleep(for: latency)
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return Array(Self.catalog.prefix(8)) }
        return Self.catalog.filter { $0.symbol.lowercased().contains(q) || $0.name.lowercased().contains(q) }
    }

    func trending() async throws -> [Stock] {
        try await Task.sleep(for: latency)
        return Array(Self.catalog.prefix(8))
    }

    func quotes(for symbols: [String]) async throws -> [Quote] {
        try await Task.sleep(for: latency)
        let now = Date(), open = Calendar.current.startOfDay(for: now)
        return symbols.filter { Self.bases[$0] != nil }.map {
            Quote(symbol: $0, price: Self.price($0, at: now), previousClose: Self.price($0, at: open), timestamp: now)
        }
    }

    func history(symbol: String, range: ChartRange) async throws -> [PricePoint] {
        try await Task.sleep(for: latency)
        let now = Date(), n = range.pointCount
        return (0..<n).map { i in
            let d = now.addingTimeInterval(-range.interval * Double(n - 1 - i))
            return PricePoint(date: d, price: Self.price(symbol, at: d).double)
        }
    }
}
