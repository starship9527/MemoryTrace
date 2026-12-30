import SwiftUI
import SwiftData

/// 清单管理：清单列表（新增 / 删除 / 进入编辑）
struct ChecklistManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Checklist.sortOrder) private var checklists: [Checklist]
    @Query private var allItems: [ChecklistItem]

    @State private var showAddSheet = false
    @State private var pendingDelete: Checklist?
    @State private var showDeleteConfirm = false

    var body: some View {
        List {
            if checklists.isEmpty {
                Text("还没有清单，点右上角 ＋ 创建一套，比如「出门清单」。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            ForEach(checklists) { checklist in
                NavigationLink {
                    ChecklistEditView(checklist: checklist)
                } label: {
                    HStack(spacing: 12) {
                        Text(checklist.emoji.isEmpty ? "📋" : checklist.emoji)
                            .font(.title3)
                            .frame(width: 36, height: 36)
                            .background(Color(hex: checklist.colorHex).opacity(0.16), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(checklist.name)
                                .foregroundStyle(.primary)
                            Text("\(itemCount(for: checklist)) 个事项")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        pendingDelete = checklist
                        showDeleteConfirm = true
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle("清单管理")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新增清单")
            }
        }
        .sheet(isPresented: $showAddSheet) {
            ChecklistEditorView(checklist: nil)
        }
        .confirmationDialog(
            "删除这个清单？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) { deletePending() }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("清单内的事项会一起删除；已经拍过的确认记录会保留在动态页。")
        }
    }

    private func itemCount(for checklist: Checklist) -> Int {
        allItems.filter { $0.checklistId == checklist.id }.count
    }

    private func deletePending() {
        guard let checklist = pendingDelete else { return }
        for item in allItems where item.checklistId == checklist.id {
            modelContext.delete(item)
        }
        modelContext.delete(checklist)
        try? modelContext.save()
        pendingDelete = nil
        Haptics.impact(.medium)
    }
}

/// 新增 / 编辑清单本身（名称、emoji、颜色）。新增时自动带三个常见事项，方便直接使用
struct ChecklistEditorView: View {
    let checklist: Checklist?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allChecklists: [Checklist]

    @State private var name: String = ""
    @State private var emoji: String = ""
    @State private var colorHex: String = ChecklistPalette.colors[0].hex

    private var isEditing: Bool { checklist != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("例如：出门清单、睡前清单", text: $name)
                }

                Section("图标（可选）") {
                    TextField("一个 emoji，例如 🚪", text: $emoji)
                        .onChange(of: emoji) { _, newValue in
                            if newValue.count > 2 {
                                emoji = String(newValue.prefix(2))
                            }
                        }
                }

                Section("颜色") {
                    HStack(spacing: 16) {
                        ForEach(ChecklistPalette.colors) { option in
                            Button {
                                colorHex = option.hex
                                Haptics.impact(.light)
                            } label: {
                                Circle()
                                    .fill(Color(hex: option.hex))
                                    .frame(width: 32, height: 32)
                                    .overlay {
                                        if colorHex == option.hex {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.name)
                            .accessibilityAddTraits(colorHex == option.hex ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(isEditing ? "编辑清单" : "新增清单")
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
                if let checklist {
                    name = checklist.name
                    emoji = checklist.emoji
                    colorHex = checklist.colorHex
                }
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let trimmedEmoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)

        if let checklist {
            checklist.name = trimmedName
            checklist.emoji = trimmedEmoji
            checklist.colorHex = colorHex
        } else {
            let nextOrder = (allChecklists.map { $0.sortOrder }.max() ?? -1) + 1
            let newChecklist = Checklist(name: trimmedName, emoji: trimmedEmoji, colorHex: colorHex, sortOrder: nextOrder)
            modelContext.insert(newChecklist)
            let defaultItems = ["门锁", "窗户", "电源"]
            for (index, itemName) in defaultItems.enumerated() {
                modelContext.insert(ChecklistItem(checklistId: newChecklist.id, name: itemName, emoji: "", sortOrder: index))
            }
        }
        try? modelContext.save()
        Haptics.success()
        dismiss()
    }
}
