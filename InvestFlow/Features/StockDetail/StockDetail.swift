import SwiftUI
import Observation

@MainActor @Observable
final class StockDetailViewModel {
    let stock: Stock
    var range: ChartRange = .day
    var scrubbed: PricePoint?
    private(set) var points: [PricePoint] = []
    private(set) var state: LoadState = .idle
    var onTrade: ((Side) -> Void)?
    var onCreateAlert: (() -> Void)?

    @ObservationIgnored private let market: MarketDataService
    @ObservationIgnored private let repo: PortfolioRepository
    @ObservationIgnored private let store: QuoteStore

    init(stock: Stock, market: MarketDataService, repo: PortfolioRepository, store: QuoteStore) {
        self.stock = stock; self.market = market; self.repo = repo; self.store = store
    }

    var quote: Quote? { store.quote(for: stock.symbol) }
    var position: HoldingSnapshot? { repo.snapshots(using: store.quotes).first { $0.stock.symbol == stock.symbol } }
    var isWatching: Bool { _ = repo.revision; return repo.isWatching(stock.symbol) }
    var rangeChange: (abs: Double, pct: Double) { PortfolioAnalytics.change(points) }
    var displayPrice: Decimal? { scrubbed.map { Decimal($0.price).rounded(2) } ?? quote?.price }
    var isUp: Bool { points.isEmpty ? (quote?.isUp ?? true) : rangeChange.abs >= 0 }
    func toggleWatchlist() { repo.toggleWatchlist(stock) }

    func load() async {
        store.track([stock.symbol])
        state = .loading
        do { points = try await market.history(symbol: stock.symbol, range: range); state = .loaded }
        catch is CancellationError {}
        catch { state = .failed(error.localizedDescription) }
    }
}

struct StockDetailView: View {
    @State var vm: StockDetailViewModel
    init(vm: StockDetailViewModel) { _vm = State(initialValue: vm) }

    var body: some View {
        @Bindable var vm = vm
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(vm.stock.name).font(.subheadline).foregroundStyle(.secondary)
                    Text(vm.displayPrice.map(Fmt.money) ?? "—").font(.system(size: 38, weight: .bold, design: .rounded))
                        .contentTransition(.numericText()).animation(.default, value: vm.displayPrice)
                        .accessibilityIdentifier("detailPrice")
                    if let q = vm.quote { ChangePill(change: q.change, percent: q.changePercent) }
                }.frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: 10) {
                    switch vm.state {
                    case .failed(let m): InlineError(message: m) { Task { await vm.load() } }
                    case .loading where vm.points.isEmpty: ProgressView().frame(height: 220)
                    default: PriceChartView(points: vm.points, color: Theme.trend(vm.isUp), selected: $vm.scrubbed)
                    }
                    RangePicker(selection: $vm.range)
                }.card()

                if let p = vm.position { positionCard(p) }
                statsCard

                HStack(spacing: 12) {
                    actionButton("Sell", color: Theme.loss, id: "sellButton") { vm.onTrade?(.sell) }.disabled(vm.position == nil)
                    actionButton("Buy", color: Theme.gain, id: "buyButton") { vm.onTrade?(.buy) }
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(vm.stock.symbol).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Alert", systemImage: "bell") { vm.onCreateAlert?() }.accessibilityIdentifier("alertButton")
                Button("Watchlist", systemImage: vm.isWatching ? "star.fill" : "star") { vm.toggleWatchlist() }
                    .tint(.yellow).accessibilityIdentifier("watchButton")
            }
        }
        .task(id: vm.range) { await vm.load() }
    }

    private func actionButton(_ title: String, color: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.headline).frame(maxWidth: .infinity).padding() }
            .background(color, in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.white).accessibilityIdentifier(id)
    }

    private func positionCard(_ p: HoldingSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your position").font(.headline)
            row("Shares", Fmt.quantity(p.quantity))
            row("Market value", Fmt.money(p.marketValue))
            row("Average cost", Fmt.money(p.averageCost))
            HStack { Text("Return").foregroundStyle(.secondary); Spacer()
                Text("\(Fmt.signedMoney(p.pnl)) (\(Fmt.percent(p.pnlPercent)))").foregroundStyle(Theme.trend(p.pnl >= 0)) }
                .font(.subheadline.weight(.semibold))
        }.card()
    }

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Key stats").font(.headline)
            row("Sector", vm.stock.sector.rawValue)
            if let q = vm.quote { row("Previous close", Fmt.money(q.previousClose)) }
            row("\(vm.range.rawValue) change", Fmt.percent(Decimal(vm.rangeChange.pct).rounded(2)))
        }.card()
    }

    private func row(_ l: String, _ v: String) -> some View {
        HStack { Text(l).foregroundStyle(.secondary); Spacer(); Text(v) }.font(.subheadline)
    }
}
