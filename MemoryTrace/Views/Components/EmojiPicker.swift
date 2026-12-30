import SwiftUI

/// Form 里的图标选择行：名称变化时自动匹配最接近的 emoji；点图标打开 emoji 面板手动挑选。
/// 图标只能从面板里选，不提供文字输入。
struct EmojiPickerField: View {
    @Binding var name: String
    @Binding var emoji: String
    let fallback: String

    @State private var isManual = false
    @State private var didInit = false
    @State private var showPicker = false

    private var displayEmoji: String {
        emoji.isEmpty ? fallback : emoji
    }

    var body: some View {
        HStack {
            Text("图标")
            Spacer()
            Button {
                Haptics.impact(.light)
                showPicker = true
            } label: {
                HStack(spacing: 8) {
                    Text(displayEmoji)
                        .font(.system(size: 28))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("选择图标，当前 \(displayEmoji)")
        }
        .onAppear {
            if !didInit {
                didInit = true
                if !emoji.isEmpty {
                    isManual = emoji != EmojiMatcher.match(name, fallback: fallback)
                }
                if !isManual && !name.isEmpty {
                    emoji = EmojiMatcher.match(name, fallback: fallback)
                }
            }
        }
        .onChange(of: name) { _, newName in
            guard !isManual else { return }
            emoji = EmojiMatcher.match(newName, fallback: fallback)
        }
        .sheet(isPresented: $showPicker) {
            EmojiPickerSheet(
                selectedEmoji: displayEmoji,
                onPick: { picked in
                    emoji = picked
                    isManual = true
                    showPicker = false
                },
                onAuto: {
                    isManual = false
                    emoji = EmojiMatcher.match(name, fallback: fallback)
                    showPicker = false
                }
            )
        }
    }
}

/// emoji 选择面板：分类网格，点一下即选中；右上角「自动匹配」恢复按名称自动选。
struct EmojiPickerSheet: View {
    let selectedEmoji: String
    let onPick: (String) -> Void
    let onAuto: () -> Void

    @Environment(\.dismiss) private var dismiss

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 6)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(EmojiCatalog.sections) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(section.title)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: columns, spacing: 6) {
                                ForEach(section.emojis, id: \.self) { item in
                                    Button {
                                        Haptics.impact(.light)
                                        onPick(item)
                                    } label: {
                                        Text(item)
                                            .font(.system(size: 28))
                                            .frame(width: 46, height: 46)
                                            .background(
                                                selectedEmoji == item ? Color.accentColor.opacity(0.18) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("图标 \(item)")
                                    .accessibilityAddTraits(selectedEmoji == item ? .isSelected : [])
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .navigationTitle("选择图标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.impact(.light)
                        onAuto()
                    } label: {
                        Label("自动匹配", systemImage: "wand.and.stars")
                    }
                    .accessibilityLabel("按名称自动匹配图标")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// emoji 分类数据（每类内部不重复，保证 ForEach 的 id 唯一）
enum EmojiCatalog {
    struct Section: Identifiable {
        let id: String
        let title: String
        let emojis: [String]
    }

    static let sections: [Section] = [
        Section(id: "common", title: "常用", emojis: [
            "🔑", "🔒", "🚪", "🪟", "🔌", "🔋",
            "💡", "🔥", "💧", "🥛", "☕️", "🍚",
            "💊", "📱", "💻", "🎒", "👛", "📋",
            "✅", "⏰", "🌙", "☀️", "🏠", "🛒"
        ]),
        Section(id: "home", title: "居家", emojis: [
            "🛋️", "🛏️", "🛌", "🚿", "🚽", "🧻",
            "🪥", "🧴", "🧼", "🧺", "🧹", "🗑️",
            "🧊", "🍳", "🚰", "🪴", "🌸", "🖼️",
            "🕯️", "🔨", "🪛", "🧯", "🔔", "🪞"
        ]),
        Section(id: "travel", title: "出行", emojis: [
            "🚗", "🚕", "🚌", "🚇", "🚆", "✈️",
            "🚲", "🛴", "⛽", "🅿️", "🧳", "🛂",
            "🪪", "🗺️", "🧭", "🏖️", "🏔️", "🏨",
            "🎫", "⚓️", "🚁", "🛵", "🚦", "🛤️"
        ]),
        Section(id: "food", title: "饮食", emojis: [
            "🍎", "🍌", "🍇", "🍊", "🍓", "🥬",
            "🥕", "🥚", "🍞", "🥐", "🍜", "🍱",
            "🍲", "🥗", "🍕", "🍔", "🍰", "🎂",
            "🍵", "🥤", "🍷", "🥡", "🥣", "🧂"
        ]),
        Section(id: "health", title: "健康与运动", emojis: [
            "💪", "🏃", "🚶", "🧘", "🏊", "🚴",
            "⚽️", "🏀", "🏓", "🎾", "🏸", "⛷️",
            "🩺", "🌡️", "🩹", "😷", "👓", "🦷",
            "🫀", "🧠", "😴", "💤", "🧴", "🪥"
        ]),
        Section(id: "work", title: "物品与办公", emojis: [
            "🖥️", "⌨️", "🖱️", "📷", "🎧", "⌚️",
            "🎮", "🎵", "🎬", "📚", "📖", "✏️",
            "📝", "📄", "📁", "📅", "📧", "💼",
            "🏢", "🏫", "🖨️", "🔍", "📦", "💳"
        ]),
        Section(id: "nature", title: "自然与节日", emojis: [
            "⭐", "🌈", "☁️", "🌧️", "❄️", "⛈️",
            "🌊", "🌿", "🌳", "🍀", "🍂", "🎁",
            "🎉", "🎄", "🧧", "🎈", "🎊", "💎",
            "🔮", "🌅", "🌇", "🌬️", "🌸", "🪐"
        ]),
        Section(id: "symbol", title: "符号", emojis: [
            "❤️", "💛", "💚", "💙", "💜", "🖤",
            "🤍", "❗", "❓", "❌", "⚠️", "🔕",
            "➕", "➖", "✔️", "🔴", "🟠", "🟡",
            "🟢", "🔵", "🟣", "🎯", "🔐", "🛡️"
        ])
    ]
}
