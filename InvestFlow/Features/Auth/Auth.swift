import SwiftUI
import Observation

@MainActor @Observable
final class AuthViewModel {
    enum Mode: String, CaseIterable, Identifiable { case signIn = "Sign in", signUp = "Create account"; var id: String { rawValue } }

    var mode: Mode = .signIn
    var name = "", email = "", password = ""
    private(set) var errorMessage: String?
    private(set) var isWorking = false

    @ObservationIgnored private let auth: AuthService
    @ObservationIgnored private let repo: PortfolioRepository

    init(auth: AuthService, repo: PortfolioRepository) { self.auth = auth; self.repo = repo }

    var canUseBiometrics: Bool { auth.canUseBiometricSignIn }
    var isFormValid: Bool { Validators.isValidEmail(email.trimmingCharacters(in: .whitespaces)) && password.count >= 8 }

    func submit() {
        errorMessage = nil
        do {
            switch mode {
            case .signIn: try auth.signIn(email: email, password: password)
            case .signUp: try auth.signUp(name: name, email: email, password: password)
            }
            password = ""
        } catch { errorMessage = error.localizedDescription }
    }

    func biometric() async {
        errorMessage = nil; isWorking = true; defer { isWorking = false }
        do { try await auth.signInWithBiometrics() } catch { errorMessage = error.localizedDescription }
    }

    /// One-tap demo: creates (or signs into) a pre-seeded account.
    func demo() {
        errorMessage = nil
        do {
            try auth.signUp(name: "Demo Investor", email: DemoData.email, password: DemoData.password)
            if let user = auth.currentUser { DemoData.seed(repo: repo, profile: user) }
        } catch AuthError.emailTaken {
            do { try auth.signIn(email: DemoData.email, password: DemoData.password) } catch { errorMessage = error.localizedDescription }
        } catch { errorMessage = error.localizedDescription }
    }
}

struct AuthView: View {
    @State var vm: AuthViewModel
    init(vm: AuthViewModel) { _vm = State(initialValue: vm) }

    var body: some View {
        @Bindable var vm = vm
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 8) {
                    Image(systemName: "chart.line.uptrend.xyaxis.circle.fill").font(.system(size: 64)).foregroundStyle(Theme.accent)
                    Text("InvestFlow").font(.largeTitle.bold())
                    Text("Practice investing with $10,000 of simulated cash.").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.top, 40)

                Picker("Mode", selection: $vm.mode) { ForEach(AuthViewModel.Mode.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)

                VStack(spacing: 12) {
                    if vm.mode == .signUp { field("Name", text: $vm.name).textContentType(.name).accessibilityIdentifier("nameField") }
                    field("Email", text: $vm.email).textContentType(.emailAddress).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("emailField")
                    SecureField("Password", text: $vm.password)
                        .textContentType(vm.mode == .signUp ? .newPassword : .password)
                        .padding(14).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityIdentifier("passwordField")
                }

                if let error = vm.errorMessage { InlineError(message: error) }

                Button(vm.mode.rawValue) { vm.submit() }
                    .frame(maxWidth: .infinity).padding().background(Theme.accent.opacity(vm.isFormValid ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white).font(.headline).disabled(!vm.isFormValid)
                    .accessibilityIdentifier("submitButton")

                if vm.canUseBiometrics {
                    Button("Unlock with Face ID", systemImage: "faceid") { Task { await vm.biometric() } }
                }
                Button("Try the demo account") { vm.demo() }.font(.subheadline.weight(.semibold)).accessibilityIdentifier("demoButton")
            }
            .padding(24)
        }
        .background(Color(.systemGroupedBackground))
        .task { if vm.canUseBiometrics { await vm.biometric() } }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text).padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
