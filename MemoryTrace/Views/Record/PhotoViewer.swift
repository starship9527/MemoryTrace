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

    /// 同步预载照片：保证 present 第一帧就是照片本身，缩放转场不会先放大出一块黑屏
    init(item: PhotoViewerItem) {
        self.item = item
        _image = State(initialValue: PhotoStore.image(named: item.fileName))
    }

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
                // 照片文件不存在时的明确失败态：不再无限转圈，也不自动删除记录
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("照片文件缺失")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("这条记录的文字信息仍然保留，但对应的照片文件没有找到。\n可能是在卸载重装后旧数据残留，或照片文件被系统清理了。\nApp 不会自动删除记录；你可以在右上角删除这一条，或到「设置 → 更多 → 数据管理」批量清理缺图记录。")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.78))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                .padding(.bottom, 50)
                .accessibilityElement(children: .combine)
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
                        .foregroundStyle(.white.opacity(0.86))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .glassEffect(.clear.tint(.black.opacity(0.24)), in: Capsule())
                .padding(.bottom, 26)
            }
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
        let context = modelContext

        Haptics.impact(.medium)
        // 先关闭大图让缩放转场收回到缩略图，转场结束后再删数据；
        // 否则来源被立刻移除，返回动画会失去目标（可能闪烁或卡住）
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 380_000_000)
            if let all = try? context.fetch(FetchDescriptor<Confirmation>()),
               let record = all.first(where: { $0.id == targetId }) {
                ConfirmationActions.delete(record, context: context)
            }
        }
    }
}
