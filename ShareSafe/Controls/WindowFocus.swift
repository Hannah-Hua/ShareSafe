import AppKit

extension NSWindow {
    /// 把視窗「拉進」使用者目前所在的桌面,畫面停在原地,不跳回視窗原本的桌面。
    ///
    /// 為什麼不直接啟用 App:啟用時系統會挑 App「上次的 key window」當焦點,如果它在別的桌面,畫面就被拉過去
    /// (上一版先 makeKey 再 activate 仍會發生)。做法:
    ///   1. 暫時把視窗設成「出現在所有桌面」(canJoinAllSpaces),它就出現在目前這個桌面
    ///   2. 只把它排到最前面,不啟用 App:使用者原本在用的 App 保持在前面,畫面完全不動
    ///   3. 稍後改回原本的設定,視窗就留在目前這個桌面
    /// 使用者點進這個視窗時 App 才會啟用,這時被點的視窗就在目前桌面,不會跳走。
    /// 分享視窗的 ShareView 接受第一下點擊(acceptsFirstMouse),所以不用先點一下就能直接拖曳框選。
    @MainActor
    func bringToCurrentSpace() {
        if isMiniaturized { deminiaturize(nil) }
        let original = collectionBehavior
        var joinAll = original
        joinAll.remove(.moveToActiveSpace)          // 和 canJoinAllSpaces 不能同時設
        joinAll.insert(.canJoinAllSpaces)
        collectionBehavior = joinAll
        orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.collectionBehavior = original
        }
    }
}
