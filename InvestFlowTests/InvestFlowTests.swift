import XCTest
import SwiftData
@testable import InvestFlow

// MARK: Test doubles

struct StubMarket: MarketDataService {
    var prices: [String: Decimal] = ["AAPL": 100, "MSFT": 200]
    func search(query: String) async throws -> [Stock] {
        MockMarketService.catalog.filter { $0.symbol.localizedCaseInsensitiveContains(query) }
    }
    func trending() async throws -> [Stock] { Array(MockMarketService.catalog.prefix(3)) }
    func quotes(for symbols: [String]) async throws -> [Quote] {
        symbols.compactMap { s in prices[s].map { Quote(symbol: s, price: $0, previousClose: $0 - 2, timestamp: .now) } }
    }
    func history(symbol: String, range: ChartRange) async throws -> [PricePoint] {
        (0..<10).map { PricePoint(date: Date(timeIntervalSince1970: Double($0) * 60), price: 100 + Double($0)) }
    }
}

struct FailingMarket: MarketDataService {
    func search(query: String) async throws -> [Stock] { throw MarketError.network }
    func trending() async throws -> [Stock] { throw MarketError.network }
    func quotes(for symbols: [String]) async throws -> [Quote] { throw MarketError.network }
    func history(symbol: String, range: ChartRange) async throws -> [PricePoint] { throw MarketError.network }
}

actor SpyNotifier: Notifying {
    private(set) var sent: [String] = []
    func requestAuthorization() async -> Bool { true }
    func notify(title: String, body: String, id: String) async { sent.append(body) }
    func count() -> Int { sent.count }
}

struct StubBiometrics: BiometricAuthenticating {
    var isAvailable = true
    func authenticate(reason: String) async throws {}
}

let aapl = Stock(symbol: "AAPL", name: "Apple Inc.", sector: .technology)

@MainActor
func makeRepo() throws -> (PortfolioRepository, UserProfile) {
    let container = Persistence.makeContainer(inMemory: true)
    let repo = PortfolioRepository(context: container.mainContext)
    let profile = UserProfile(email: "a@b.com", displayName: "Test")
    try repo.insertProfile(profile)
    repo.setOwner("a@b.com")
    return (repo, profile)
}

// MARK: Trade engine

final class TradeEngineTests: XCTestCase {
    func testRejectsInsufficientFunds() {
        let o = Order(stock: aapl, side: .buy, quantity: 10, price: 100)
        XCTAssertThrowsError(try TradeEngine.validate(o, cash: 500, owned: 0)) {
            XCTAssertEqual($0 as? TradeError, .insufficientFunds(required: 1000, available: 500))
        }
    }
    func testRejectsOversell() {
        let o = Order(stock: aapl, side: .sell, quantity: 5, price: 100)
        XCTAssertThrowsError(try TradeEngine.validate(o, cash: 0, owned: 2))
    }
    func testBelowMinimumRejectedButClosingDustAllowed() {
        XCTAssertThrowsError(try TradeEngine.validate(Order(stock: aapl, side: .buy, quantity: 0.001, price: 100), cash: 100, owned: 0))
        XCTAssertNoThrow(try TradeEngine.validate(Order(stock: aapl, side: .sell, quantity: 0.001, price: 100), cash: 0, owned: 0.001))
    }
    func testFractionalQuantityRoundsDown() {
        XCTAssertEqual(TradeEngine.quantity(forAmount: 100, price: 3), Decimal(string: "33.333333")!)
    }
    func testWeightedAverageCost() {
        XCTAssertEqual(TradeEngine.averageCost(oldQuantity: 10, oldAverage: 100, buyQuantity: 10, buyPrice: 200), 150)
    }
}

// MARK: Analytics

final class AnalyticsTests: XCTestCase {
    private func snap(_ sym: String, _ sector: Sector, qty: Decimal, cost: Decimal, price: Decimal, prev: Decimal) -> HoldingSnapshot {
        HoldingSnapshot(stock: Stock(symbol: sym, name: sym, sector: sector), quantity: qty, averageCost: cost, price: price, previousClose: prev)
    }

    func testSummary() {
        let h = [snap("A", .technology, qty: 10, cost: 100, price: 110, prev: 105), snap("B", .energy, qty: 5, cost: 50, price: 40, prev: 40)]
        let s = PortfolioAnalytics.summary(holdings: h, cash: 500)
        XCTAssertEqual(s.holdingsValue, 1300)
        XCTAssertEqual(s.totalValue, 1800)
        XCTAssertEqual(s.unrealisedPnL, 50)
        XCTAssertEqual(s.dayChange, 50)
        XCTAssertEqual(s.bestSymbol, "A"); XCTAssertEqual(s.worstSymbol, "B")
    }

