import SwiftUI
import SwiftData
import UIKit

/// 确认页：上半部分是刚拍的照片，下半部分是预设事项芯片 + 手动输入 + 「保存确认」
struct ConfirmView: View {
    let image: UIImage
    let capturedAt: Date
    let onRetake: () -> Void
    let onFinished: () -> Void

    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppSettings.accentColorKey) private var accentHex = ThemePalette.defaultAccentHex
    @Query(sort: \PresetItem.sortOrder) private var presets: [PresetItem]
    @State private var selectedPresetId: UUID?
    @State private var manualName: String = ""
    @State private var saveFailed = false
    @FocusState private var nameFieldFocused: Bool

    private var accent: Color { Color(hex: accentHex) }

    private var trimmedManual: String {
        manualName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 手动输入优先；没有手动输入则取选中的预设芯片
    private var finalName: String {
        if !trimmedManual.isEmpty { return trimmedManual }
        if let id = selectedPresetId, let preset = presets.first(where: { $0.id == id }) {
            return preset.name
        }
        return ""
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    photoArea

                    Text("这是哪件事？")
                        .font(.title2.weight(.bold))
                        .padding(.horizontal, 4)

                    presetChips
                    manualInput
                }
                .padding(.horizontal, 20)
                .padding(.top, 54)
                .padding(.bottom, 120)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .overlay(alignment: .top) {
            topBar
        }
        .safeAreaInset(edge: .bottom) {
            saveBar
        }
        .alert("保存失败", isPresented: $saveFailed) {
            Button("好", role: .cancel) { }
        } message: {
            Text("照片写入失败，请再试一次。")
        }
        .onChange(of: manualName) { _, newValue in
            if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                selectedPresetId = nil
            }
        }
    }

    // MARK: - 顶部栏

    private var topBar: some View {
        HStack {
            Button {
                nameFieldFocused = false
                onRetake()
            } label: {
                Label("重拍", systemImage: "arrow.counterclockwise")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Capsule())
            .accessibilityLabel("重拍照片")

            Spacer()

            Button {
                nameFieldFocused = false
                onFinished()
            } label: {
                Text("取消")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    // MARK: - 照片

    private var photoArea: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 360)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Text(Fmt.time.string(from: capturedAt))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect(.clear.tint(.black.opacity(0.26)), in: Capsule())
                    .padding(12)
            }
    }

    // MARK: - 预设事项芯片

    private var presetChips: some View {
        Group {
            if presets.isEmpty {
                Text("还没有预设事项，直接在下面手动输入吧。也可以在「设置 → 预设事项管理」里添加。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(presets) { preset in
                            presetChip(preset)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 2)
                }
                .padding(.horizontal, -20)
            }
        }
    }

    private func presetChip(_ preset: PresetItem) -> some View {
        let isSelected = selectedPresetId == preset.id
        return Button {
            nameFieldFocused = false
            manualName = ""
            selectedPresetId = preset.id
            Haptics.impact(.light)
        } label: {
            Group {
                if isSelected {
                    presetChipLabel(preset, isSelected: true)
                        .background(accent, in: Capsule())
                } else {
                    presetChipLabel(preset, isSelected: false)
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
            }
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.clear : Color(.separator).opacity(0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func presetChipLabel(_ preset: PresetItem, isSelected: Bool) -> some View {
        HStack(spacing: 6) {
            if !preset.emoji.isEmpty {
                Text(preset.emoji)
            }
            Text(preset.name)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(isSelected ? Color.contrastingText(on: accentHex) : Color.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - 手动输入

    private var manualInput: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.and.pencil")
                .foregroundStyle(.secondary)
            TextField("或手动输入事项名称", text: $manualName)
                .focused($nameFieldFocused)
                .submitLabel(.done)
                .onSubmit { nameFieldFocused = false }
        }
        .font(.body)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 保存按钮（玻璃主按钮）

    private var saveBar: some View {
        Button {
            save()
        } label: {
            Text(finalName.isEmpty ? "请选择或输入事项" : "保存确认 · \(finalName)")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(accent)
        .disabled(finalName.isEmpty)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    // MARK: - 保存

    private func save() {
        let name = finalName
        guard !name.isEmpty else { return }

        let fileName: String
        do {
            fileName = try PhotoStore.save(image)
        } catch {
            saveFailed = true
            return
        }

        let record = Confirmation(
            title: name,
            photoFileName: fileName,
            capturedAt: capturedAt,
            source: .record
        )
        modelContext.insert(record)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(record)
            PhotoStore.delete(fileName)
            saveFailed = true
            return
        }
        Haptics.success()
        onFinished()
    }
}
