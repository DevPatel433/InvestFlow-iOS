# InvestFlow — Investment & Portfolio Management (iOS 17+)

A Freetrade-style investing simulator: SwiftUI, MVVM-C, Swift Concurrency, Apollo GraphQL, SwiftData, Factory DI, XCTest.
Simulated money only — no real trading.

## Run it
```bash
brew install xcodegen
xcodegen generate && open InvestFlow.xcodeproj   # Xcode 15.4+/16
```
Tap **Try the demo account** on the sign-in screen: it seeds six back-dated trades so every screen has data.
Out of the box it uses the built-in `MockMarketService` (no server needed).

### Switch on the real GraphQL path
```bash
cd backend && npm install && npm start            # http://localhost:4000/graphql
# in the repo root: generate Apollo types (apollo-ios-cli from the Apollo package)
swift package --allow-writing-to-package-directory apollo-cli-install
./apollo-ios-cli generate -p apollo-codegen-config.json
```
Then add `USE_APOLLO` to `SWIFT_ACTIVE_COMPILATION_CONDITIONS` in `project.yml`, re-run `xcodegen`, and run.
(Env `INVESTFLOW_MOCK=1` forces the mock again.) A physical device needs your Mac's LAN IP in `AppConfig.graphQLEndpoint`.

## Feature → code map
| Requirement | Where |
|---|---|
| Auth & profile | `AuthService` (Keychain, salted SHA-256, Face ID), `Auth.swift`, `Profile.swift` |
| Dashboard | `Dashboard.swift` (live value, scrub-to-inspect chart, holdings, watchlist) |
| Search & watchlists | `Markets.swift` (cancellation-based debounce, swipe actions) |
| Live/delayed prices | `QuoteStore` polling loop → every screen updates via Observation; offline banner |
| Interactive charts | `PriceChartView` (Swift Charts, `chartXSelection`, haptics, 1D–1Y) |
| Buy/sell simulation | `TradeEngine` (pure rules), `PortfolioRepository.execute` (atomic, rollback), `Trade.swift` (fractional shares, amount/shares) |
| Allocation & analytics | `PortfolioAnalytics` (P&L, day change, volatility, max drawdown, sector/holding donut) |
| Transaction history | `Transactions.swift` (filter, search, grouped, CSV via `ShareLink`) |
| Alerts & notifications | `AlertService`, `LocalNotifier`, in-app banner, `Alerts.swift` |

## Architecture
```
App ── AppCoordinator ── TabCoordinator ×5 (own NavigationStack + sheets)
            │                  │
            └── ScreenFactory ─┴─► View ◄── @Observable ViewModel ◄── Services
Services: AuthService · PortfolioRepository (SwiftData) · QuoteStore · AlertService · MarketDataService
MarketDataService = RetryingMarketService( ApolloMarketService | MockMarketService )
```
* **MVVM-C** – ViewModels expose closures (`onSelectStock`, `onTrade`…); coordinators decide navigation. Deep link: `investflow://stock/AAPL`.
* **Concurrency** – async/await throughout, `TaskGroup` for parallel history fetches, `.task(id:)` for auto-cancelling loads, `@MainActor` isolation, actor-based mock, retry with exponential backoff.
* **DI (Factory)** – all in `Container+Factory.swift`; tests swap any dependency with `register`.
* **SwiftData** – five `@Model`s, per-account data isolation, `revision` counter drives Observation refresh.
* **Money** – `Decimal` everywhere; `Double` only for chart points.
* **Testing** – XCTest: trade rules, analytics maths, SwiftData repository (in-memory), auth, alert firing once, offline handling, retry, view-model flows; XCUITest end-to-end buy flow (`-uitesting` launch arg → in-memory store/keychain).

## Honest limitations / next steps
Prices are simulated; alerts evaluate while the app runs (background needs `BGAppRefreshTask` or server push);
local password hashing is for demo only (use a server + OAuth/passkeys in production); the code has not been compiled by its author's tooling in this environment — expect to fix a few compiler nits on first build.
