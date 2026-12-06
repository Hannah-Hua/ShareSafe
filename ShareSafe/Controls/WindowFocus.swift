import AppKit

extension NSWindow {
    /// 把視窗「拉進」使用者目前的畫面(一般桌面,或別的 App 的全螢幕畫面),畫面停在原地,不跳回視窗原本的桌面。
    ///
    /// 為什麼不直接啟用 App:啟用時系統會挑 App「上次的 key window」當焦點,如果它在別的桌面,畫面就被拉過去。做法:
    ///   1. 暫時把視窗設成「出現在所有桌面」(canJoinAllSpaces),只排到最前面、不啟用 App,使用者原本在用的 App 保持在前面
    ///   2. 別的 App 全螢幕時,一般 App 的視窗放不進去(實測 1 失敗)。這時先收起視窗、暫時把 ShareSafe 切成背景 App
    ///      (accessory)再顯示就放得進去;切回一般 App 後視窗仍留在全螢幕畫面上(視窗要有 .fullScreenAuxiliary)。
    ///      副作用:Dock 圖示會閃一下,所以只在 1 失敗時才做
    ///   3. 稍後改回原本的設定,視窗就留在目前的畫面
    /// 視窗本身只設 .fullScreenAuxiliary,不要設 .moveToActiveSpace(見下方)
    /// 使用者點進這個視窗時 App 才會啟用,這時被點的視窗就在目前畫面,不會跳走。
    @MainActor
    func bringToCurrentSpace() {
        if isMiniaturized { deminiaturize(nil) }
        // 不能用 .moveToActiveSpace:實測視窗只要事先設過它,就放不進別的 App 的全螢幕畫面
        var original = collectionBehavior
        original.remove(.moveToActiveSpace)
        original.insert(.fullScreenAuxiliary)
        var joinAll = original
        joinAll.insert(.canJoinAllSpaces)
        collectionBehavior = joinAll
        orderFrontRegardless()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            guard !self.isOnActiveSpace, NSApp.activationPolicy() == .regular else {
                return self.restore(original, after: 0.15)
            }
            // 目前畫面是別的 App 的全螢幕:先收起來,切成背景 App 後重新顯示
            //(已經顯示在別的桌面的視窗,直接再排一次不會移動,實測要先收起來)
            self.orderOut(nil)
            NSApp.setActivationPolicy(.accessory)
            self.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                NSApp.setActivationPolicy(.regular)
                self?.restore(original, after: 0)
            }
        }
    }

    @MainActor
    private func restore(_ behavior: NSWindow.CollectionBehavior, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.collectionBehavior = behavior
        }
    }
}
