import SwiftUI
import Observation

@MainActor @Observable
final class TransactionsViewModel {
    enum Filter: String, CaseIterable, Identifiable { case all = "All", buys = "Buys", sells = "Sells"; var id: String { rawValue } }

    var filter: Filter = .all
    var searchText = ""
    @ObservationIgnored private let repo: PortfolioRepository

    init(repo: PortfolioRepository) { self.repo = repo }

    var trades: [TradeRecord] {
        repo.trades().filter { t in
            switch filter {
            case .all: true
            case .buys: t.side == .buy
            case .sells: t.side == .sell
            }
        }.filter { searchText.isEmpty || $0.symbol.localizedCaseInsensitiveContains(searchText) || $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var grouped: [(day: Date, items: [TradeRecord])] {
        let groups = Dictionary(grouping: trades) { Calendar.current.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0] ?? []) }
    }

    /// CSV for `ShareLink` export.
    var csv: String {
        let f = ISO8601DateFormatter()
        let rows = trades.map { "\(f.string(from: $0.date)),\($0.symbol),\($0.side.rawValue),\($0.quantity),\($0.price),\($0.total),\($0.realisedPnL)" }
        return (["date,symbol,side,quantity,price,total,realised_pnl"] + rows).joined(separator: "\n")
    }
}

struct TransactionsView: View {
    @State var vm: TransactionsViewModel
    init(vm: TransactionsViewModel) { _vm = State(initialValue: vm) }

    var body: some View {
        @Bindable var vm = vm
        List {
            Picker("Filter", selection: $vm.filter) { ForEach(TransactionsViewModel.Filter.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).listRowBackground(Color.clear)
            ForEach(vm.grouped, id: \.day) { group in
                Section(group.day.formatted(date: .abbreviated, time: .omitted)) {
                    ForEach(group.items) { t in
                        HStack(spacing: 12) {
                            Image(systemName: t.side == .buy ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                                .foregroundStyle(t.side == .buy ? Theme.gain : Theme.loss).font(.title2)
                            VStack(alignment: .leading) {
                                Text("\(t.side.title) \(t.symbol)").font(.headline)
                                Text("\(Fmt.quantity(t.quantity)) @ \(Fmt.money(t.price))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(Fmt.money(t.total)).font(.subheadline.weight(.semibold))
                                if t.side == .sell { Text(Fmt.signedMoney(t.realisedPnL)).font(.caption).foregroundStyle(Theme.trend(t.realisedPnL >= 0)) }
                            }
                        }
                    }
                }
            }
        }
        .overlay { if vm.trades.isEmpty { EmptyState(icon: "tray", title: "No transactions", message: "Your buys and sells will show up here.") } }
        .navigationTitle("Activity")
        .searchable(text: $vm.searchText, prompt: "Search transactions")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ShareLink(item: vm.csv, subject: Text("InvestFlow transactions")) { Image(systemName: "square.and.arrow.up") } } }
    }
}
