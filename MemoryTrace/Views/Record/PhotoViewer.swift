import SwiftUI
import SwiftData
import UIKit

/// 全屏看照片用到的轻量快照（只传值，不直接持有 SwiftData 模型，删除后不会访问已删对象）
struct PhotoViewerItem: Identifiable {
    let id: UUID
    let title: String
    let date: Date
    let fileName: String

    init(from record: Confirmation) {
        self.id = record.id
        self.title = record.title
        self.date = record.capturedAt
        self.fileName = record.photoFileName
    }
}

/// 全屏照片查看：双指缩放 / 拖动 / 双击放大，右上角删除，左上角关闭（clear 玻璃按钮）
struct PhotoViewer: View {
    let item: PhotoViewerItem

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var showDeleteDialog = false

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(baseScale * value.magnification, 1), 5)
            }
            .onEnded { _ in
                baseScale = scale
                if scale <= 1.01 {
                    withAnimation(.snappy) {
                        scale = 1
                        baseScale = 1
                        offset = .zero
                        baseOffset = .zero
                    }
                }
            }
    }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { value in
                guard scale > 1 else { return }
                offset = CGSize(
                    width: baseOffset.width + value.translation.width,
                    height: baseOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                baseOffset = offset
            }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(magnify.simultaneously(with: drag))
                    .onTapGesture(count: 2) {
                        withAnimation(.snappy) {
                            if scale > 1 {
                                scale = 1
                                baseScale = 1
                                offset = .zero
                                baseOffset = .zero
                            } else {
                                scale = 2
                                baseScale = 2
                            }
                        }
                    }
            } else {
                ProgressView()
                    .tint(.white)
            }

            VStack {
                HStack {
                    GlassCircleIconButton(systemName: "xmark", label: "关闭") {
                        dismiss()
                    }
                    Spacer()
                    GlassCircleIconButton(systemName: "trash", label: "删除这条记录") {
                        showDeleteDialog = true
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)

                Spacer()

                VStack(spacing: 6) {
                    Text(item.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(Fmt.full.string(from: item.date))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.bottom, 26)
                .shadow(color: .black.opacity(0.6), radius: 8, y: 1)
            }
        }
        .task(id: item.fileName) {
            image = PhotoStore.image(named: item.fileName)
        }
        .confirmationDialog("删除这条确认记录？", isPresented: $showDeleteDialog, titleVisibility: .visible) {
            Button("删除", role: .destructive) { deleteRecord() }
            Button("取消", role: .cancel) { }
        } message: {
            Text("照片和记录会一起删除，无法恢复。")
        }
    }

    private func deleteRecord() {
        let targetId = item.id
        let fileName = item.fileName

        if let all = try? modelContext.fetch(FetchDescriptor<Confirmation>()),
           let record = all.first(where: { $0.id == targetId }) {
            modelContext.delete(record)
            try? modelContext.save()
        }
        PhotoStore.delete(fileName)
        Haptics.impact(.medium)
        dismiss()
    }
}
