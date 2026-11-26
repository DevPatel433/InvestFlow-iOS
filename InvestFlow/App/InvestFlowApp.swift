import SwiftUI
import UserNotifications

@main @MainActor
struct InvestFlowApp: App {
    @State private var coordinator = AppCoordinator()
    private static let notificationDelegate = NotificationDelegate()

    init() {
        UNUserNotificationCenter.current().delegate = Self.notificationDelegate
    }

    var body: some Scene {
        WindowGroup {
            AppRootView(coordinator: coordinator)
                .onOpenURL { coordinator.handle(url: $0) }   // investflow://stock/AAPL
        }
    }
}
