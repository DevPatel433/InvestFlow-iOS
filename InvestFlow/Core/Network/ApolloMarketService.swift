#if USE_APOLLO
import Apollo
import ApolloAPI
import Foundation

/// Real GraphQL client. Requires `apollo-ios-cli generate` (see README) to produce `InvestFlowAPI`.
final class ApolloMarketService: MarketDataService, @unchecked Sendable {
    private let client: ApolloClient
    private static let iso = ISO8601DateFormatter()

    init(url: URL) { client = ApolloClient(url: url) }

    private func run<Q: GraphQLQuery>(_ query: Q) async throws -> Q.Data {
        try await withCheckedThrowingContinuation { cont in
            client.fetch(query: query, cachePolicy: .fetchIgnoringCacheCompletely) { result in
                switch result {
                case .success(let r):
                    if let message = r.errors?.first?.message { cont.resume(throwing: MarketError.server(message)) }
                    else if let data = r.data { cont.resume(returning: data) }
                    else { cont.resume(throwing: MarketError.decoding) }
                case .failure: cont.resume(throwing: MarketError.network)
                }
            }
        }
    }

    private static func stock(symbol: String, name: String, sector: String) -> Stock {
        Stock(symbol: symbol, name: name, sector: Sector(rawValue: sector) ?? .other)
    }

    func search(query: String) async throws -> [Stock] {
        try await run(InvestFlowAPI.SearchStocksQuery(query: query)).searchStocks.map { Self.stock(symbol: $0.symbol, name: $0.name, sector: $0.sector) }
    }

    func trending() async throws -> [Stock] {
        try await run(InvestFlowAPI.TrendingQuery()).trending.map { Self.stock(symbol: $0.symbol, name: $0.name, sector: $0.sector) }
    }

    func quotes(for symbols: [String]) async throws -> [Quote] {
        try await run(InvestFlowAPI.QuotesQuery(symbols: symbols)).quotes.map {
            Quote(symbol: $0.symbol, price: Decimal($0.price).rounded(2), previousClose: Decimal($0.previousClose).rounded(2),
                  timestamp: Self.iso.date(from: $0.timestamp) ?? .now)
        }
    }

    func history(symbol: String, range: ChartRange) async throws -> [PricePoint] {
        let gqlRange: InvestFlowAPI.ChartRange = switch range {
        case .day: .day
        case .week: .week
        case .month: .month
        case .threeMonths: .threeMonths
        case .year: .year
        }
        return try await run(InvestFlowAPI.HistoryQuery(symbol: symbol, range: .case(gqlRange))).history.compactMap {
            Self.iso.date(from: $0.timestamp).map { d in PricePoint(date: d, price: $0.price) }
        }
    }
}
#endif
