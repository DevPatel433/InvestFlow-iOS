import SwiftUI

struct AppRootView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        ZStack(alignment: .top) {
            if coordinator.isAuthenticated {
                MainTabView(coordinator: coordinator).transition(.opacity)
            } else {
                AuthView(vm: coordinator.authViewModel).transition(.opacity)
            }
            if let message = coordinator.alertBanner {
                AlertBanner(message: message, dismiss: coordinator.dismissBanner)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: message) { try? await Task.sleep(for: .seconds(5)); coordinator.dismissBanner() }
            }
        }
        .animation(.smooth, value: coordinator.isAuthenticated)
        .animation(.smooth, value: coordinator.alertBanner)
        .task { await coordinator.start() }
        .onChange(of: coordinator.isAuthenticated) { _, authed in coordinator.sessionChanged(authenticated: authed) }
    }
}

struct MainTabView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        TabView(selection: $coordinator.selectedTab) {
            ForEach(AppTab.allCases) { tab in
                TabHost(coordinator: coordinator.coordinator(for: tab))
                    .tabItem { Label(tab.title, systemImage: tab.icon) }
                    .tag(tab)
            }
        }
        .tint(Theme.accent)
    }
}

struct TabHost: View {
    @Bindable var coordinator: TabCoordinator

    var body: some View {
        @Bindable var router = coordinator.router
        NavigationStack(path: $router.path) {
            coordinator.rootView()
                .navigationDestination(for: AppRoute.self) { coordinator.destination($0) }
        }
        .sheet(item: $coordinator.sheet) { coordinator.sheetContent($0) }
    }
}

struct AlertBanner: View {
    let message: String
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "bell.badge.fill").foregroundStyle(Theme.accent)
            Text(message).font(.footnote.weight(.medium))
            Spacer()
            Button("Dismiss", systemImage: "xmark", action: dismiss).labelStyle(.iconOnly)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(radius: 8, y: 4)
        .padding(.horizontal)
        .accessibilityIdentifier("alertBanner")
    }
}
