import SwiftUI
import Observation

@MainActor @Observable
final class PortfolioViewModel {
    var range: ChartRange = .month
    var grouping: AllocationGrouping = .sector
    var scrubbed: PricePoint?
    private(set) var series: [PricePoint] = []
    private(set) var state: LoadState = .idle
    var onSelectStock: ((Stock) -> Void)?

    @ObservationIgnored private let repo: PortfolioRepository
    @ObservationIgnored private let store: QuoteStore
    @ObservationIgnored private let market: MarketDataService
    @ObservationIgnored private let auth: AuthService

    init(repo: PortfolioRepository, store: QuoteStore, market: MarketDataService, auth: AuthService) {
        self.repo = repo; self.store = store; self.market = market; self.auth = auth
    }

    var cash: Decimal { auth.currentUser?.cashBalance ?? 0 }
    var snapshots: [HoldingSnapshot] { repo.snapshots(using: store.quotes).sorted { $0.marketValue > $1.marketValue } }
    var summary: PortfolioSummary { PortfolioAnalytics.summary(holdings: snapshots, cash: cash) }
    var allocation: [AllocationSlice] { PortfolioAnalytics.allocation(holdings: snapshots, cash: cash, by: grouping) }
    var realisedPnL: Decimal { repo.trades().reduce(Decimal(0)) { $0 + $1.realisedPnL } }
    var volatility: Double { PortfolioAnalytics.volatility(series) }
    var maxDrawdown: Double { PortfolioAnalytics.maxDrawdown(series) }
    var rangeChange: (abs: Double, pct: Double) { PortfolioAnalytics.change(series) }
    var seriesKey: String { "\(range.rawValue)-\(repo.revision)" }

    func loadSeries() async {
        let held = Dictionary(uniqueKeysWithValues: repo.holdings().map { ($0.symbol, $0.quantity) })
        guard !held.isEmpty else { series = []; state = .loaded; return }
        state = .loading
        do { series = try await PerformanceService.series(market: market, quantities: held, range: range); state = .loaded }
        catch is CancellationError {}
        catch { state = .failed(error.localizedDescription) }
    }
}

struct PortfolioView: View {
    @State var vm: PortfolioViewModel
    init(vm: PortfolioViewModel) { _vm = State(initialValue: vm) }

    var body: some View {
        @Bindable var vm = vm
        ScrollView {
            VStack(spacing: 16) {
                if vm.snapshots.isEmpty {
                    EmptyState(icon: "chart.pie", title: "No holdings yet", message: "Your allocation and analytics appear after your first trade.").card()
                } else {
                    summaryCard
                    VStack(spacing: 10) {
                        Text("Performance").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                        if case .failed(let m) = vm.state { InlineError(message: m) { Task { await vm.loadSeries() } } }
                        else { PriceChartView(points: vm.series, color: Theme.trend(vm.rangeChange.abs >= 0), selected: $vm.scrubbed) }
                        RangePicker(selection: $vm.range)
                    }.card()
                    analyticsCard
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Allocation").font(.headline)
                        Picker("Group by", selection: $vm.grouping) { ForEach(AllocationGrouping.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                        AllocationDonut(slices: vm.allocation)
                    }.card()
                    holdingsCard
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Portfolio")
        .task(id: vm.seriesKey) { await vm.loadSeries() }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Invested \(Fmt.money(vm.summary.costBasis))").font(.subheadline).foregroundStyle(.secondary)
            Text(Fmt.money(vm.summary.holdingsValue)).font(.system(size: 34, weight: .bold, design: .rounded))
            ChangePill(change: vm.summary.unrealisedPnL, percent: vm.summary.unrealisedPercent)
        }.card()
    }

    private var analyticsCard: some View {
        let cols = [GridItem(.flexible()), GridItem(.flexible())]
        return VStack(alignment: .leading, spacing: 12) {
            Text("Analytics (\(vm.range.rawValue))").font(.headline)
            LazyVGrid(columns: cols, alignment: .leading, spacing: 14) {
                stat("Realised P&L", Fmt.signedMoney(vm.realisedPnL), tint: Theme.trend(vm.realisedPnL >= 0))
                stat("Volatility", Fmt.plainPercent(vm.volatility))
                stat("Max drawdown", "−" + Fmt.plainPercent(vm.maxDrawdown), tint: Theme.loss)
                stat("Period return", String(format: "%+.2f%%", vm.rangeChange.pct), tint: Theme.trend(vm.rangeChange.pct >= 0))
                stat("Best", vm.summary.bestSymbol ?? "—", tint: Theme.gain)
                stat("Worst", vm.summary.worstSymbol ?? "—", tint: Theme.loss)
            }
        }.card()
    }

    private func stat(_ title: String, _ value: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).foregroundStyle(tint)
        }
    }

    private var holdingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Holdings").font(.headline)
            ForEach(vm.snapshots) { h in
                Button { vm.onSelectStock?(h.stock) } label: {
                    HStack(spacing: 12) {
                        SymbolBadge(symbol: h.stock.symbol)
                        VStack(alignment: .leading) {
                            Text(h.stock.symbol).font(.headline)
                            Text("\(Fmt.quantity(h.quantity)) × \(Fmt.money(h.price))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text(Fmt.money(h.marketValue)).font(.subheadline.weight(.semibold))
                            Text("\(Fmt.signedMoney(h.pnl))").font(.caption).foregroundStyle(Theme.trend(h.pnl >= 0))
                        }
                    }
                }.buttonStyle(.plain).accessibilityIdentifier("holding-\(h.stock.symbol)")
            }
        }.card()
    }
}
