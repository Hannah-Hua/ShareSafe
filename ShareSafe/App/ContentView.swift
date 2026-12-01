import ScreenCaptureKit
import SwiftUI

/// 主畫面:只有「開始保護」。要調整才去設定頁(⌘,),不然一律用預設值。
struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("ShareSafe").font(.title2.bold())
                Spacer()
                SettingsLink {
                    Label("設定", systemImage: "gearshape")
                }
            }

            Text("分享畫面時,自動遮住 Email、電話、身分證字號等敏感資料。")
                .foregroundStyle(.secondary)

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
                Text("請在會議中分享「ShareSafe 分享視窗」。").font(.callout)
            } else {
                Button {
                    model.chooseContent()
                } label: {
                    Text("開始保護").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.extraLarge)
            }

            Text(model.status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(minWidth: 420, minHeight: 200)
        .alert("要讓 ShareSafe 保護你的螢幕嗎?", isPresented: $model.askingMode) {
            Button("保護視窗") { model.pick(.window) }
            Button("保護整個螢幕") { model.pick(.display) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("你可以保護整個螢幕或視窗。遮好的畫面會出現在「ShareSafe 分享視窗」,請在會議中分享那個視窗。")
        }
    }
}

/// 設定頁(選單「ShareSafe → 設定…」或 ⌘,)。改完自動儲存。
struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("清晰度", selection: $model.captureScale) {
                    Text("高(建議)").tag(CGFloat(2))
                    Text("標準").tag(CGFloat(1))
                }
                .pickerStyle(.radioGroup)
                Text("高:小字也能辨識,遮得比較準。標準:反應較快,適合電腦較慢或保護整個螢幕時使用。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("額外要遮住的字")
                    TextEditor(text: $model.keywordsText)
                        .font(.body)
                        .frame(height: 80)
                        .border(.quaternary)
                    Text("每行一個,例如客戶名稱、專案代號。Email、電話、身分證字號等不用填,會自動遮。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if model.running {
                Text("保護中無法修改,請先停止保護。").font(.caption).foregroundStyle(.orange)
            }
        }
        .formStyle(.grouped)
        .disabled(model.running)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}
