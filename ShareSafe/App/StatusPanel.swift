import AppKit
import SwiftUI

/// 保護中才出現的浮動狀態小窗。
///
/// 為什麼不只靠選單列圖示:有瀏海的 MacBook,選單列圖示只能放在瀏海右邊;切到 Excel 這類選單很多的 App 時,
/// 放不下的圖示會被系統藏到瀏海後面,App 沒辦法強制顯示。這個小窗:
///   • 永遠浮在最上層,換 App、換桌面、別的 App 全螢幕時都看得到
///   • sharingType = .none:任何螢幕擷取(含 Meet 分享整個螢幕、ShareSafe 自己)都拍不到,與會者看不到
///   • 不會搶焦點:點按鈕時,原本在打字的 App 仍然在前面
///   • 可以拖到任何位置,下次記住
@MainActor
final class StatusPanelController {
    private var panel: NSPanel?

    func show(model: AppModel) {
        guard panel == nil else { return }
        let host = NSHostingView(rootView: StatusPill().environmentObject(model))
        host.frame.size = host.fittingSize

        let p = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.contentView = host
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.sharingType = .none
        p.isReleasedWhenClosed = false
        // 預設在主螢幕右上角(選單列下面);使用者拖過就用記住的位置
        if !p.setFrameUsingName("ShareSafeStatusPanel"), let screen = NSScreen.main?.visibleFrame {
            p.setFrameTopLeftPoint(NSPoint(x: screen.maxX - p.frame.width - 16, y: screen.maxY - 12))
        }
        p.setFrameAutosaveName("ShareSafeStatusPanel")
        p.orderFrontRegardless()
        panel = p
    }

    func hide() {
        panel?.close()
        panel = nil
    }

    /// 文字變了之後重新量大小(右邊對齊不動)
    func fit() {
        guard let panel, let host = panel.contentView else { return }
        let size = host.fittingSize
        var f = panel.frame
        f.origin.x = f.maxX - size.width
        f.origin.y = f.maxY - size.height
        f.size = size
        panel.setFrame(f, display: true)
    }
}

/// 小窗內容:狀態燈 + 保護對象 + 暫停鈕 + 更多。點狀態文字打開分享視窗
private struct StatusPill: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    /// 點小窗後短暫顯示操作提示
    @State private var showHint = false
    @State private var hintTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.paused ? Color.orange : Color.green)
                .frame(width: 8, height: 8)
            // 點這一區(狀態文字)打開分享視窗;拖曳一樣可以移動小窗
            VStack(alignment: .leading, spacing: 0) {
                Text(model.paused ? "已暫停畫面" : "ShareSafe 保護中")
                    .font(.system(size: 12, weight: .semibold))
                if showHint {
                    Text("拖曳:固定遮蔽 · ⌥ 點:解除/刪除")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                } else if let target = model.target, !model.paused {
                    Text(target).font(.system(size: 10)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 170, alignment: .leading)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { openShareWindow() }
            .help("點一下打開分享視窗:在上面拖曳新增固定遮蔽區,按住 ⌥ 點遮蔽框解除誤遮")
            Button {
                model.togglePause()
            } label: {
                Image(systemName: model.paused ? "play.fill" : "pause.fill")
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.borderless)
            .help(model.paused ? "恢復畫面(\(GlobalHotKey.panicDisplay))" : "暫停畫面,分享視窗立刻全黑(\(GlobalHotKey.panicDisplay))")

            Menu {
                Button("打開分享視窗") { openShareWindow() }
                Button(model.shareFullScreen ? "分享視窗結束全螢幕" : "分享視窗全螢幕") { model.toggleShareFullScreen() }
                if model.fixedRegionCount > 0 {
                    Button("清除固定遮蔽區(\(model.fixedRegionCount) 塊)") { model.clearFixedRegions() }
                }
                Button("開啟 ShareSafe 主視窗") {
                    model.showMainWindow(open: openWindow)
                }
                Divider()
                Button("停止保護") { Task { await model.stop() } }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
        .fixedSize()
        .onChange(of: model.paused) { _, _ in model.statusPanelNeedsFit() }
        .onChange(of: showHint) { _, _ in model.statusPanelNeedsFit() }
        .onChange(of: model.target) { _, _ in model.statusPanelNeedsFit() }
    }

    private func openShareWindow() {
        model.showShareWindow()
        hintTask?.cancel()
        showHint = true
        hintTask = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { showHint = false }
        }
    }
}
