import SwiftUI

@main
struct MonthlyLedgerApp: App {
    @StateObject private var store = LedgerStore()

    var body: some Scene {
        WindowGroup {
            DashboardScreen(store: store)
        }
    }
}
