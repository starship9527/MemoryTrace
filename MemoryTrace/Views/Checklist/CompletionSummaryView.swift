import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import UIKit

/// 完成摘要的数据快照（用于弹窗和生成分享图片）
struct CompletionSummaryInfo: Identifiable {
    struct Entry: Identifiable {
        let id: UUID
        let name: String
        let emoji: String
        let photoFileName: String?
        let completedAt: Date?
    }

    let id = UUID()
    let checklistId: UUID
    let checklistName: String
    let checklistEmoji: String
    let checklistColorHex: String
    let completedAt: Date
    let entries: [Entry]
}

/// 可分享的图片包装（把 UIImage 以 PNG 数据导出）
struct ShareableImage: Transferable {
    let image: UIImage

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            item.image.pngData() ?? Data()
        }
    }
}

/// 完成摘要卡片：固定浅色配色，保证导出的图片在任何外观下都一致
struct CompletionSummaryCard: View {
    let info: CompletionSummaryInfo

    private let columns = [GridItem(.adaptive(minimum: 86), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text(info.checklistEmoji.isEmpty ? "✅" : info.checklistEmoji)
                    .font(.system(size: 30))
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.checklistName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.black)
                    Text("全部确认 · \(Fmt.full.string(from: info.completedAt))")
                        .font(.caption)
                        .foregroundStyle(.black.opacity(0.55))
                }
                Spacer(minLength: 0)
                Image(systemName: "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundStyle(Color(red: 0.16, green: 0.65, blue: 0.30))
            }

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(info.entries) { entry in
                    VStack(spacing: 6) {
                        Group {
                            if let fileName = entry.photoFileName,
                               let photo = PhotoStore.thumbnail(named: fileName, maxPixel: 300) {
                                Image(uiImage: photo)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                ZStack {
                                    Color(red: 0.91, green: 0.93, blue: 0.96)
                                    Text(entry.emoji.isEmpty ? "📷" : entry.emoji)
                                        .font(.title)
                                }
                            }
                        }
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                        Text(entry.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.black.opacity(0.8))
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
    }
}

/// 「全部确认」后弹出的完成摘要：卡片 + 分享给家人
struct CompletionSummaryView: View {
    let info: CompletionSummaryInfo

    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.accentColorKey) private var accentHex = ThemePalette.defaultAccentHex
    @State private var shareImage: UIImage?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    CompletionSummaryCard(info: info)
                        .padding(.horizontal, 4)

                    if let shareImage {
                        ShareLink(
                            item: ShareableImage(image: shareImage),
                            preview: SharePreview(
                                "\(info.checklistName)完成摘要",
                                image: Image(uiImage: shareImage)
                            )
                        ) {
                            Label("分享给家人", systemImage: "square.and.arrow.up")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        // 摘要卡片属于内容层：分享按钮用普通实心强调样式，不用玻璃
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(Color(hex: accentHex))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("完成摘要")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                if shareImage == nil {
                    shareImage = renderShareImage()
                }
            }
        }
    }

    /// 把摘要卡片渲染成 3 倍分辨率图片（固定 360pt 宽，外加 20pt 白边）
    private func renderShareImage() -> UIImage? {
        let content = CompletionSummaryCard(info: info)
            .frame(width: 360)
            .padding(20)
            .background(Color.white)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        return renderer.uiImage
    }
}
