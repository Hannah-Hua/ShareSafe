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

            Text("分享畫面時,自動遮住 Email、電話、身分證字號等敏感資料,可在設定調整。")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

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
                HStack {
                    Text("請在會議中分享「ShareSafe 分享視窗」。").font(.callout)
                    Spacer()
                    Button {
                        model.toggleShareFullScreen()
                    } label: {
                        Label(model.shareFullScreen ? "結束全螢幕" : "分享視窗全螢幕",
                              systemImage: model.shareFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .help("全螢幕時 Meet 只會分享畫面內容,不會拍到視窗上方的標題列")
                }

                HStack(spacing: 8) {
                    Button {
                        model.togglePause()
                    } label: {
                        Label(model.paused ? "恢復畫面" : "暫停畫面", systemImage: model.paused ? "play.fill" : "pause.fill")
                    }
                    .tint(model.paused ? .green : .red)
                    .buttonStyle(.borderedProminent)
                    Text(model.hotKeyReady ? "隨時按 \(GlobalHotKey.panicDisplay) 也可以,分享視窗會立刻全黑"
                                           : "快捷鍵 \(GlobalHotKey.panicDisplay) 被其他 App 佔用,請用這個按鈕或選單列")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.fixedRegionCount > 0 {
                    Button("清除固定遮蔽區(\(model.fixedRegionCount))") { model.clearFixedRegions() }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Label("在分享視窗上拖曳:這塊一律遮住(不靠文字辨識)", systemImage: "rectangle.dashed")
                    Label("按住 ⌥ 點遮蔽框:解除誤遮;點固定遮蔽區:刪除它", systemImage: "option")
                }
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(20)
        // 預設寬 600(見 ShareSafeApp 的 defaultSize),可以拉寬拉窄,最窄 400;長的說明文字自動換行
        .frame(minWidth: 400, maxWidth: .infinity, minHeight: 200, maxHeight: .infinity, alignment: .topLeading)
        .background(WindowAccessor { window in
            model.mainWindow = window
            // 系統會記住上次的視窗大小,優先於 defaultSize;舊版存的大小(太寬或太窄)只在這版第一次開啟時重設成寬 600,
            // 之後使用者自己調的大小照常記住
            let key = "mainWindowWidthReset600"
            if !UserDefaults.standard.bool(forKey: key) {
                UserDefaults.standard.set(true, forKey: key)
                let height = max(window.contentLayoutRect.height, window.contentView?.fittingSize.height ?? 0)
                window.setContentSize(NSSize(width: 600, height: height))
            }
        })
        .alert("要讓 ShareSafe 保護你的螢幕嗎?", isPresented: $model.askingMode) {
            Button("保護視窗") { model.pick(.window) }
            Button("保護整個螢幕") { model.pick(.display) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("你可以保護整個螢幕或視窗。遮好的畫面會出現在「ShareSafe 分享視窗」,請在會議中分享那個視窗。")
        }
    }
}

/// 取得 SwiftUI 視圖所在的 NSWindow(視圖放進視窗後呼叫一次)
private struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { [weak v] in if let w = v?.window { onWindow(w) } }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// 設定頁(選單「ShareSafe → 設定…」或 ⌘,)。改完自動儲存,下次開始保護時套用。
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var focusedKeyword: Int?
    @State private var editing: ExtensionDictionary?

    private let builtIns: [(SensitiveKind, String, String)] = [
        (.email, "Email", "例如 alice@example.com"),
        (.phone, "電話號碼", "手機、市話,含 +886 與分段寫法"),
        (.nationalID, "身分證字號", "例如 A123456789"),
        (.longDigits, "信用卡號與帳號", "信用卡號,以及連續 7 位以上的數字"),
    ]

    var body: some View {
        Form {
            Section("清晰度") {
                Picker("清晰度", selection: $model.captureScale) {
                    Text("高(建議)").tag(CGFloat(2))
                    Text("標準").tag(CGFloat(1))
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Text("高:小字也能辨識,遮得比較準。標準:反應較快,適合電腦較慢或保護整個螢幕時使用。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(model.running)

            Section {
                Picker("遮蔽方式", selection: $model.maskAppearance) {
                    ForEach(AppModel.MaskAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Text("霧面:用字周圍的背景色蓋住,和背景融在一起,畫面較乾淨。黑色色塊:一眼就看得出哪裡被遮住。兩種都完全看不到底下的字。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("遮蔽方式")
            }
            .disabled(model.running)

            Section("自動偵測") {
                ForEach(builtIns, id: \.0) { kind, title, detail in
                    Toggle(isOn: kindBinding(kind)) {
                        Text(title)
                        Text(detail)
                    }
                }
            }
            .disabled(model.running)

            Section {
                ForEach(ExtensionDictionary.all) { dict in
                    // 點整列進入字典頁;開關自己處理點擊,不會跟著跳頁
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dict.name)
                            Text(dictionaryDetail(dict)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Toggle(dict.name, isOn: dictionaryBinding(dict.id))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .disabled(model.running)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editing = dict }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("查看與編輯詞彙")
                }
            } header: {
                Text("擴充字典")
            } footer: {
                Text("開啟後,字典裡的詞一出現在畫面上就會遮住。點選字典可以看完整內容並新增、修改。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: $model.hideNotifications) {
                    Text("保護整個螢幕時隱藏通知")
                    Text("LINE、Slack、Email 等通知跳出來時,分享畫面上看不到")
                }
                if model.allowlist.isEmpty {
                    Text("還沒有解除過的字。保護中在分享視窗按住 ⌥ 點遮蔽框,就會加到這裡。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(model.allowlist, id: \.self) { text in
                        HStack {
                            Text(text).textSelection(.enabled)
                            Spacer()
                            Button {
                                model.removeAllowed(text)
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("恢復遮蔽這段字")
                        }
                    }
                }
            } header: {
                Text("分享中")
            } footer: {
                Text("不遮清單:這些字即使被偵測到也不會遮住,不分大小寫、忽略空白。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(model.running)

            Section {
                ForEach(model.keywordList.indices, id: \.self) { i in
                    HStack {
                        TextField("關鍵字", text: keywordBinding(i), prompt: Text("例如客戶名稱、專案代號"))
                            .labelsHidden()
                            .focused($focusedKeyword, equals: i)
                        Button {
                            model.keywordList.remove(at: i)
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("刪除這個關鍵字")
                    }
                }
                Button {
                    model.keywordList.append("")
                    focusedKeyword = model.keywordList.count - 1
                } label: {
                    Label("新增關鍵字", systemImage: "plus.circle.fill")
                }
                .buttonStyle(.borderless)
            } header: {
                Text("自訂關鍵字")
            } footer: {
                Text("其他需要遮蔽的詞,不分大小寫。").font(.caption).foregroundStyle(.secondary)
            }
            .disabled(model.running)

            if model.running {
                Text("保護中無法修改,請先停止保護。").font(.caption).foregroundStyle(.orange)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 680)
        .sheet(item: $editing) { dict in
            DictionaryEditorView(base: dict).environmentObject(model)
        }
    }

    private func dictionaryDetail(_ dict: ExtensionDictionary) -> String {
        let d = model.dictionary(dict)
        var parts = [dict.summary]
        if !d.entries.isEmpty { parts.append("共 \(d.entries.count) 個詞") }
        if !d.patterns.isEmpty { parts.append("\(d.patterns.count) 條格式規則") }
        if model.isEdited(dict.id) { parts.append("已修改") }
        return parts.joined(separator: " · ")
    }

    private func kindBinding(_ kind: SensitiveKind) -> Binding<Bool> {
        Binding(get: { model.enabledKinds.contains(kind) },
                set: { on in if on { model.enabledKinds.insert(kind) } else { model.enabledKinds.remove(kind) } })
    }

    /// 刪除列的當下 SwiftUI 可能還會讀到舊索引,先檢查範圍避免當掉
    private func keywordBinding(_ i: Int) -> Binding<String> {
        Binding(get: { model.keywordList.indices.contains(i) ? model.keywordList[i] : "" },
                set: { if model.keywordList.indices.contains(i) { model.keywordList[i] = $0 } })
    }

    private func dictionaryBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { model.enabledDictionaries.contains(id) },
                set: { on in if on { model.enabledDictionaries.insert(id) } else { model.enabledDictionaries.remove(id) } })
    }
}
