import SwiftUI
import Observation

@MainActor @Observable
final class AlertsViewModel {
    @ObservationIgnored private let repo: PortfolioRepository
    @ObservationIgnored private let service: AlertService
    private(set) var permissionGranted: Bool?

    init(repo: PortfolioRepository, service: AlertService) { self.repo = repo; self.service = service }

    var active: [PriceAlert] { repo.alerts().filter(\.isActive) }
    var triggered: [PriceAlert] { repo.alerts().filter { !$0.isActive } }
    func delete(_ alert: PriceAlert) { repo.delete(alert) }
    func requestPermission() async { permissionGranted = await service.requestPermission() }
}

struct AlertsView: View {
    @State var vm: AlertsViewModel
    init(vm: AlertsViewModel) { _vm = State(initialValue: vm) }

    var body: some View {
        List {
            if vm.permissionGranted == false {
                Label("Notifications are off. Enable them in Settings to be alerted in the background.", systemImage: "bell.slash")
                    .font(.footnote).foregroundStyle(.orange)
            }
            Section("Active") {
                ForEach(vm.active) { row($0) }.onDelete { $0.map { vm.active[$0] }.forEach(vm.delete) }
                if vm.active.isEmpty { Text("Open a stock and tap the bell to create an alert.").font(.footnote).foregroundStyle(.secondary) }
            }
            if !vm.triggered.isEmpty {
                Section("Triggered") { ForEach(vm.triggered) { row($0) }.onDelete { $0.map { vm.triggered[$0] }.forEach(vm.delete) } }
            }
        }
        .navigationTitle("Price alerts")
        .task { await vm.requestPermission() }
    }

    private func row(_ a: PriceAlert) -> some View {
        HStack {
            SymbolBadge(symbol: a.symbol)
            VStack(alignment: .leading) {
                Text(a.symbol).font(.headline)
                Text("\(a.direction.title) \(Fmt.money(a.targetPrice))").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let t = a.triggeredAt { Text(t, style: .relative).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

@MainActor @Observable
final class CreateAlertViewModel {
    let stock: Stock
    var direction: AlertDirection = .above
    var targetText = ""
    var onFinish: (() -> Void)?

    @ObservationIgnored private let repo: PortfolioRepository
    @ObservationIgnored private let store: QuoteStore
    @ObservationIgnored private let service: AlertService

    init(stock: Stock, repo: PortfolioRepository, store: QuoteStore, service: AlertService) {
        self.stock = stock; self.repo = repo; self.store = store; self.service = service
        if let p = store.quote(for: stock.symbol)?.price { targetText = "\((p * Decimal(string: "1.05")!).rounded(2))" }
    }

    var currentPrice: Decimal? { store.quote(for: stock.symbol)?.price }
    var target: Decimal? { Decimal(string: targetText) }
    var canSave: Bool { (target ?? 0) > 0 }

    func suggest(_ factor: String) {
        guard let p = currentPrice, let f = Decimal(string: factor) else { return }
        targetText = "\((p * f).rounded(2))"
        direction = f >= 1 ? .above : .below
    }

    func save() async {
        guard let target, target > 0 else { return }
        repo.addAlert(stock: stock, target: target, direction: direction)
        _ = await service.requestPermission()
        store.track([stock.symbol])
        onFinish?()
    }
}

struct CreateAlertView: View {
    @State var vm: CreateAlertViewModel
    init(vm: CreateAlertViewModel) { _vm = State(initialValue: vm) }

    var body: some View {
        @Bindable var vm = vm
        NavigationStack {
            Form {
                Section { LabeledContent("Current price", value: vm.currentPrice.map(Fmt.money) ?? "—") }
                Section("Notify me when price is") {
                    Picker("Direction", selection: $vm.direction) { ForEach(AlertDirection.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    TextField("Target price", text: $vm.targetText).keyboardType(.decimalPad).accessibilityIdentifier("alertTarget")
                    HStack {
                        Button("−5%") { vm.suggest("0.95") }; Button("+5%") { vm.suggest("1.05") }; Button("+10%") { vm.suggest("1.10") }
                    }.buttonStyle(.bordered)
                }
            }
            .navigationTitle("Alert for \(vm.stock.symbol)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { vm.onFinish?() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await vm.save() } }.disabled(!vm.canSave).accessibilityIdentifier("alertSave") }
            }
        }
        .presentationDetents([.medium])
    }
}
