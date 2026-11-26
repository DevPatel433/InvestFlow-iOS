import Foundation

/// Central place for environment configuration.
enum AppConfig {
    static let currencyCode = "USD"
    static let startingCash: Decimal = 10_000
    static let pollInterval: Duration = .seconds(5)
    static let graphQLEndpoint = URL(string: "http://localhost:4000/graphql")!
    static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains("-uitesting") }

    /// With `USE_APOLLO` compiled in, set env `INVESTFLOW_MOCK=1` to stay offline.
    static var usesMockBackend: Bool {
        #if USE_APOLLO
        return isUITesting || ProcessInfo.processInfo.environment["INVESTFLOW_MOCK"] == "1"
        #else
        return true
        #endif
    }
}