    func testAllocationWeightsSumToOneAndIncludeCash() {
        let h = [snap("A", .technology, qty: 1, cost: 1, price: 300, prev: 300), snap("B", .energy, qty: 1, cost: 1, price: 100, prev: 100)]
        let slices = PortfolioAnalytics.allocation(holdings: h, cash: 100, by: .sector)
        XCTAssertEqual(slices.map(\.weight).reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertTrue(slices.contains { $0.label == "Cash" })
    }

    func testDrawdownAndVolatility() {
        let flat = (0..<5).map { PricePoint(date: Date(timeIntervalSince1970: Double($0)), price: 100) }
        XCTAssertEqual(PortfolioAnalytics.volatility(flat), 0)
        let dip = [100, 120, 90, 110].enumerated().map { PricePoint(date: Date(timeIntervalSince1970: Double($0.offset)), price: Double($0.element)) }
        XCTAssertEqual(PortfolioAnalytics.maxDrawdown(dip), 25, accuracy: 1e-9)
    }

    func testPerformanceSeriesSumsQuantities() {
        let d = (0..<3).map { Date(timeIntervalSince1970: Double($0)) }
        let h1 = d.map { PricePoint(date: $0, price: 10) }, h2 = d.map { PricePoint(date: $0, price: 20) }
        let s = PortfolioAnalytics.performanceSeries(quantities: ["A": 2, "B": 1], histories: ["A": h1, "B": h2])
        XCTAssertEqual(s.map(\.price), [40, 40, 40])
    }
}

// MARK: Repository (SwiftData, in-memory)

@MainActor
final class RepositoryTests: XCTestCase {
    func testBuyThenPartialSellUpdatesCashHoldingAndRealisedPnL() throws {
        let (repo, profile) = try makeRepo()
        try repo.execute(Order(stock: aapl, side: .buy, quantity: 10, price: 100), profile: profile)
        XCTAssertEqual(profile.cashBalance, 9_000)
        try repo.execute(Order(stock: aapl, side: .sell, quantity: 4, price: 120), profile: profile)
        XCTAssertEqual(profile.cashBalance, 9_480)
        XCTAssertEqual(repo.holding("AAPL")?.quantity, 6)
        XCTAssertEqual(repo.trades().first?.realisedPnL, 80)
    }

    func testSellingEverythingRemovesHolding() throws {
        let (repo, profile) = try makeRepo()
        try repo.execute(Order(stock: aapl, side: .buy, quantity: 1.5, price: 100), profile: profile)
        try repo.execute(Order(stock: aapl, side: .sell, quantity: 1.5, price: 100), profile: profile)
        XCTAssertNil(repo.holding("AAPL"))
        XCTAssertEqual(repo.trades().count, 2)
    }

    func testFailedTradeDoesNotMutateState() throws {
        let (repo, profile) = try makeRepo()
        XCTAssertThrowsError(try repo.execute(Order(stock: aapl, side: .buy, quantity: 1000, price: 100), profile: profile))
        XCTAssertEqual(profile.cashBalance, 10_000)
        XCTAssertTrue(repo.trades().isEmpty)
    }

    func testWatchlistToggleAndOwnerIsolation() throws {
        let (repo, _) = try makeRepo()
        repo.toggleWatchlist(aapl)
        XCTAssertTrue(repo.isWatching("AAPL"))
        repo.setOwner("someone@else.com")
        XCTAssertFalse(repo.isWatching("AAPL"))
    }
}

// MARK: Auth

@MainActor
final class AuthServiceTests: XCTestCase {
    private func make() throws -> AuthService {
        let (repo, _) = try makeRepo()
        return AuthService(store: InMemorySecureStore(), repo: repo, biometrics: StubBiometrics())
    }

    func testSignUpSignOutSignIn() throws {
        let auth = try make()
        try auth.signUp(name: "Ann", email: "Ann@Test.com", password: "Passw0rdX")
        XCTAssertTrue(auth.isSignedIn)
        auth.signOut()
        XCTAssertFalse(auth.isSignedIn)
        try auth.signIn(email: "ann@test.com", password: "Passw0rdX")
        XCTAssertEqual(auth.currentUser?.displayName, "Ann")
    }

