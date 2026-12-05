import SwiftUI
import SwiftData

@main
struct PhotoAIStudioApp: App {
    @State private var accounts = AccountService()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(accounts)
                .tint(Theme.rose)
        }
    }
}
