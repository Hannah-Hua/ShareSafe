import SwiftUI

@main
struct ShareSafeApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(model)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView().environmentObject(model)
        }
    }
}
