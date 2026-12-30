import SwiftUI
import SwiftData

/// 检查清单管理：清单列表（新增 / 删除 / 进入编辑）
struct ChecklistManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Checklist.sortOrder) private var checklists: [Checklist]
    @Query private var allItems: [ChecklistItem]
    @AppStorage(AppSettings.checklistAccentKey) private var checklistHex = ThemePalette.defaultChecklistHex

    @State private var showAddSheet = false
    @State private var pendingDelete: Checklist?
    @State private var showDeleteConfirm = false

    private var checklistAccent: Color { Color(hex: checklistHex) }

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
                        Text(displayEmoji(checklist.emoji, name: checklist.name, fallback: "📋"))
                            .font(.title3)
                            .frame(width: 36, height: 36)
                            .background(checklistAccent.opacity(0.16), in: Circle())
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
        .navigationTitle("检查清单管理")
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

    private func displayEmoji(_ emoji: String, name: String, fallback: String) -> String {
        emoji.isEmpty ? EmojiMatcher.match(name, fallback: fallback) : emoji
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

/// 新增 / 编辑清单本身（名称 + 图标）。新建清单不预置任何事项，也不选颜色（统一用主题里的清单强调色）
struct ChecklistEditorView: View {
    let checklist: Checklist?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allChecklists: [Checklist]

    @State private var name: String = ""
    @State private var emoji: String = ""

    private var isEditing: Bool { checklist != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("例如：出门清单、睡前清单", text: $name)
                }

                Section {
                    EmojiPickerField(name: $name, emoji: $emoji, fallback: "📋")
                } header: {
                    Text("图标")
                } footer: {
                    Text("输入名称会自动匹配最接近的图标；也可以点右侧图标自己选。新建的清单是空的，保存后到清单里添加事项。")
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
                }
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let trimmedEmoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalEmoji = trimmedEmoji.isEmpty ? EmojiMatcher.match(trimmedName, fallback: "📋") : trimmedEmoji

        if let checklist {
            checklist.name = trimmedName
            checklist.emoji = finalEmoji
        } else {
            let nextOrder = (allChecklists.map { $0.sortOrder }.max() ?? -1) + 1
            let newChecklist = Checklist(
                name: trimmedName,
                emoji: finalEmoji,
                colorHex: ThemePalette.defaultChecklistHex,
                sortOrder: nextOrder
            )
            modelContext.insert(newChecklist)
        }
        try? modelContext.save()
        Haptics.success()
        dismiss()
    }
}
