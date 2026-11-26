import Foundation
import SwiftData

@Model final class UserProfile {
    @Attribute(.unique) var email: String
    var displayName: String
    var cashBalance: Decimal
    var biometricsEnabled: Bool
    var createdAt: Date

    init(email: String, displayName: String, cashBalance: Decimal = AppConfig.startingCash) {
        self.email = email
        self.displayName = displayName
        self.cashBalance = cashBalance
        self.biometricsEnabled = false
        self.createdAt = .now
    }
}

@Model final class Holding {
    var ownerEmail: String
    var symbol: String
    var name: String
    var sectorRaw: String
    var quantity: Decimal
    var averageCost: Decimal

    var sector: Sector { Sector(rawValue: sectorRaw) ?? .other }
    var stock: Stock { Stock(symbol: symbol, name: name, sector: sector) }

    init(ownerEmail: String, stock: Stock, quantity: Decimal, averageCost: Decimal) {
        self.ownerEmail = ownerEmail
        self.symbol = stock.symbol
        self.name = stock.name
        self.sectorRaw = stock.sector.rawValue
        self.quantity = quantity
        self.averageCost = averageCost
    }
}

@Model final class TradeRecord {
    @Attribute(.unique) var id: UUID
    var ownerEmail: String
    var symbol: String
    var name: String
    var sideRaw: String
    var quantity: Decimal
    var price: Decimal
    var total: Decimal
    var realisedPnL: Decimal
    var date: Date

    var side: Side { Side(rawValue: sideRaw) ?? .buy }

    init(ownerEmail: String, order: Order, realisedPnL: Decimal, date: Date) {
        self.id = UUID()
        self.ownerEmail = ownerEmail
        self.symbol = order.stock.symbol
        self.name = order.stock.name
        self.sideRaw = order.side.rawValue
        self.quantity = order.quantity
        self.price = order.price
        self.total = order.total
        self.realisedPnL = realisedPnL
        self.date = date
    }
}

@Model final class WatchlistItem {
    var ownerEmail: String
    var symbol: String
    var name: String
    var sectorRaw: String
    var addedAt: Date

    var stock: Stock { Stock(symbol: symbol, name: name, sector: Sector(rawValue: sectorRaw) ?? .other) }

    init(ownerEmail: String, stock: Stock) {
        self.ownerEmail = ownerEmail
        self.symbol = stock.symbol
        self.name = stock.name
        self.sectorRaw = stock.sector.rawValue
        self.addedAt = .now
    }
}

@Model final class PriceAlert {
    @Attribute(.unique) var id: UUID
    var ownerEmail: String
    var symbol: String
    var name: String
    var targetPrice: Decimal
    var directionRaw: String
    var isActive: Bool
    var createdAt: Date
    var triggeredAt: Date?

    var direction: AlertDirection { AlertDirection(rawValue: directionRaw) ?? .above }

    init(ownerEmail: String, stock: Stock, targetPrice: Decimal, direction: AlertDirection) {
        self.id = UUID()
        self.ownerEmail = ownerEmail
        self.symbol = stock.symbol
        self.name = stock.name
        self.targetPrice = targetPrice
        self.directionRaw = direction.rawValue
        self.isActive = true
        self.createdAt = .now
    }
}

enum Persistence {
    static let schema = Schema([UserProfile.self, Holding.self, TradeRecord.self, WatchlistItem.self, PriceAlert.self])

    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do { return try ModelContainer(for: schema, configurations: config) }
        catch { fatalError("Could not create ModelContainer: \(error)") }
    }
}
