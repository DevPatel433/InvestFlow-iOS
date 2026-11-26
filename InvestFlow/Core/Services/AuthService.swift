import Foundation
import Observation
import CryptoKit
import LocalAuthentication
import Security

protocol SecureStore {
    func get(_ key: String) -> Data?
    func set(_ data: Data, for key: String)
    func remove(_ key: String)
}

final class KeychainStore: SecureStore {
    private let service = "com.investflow.app"
    private func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }
    func get(_ key: String) -> Data? {
        var q = query(key); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    func set(_ data: Data, for key: String) {
        remove(key)
        var q = query(key)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
    func remove(_ key: String) { SecItemDelete(query(key) as CFDictionary) }
}

final class InMemorySecureStore: SecureStore {
    private var items: [String: Data] = [:]
    func get(_ key: String) -> Data? { items[key] }
    func set(_ data: Data, for key: String) { items[key] = data }
    func remove(_ key: String) { items[key] = nil }
}

protocol BiometricAuthenticating {
    var isAvailable: Bool { get }
    func authenticate(reason: String) async throws
}

struct LocalBiometrics: BiometricAuthenticating {
    var isAvailable: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }
    func authenticate(reason: String) async throws {
        let ok = try await LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        if !ok { throw AuthError.invalidCredentials }
    }
}

enum AuthError: LocalizedError, Equatable {
    case invalidEmail, weakPassword, emailTaken, invalidCredentials, biometricsUnavailable
    var errorDescription: String? {
        switch self {
        case .invalidEmail: "Enter a valid email address."
        case .weakPassword: "Password needs 8+ characters with letters and numbers."
        case .emailTaken: "An account with this email already exists."
        case .invalidCredentials: "Incorrect email or password."
        case .biometricsUnavailable: "Biometric sign-in isn't set up for this account."
        }
    }
}

@MainActor @Observable
final class AuthService {
    private(set) var currentUser: UserProfile?
    @ObservationIgnored private let store: SecureStore
    @ObservationIgnored private let repo: PortfolioRepository
    @ObservationIgnored private let biometrics: BiometricAuthenticating

    private let sessionKey = "session.email", lastKey = "last.email"

    init(store: SecureStore, repo: PortfolioRepository, biometrics: BiometricAuthenticating) {
        self.store = store; self.repo = repo; self.biometrics = biometrics
    }

    var isSignedIn: Bool { currentUser != nil }

    var canUseBiometricSignIn: Bool {
        guard biometrics.isAvailable, let email = string(lastKey) else { return false }
        return repo.profile(email: email)?.biometricsEnabled == true
    }

    // MARK: Session
    func restoreSession() {
        guard let email = string(sessionKey), let profile = repo.profile(email: email) else { return }
        // If biometrics are on, require them instead of silently auto-signing in.
        if profile.biometricsEnabled && biometrics.isAvailable { return }
        activate(profile)
    }

    func signUp(name: String, email: String, password: String) throws {
        let e = Self.normalise(email)
        guard Validators.isValidEmail(e) else { throw AuthError.invalidEmail }
        guard Validators.isStrongPassword(password) else { throw AuthError.weakPassword }
        guard store.get(credKey(e)) == nil else { throw AuthError.emailTaken }
        store.set(Self.makeCredential(password), for: credKey(e))
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let profile = UserProfile(email: e, displayName: trimmed.isEmpty ? "Investor" : trimmed)
        try repo.insertProfile(profile)
        activate(profile)
    }

    func signIn(email: String, password: String) throws {
        let e = Self.normalise(email)
        guard let cred = store.get(credKey(e)), Self.verify(password, against: cred), let profile = repo.profile(email: e)
        else { throw AuthError.invalidCredentials }
        activate(profile)
    }

    func signInWithBiometrics() async throws {
        guard canUseBiometricSignIn, let email = string(lastKey), let profile = repo.profile(email: email)
        else { throw AuthError.biometricsUnavailable }
        try await biometrics.authenticate(reason: "Unlock your InvestFlow account")
        activate(profile)
    }

    func signOut() {
        store.remove(sessionKey)
        currentUser = nil
        repo.setOwner("")
    }

    func setBiometrics(enabled: Bool) async throws {
        guard let user = currentUser else { return }
        if enabled {
            guard biometrics.isAvailable else { throw AuthError.biometricsUnavailable }
            try await biometrics.authenticate(reason: "Enable biometric sign-in")
        }
        user.biometricsEnabled = enabled
        repo.saveProfile()
    }

    func updateName(_ name: String) { currentUser?.displayName = name; repo.saveProfile() }
    func deposit(_ amount: Decimal) { currentUser?.cashBalance += amount; repo.saveProfile() }
    var biometricsAvailable: Bool { biometrics.isAvailable }

    // MARK: Internals
    private func activate(_ profile: UserProfile) {
        repo.setOwner(profile.email)
        store.set(Data(profile.email.utf8), for: sessionKey)
        store.set(Data(profile.email.utf8), for: lastKey)
        currentUser = profile
    }
    private func string(_ key: String) -> String? { store.get(key).flatMap { String(data: $0, encoding: .utf8) } }
    private func credKey(_ email: String) -> String { "cred.\(email)" }
    static func normalise(_ email: String) -> String { email.trimmingCharacters(in: .whitespaces).lowercased() }

    /// salt (16B) || SHA256(salt || password). For production prefer a slow KDF (PBKDF2/Argon2) server-side.
    static func makeCredential(_ password: String) -> Data {
        let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        return salt + Data(SHA256.hash(data: salt + Data(password.utf8)))
    }
    static func verify(_ password: String, against credential: Data) -> Bool {
        guard credential.count == 48 else { return false }
        let salt = credential.prefix(16), expected = credential.dropFirst(16)
        return Data(SHA256.hash(data: salt + Data(password.utf8))) == Data(expected)
    }
}

/// Seeds the demo account with a few back-dated trades so every screen has data on first launch.
@MainActor
enum DemoData {
    static let email = "demo@investflow.app", password = "Demo1234"

    static func seed(repo: PortfolioRepository, profile: UserProfile) {
        let plan: [(String, Decimal, Int)] = [("AAPL", 10, 45), ("MSFT", 5, 40), ("NVDA", 4, 30), ("VOO", 6, 21), ("JPM", 8, 12), ("TSLA", 6, 7)]
        for (symbol, qty, daysAgo) in plan {
            guard let stock = MockMarketService.catalog.first(where: { $0.symbol == symbol }) else { continue }
            let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
            let price = MockMarketService.price(symbol, at: date)
            _ = try? repo.execute(Order(stock: stock, side: .buy, quantity: qty, price: price), profile: profile, date: date)
        }
        if let t = MockMarketService.catalog.first(where: { $0.symbol == "TSLA" }) {
            let d = Calendar.current.date(byAdding: .day, value: -3, to: .now) ?? .now
            _ = try? repo.execute(Order(stock: t, side: .sell, quantity: 2, price: MockMarketService.price("TSLA", at: d)), profile: profile, date: d)
        }
    }
}
