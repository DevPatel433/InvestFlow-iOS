import SwiftUI
import Observation
import Factory

// MARK: Routes

enum AppTab: String, CaseIterable, Identifiable {
    case home, markets, portfolio, activity, profile
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .home: "house.fill"
        case .markets: "chart.line.uptrend.xyaxis"
        case .portfolio: "chart.pie.fill"
        case .activity: "list.bullet.rectangle"
        case .profile: "person.crop.circle"
        }
    }
}

enum AppRoute: Hashable {
    case stock(Stock)
    case transactions
    case alerts
}

enum AppSheet: Identifiable {
    case trade(Stock, Side)
    case createAlert(Stock)
    var id: String {
        switch self {
        case .trade(let s, let side): "trade-\(s.symbol)-\(side.rawValue)"
        case .createAlert(let s): "alert-\(s.symbol)"
        }
    }
}

@MainActor @Observable
final class NavigationRouter {
    var path: [AppRoute] = []
    func push(_ route: AppRoute) { path.append(route) }
    func popToRoot() { path.removeAll() }
}

// MARK: Tab coordinator (owns one NavigationStack + sheets)

@MainActor @Observable
final class TabCoordinator {
    let tab: AppTab
    let router = NavigationRouter()
    var sheet: AppSheet?
    @ObservationIgnored var switchTab: (AppTab) -> Void = { _ in }
    @ObservationIgnored private let screens: ScreenFactory

    init(tab: AppTab, screens: ScreenFactory) { self.tab = tab; self.screens = screens }

    func show(_ route: AppRoute) { router.push(route) }
    func present(_ sheet: AppSheet) { self.sheet = sheet }
    func dismissSheet() { sheet = nil }

    @ViewBuilder func rootView() -> some View {
        switch tab {
        case .home: screens.dashboard(self)
        case .markets: screens.markets(self)
        case .portfolio: screens.portfolio(self)
        case .activity: screens.transactions()
        case .profile: screens.profile(self)
        }
    }
    @ViewBuilder func destination(_ route: AppRoute) -> some View {
        switch route {
        case .stock(let stock): screens.stockDetail(stock, self)
        case .transactions: screens.transactions()
        case .alerts: screens.alerts(self)
        }
    }
    @ViewBuilder func sheetContent(_ sheet: AppSheet) -> some View {
        switch sheet {
        case .trade(let stock, let side): screens.trade(stock, side, self)
        case .createAlert(let stock): screens.createAlert(stock, self)
        }
    }
}

// MARK: Screen factory — the only place that knows how to assemble feature modules

@MainActor
struct ScreenFactory {
    let container: Container

    func auth() -> AuthViewModel { AuthViewModel(auth: container.authService(), repo: container.repository()) }

    func dashboard(_ c: TabCoordinator) -> some View {
        let vm = DashboardViewModel(repo: container.repository(), store: container.quoteStore(),
                                    market: container.marketService(), auth: container.authService())
        vm.onSelectStock = { [weak c] in c?.show(.stock($0)) }
        vm.onStartInvesting = { [weak c] in c?.switchTab(.markets) }
        return DashboardView(vm: vm)
    }

    func markets(_ c: TabCoordinator) -> some View {
        let vm = MarketsViewModel(market: container.marketService(), repo: container.repository(), store: container.quoteStore())
        vm.onSelectStock = { [weak c] in c?.show(.stock($0)) }
        return MarketsView(vm: vm)
    }

    func stockDetail(_ stock: Stock, _ c: TabCoordinator) -> some View {
        let vm = StockDetailViewModel(stock: stock, market: container.marketService(),
                                      repo: container.repository(), store: container.quoteStore())
        vm.onTrade = { [weak c] in c?.present(.trade(stock, $0)) }
        vm.onCreateAlert = { [weak c] in c?.present(.createAlert(stock)) }
        return StockDetailView(vm: vm)
    }

    func trade(_ stock: Stock, _ side: Side, _ c: TabCoordinator) -> some View {
        let vm = TradeViewModel(stock: stock, side: side, repo: container.repository(),
                                store: container.quoteStore(), auth: container.authService())
        vm.onFinish = { [weak c] in c?.dismissSheet() }
        return TradeView(vm: vm)
    }

    func portfolio(_ c: TabCoordinator) -> some View {
        let vm = PortfolioViewModel(repo: container.repository(), store: container.quoteStore(),
                                    market: container.marketService(), auth: container.authService())
        vm.onSelectStock = { [weak c] in c?.show(.stock($0)) }
        return PortfolioView(vm: vm)
    }

    func transactions() -> some View { TransactionsView(vm: TransactionsViewModel(repo: container.repository())) }

    func alerts(_ c: TabCoordinator) -> some View {
        AlertsView(vm: AlertsViewModel(repo: container.repository(), service: container.alertService()))
    }

    func createAlert(_ stock: Stock, _ c: TabCoordinator) -> some View {
        let vm = CreateAlertViewModel(stock: stock, repo: container.repository(),
                                      store: container.quoteStore(), service: container.alertService())
        vm.onFinish = { [weak c] in c?.dismissSheet() }
        return CreateAlertView(vm: vm)
    }

    func profile(_ c: TabCoordinator) -> some View {
        let vm = ProfileViewModel(auth: container.authService(), repo: container.repository())
        vm.onOpenAlerts = { [weak c] in c?.show(.alerts) }
        return ProfileView(vm: vm)
    }
}

// MARK: App coordinator (root)

@MainActor @Observable
final class AppCoordinator {
    var selectedTab: AppTab = .home
    let tabs: [AppTab: TabCoordinator]
    let authViewModel: AuthViewModel

    @ObservationIgnored private let container: Container
    @ObservationIgnored private let auth: AuthService
    @ObservationIgnored private let store: QuoteStore
    @ObservationIgnored private let alerts: AlertService

    init(container: Container = .shared) {
        self.container = container
        let screens = ScreenFactory(container: container)
        self.auth = container.authService()
        self.store = container.quoteStore()
        self.alerts = container.alertService()
        self.authViewModel = screens.auth()
        var map: [AppTab: TabCoordinator] = [:]
        for tab in AppTab.allCases { map[tab] = TabCoordinator(tab: tab, screens: screens) }
        self.tabs = map
        for c in map.values { c.switchTab = { [weak self] in self?.selectedTab = $0 } }
    }

    var isAuthenticated: Bool { auth.isSignedIn }
    var alertBanner: String? { alerts.banner }
    func dismissBanner() { alerts.dismissBanner() }
    func coordinator(for tab: AppTab) -> TabCoordinator { tabs[tab]! }

    func start() async { auth.restoreSession() }

    func sessionChanged(authenticated: Bool) {
        if authenticated {
            selectedTab = .home
            store.start()
            Task { _ = await alerts.requestPermission() }
        } else {
            store.stop()
            tabs.values.forEach { $0.router.popToRoot(); $0.sheet = nil }
        }
    }

    /// `investflow://stock/AAPL`
    func handle(url: URL) {
        guard auth.isSignedIn, url.scheme == "investflow", url.host == "stock" else { return }
        let symbol = url.lastPathComponent.uppercased()
        Task {
            let found = try? await container.marketService().search(query: symbol)
            guard let stock = found?.first(where: { $0.symbol == symbol }) else { return }
            selectedTab = .markets
            tabs[.markets]?.router.popToRoot()
            tabs[.markets]?.show(.stock(stock))
        }
    }
}
