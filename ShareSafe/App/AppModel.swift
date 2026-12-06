import AppKit
import ScreenCaptureKit
import SwiftUI

/// 把 系統選擇器 → 擷取 → FrameGate → 輸出視窗 接起來。
/// 流程跟 Google Meet 一樣:先問要保護視窗還是整個螢幕 → 系統選擇器在真實畫面上點選 → 立刻開始。
@MainActor
final class AppModel: ObservableObject {
    // 設定(設定頁調整,存在 UserDefaults,下次開啟沿用)
    private static let defaults = UserDefaults.standard

    /// 自訂關鍵字,一個輸入框一個詞(可能含空字串:使用者剛按 + 還沒輸入)
    @Published var keywordList: [String] = defaults.stringArray(forKey: "keywordList") ?? [] {
        didSet { Self.defaults.set(keywordList, forKey: "keywordList") }
    }
    /// 清晰度:2 = 高(擷取 retina 原生解析度,小字清楚,預設);1 = 標準(較快)
    @Published var captureScale: CGFloat = (defaults.object(forKey: "captureScale") as? Double).map { CGFloat($0) } ?? 2 {
        didSet { Self.defaults.set(Double(captureScale), forKey: "captureScale") }
    }
    /// 遮蔽方式,預設霧面
    enum MaskAppearance: String, CaseIterable {
        case frosted, solid
        var title: String { self == .frosted ? "霧面(預設)" : "黑色色塊" }
        var style: Compositor.MaskStyle { self == .frosted ? .frosted(whiteness: 0) : .solid }
    }
    @Published var maskAppearance: MaskAppearance =
        defaults.string(forKey: "maskAppearance").flatMap(MaskAppearance.init(rawValue:)) ?? .frosted {
        didSet { Self.defaults.set(maskAppearance.rawValue, forKey: "maskAppearance") }
    }
    /// 內建偵測項目開關,預設全開
    @Published var enabledKinds: Set<SensitiveKind> =
        defaults.stringArray(forKey: "enabledKinds").map { Set($0.compactMap(SensitiveKind.init(rawValue:))) }
        ?? Detector.builtInKinds {
        didSet { Self.defaults.set(enabledKinds.map(\.rawValue), forKey: "enabledKinds") }
    }
    /// 開啟的擴充字典 id,預設全關
    @Published var enabledDictionaries: Set<String> = Set(defaults.stringArray(forKey: "enabledDictionaries") ?? []) {
        didSet { Self.defaults.set(Array(enabledDictionaries), forKey: "enabledDictionaries") }
    }

    /// 使用者對擴充字典的修改(詞彙清單 + 例外詞),沒改過的字典不在裡面
    @Published private(set) var dictionaryEdits: [String: DictionaryEdit] =
        (defaults.data(forKey: "dictionaryEdits")).flatMap { try? JSONDecoder().decode([String: DictionaryEdit].self, from: $0) } ?? [:] {
        didSet { Self.defaults.set(try? JSONEncoder().encode(dictionaryEdits), forKey: "dictionaryEdits") }
    }

    struct DictionaryEdit: Codable, Equatable {
        var entries: [String]
        var allow: [String]
    }

    /// 套用使用者修改後的字典
    func dictionary(_ base: ExtensionDictionary) -> ExtensionDictionary {
        guard let edit = dictionaryEdits[base.id] else { return base }
        return base.edited(entries: edit.entries, allow: edit.allow)
    }

    func isEdited(_ id: String) -> Bool { dictionaryEdits[id] != nil }

