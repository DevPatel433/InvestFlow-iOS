import Foundation
import Observation
import UserNotifications

protocol Notifying: Sendable {
    func requestAuthorization() async -> Bool
    func notify(title: String, body: String, id: String) async
}

struct LocalNotifier: Notifying {
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
    func notify(title: String, body: String, id: String) async {
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body; content.sound = .default
        let request = UNNotificationRequest(identifier: id, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        try? await UNUserNotificationCenter.current().add(request)
    }
}

/// Shows notification banners while the app is in the foreground.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

enum AlertRule {
    static func isTriggered(direction: AlertDirection, target: Decimal, price: Decimal) -> Bool {
        direction == .above ? price >= target : price <= target
    }
}

@MainActor @Observable
final class AlertService {
    private(set) var banner: String?
    @ObservationIgnored private let repo: PortfolioRepository
    @ObservationIgnored private let notifier: Notifying

    init(repo: PortfolioRepository, notifier: Notifying) { self.repo = repo; self.notifier = notifier }

    func requestPermission() async -> Bool { await notifier.requestAuthorization() }
    func dismissBanner() { banner = nil }

    func evaluate(_ quotes: [String: Quote]) async {
        for alert in repo.activeAlerts() {
            guard let q = quotes[alert.symbol],
                  AlertRule.isTriggered(direction: alert.direction, target: alert.targetPrice, price: q.price) else { continue }
            let id = alert.id.uuidString
            let message = "\(alert.symbol) moved \(alert.direction.rawValue) \(Fmt.money(alert.targetPrice)) — now \(Fmt.money(q.price))"
            repo.markTriggered(alert)
            banner = message
            await notifier.notify(title: "Price alert", body: message, id: id)
        }
    }
}
