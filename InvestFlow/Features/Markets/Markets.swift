import SwiftUI
import Observation

@MainActor @Observable
final class MarketsViewModel {
    var query = ""
    private(set) var results: [Stock] = []
    private(set) var trending: [Stock] = []
    private(set) var state: LoadState = .idle
    var onSelectStock: ((Stock) -> Void)?

    @ObservationIgnored private let market: MarketDataService
    @ObservationIgnored private let repo: PortfolioRepository
    @ObservationIgnored private let store: QuoteStore

    init(market: MarketDataService, repo: PortfolioRepository, store: QuoteStore) {
        self.market = market; self.repo = repo; self.store = store
    }

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    var watchlist: [Stock] { repo.watchlist().map(\.stock) }
    func quote(_ s: String) -> Quote? { store.quote(for: s) }
    func isWatching(_ s: Stock) -> Bool { _ = repo.revision; return repo.isWatching(s.symbol) }
    func toggleWatch(_ s: Stock) { repo.toggleWatchlist(s) }

    /// Called from `.task(id: query)`: SwiftUI cancels the previous task on each keystroke, which gives us debouncing for free.
    func search() async {
        do {
            if isSearching {
                try await Task.sleep(for: .milliseconds(300))
                state = .loading
                results = try await market.search(query: query)
            } else {
                results = []
                if trending.isEmpty { state = .loading; trending = try await market.trending() }
            }
            store.track((results + trending).map(\.symbol))
            state = .loaded
        } catch is CancellationError {
        } catch { state = .failed(error.localizedDescription) }
    }
}

struct MarketsView: View {
    @State var vm: MarketsViewModel
    init(vm: MarketsViewModel) { _vm = State(initialValue: vm) }

    var body: some View {
        @Bindable var vm = vm
        List {
            if case .failed(let m) = vm.state { InlineError(message: m) { Task { await vm.search() } }.listRowSeparator(.hidden) }
            if vm.isSearching {
                Section("Results") {
                    ForEach(vm.results) { row($0) }
                    if vm.results.isEmpty, vm.state == .loaded { ContentUnavailableView.search(text: vm.query) }
                }
            } else {
                if !vm.watchlist.isEmpty { Section("Watchlist") { ForEach(vm.watchlist) { row($0) } } }
                Section("Trending") { ForEach(vm.trending) { row($0) } }
            }
        }
        .overlay { if vm.state == .loading && vm.results.isEmpty && vm.trending.isEmpty { ProgressView() } }
        .navigationTitle("Markets")
        .searchable(text: $vm.query, prompt: "Search stocks & ETFs")
        .task(id: vm.query) { await vm.search() }
    }

    private func row(_ stock: Stock) -> some View {
        Button { vm.onSelectStock?(stock) } label: { StockRow(stock: stock, quote: vm.quote(stock.symbol)) }
            .buttonStyle(.plain)
            .swipeActions {
                Button(vm.isWatching(stock) ? "Remove" : "Watch", systemImage: vm.isWatching(stock) ? "star.slash" : "star") { vm.toggleWatch(stock) }
                    .tint(.yellow)
            }
            .accessibilityIdentifier("row-\(stock.symbol)")
    }
}
