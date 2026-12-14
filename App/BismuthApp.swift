import SwiftUI

@main
struct BismuthApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppState.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
        }
    }
}
