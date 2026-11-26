import Foundation
import SwiftData
import Observation

/// Single gateway to SwiftData. `revision` is bumped on every write so view models re-evaluate
/// via Observation without needing `@Query` in views.
@MainActor @Observable
final class PortfolioRepository {
    @ObservationIgnored let context: ModelContext
    private(set) var revision = 0
    @ObservationIgnored private(set) var owner = ""

    init(context: ModelContext) { self.context = context }

    func setOwner(_ email: String) { owner = email; revision += 1 }

    private func save() throws { try context.save(); revision += 1 }
    private func saveQuietly() { do { try save() } catch { assertionFailure("Save failed: \(error)") } }
    private func fetch<T: PersistentModel>(_ d: FetchDescriptor<T>) -> [T] { (try? context.fetch(d)) ?? [] }

    // MARK: Profile
    func profile(email: String) -> UserProfile? {
        fetch(FetchDescriptor<UserProfile>(predicate: #Predicate { $0.email == email })).first
    }
    func insertProfile(_ p: UserProfile) throws { context.insert(p); try save() }
    func saveProfile() { saveQuietly() }

    // MARK: Holdings
    func holdings() -> [Holding] {
        let o = owner
        return fetch(FetchDescriptor<Holding>(predicate: #Predicate { $0.ownerEmail == o }, sortBy: [SortDescriptor(\.symbol)]))
    }
    func holding(_ symbol: String) -> Holding? {
        let o = owner
        return fetch(FetchDescriptor<Holding>(predicate: #Predicate { $0.ownerEmail == o && $0.symbol == symbol })).first
    }
    func snapshots(using quotes: [String: Quote]) -> [HoldingSnapshot] {
        holdings().map { h in
            let q = quotes[h.symbol]
            let price = q?.price ?? h.averageCost
            return HoldingSnapshot(stock: h.stock, quantity: h.quantity, averageCost: h.averageCost,
                                   price: price, previousClose: q?.previousClose ?? price)
        }
    }

    // MARK: Trading
    @discardableResult
    func execute(_ order: Order, profile: UserProfile, date: Date = .now) throws -> TradeRecord {
        let existing = holding(order.stock.symbol)
        try TradeEngine.validate(order, cash: profile.cashBalance, owned: existing?.quantity ?? 0)
        var realised: Decimal = 0
        switch order.side {
        case .buy:
            profile.cashBalance -= order.total
            if let h = existing {
                h.averageCost = TradeEngine.averageCost(oldQuantity: h.quantity, oldAverage: h.averageCost,
                                                        buyQuantity: order.quantity, buyPrice: order.price)
                h.quantity += order.quantity
            } else {
                context.insert(Holding(ownerEmail: owner, stock: order.stock, quantity: order.quantity, averageCost: order.price))
            }
        case .sell:
            guard let h = existing else { throw TradeError.insufficientShares(owned: 0) }
            profile.cashBalance += order.total
            realised = ((order.price - h.averageCost) * order.quantity).rounded(2)
            h.quantity -= order.quantity
            if h.quantity.isZeroish { context.delete(h) }
        }
        let record = TradeRecord(ownerEmail: owner, order: order, realisedPnL: realised, date: date)
        context.insert(record)
        do { try save() } catch { context.rollback(); throw error }
        return record
    }

    func trades() -> [TradeRecord] {
        let o = owner
        return fetch(FetchDescriptor<TradeRecord>(predicate: #Predicate { $0.ownerEmail == o }, sortBy: [SortDescriptor(\.date, order: .reverse)]))
    }

    func resetPortfolio(profile: UserProfile) {
        holdings().forEach(context.delete)
        trades().forEach(context.delete)
        profile.cashBalance = AppConfig.startingCash
        saveQuietly()
    }

    // MARK: Watchlist
    func watchlist() -> [WatchlistItem] {
        let o = owner
        return fetch(FetchDescriptor<WatchlistItem>(predicate: #Predicate { $0.ownerEmail == o }, sortBy: [SortDescriptor(\.addedAt)]))
    }
    func isWatching(_ symbol: String) -> Bool { watchlist().contains { $0.symbol == symbol } }
    func toggleWatchlist(_ stock: Stock) {
        if let item = watchlist().first(where: { $0.symbol == stock.symbol }) { context.delete(item) }
        else { context.insert(WatchlistItem(ownerEmail: owner, stock: stock)) }
        saveQuietly()
    }

    // MARK: Alerts
    func alerts() -> [PriceAlert] {
        let o = owner
        return fetch(FetchDescriptor<PriceAlert>(predicate: #Predicate { $0.ownerEmail == o }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
    }
    func activeAlerts() -> [PriceAlert] { alerts().filter(\.isActive) }
    func addAlert(stock: Stock, target: Decimal, direction: AlertDirection) {
        context.insert(PriceAlert(ownerEmail: owner, stock: stock, targetPrice: target, direction: direction))
        saveQuietly()
    }
    func delete(_ alert: PriceAlert) { context.delete(alert); saveQuietly() }
    func markTriggered(_ alert: PriceAlert) { alert.isActive = false; alert.triggeredAt = .now; saveQuietly() }

    /// Everything the live-quote poller needs to keep fresh.
    var trackedSymbols: Set<String> {
        Set(holdings().map(\.symbol)).union(watchlist().map(\.symbol)).union(activeAlerts().map(\.symbol))
    }
}
