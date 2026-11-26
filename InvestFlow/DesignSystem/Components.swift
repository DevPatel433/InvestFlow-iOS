import SwiftUI
import Charts

enum Theme {
    static let accent = Color(red: 0.38, green: 0.33, blue: 0.96)
    static let gain = Color(red: 0.07, green: 0.68, blue: 0.42)
    static let loss = Color(red: 0.90, green: 0.25, blue: 0.30)
    static func trend(_ up: Bool) -> Color { up ? gain : loss }
}

extension View {
    func card() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct ChangePill: View {
    let change: Decimal
    let percent: Decimal
    var body: some View {
        let up = change >= 0
        HStack(spacing: 4) {
            Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
            Text("\(Fmt.signedMoney(change)) (\(Fmt.percent(percent)))")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Theme.trend(up))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Theme.trend(up).opacity(0.12), in: Capsule())
    }
}

struct SymbolBadge: View {
    let symbol: String
    var body: some View {
        let hue = Double(symbol.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 360) / 360
        Text(symbol.prefix(2))
            .font(.caption.weight(.bold))
            .foregroundStyle(Color(hue: hue, saturation: 0.65, brightness: 0.55))
            .frame(width: 40, height: 40)
            .background(Color(hue: hue, saturation: 0.45, brightness: 0.9).opacity(0.28), in: Circle())
    }
}

struct StockRow: View {
    let stock: Stock
    let quote: Quote?
    var subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            SymbolBadge(symbol: stock.symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(stock.symbol).font(.headline)
                Text(subtitle ?? stock.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let q = quote {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.money(q.price)).font(.subheadline.weight(.semibold)).contentTransition(.numericText())
                    Text(Fmt.percent(q.changePercent)).font(.caption.weight(.medium)).foregroundStyle(Theme.trend(q.isUp))
                }
                .animation(.default, value: q.price)
            } else {
                ProgressView()
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct RangePicker: View {
    @Binding var selection: ChartRange
    var body: some View {
        HStack {
            ForEach(ChartRange.allCases) { r in
                Button { selection = r } label: {
                    Text(r.rawValue).font(.footnote.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(selection == r ? Theme.accent.opacity(0.15) : .clear, in: Capsule())
                        .foregroundStyle(selection == r ? Theme.accent : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("range-\(r.rawValue)")
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

struct PriceChartView: View {
    let points: [PricePoint]
    let color: Color
    @Binding var selected: PricePoint?
    @State private var selectedDate: Date?

    var body: some View {
        let prices = points.map(\.price)
        let lo = prices.min() ?? 0, hi = prices.max() ?? 1
        let pad = max((hi - lo) * 0.1, 0.01)
        Chart {
            ForEach(points) { p in
                AreaMark(x: .value("Time", p.date), yStart: .value("Floor", lo - pad), yEnd: .value("Price", p.price))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom))
            }
            ForEach(points) { p in
                LineMark(x: .value("Time", p.date), y: .value("Price", p.price))
                    .foregroundStyle(color).interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2))
            }
            if let s = selected {
                RuleMark(x: .value("Selected", s.date)).foregroundStyle(.secondary.opacity(0.5))
                PointMark(x: .value("Selected", s.date), y: .value("Price", s.price)).foregroundStyle(color)
            }
        }
        .chartYScale(domain: (lo - pad)...(hi + pad))
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartXSelection(value: $selectedDate)
        .onChange(of: selectedDate) { _, date in
            selected = date.flatMap { d in points.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) } }
        }
        .sensoryFeedback(.selection, trigger: selected?.date)
        .frame(height: 220)
        .accessibilityLabel("Price chart")
        .accessibilityValue(prices.last.map { "Latest \(String(format: "%.2f", $0))" } ?? "No data")
    }
}

struct AllocationDonut: View {
    let slices: [AllocationSlice]
    var body: some View {
        VStack(spacing: 14) {
            Chart(slices) { s in
                SectorMark(angle: .value("Value", s.value.double), innerRadius: .ratio(0.62), angularInset: 2)
                    .cornerRadius(4)
                    .foregroundStyle(by: .value("Asset", s.label))
            }
            .chartLegend(.hidden)
            .frame(height: 190)
            ForEach(slices) { s in
                HStack {
                    Text(s.label).font(.subheadline)
                    Spacer()
                    Text(Fmt.money(s.value)).font(.subheadline).foregroundStyle(.secondary)
                    Text(Fmt.plainPercent(s.weight * 100)).font(.subheadline.weight(.semibold)).frame(width: 64, alignment: .trailing)
                }
            }
        }
    }
}

struct EmptyState: View {
    let icon: String, title: String, message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 36)).foregroundStyle(Theme.accent)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let actionTitle, let action { Button(actionTitle, action: action).buttonStyle(.borderedProminent).tint(Theme.accent) }
        }
        .frame(maxWidth: .infinity).padding(24)
    }
}

struct InlineError: View {
    let message: String
    var retry: (() -> Void)?
    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.footnote)
            Spacer()
            if let retry { Button("Retry", action: retry).font(.footnote.weight(.semibold)) }
        }
        .padding(12).background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct OfflineBanner: View {
    var body: some View {
        Label("Offline — showing last known prices", systemImage: "wifi.slash")
            .font(.footnote.weight(.medium)).padding(10).frame(maxWidth: .infinity)
            .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
    }
}
