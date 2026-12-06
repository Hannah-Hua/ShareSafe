import AppKit

extension NSWindow {
    /// 把視窗叫到使用者目前所在的桌面最前面,不切換桌面。
    /// 視窗要設 .moveToActiveSpace;先在目前桌面叫出並設為 key,再啟用 App,系統就不會跳到別的桌面。
    @MainActor
    func bringToCurrentSpace() {
        if isMiniaturized { deminiaturize(nil) }
        orderFrontRegardless()
        makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }
}
