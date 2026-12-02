import SwiftUI

/// 擴充字典的內容頁:看所有詞、搜尋、新增、修改、刪除;例外詞同樣可編輯;格式規則只能看。
/// 每次修改立即儲存,下次開始保護時套用。
struct DictionaryEditorView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let base: ExtensionDictionary

    private struct Item: Identifiable, Equatable {
        let id = UUID()
        var text: String
    }

    @State private var entries: [Item] = []
    @State private var allow: [Item] = []
    @State private var search = ""
    @State private var confirmReset = false
    @FocusState private var focused: UUID?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Toggle(isOn: enabledBinding) {
                        Text("啟用「\(base.name)」")
                        Text(base.summary)
                    }
                    .disabled(model.running)
                }

                Section {
                    addButton("新增詞彙") { entries.insert(Item(text: ""), at: 0); return entries[0].id }
                    ForEach($entries) { $item in
                        if matches(item.text) { row($item, placeholder: "輸入要遮住的詞") { entries.removeAll { $0.id == item.id } } }
                    }
                } header: {
                    HStack {
                        Text("詞彙(\(entries.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }.count) 個)")
                        Spacer()
                        TextField("搜尋", text: $search, prompt: Text("搜尋詞彙"))
                            .textFieldStyle(.roundedBorder).frame(width: 160)
                    }
                } footer: {
                    Text(verbatim: "中文只要出現就遮;英文以完整單字比對,不分大小寫。英文字結尾加 *(例如 fuck*)代表後面接任何字母都遮。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section {
                    addButton("新增例外詞") { allow.insert(Item(text: ""), at: 0); return allow[0].id }
                    ForEach($allow) { $item in
                        if matches(item.text) { row($item, placeholder: "例如 幹部") { allow.removeAll { $0.id == item.id } } }
                    }
                } header: {
                    Text("例外詞(\(allow.filter { !$0.text.isEmpty }.count) 個)")
                } footer: {
                    Text("詞彙出現在例外詞裡時不遮,例如「幹」在「幹部」「能幹」裡不算髒話。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if !base.patterns.isEmpty {
                    Section {
                        ForEach(base.patterns, id: \.regex) { p in
                            Label(p.note, systemImage: "lock").foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("內建格式規則")
                    } footer: {
                        Text("依固定格式比對,無法在這裡修改。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("還原預設…") { confirmReset = true }
                    .disabled(model.running || !model.isEdited(base.id))
                if model.running {
                    Text("保護中無法修改,請先停止保護。").font(.caption).foregroundStyle(.orange)
                } else if model.isEdited(base.id) {
                    Text("已修改").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 640)
        .onAppear(perform: load)
        .onChange(of: entries) { save() }
        .onChange(of: allow) { save() }
        .confirmationDialog("要還原「\(base.name)」的預設內容嗎?", isPresented: $confirmReset) {
            Button("還原預設", role: .destructive) {
                model.resetDictionary(base.id)
                load()
            }
        } message: {
            Text("你新增、修改、刪除的詞彙與例外詞都會被清除。")
        }
    }

    private func load() {
        let d = model.dictionary(base)
        entries = d.entries.map { Item(text: $0) }
        allow = d.allow.map { Item(text: $0) }
    }

    private func save() {
        model.saveDictionary(base, entries: entries.map(\.text), allow: allow.map(\.text))
    }

    private func matches(_ text: String) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || text.isEmpty || text.localizedCaseInsensitiveContains(q)
    }

    private func addButton(_ title: String, add: @escaping () -> UUID) -> some View {
        Button {
            search = ""
            focused = add()
        } label: {
            Label(title, systemImage: "plus.circle.fill")
        }
        .buttonStyle(.borderless)
        .disabled(model.running)
    }

    private func row(_ item: Binding<Item>, placeholder: String, remove: @escaping () -> Void) -> some View {
        HStack {
            TextField("", text: item.text, prompt: Text(placeholder))
                .labelsHidden()
                .focused($focused, equals: item.wrappedValue.id)
            Button(action: remove) {
                Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("刪除")
        }
        .disabled(model.running)
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { model.enabledDictionaries.contains(base.id) },
                set: { on in if on { model.enabledDictionaries.insert(base.id) } else { model.enabledDictionaries.remove(base.id) } })
    }
}
