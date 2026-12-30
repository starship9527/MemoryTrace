import SwiftUI
import SwiftData

/// 预设事项管理：新增、编辑、删除、拖拽排序
struct PresetManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PresetItem.sortOrder) private var presets: [PresetItem]
    @State private var showAddSheet = false
    @State private var editingPreset: PresetItem?

    var body: some View {
        List {
            if presets.isEmpty {
                Text("还没有预设事项，点右上角 ＋ 添加。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            ForEach(presets) { preset in
                Button {
                    editingPreset = preset
                } label: {
                    HStack(spacing: 12) {
                        Text(preset.emoji.isEmpty ? "•" : preset.emoji)
                            .font(.title3)
                            .frame(width: 30)
                        Text(preset.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "pencil")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .onMove(perform: move)
            .onDelete(perform: delete)
        }
        .navigationTitle("预设事项")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新增预设事项")
            }
        }
        .sheet(isPresented: $showAddSheet) {
            PresetEditorView(preset: nil)
        }
        .sheet(item: $editingPreset) { preset in
            PresetEditorView(preset: preset)
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var array = presets
        array.move(fromOffsets: source, toOffset: destination)
        for (index, item) in array.enumerated() {
            item.sortOrder = index
        }
        try? modelContext.save()
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(presets[index])
        }
        try? modelContext.save()
    }
}

/// 新增 / 编辑单个预设事项
struct PresetEditorView: View {
    let preset: PresetItem?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allPresets: [PresetItem]

    @State private var name: String = ""
    @State private var emoji: String = ""

    private var isEditing: Bool { preset != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("例如：钥匙、窗户、药箱", text: $name)
                }
                Section {
                    TextField("一个 emoji，例如 🔑", text: $emoji)
                        .onChange(of: emoji) { _, newValue in
                            if newValue.count > 2 {
                                emoji = String(newValue.prefix(2))
                            }
                        }
                } header: {
                    Text("图标（可选）")
                }
                if isEditing {
                    Section {
                        Button("删除这个事项", role: .destructive) {
                            deletePreset()
                        }
                    }
                }
            }
            .navigationTitle(isEditing ? "编辑事项" : "新增事项")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let preset {
                    name = preset.name
                    emoji = preset.emoji
                }
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let trimmedEmoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)

        if let preset {
            preset.name = trimmedName
            preset.emoji = trimmedEmoji
        } else {
            let nextOrder = (allPresets.map { $0.sortOrder }.max() ?? -1) + 1
            modelContext.insert(PresetItem(name: trimmedName, emoji: trimmedEmoji, sortOrder: nextOrder))
        }
        try? modelContext.save()
        Haptics.impact(.light)
        dismiss()
    }

    private func deletePreset() {
        if let preset {
            modelContext.delete(preset)
            try? modelContext.save()
        }
        Haptics.impact(.medium)
        dismiss()
    }
}
