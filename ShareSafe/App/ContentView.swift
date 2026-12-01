import ScreenCaptureKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ShareSafe").font(.title2.bold())

            if !model.hasPermission {
                HStack {
                    Button("授權螢幕錄製") { model.requestPermission() }
                    Text("保護整個螢幕時需要").font(.caption).foregroundStyle(.secondary)
                }
            }

            if model.running {
                HStack(spacing: 8) {
                    Circle().fill(.green).frame(width: 8, height: 8)
                    Text("正在保護:\(model.target ?? "")").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("更換畫面…") { model.chooseContent() }
                    Button("停止保護") { Task { await model.stop() } }
                }
            } else {
                Button("開始保護…") { model.chooseContent() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }

            Picker("擷取倍率", selection: $model.captureScale) {
                Text("1x(較快)").tag(CGFloat(1))
                Text("2x(較清楚)").tag(CGFloat(2))
            }
            .pickerStyle(.segmented)
            .disabled(model.running)

            VStack(alignment: .leading, spacing: 4) {
                Text("自訂關鍵字(逗號或換行分隔,例如客戶名、專案代號)").font(.caption)
                TextEditor(text: $model.keywordsText)
                    .frame(height: 60)
                    .border(.quaternary)
                    .disabled(model.running)
            }

            Text(model.status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Spacer()
        }
        .padding(16)
        .frame(minWidth: 460, minHeight: 320)
        .alert("要讓 ShareSafe 保護你的螢幕嗎?", isPresented: $model.askingMode) {
            Button("保護視窗") { model.pick(.window) }
            Button("保護整個螢幕") { model.pick(.display) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("你可以保護整個螢幕或視窗。遮好的畫面會出現在「ShareSafe 分享視窗」,請在會議中分享那個視窗。")
        }
    }
}
