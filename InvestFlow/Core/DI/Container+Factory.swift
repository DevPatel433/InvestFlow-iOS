import Factory
import SwiftData

/// Dependency graph. Override in tests with e.g.
/// `Container.shared.marketService.register { StubMarket() }`.
extension Container {
    var secureStore: Factory<SecureStore> {
        self { AppConfig.isUITesting ? InMemorySecureStore() : KeychainStore() }.singleton
    }
    var biometrics: Factory<BiometricAuthenticating> { self { LocalBiometrics() }.singleton }
    var notifier: Factory<Notifying> { self { LocalNotifier() }.singleton }

    var marketService: Factory<MarketDataService> {
        self {
            let base: MarketDataService
            #if USE_APOLLO
            base = AppConfig.usesMockBackend ? MockMarketService() : ApolloMarketService(url: AppConfig.graphQLEndpoint)
            #else
            base = MockMarketService()
            #endif
            return RetryingMarketService(wrapping: base)
        }.singleton
    }

    var modelContainer: Factory<ModelContainer> {
        self { Persistence.makeContainer(inMemory: AppConfig.isUITesting) }.singleton
    }

    @MainActor var repository: Factory<PortfolioRepository> {
        self { @MainActor in PortfolioRepository(context: self.modelContainer().mainContext) }.singleton
    }

    @MainActor var authService: Factory<AuthService> {
        self { @MainActor in
            AuthService(store: self.secureStore(), repo: self.repository(), biometrics: self.biometrics())
        }.singleton
    }

    @MainActor var alertService: Factory<AlertService> {
        self { @MainActor in AlertService(repo: self.repository(), notifier: self.notifier()) }.singleton
    }

    @MainActor var quoteStore: Factory<QuoteStore> {
        self { @MainActor in
            let repo = self.repository(), alerts = self.alertService()
            return QuoteStore(service: self.marketService(),
                              symbolProvider: { repo.trackedSymbols },
                              onQuotes: { quotes in await alerts.evaluate(quotes) })
        }.singleton
    }
}
