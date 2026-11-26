import Foundation
import Observation

/// Single polling loop that publishes the latest quote for every symbol the app cares about.
/// Views/VMs just read `quotes` — Observation does the rest.
@MainActor @Observable
final class QuoteStore {
    private(set) var quotes: [String: Quote] = [:]
    private(set) var lastUpdated: Date?
    private(set) var isOffline = false

    @ObservationIgnored private let service: MarketDataService
    @ObservationIgnored private let symbolProvider: @MainActor () -> Set<String>
    @ObservationIgnored private let onQuotes: @MainActor ([String: Quote]) async -> Void
    @ObservationIgnored private var tracked: Set<String> = []
    @ObservationIgnored private var task: Task<Void, Never>?

    init(service: MarketDataService,
         symbolProvider: @escaping @MainActor () -> Set<String>,
         onQuotes: @escaping @MainActor ([String: Quote]) async -> Void = { _ in }) {
        self.service = service
        self.symbolProvider = symbolProvider
        self.onQuotes = onQuotes
    }

    func quote(for symbol: String) -> Quote? { quotes[symbol] }

    /// Ensure extra symbols (e.g. the stock on screen) are fetched immediately and kept fresh.
    func track(_ symbols: [String]) {
        tracked.formUnion(symbols)
        Task { await refresh() }
    }

    func start(interval: Duration = AppConfig.pollInterval) {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() { task?.cancel(); task = nil; tracked = []; quotes = [:] }

    func refresh() async {
        let symbols = Array(symbolProvider().union(tracked))
        guard !symbols.isEmpty else { return }
        do {
            for q in try await service.quotes(for: symbols) { quotes[q.symbol] = q }
            lastUpdated = .now
            isOffline = false
            await onQuotes(quotes)
        } catch is CancellationError {
        } catch {
            isOffline = true   // keep last known quotes on screen
        }
    }
}
