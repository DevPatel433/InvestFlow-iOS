import SwiftUI
import Observation

@MainActor @Observable
final class DashboardViewModel {
    var range: ChartRange = .month
    var scrubbed: PricePoint?
    private(set) var series: [PricePoint] = []
    private(set) var seriesState: LoadState = .idle
    var onSelectStock: ((Stock) -> Void)?
    var onStartInvesting: (() -> Void)?

    @ObservationIgnored private let repo: PortfolioRepository
    @ObservationIgnored private let store: QuoteStore
    @ObservationIgnored private let market: MarketDataService
    @ObservationIgnored private let auth: AuthService

    init(repo: PortfolioRepository, store: QuoteStore, market: MarketDataService, auth: AuthService) {
        self.repo = repo; self.store = store; self.market = market; self.auth = auth
    }

    var firstName: String { auth.currentUser?.displayName.split(separator: " ").first.map(String.init) ?? "there" }
    var cash: Decimal { auth.currentUser?.cashBalance ?? 0 }
    var snapshots: [HoldingSnapshot] { repo.snapshots(using: store.quotes) }
    var summary: PortfolioSummary { PortfolioAnalytics.summary(holdings: snapshots, cash: cash) }
    var isOffline: Bool { store.isOffline }
    var watchlist: [Stock] { repo.watchlist().map(\.stock) }
    func quote(_ s: String) -> Quote? { store.quote(for: s) }

    /// Header value follows the chart scrubber.
    var displayedValue: Decimal { scrubbed.map { Decimal($0.price).rounded(2) + cash } ?? summary.totalValue }
    var seriesKey: String { "\(range.rawValue)-\(repo.revision)" }
    var rangeChange: (abs: Double, pct: Double) { PortfolioAnalytics.change(series) }

    func loadSeries() async {
        let held = Dictionary(uniqueKeysWithValues: repo.holdings().map { ($0.symbol, $0.quantity) })
        guard !held.isEmpty else { series = []; seriesState = .loaded; return }
        seriesState = .loading
        do {
            series = try await PerformanceService.series(market: market, quantities: held, range: range)
            seriesState = .loaded
        } catch is CancellationError {
        } catch { seriesState = .failed(error.localizedDescription) }
    }

    func refresh() async { await store.refresh(); await loadSeries() }
}

struct DashboardView: View {
    @State var vm: DashboardViewModel
    init(vm: DashboardViewModel) { _vm = State(initialValue: vm) }

    var body: some View {
        @Bindable var vm = vm
        ScrollView {
            VStack(spacing: 16) {
                if vm.isOffline { OfflineBanner() }
                header
                if vm.snapshots.isEmpty {
                    EmptyState(icon: "sparkles", title: "Make your first investment",
                               message: "Search for a stock and buy your first fractional share.",
                               actionTitle: "Explore markets") { vm.onStartInvesting?() }.card()
                } else {
                    chartCard(range: $vm.range, scrubbed: $vm.scrubbed)
                    holdingsCard
                }
                if !vm.watchlist.isEmpty { watchlistCard }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Hi, \(vm.firstName)")
        .task(id: vm.seriesKey) { await vm.loadSeries() }
        .refreshable { await vm.refresh() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Total value").font(.subheadline).foregroundStyle(.secondary)
            Text(Fmt.money(vm.displayedValue)).font(.system(size: 38, weight: .bold, design: .rounded))
                .contentTransition(.numericText()).animation(.default, value: vm.displayedValue)
                .accessibilityIdentifier("totalValue")
            HStack {
                ChangePill(change: vm.summary.dayChange, percent: vm.summary.dayChangePercent)
                Text("today").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Label("Cash \(Fmt.money(vm.cash))", systemImage: "banknote").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Text("Total return \(Fmt.signedMoney(vm.summary.unrealisedPnL))").font(.footnote)
                    .foregroundStyle(Theme.trend(vm.summary.unrealisedPnL >= 0))
            }
        }.card()
    }

    private func chartCard(range: Binding<ChartRange>, scrubbed: Binding<PricePoint?>) -> some View {
        let up = vm.rangeChange.abs >= 0
        return VStack(spacing: 10) {
            switch vm.seriesState {
            case .failed(let m): InlineError(message: m) { Task { await vm.loadSeries() } }
            case .loading where vm.series.isEmpty: ProgressView().frame(height: 220)
            default: PriceChartView(points: vm.series, color: Theme.trend(up), selected: scrubbed)
            }
            RangePicker(selection: range)
        }.card()
    }

    private var holdingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your holdings").font(.headline)
            ForEach(vm.snapshots.sorted { $0.marketValue > $1.marketValue }.prefix(5)) { h in
                Button { vm.onSelectStock?(h.stock) } label: {
                    HStack(spacing: 12) {
                        SymbolBadge(symbol: h.stock.symbol)
                        VStack(alignment: .leading) {
                            Text(h.stock.symbol).font(.headline)
                            Text("\(Fmt.quantity(h.quantity)) shares").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text(Fmt.money(h.marketValue)).font(.subheadline.weight(.semibold))
                            Text(Fmt.percent(h.pnlPercent)).font(.caption).foregroundStyle(Theme.trend(h.pnl >= 0))
                        }
                    }
                }.buttonStyle(.plain)
            }
        }.card()
    }

    private var watchlistCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Watchlist").font(.headline)
            ForEach(vm.watchlist) { s in
                Button { vm.onSelectStock?(s) } label: { StockRow(stock: s, quote: vm.quote(s.symbol)) }.buttonStyle(.plain)
            }
        }.card()
    }
}
