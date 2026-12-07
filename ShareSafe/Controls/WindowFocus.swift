import AppKit

extension NSWindow {
    /// 把視窗叫到最前面(縮到 Dock 的也還原)。視窗在別的桌面時,畫面會切到那個桌面(macOS 預設行為)。
    @MainActor
    func bringToFront() {
        if isMiniaturized { deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }
}
