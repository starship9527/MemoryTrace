import UIKit

enum ImageUtils {
    /// 把日期时间水印印在照片左下角（拍摄时按设置调用）
    static func addTimestamp(to image: UIImage, date: Date) -> UIImage {
        // 拍照回调可能不在主线程，这里用独立 formatter，避免共享的静态 DateFormatter 产生数据竞争
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let text = formatter.string(from: date)
        let brand = "记忆回溯"
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)

        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))

            let fontSize = max(image.size.width * 0.032, 26)
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.55)
            shadow.shadowBlurRadius = fontSize * 0.18
            shadow.shadowOffset = CGSize(width: 0, height: 1)

            let textAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.96),
                .shadow: shadow
            ]
            let brandAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize * 0.55, weight: .medium),
                .foregroundColor: UIColor.white.withAlphaComponent(0.78),
                .shadow: shadow
            ]

            let margin = fontSize * 0.9
            let textSize = (text as NSString).size(withAttributes: textAttributes)
            let textRect = CGRect(
                x: margin,
                y: image.size.height - margin - textSize.height,
                width: textSize.width,
                height: textSize.height
            )
            (text as NSString).draw(in: textRect, withAttributes: textAttributes)

            let brandSize = (brand as NSString).size(withAttributes: brandAttributes)
            (brand as NSString).draw(
                at: CGPoint(x: margin, y: textRect.minY - brandSize.height - fontSize * 0.12),
                withAttributes: brandAttributes
            )
        }
    }
}