    /// 存使用者的修改;和內建內容相同就視為沒改
    func saveDictionary(_ base: ExtensionDictionary, entries: [String], allow: [String]) {
        let clean: ([String]) -> [String] = { list in
            var seen = Set<String>()
            return list.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0).inserted }
        }
        let edit = DictionaryEdit(entries: clean(entries), allow: clean(allow))
        dictionaryEdits[base.id] = edit == DictionaryEdit(entries: base.entries, allow: base.allow) ? nil : edit
    }

    func resetDictionary(_ id: String) {
        dictionaryEdits[id] = nil
    }

    /// 不遮清單:使用者在分享視窗按住 ⌥ 點遮蔽框解除的字(存原樣,顯示用;比對時忽略大小寫與空白)
    @Published var allowlist: [String] = defaults.stringArray(forKey: "allowlist") ?? [] {
        didSet {
            Self.defaults.set(allowlist, forKey: "allowlist")
            controls.allowlist = Set(allowlist)
        }
    }
    /// 保護整個螢幕時隱藏通知,預設開
    @Published var hideNotifications: Bool = defaults.object(forKey: "hideNotifications") as? Bool ?? true {
        didSet { Self.defaults.set(hideNotifications, forKey: "hideNotifications") }
    }

    var keywords: [String] {
        keywordList.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    @Published var status = "尚未開始"
    @Published var running = false {
        didSet {
            guard running != oldValue else { return }
            running ? statusPanel.show(model: self) : statusPanel.hide()
        }
    }
    /// 目前保護的對象,例如「Excel — 客戶名單.xlsx」或「整個螢幕」
    @Published var target: String?
    /// 「要保護視窗還是整個螢幕?」對話框
    @Published var askingMode = false
    @Published var hasPermission = CGPreflightScreenCaptureAccess()
    /// 緊急遮蔽中(分享視窗全黑)
    @Published private(set) var paused = false
    /// 這次保護中畫了幾塊固定遮蔽區
    @Published private(set) var fixedRegionCount = 0
    /// 分享視窗是否全螢幕
    @Published private(set) var shareFullScreen = false
    /// 全域快捷鍵是否註冊成功(被別的 App 佔用時為 false,只能從選單列或主視窗按)
    @Published private(set) var hotKeyReady = false

    private let capture = CaptureService()
    private let presenter = OutputPresenter()
    private let picker = SharingPicker()
    private let controls = ProtectionControls()
    private var gate: FrameGate?
    private var hotKey: GlobalHotKey?
    /// 保護中的浮動狀態小窗(選單列圖示可能被瀏海藏住,這個一定看得到)
    private let statusPanel = StatusPanelController()

    func statusPanelNeedsFit() {
        DispatchQueue.main.async { [statusPanel] in statusPanel.fit() }
    }

    init() {
        controls.allowlist = Set(allowlist)
        presenter.controls = controls
        presenter.onRegionDrawn = { [weak self] r in self?.addFixedRegion(r) }
        presenter.onOptionClick = { [weak self] p, size in self?.optionClick(at: p, frameSize: size) }
        presenter.onFullScreenChange = { [weak self] on in self?.shareFullScreen = on }
        hotKey = GlobalHotKey(keyCode: GlobalHotKey.panicKeyCode, modifiers: GlobalHotKey.panicModifiers) { [weak self] in
            MainActor.assumeIsolated { self?.togglePause() }
        }
        hotKeyReady = hotKey != nil

        picker.onPick = { [weak self] filter in Task { await self?.apply(filter) } }
        picker.onCancel = { [weak self] in
            guard let self, !self.running else { return }
            self.status = "已取消選擇"
        }
        picker.onError = { [weak self] error in self?.status = "選擇器無法開啟:\(error.localizedDescription)" }
    }

    func requestPermission() {
        hasPermission = CGRequestScreenCaptureAccess()
        if !hasPermission { status = "請到「系統設定 → 隱私權與安全性 → 螢幕錄製」允許 ShareSafe,然後重新開啟 App" }
    }

    /// 按「開始保護」或「更換畫面」:先問模式
    func chooseContent() {
        askingMode = true
    }

    /// 對話框選完模式後,打開系統選擇器
    func pick(_ style: SCShareableContentStyle) {
        status = style == .display ? "請選擇要保護的螢幕" : "請在畫面上移到要保護的視窗,按「共享此視窗」"
        picker.present(style)
    }

    private func apply(_ picked: SCContentFilter) async {
        do {
            let filter = try await CaptureService.protectedFilter(from: picked, hideNotifications: hideNotifications)
            let name = CaptureService.describe(picked)
            if running {
                // 換了保護對象,舊的固定遮蔽區位置對不上新畫面,清掉
                clearFixedRegions()
                controls.clearRecent()
                try await capture.update(filter: filter)
                presenter.resize(for: picked.contentRect.size)
                target = name
                status = "已切換,正在保護:\(name)"
            } else {
                try await start(filter: filter, size: picked.contentRect.size, name: name)
            }
        } catch {
            let ns = error as NSError
            status = "啟動失敗:\(error.localizedDescription)(\(ns.domain) \(ns.code))"
            print("ShareSafe start failed:", ns)
        }
    }

    private func start(filter: SCContentFilter, size: CGSize, name: String) async throws {
        let metrics = MetricsLogger()
        let gate = FrameGate(ocr: OCRService(),
                             detector: ControlledDetector(
                                base: Detector(keywords: keywords, enabledKinds: enabledKinds,
                                               dictionaries: ExtensionDictionary.named(enabledDictionaries).map(dictionary)),
                                controls: controls),
                             presenter: presenter,
                             metrics: metrics)
        self.gate = gate

        capture.onFrame = { frame in Task { await gate.submit(frame) } }
        capture.onStop = { [weak self] error in
            Task { @MainActor in
                self?.running = false
                self?.target = nil
                self?.status = error.map { "擷取中斷:\($0.localizedDescription)" } ?? "已停止"
            }
        }

        presenter.maskStyle = maskAppearance.style
        presenter.open(size: size)
        capture.captureScale = captureScale
        do {
            try await capture.start(filter: filter)
        } catch {
            presenter.close()
            throw error
        }
        running = true
        target = name
        status = "執行中"
        print("ShareSafe metrics CSV:", metrics.fileURL?.path ?? "-")
    }

    func stop() async {
        await capture.stop()
        presenter.close()
        picker.deactivate()
        gate = nil
        running = false
        target = nil
        setPaused(false)
        clearFixedRegions()
        controls.clearRecent()
        status = "已停止"
    }

    // MARK: 講者控制

    /// 打開分享視窗(浮動小窗、選單列用),方便加固定遮蔽區或解除誤遮
    func showShareWindow() {
        presenter.bringToFront()
    }

    /// 分享視窗全螢幕 / 結束全螢幕:去掉 Meet 分享時會一起被拍到的標題列
    func toggleShareFullScreen() {
        presenter.toggleFullScreen()
    }

    /// 主畫面的視窗(ContentView 出現時登記)
    weak var mainWindow: NSWindow?

    /// 打開主畫面:開著(含縮到 Dock)就叫到最前面,不會再開一個;
    /// 已經關掉才請 SwiftUI 開(主畫面是 Window 場景,SwiftUI 也只會有一個)
    func showMainWindow(open: OpenWindowAction) {
        if let w = mainWindow, w.isVisible || w.isMiniaturized {
            w.bringToFront()
        } else {
            open(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// 緊急遮蔽:分享視窗立刻全黑,再按一次恢復
    func togglePause() {
        setPaused(!paused)
    }

    func setPaused(_ on: Bool) {
        paused = on
        presenter.setPaused(on)
        if running { status = on ? "已暫停畫面(再按 \(GlobalHotKey.panicDisplay) 恢復)" : "執行中" }
    }

    func addFixedRegion(_ unit: CGRect) {
        controls.addFixedRegion(unit)
        fixedRegionCount = controls.fixedRegions.count
        presenter.refresh()
    }

    func clearFixedRegions() {
        controls.fixedRegions = []
        fixedRegionCount = 0
        presenter.refresh()
    }

    /// 分享視窗上按住 ⌥ 點一下:點到固定遮蔽區 → 刪掉它;點到遮蔽框 → 那段字加入不遮清單
    private func optionClick(at p: CGPoint, frameSize: CGSize) {
        let unit = CGPoint(x: p.x / frameSize.width, y: p.y / frameSize.height)
        if let i = controls.fixedIndex(at: unit) {
            controls.removeFixedRegion(at: i)
            fixedRegionCount = controls.fixedRegions.count
            presenter.refresh()
            status = "已刪除一塊固定遮蔽區"
            return
        }
        guard let box = controls.box(at: p) else { return }
        let text = box.text.trimmingCharacters(in: .whitespaces)
        if !allowlist.contains(where: { ProtectionControls.key($0) == ProtectionControls.key(text) }) {
            allowlist.append(text)
        }
        presenter.refresh(dropping: controls.rects(matching: text))
        status = "已解除遮蔽:\(text)(可在設定的「不遮清單」移除)"
    }

    func removeAllowed(_ text: String) {
        allowlist.removeAll { $0 == text }
    }
}
