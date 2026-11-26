import SwiftUI
import Observation

@MainActor @Observable
final class ProfileViewModel {
    var name: String
    private(set) var errorMessage: String?
    var showResetConfirm = false
    var onOpenAlerts: (() -> Void)?

    @ObservationIgnored private let auth: AuthService
    @ObservationIgnored private let repo: PortfolioRepository

    init(auth: AuthService, repo: PortfolioRepository) {
        self.auth = auth; self.repo = repo; self.name = auth.currentUser?.displayName ?? ""
    }

    var email: String { auth.currentUser?.email ?? "" }
    var cash: Decimal { auth.currentUser?.cashBalance ?? 0 }
    var biometricsOn: Bool { auth.currentUser?.biometricsEnabled ?? false }
    var biometricsAvailable: Bool { auth.biometricsAvailable }

    func commitName() { auth.updateName(name.trimmingCharacters(in: .whitespaces)) }
    func deposit(_ amount: Decimal) { auth.deposit(amount) }
    func signOut() { auth.signOut() }
    func reset() { if let u = auth.currentUser { repo.resetPortfolio(profile: u) } }
    func setBiometrics(_ on: Bool) async {
        errorMessage = nil
        do { try await auth.setBiometrics(enabled: on) } catch { errorMessage = error.localizedDescription }
    }
}

struct ProfileView: View {
    @State var vm: ProfileViewModel
    init(vm: ProfileViewModel) { _vm = State(initialValue: vm) }

    var body: some View {
        @Bindable var vm = vm
        Form {
            Section("Account") {
                TextField("Name", text: $vm.name).onSubmit { vm.commitName() }
                LabeledContent("Email", value: vm.email)
                LabeledContent("Cash balance", value: Fmt.money(vm.cash))
                Menu("Add simulated funds") {
                    ForEach([1_000, 5_000, 10_000], id: \.self) { a in Button(Fmt.money(Decimal(a))) { vm.deposit(Decimal(a)) } }
                }
            }
            Section("Security & notifications") {
                Toggle("Face ID sign-in", isOn: Binding(get: { vm.biometricsOn }, set: { on in Task { await vm.setBiometrics(on) } }))
                    .disabled(!vm.biometricsAvailable)
                if let e = vm.errorMessage { Text(e).font(.footnote).foregroundStyle(Theme.loss) }
                Button("Price alerts", systemImage: "bell") { vm.onOpenAlerts?() }
            }
            Section("Data") {
                Button("Reset portfolio", role: .destructive) { vm.showResetConfirm = true }
            }
            Section { Button("Sign out", role: .destructive) { vm.signOut() }.accessibilityIdentifier("signOut") }
            Section { Text("InvestFlow is a simulation. No real money or securities are involved.").font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("Profile")
        .confirmationDialog("Reset portfolio?", isPresented: $vm.showResetConfirm, titleVisibility: .visible) {
            Button("Reset to $10,000", role: .destructive) { vm.reset() }
        } message: { Text("All holdings and transactions will be deleted.") }
    }
}
