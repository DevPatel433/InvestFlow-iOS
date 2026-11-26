import SwiftUI
import Observation

@MainActor @Observable
final class TradeViewModel {
    enum InputMode: String, CaseIterable, Identifiable { case amount = "Amount", shares = "Shares"; var id: String { rawValue } }

    let stock: Stock
    let side: Side
    var mode: InputMode = .amount
    var input = ""
    private(set) var submitError: String?
    private(set) var completed: TradeRecord?
    var onFinish: (() -> Void)?

    @ObservationIgnored private let repo: PortfolioRepository
    @ObservationIgnored private let store: QuoteStore
    @ObservationIgnored private let auth: AuthService

    init(stock: Stock, side: Side, repo: PortfolioRepository, store: QuoteStore, auth: AuthService) {
        self.stock = stock; self.side = side; self.repo = repo; self.store = store; self.auth = auth
        if side == .sell { mode = .shares }
    }

    var price: Decimal? { store.quote(for: stock.symbol)?.price }
    var cash: Decimal { auth.currentUser?.cashBalance ?? 0 }
    var owned: Decimal { repo.holding(stock.symbol)?.quantity ?? 0 }
    private var inputValue: Decimal? { Decimal(string: input.replacingOccurrences(of: ",", with: ".")) }

    var quantity: Decimal {
        guard let v = inputValue, v > 0, let p = price else { return 0 }
        return mode == .amount ? TradeEngine.quantity(forAmount: v, price: p) : v.rounded(6, mode: .down)
    }
    var estimatedTotal: Decimal { price.map { (quantity * $0).rounded(2) } ?? 0 }

    private var order: Order? { price.map { Order(stock: stock, side: side, quantity: quantity, price: $0) } }

    var validationMessage: String? {
        guard inputValue != nil, !input.isEmpty else { return nil }
        guard let order else { return TradeError.noPrice.errorDescription }
        do { try TradeEngine.validate(order, cash: cash, owned: owned); return nil }
        catch { return error.localizedDescription }
    }
    var canSubmit: Bool { inputValue != nil && order != nil && validationMessage == nil && completed == nil }

    var quickAmounts: [Decimal] { [10, 50, 100, 500] }

    func fillMax() {
        if side == .sell { mode = .shares; input = "\(owned)" }
        else { mode = .amount; input = "\(cash.rounded(2, mode: .down))" }
    }

    func submit() {
        guard let order, let user = auth.currentUser else { return }
        do {
            completed = try repo.execute(order, profile: user)
            Task { try? await Task.sleep(for: .milliseconds(900)); onFinish?() }
        } catch { submitError = error.localizedDescription }
    }
}

struct TradeView: View {
    @State var vm: TradeViewModel
    init(vm: TradeViewModel) { _vm = State(initialValue: vm) }

    var body: some View {
        @Bindable var vm = vm
        NavigationStack {
            VStack(spacing: 20) {
                if vm.completed != nil { done } else { form(vm: $vm.input, mode: $vm.mode) }
            }
            .padding()
            .navigationTitle("\(vm.side.title) \(vm.stock.symbol)").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { vm.onFinish?() } } }
        }
        .presentationDetents([.large])
        .sensoryFeedback(.success, trigger: vm.completed?.id)
    }

    private var done: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(Theme.gain)
            Text("\(vm.side == .buy ? "Bought" : "Sold") \(Fmt.quantity(vm.quantity)) \(vm.stock.symbol)").font(.title3.bold())
            Text(Fmt.money(vm.estimatedTotal)).foregroundStyle(.secondary)
        }.frame(maxHeight: .infinity).accessibilityIdentifier("tradeSuccess")
    }

    private func form(vm input: Binding<String>, mode: Binding<TradeViewModel.InputMode>) -> some View {
        VStack(spacing: 18) {
            HStack {
                Text("Price").foregroundStyle(.secondary); Spacer()
                Text(vm.price.map(Fmt.money) ?? "—").font(.headline)
            }
            Picker("Input", selection: mode) { ForEach(TradeViewModel.InputMode.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            TextField(vm.mode == .amount ? "0.00" : "0", text: input)
                .keyboardType(.decimalPad).font(.system(size: 44, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
                .accessibilityIdentifier("tradeInput")
            if vm.side == .buy && vm.mode == .amount {
                HStack { ForEach(vm.quickAmounts, id: \.self) { a in
                    Button(Fmt.money(a)) { vm.input = "\(a)" }.buttonStyle(.bordered).font(.footnote) } }
            }
            Button(vm.side == .sell ? "Sell all" : "Use all cash") { vm.fillMax() }.font(.footnote)

            VStack(spacing: 8) {
                line("Shares", Fmt.quantity(vm.quantity))
                line("Estimated total", Fmt.money(vm.estimatedTotal))
                line(vm.side == .buy ? "Cash available" : "Shares owned", vm.side == .buy ? Fmt.money(vm.cash) : Fmt.quantity(vm.owned))
            }.card()

            if let m = vm.validationMessage ?? vm.submitError { Text(m).font(.footnote).foregroundStyle(Theme.loss).accessibilityIdentifier("tradeError") }
            Spacer()
            Button { vm.submit() } label: { Text("Confirm \(vm.side.title)").font(.headline).frame(maxWidth: .infinity).padding() }
                .background(vm.side == .buy ? Theme.gain : Theme.loss, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white).opacity(vm.canSubmit ? 1 : 0.4).disabled(!vm.canSubmit)
                .accessibilityIdentifier("tradeSubmit")
        }
    }

    private func line(_ l: String, _ v: String) -> some View {
        HStack { Text(l).foregroundStyle(.secondary); Spacer(); Text(v).fontWeight(.medium) }.font(.subheadline)
    }
}
