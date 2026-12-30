import SwiftUI

@main
struct JWXTAppApp: App {
    @State private var authState = AuthState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(authState)
        }
    }
}
