import AppKit
import ScreenCaptureKit

/// 系統內建的「共享視窗 / 共享螢幕」選擇器(和 Google Meet、Safari 用的是同一個)。
/// 使用者在真實畫面上移到要的視窗按「共享此視窗」,或選一個螢幕;結果以 SCContentFilter 回傳。
@MainActor
final class SharingPicker: NSObject, SCContentSharingPickerObserver {

    var onPick: ((SCContentFilter) -> Void)?
    var onCancel: (() -> Void)?
    var onError: ((Error) -> Void)?

    private let picker = SCContentSharingPicker.shared

    override init() {
        super.init()
        picker.add(self)
    }

    /// style 只接受 .window 或 .display
    func present(_ style: SCShareableContentStyle) {
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = style == .display ? [.singleDisplay] : [.singleWindow]
        // ShareSafe 自己的視窗(控制面板、分享視窗)不能被選,否則會拍到自己
        if let me = Bundle.main.bundleIdentifier { config.excludedBundleIDs = [me] }
        config.allowsChangingSelectedContent = true
        picker.defaultConfiguration = config
        picker.isActive = true
        picker.present(using: style)
    }

    func deactivate() {
        picker.isActive = false
    }

    // MARK: SCContentSharingPickerObserver(系統從任意執行緒呼叫)

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker,
                                          didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in self.onPick?(filter) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.onCancel?() }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in self.onError?(error) }
    }
}
