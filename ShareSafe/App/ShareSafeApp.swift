import SwiftUI

@main
struct ShareSafeApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView().environmentObject(model)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView().environmentObject(model)
        }

        // 選單列:開會時不用切回主視窗就能看狀態、暫停、換畫面
        MenuBarExtra {
            MenuBarContent().environmentObject(model)
        } label: {
            Image(systemName: model.running ? (model.paused ? "pause.circle.fill" : "lock.shield.fill") : "lock.shield")
        }
    }
}
