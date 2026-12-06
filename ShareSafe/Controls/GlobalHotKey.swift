import Carbon.HIToolbox
import Foundation

/// 全域快捷鍵:ShareSafe 不在最前面時(例如正在用 Excel、Meet)也能觸發。
/// 用 Carbon 的 RegisterEventHotKey,不需要「輔助使用」權限。按下時在主執行緒呼叫 action。
final class GlobalHotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    /// 緊急遮蔽:⌃⌥⌘B(B = Blank)
    static let panicKeyCode = UInt32(kVK_ANSI_B)
    static let panicModifiers = UInt32(controlKey | optionKey | cmdKey)
    static let panicDisplay = "⌃⌥⌘B"

    /// 註冊失敗(例如被別的 App 佔用)回傳 nil
    init?(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, user in
            guard let user else { return noErr }
            Unmanaged<GlobalHotKey>.fromOpaque(user).takeUnretainedValue().action()
            return noErr
        }, 1, &spec, me, &handler)
        guard installed == noErr else { return nil }
        let id = EventHotKeyID(signature: OSType(0x5353_4B59), id: 1)   // 'SSKY'
        guard RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &hotKey) == noErr else {
            if let handler { RemoveEventHandler(handler) }
            handler = nil
            return nil
        }
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}
