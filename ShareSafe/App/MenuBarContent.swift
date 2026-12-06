import ScreenCaptureKit
import SwiftUI

/// 選單列圖示點開的選單
struct MenuBarContent: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.running {
            Text(model.paused ? "已暫停畫面" : "正在保護:\(model.target ?? "")")
            Divider()
            Button("打開分享視窗") { model.showShareWindow() }
            Button(model.shareFullScreen ? "分享視窗結束全螢幕" : "分享視窗全螢幕") { model.toggleShareFullScreen() }
            Button(model.paused ? "恢復畫面" : "暫停畫面(緊急遮蔽)") { model.togglePause() }
                .keyboardShortcut("b", modifiers: [.control, .option, .command])
            if model.fixedRegionCount > 0 {
                Button("清除固定遮蔽區(\(model.fixedRegionCount) 塊)") { model.clearFixedRegions() }
            }
            Divider()
            Button("改成保護視窗…") { model.pick(.window) }
            Button("改成保護整個螢幕…") { model.pick(.display) }
            Button("停止保護") { Task { await model.stop() } }
        } else {
            Text("尚未保護")
            Divider()
            Button("保護視窗…") { model.pick(.window) }
            Button("保護整個螢幕…") { model.pick(.display) }
        }
        Divider()
        Button("開啟 ShareSafe 主視窗") {
            model.showMainWindow(open: openWindow)
        }
        SettingsLink { Text("設定…") }
            .keyboardShortcut(",")
        Divider()
        Button("結束 ShareSafe") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
