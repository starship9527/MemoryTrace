import SwiftUI
import UIKit

/// 照片缩略图：异步读取下采样后的缩略图，圆角裁切铺满
struct PhotoThumbnail: View {
    let fileName: String
    var size: CGFloat = 56
    var cornerRadius: CGFloat = 14

    @State private var image: UIImage?
    @State private var isMissing = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
            } else if isMissing {
                // 照片文件找不到时明确提示，不自动删除记录
                Color(.tertiarySystemFill)
                VStack(spacing: 2) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: size * 0.22))
                        .foregroundStyle(.orange)
                    Text("照片缺失")
                        .font(.system(size: max(8, size * 0.15), weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .padding(2)
            } else {
                Color(.tertiarySystemFill)
                Image(systemName: "photo")
                    .font(.system(size: size * 0.32))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityLabel(isMissing ? "照片文件缺失" : "照片")
        .task(id: fileName) {
            image = nil
            isMissing = false
            let target = Int(size * 3)
            let name = fileName
            // 下采样在后台线程做，避免列表滚动时主线程同步解码卡顿
            let decoded = await Task.detached(priority: .userInitiated) {
                PhotoStore.thumbnail(named: name, maxPixel: target)
            }.value
            guard !Task.isCancelled else { return }
            if let decoded {
                image = decoded
            } else {
                isMissing = true
            }
        }
    }
}

/// 记录条目里的照片缩略图：右上角带一个小的「放大查看」图标作点击示意
struct RecordPhotoThumbnail: View {
    let fileName: String
    var size: CGFloat = 56
    var cornerRadius: CGFloat = 14

    var body: some View {
        PhotoThumbnail(fileName: fileName, size: size, cornerRadius: cornerRadius)
            .overlay(alignment: .topTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Color.black.opacity(0.45), in: Circle())
                    .padding(4)
                    .allowsHitTesting(false)
            }
    }
}

/// 空状态：图标 + 标题 + 说明
struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 24)
    }
}
