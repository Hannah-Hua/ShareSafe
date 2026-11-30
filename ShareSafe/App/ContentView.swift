import ScreenCaptureKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ShareSafe").font(.title2.bold())

            if !model.hasPermission {
                Button("授權螢幕錄製") { model.requestPermission() }
            }

            HStack {
                Picker("要保護的視窗", selection: $model.selectedWindowID) {
                    ForEach(model.windows, id: \.windowID) { w in
                        Text("\(w.owningApplication?.applicationName ?? "?") — \(w.title ?? "")")
                            .tag(Optional(w.windowID))
                    }
                }
                .disabled(model.running)
                Button("重新整理") { Task { await model.refreshWindows() } }
                    .disabled(model.running)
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

            HStack {
                Button(model.running ? "停止" : "開始") {
                    Task { model.running ? await model.stop() : await model.start() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.running && model.selectedWindowID == nil)
                Spacer()
            }

            Text(model.status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Spacer()
        }
        .padding(16)
        .frame(minWidth: 460, minHeight: 320)
        .task { await model.refreshWindows() }
    }
}