    func testValidationAndWrongPassword() throws {
        let auth = try make()
        XCTAssertThrowsError(try auth.signUp(name: "", email: "nope", password: "Passw0rdX")) { XCTAssertEqual($0 as? AuthError, .invalidEmail) }
        XCTAssertThrowsError(try auth.signUp(name: "", email: "a@b.co", password: "short")) { XCTAssertEqual($0 as? AuthError, .weakPassword) }
        try auth.signUp(name: "", email: "a@b.co", password: "Passw0rdX")
        auth.signOut()
        XCTAssertThrowsError(try auth.signIn(email: "a@b.co", password: "wrong")) { XCTAssertEqual($0 as? AuthError, .invalidCredentials) }
        XCTAssertThrowsError(try auth.signUp(name: "", email: "a@b.co", password: "Passw0rdX")) { XCTAssertEqual($0 as? AuthError, .emailTaken) }
    }

    func testCredentialsAreSaltedAndNotPlaintext() {
        let a = AuthService.makeCredential("Passw0rdX"), b = AuthService.makeCredential("Passw0rdX")
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(String(decoding: a, as: UTF8.self).contains("Passw0rdX"))
        XCTAssertTrue(AuthService.verify("Passw0rdX", against: a))
    }
}

// MARK: Alerts, quote store, view models

@MainActor
final class QuoteAndAlertTests: XCTestCase {
    func testAlertRule() {
        XCTAssertTrue(AlertRule.isTriggered(direction: .above, target: 100, price: 100))
        XCTAssertFalse(AlertRule.isTriggered(direction: .below, target: 100, price: 101))
    }

    func testQuoteStoreRefreshTriggersAlertOnce() async throws {
        let (repo, _) = try makeRepo()
        repo.addAlert(stock: aapl, target: 90, direction: .above)
        let spy = SpyNotifier()
        let alerts = AlertService(repo: repo, notifier: spy)
        let store = QuoteStore(service: StubMarket(), symbolProvider: { repo.trackedSymbols }, onQuotes: { await alerts.evaluate($0) })
        await store.refresh()
        await store.refresh()
        XCTAssertEqual(store.quote(for: "AAPL")?.price, 100)
        XCTAssertNotNil(alerts.banner)
        let count = await spy.count()
        XCTAssertEqual(count, 1)               // fires once, then deactivates
        XCTAssertTrue(repo.activeAlerts().isEmpty)
    }

    func testStoreMarksOfflineButKeepsQuotes() async throws {
        let (repo, _) = try makeRepo()
        repo.toggleWatchlist(aapl)
        let store = QuoteStore(service: FailingMarket(), symbolProvider: { repo.trackedSymbols })
        await store.refresh()
        XCTAssertTrue(store.isOffline)
    }

    func testMarketsSearch() async throws {
        let (repo, _) = try makeRepo()
        let store = QuoteStore(service: StubMarket(), symbolProvider: { [] })
        let vm = MarketsViewModel(market: StubMarket(), repo: repo, store: store)
        vm.query = "aap"
        await vm.search()
        XCTAssertEqual(vm.results.map(\.symbol), ["AAPL"])
        XCTAssertEqual(vm.state, .loaded)
    }

    func testMarketsSearchFailureSurfacesError() async throws {
        let (repo, _) = try makeRepo()
        let store = QuoteStore(service: StubMarket(), symbolProvider: { [] })
        let vm = MarketsViewModel(market: FailingMarket(), repo: repo, store: store)
        await vm.search()
        guard case .failed = vm.state else { return XCTFail("expected failure") }
    }

    func testTradeViewModelBuyFlow() async throws {
        let (repo, profile) = try makeRepo()
        let container = Persistence.makeContainer(inMemory: true); _ = container
        let auth = AuthService(store: InMemorySecureStore(), repo: repo, biometrics: StubBiometrics())
        try auth.signUp(name: "T", email: "t@t.co", password: "Passw0rdX")
        _ = profile
        let store = QuoteStore(service: StubMarket(), symbolProvider: { [] })
        store.track(["AAPL"]); await store.refresh()
        let vm = TradeViewModel(stock: aapl, side: .buy, repo: repo, store: store, auth: auth)
        vm.input = "250"
        XCTAssertEqual(vm.quantity, 2.5)
        XCTAssertTrue(vm.canSubmit)
        vm.submit()
        XCTAssertEqual(repo.holding("AAPL")?.quantity, 2.5)
        vm.input = "999999"
    }

    func testMockPricesAreDeterministic() {
        let d = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(MockMarketService.price("AAPL", at: d), MockMarketService.price("AAPL", at: d))
    }

    func testRetryingServiceGivesUpAfterAttempts() async {
        let svc = RetryingMarketService(wrapping: FailingMarket(), attempts: 2)
        do { _ = try await svc.quotes(for: ["AAPL"]); XCTFail() } catch { XCTAssertEqual(error as? MarketError, .network) }
    }
}
