import Foundation

protocol MarketDataService: Sendable {
    func search(query: String) async throws -> [Stock]
    func trending() async throws -> [Stock]
    func quotes(for symbols: [String]) async throws -> [Quote]
    func history(symbol: String, range: ChartRange) async throws -> [PricePoint]
}

/// Decorator adding exponential-backoff retry to any `MarketDataService`.
struct RetryingMarketService: MarketDataService {
    let base: MarketDataService
    var attempts = 3
    var baseDelay: Duration = .milliseconds(300)

    init(wrapping base: MarketDataService, attempts: Int = 3) { self.base = base; self.attempts = attempts }

    private func retry<T: Sendable>(_ op: @Sendable () async throws -> T) async throws -> T {
        var delay = baseDelay
        for attempt in 1...attempts {
            do { return try await op() }
            catch is CancellationError { throw CancellationError() }
            catch {
                if attempt == attempts { throw error }
                try await Task.sleep(for: delay)
                delay *= 2
            }
        }
        throw MarketError.network
    }

    func search(query: String) async throws -> [Stock] { try await retry { try await base.search(query: query) } }
    func trending() async throws -> [Stock] { try await retry { try await base.trending() } }
    func quotes(for symbols: [String]) async throws -> [Quote] { try await retry { try await base.quotes(for: symbols) } }
    func history(symbol: String, range: ChartRange) async throws -> [PricePoint] {
        try await retry { try await base.history(symbol: symbol, range: range) }
    }
}
