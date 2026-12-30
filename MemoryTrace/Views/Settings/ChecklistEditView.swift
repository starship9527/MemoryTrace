import SwiftUI
import SwiftData

private enum ChecklistEditSheet: Identifiable {
    case addItem
    case editItem(ChecklistItem)
    case editChecklist

    var id: String {
        switch self {
        case .addItem: return "add-item"
        case .editItem(let item): return "edit-\(item.id.uuidString)"
        case .editChecklist: return "edit-checklist"
        }
    }
}

/// 单个清单的编辑页：编辑清单本身 + 管理事项（新增、编辑、删除、拖拽排序）
struct ChecklistEditView: View {
    let checklist: Checklist

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ChecklistItem.sortOrder) private var allItems: [ChecklistItem]
    @AppStorage(AppSettings.checklistAccentKey) private var checklistHex = ThemePalette.defaultChecklistHex
    @State private var activeSheet: ChecklistEditSheet?

    private var checklistAccent: Color { Color(hex: checklistHex) }

    private var items: [ChecklistItem] {
        allItems
            .filter { $0.checklistId == checklist.id }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    var body: some View {
        List {
            Section {
                Button {
                    activeSheet = .editChecklist
                } label: {
                    HStack(spacing: 12) {
                        Text(displayEmoji(checklist.emoji, name: checklist.name, fallback: "📋"))
                            .font(.title2)
                            .frame(width: 40, height: 40)
                            .background(checklistAccent.opacity(0.16), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(checklist.name)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text("轻点编辑名称与图标")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "pencil")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }

            Section {
                if items.isEmpty {
                    Text("还没有事项，点右上角 ＋ 添加。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                ForEach(items) { item in
                    Button {
                        activeSheet = .editItem(item)
                    } label: {
                        HStack(spacing: 12) {
                            Text(displayEmoji(item.emoji, name: item.name, fallback: "📌"))
                                .font(.title3)
                                .frame(width: 28)
                            Text(item.name)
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
                .onDelete(perform: deleteItems)
            } header: {
                Text("事项（\(items.count)）")
            } footer: {
                Text("点左上角「编辑」后可拖动排序，调整清单页里事项的先后顺序。")
            }
        }
        .navigationTitle(checklist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    activeSheet = .addItem
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新增事项")
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .addItem:
                ChecklistItemEditorView(checklist: checklist, item: nil)
            case .editItem(let item):
                ChecklistItemEditorView(checklist: checklist, item: item)
            case .editChecklist:
                ChecklistEditorView(checklist: checklist)
            }
        }
    }

    private func displayEmoji(_ emoji: String, name: String, fallback: String) -> String {
        emoji.isEmpty ? EmojiMatcher.match(name, fallback: fallback) : emoji
    }

    private func move(from source: IndexSet, to destination: Int) {
        var array = items
        array.move(fromOffsets: source, toOffset: destination)
        for (index, item) in array.enumerated() {
            item.sortOrder = index
        }
        try? modelContext.save()
    }

    private func deleteItems(at offsets: IndexSet) {
        let current = items
        for index in offsets {
            modelContext.delete(current[index])
        }
        try? modelContext.save()
    }
}

/// 新增 / 编辑清单里的单个事项（名称 + 自动匹配 / 面板挑选 emoji，不提供图标文字输入）
struct ChecklistItemEditorView: View {
    let checklist: Checklist
    let item: ChecklistItem?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allItems: [ChecklistItem]

    @State private var name: String = ""
    @State private var emoji: String = ""

    private var isEditing: Bool { item != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("事项名称") {
                    TextField("例如：门锁、窗户、燃气灶", text: $name)
                }
                Section {
                    EmojiPickerField(name: $name, emoji: $emoji, fallback: "📌")
                } header: {
                    Text("图标")
                } footer: {
                    Text("输入名称会自动匹配最接近的图标，也可以点右侧图标自己选。未完成时在清单里显示这个图标，完成后显示确认照片。")
                }
                if isEditing {
                    Section {
                        Button("删除这个事项", role: .destructive) {
                            deleteItem()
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
                if let item {
                    name = item.name
                    emoji = item.emoji
                }
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let trimmedEmoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalEmoji = trimmedEmoji.isEmpty ? EmojiMatcher.match(trimmedName, fallback: "📌") : trimmedEmoji

        if let item {
            item.name = trimmedName
            item.emoji = finalEmoji
        } else {
            let siblings = allItems.filter { $0.checklistId == checklist.id }
            let nextOrder = (siblings.map { $0.sortOrder }.max() ?? -1) + 1
            modelContext.insert(
                ChecklistItem(
                    checklistId: checklist.id,
                    name: trimmedName,
                    emoji: finalEmoji,
                    sortOrder: nextOrder
                )
            )
        }
        try? modelContext.save()
        Haptics.impact(.light)
        dismiss()
    }

    private func deleteItem() {
        if let item {
            modelContext.delete(item)
            try? modelContext.save()
        }
        Haptics.impact(.medium)
        dismiss()
    }
}
