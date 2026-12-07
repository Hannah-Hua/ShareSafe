import SwiftUI

@main
struct ShareSafeApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        // Window(不是 WindowGroup):主畫面永遠只有一個,openWindow 遇到已開啟的會直接叫到前面
        Window("ShareSafe", id: "main") {
            ContentView().environmentObject(model)
        }
        .defaultSize(width: 600, height: 260)
        // 可以調整大小,只限制不能小於內容需要的最小尺寸
        .windowResizability(.contentMinSize)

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
