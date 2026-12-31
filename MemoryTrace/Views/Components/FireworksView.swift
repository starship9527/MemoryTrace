import SwiftUI
import UIKit

/// 清单「全部完成」的一轮烟花：直接叠在原有界面之上，不加任何背景遮罩。
/// 屏幕偏上（约 1/4～2/3 高度）依次升起几发烟花炸开；「全部完成」四个字本身由金色烟花粒子拼成，
/// 闪烁片刻后和其他烟花一样熄灭、下坠。整轮约 1.9 秒结束。
struct FireworksView: View {
    let accent: Color
    let onFinished: () -> Void

    static let duration: Double = 1.9

    @State private var model: FireworksModel?
    @State private var startDate = Date()
    @State private var didStart = false
    @State private var didFinish = false

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                guard let model else { return }
                let elapsed = timeline.date.timeIntervalSince(startDate)
                model.draw(elapsed: elapsed, size: size, accent: accent, into: context)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .onAppear {
            // 每个烟花实例只播放一次：防止页面重新出现或视图刷新时重复触发
            guard !didStart else { return }
            didStart = true
            if model == nil {
                model = FireworksModel()
            }
            startDate = Date()
            Task {
                try? await Task.sleep(nanoseconds: UInt64(FireworksView.duration * 1_000_000_000))
                guard !Task.isCancelled else { return }
                if !didFinish {
                    didFinish = true
                    onFinished()
                }
            }
        }
    }
}

/// 烟花粒子模型：升空拖尾 + 球状爆炸 + 「全部完成」文字粒子
struct FireworksModel {
    struct TextSpark {
        let base: CGPoint      // 相对文字中心，范围 -0.5...0.5
        let phase: Double
        let appear: Double
        let fallAt: Double
        let driftX: Double
        let size: CGFloat
        let shade: Int
        let jitterX: Double
        let jitterY: Double
    }

    struct BurstSpark {
        let angle: Double
        let speed: Double
        let size: CGFloat
        let shade: Int
        let twinkle: Double
    }

    struct Burst {
        let center: CGPoint    // 归一化 0...1
        let launch: Double
        let explode: Double
        let sparks: [BurstSpark]
    }

    private(set) var textSparks: [TextSpark] = []
    private(set) var bursts: [Burst] = []
    private var textAspect: Double = 0.3

    init() {
        buildTextSparks()
        buildBursts()
    }

    // MARK: - 构造

    private mutating func buildTextSparks() {
        let sampled = FireworksModel.sampleTextPoints("全部完成", fontSize: 64)
        textAspect = sampled.aspect
        var rng = LCG(state: 20261230)
        textSparks = sampled.points.map { point in
            TextSpark(
                base: CGPoint(x: point.x, y: point.y),
                phase: rng.range(0, 6.28),
                appear: rng.range(0.14, 0.28),
                fallAt: rng.range(0.92, 1.06),
                driftX: rng.range(-24, 24),
                size: CGFloat(rng.range(1.9, 3.0)),
                shade: FireworksModel.pickShade(&rng),
                jitterX: rng.range(-1, 1),
                jitterY: rng.range(-1, 1)
            )
        }
    }

    private mutating func buildBursts() {
        var rng = LCG(state: 9527)
        let specs: [(cx: Double, cy: Double, launch: Double, explode: Double, count: Int)] = [
            (0.22, 0.29, 0.00, 0.20, 56),
            (0.79, 0.25, 0.06, 0.26, 60),
            (0.50, 0.19, 0.16, 0.36, 52),
            (0.15, 0.46, 0.24, 0.44, 42),
            (0.85, 0.47, 0.30, 0.50, 42)
        ]
        bursts = specs.map { spec in
            let sparks = (0..<spec.count).map { index -> BurstSpark in
                let angle = (Double(index) / Double(spec.count)) * 2 * Double.pi + rng.range(-0.08, 0.08)
                let speed = rng.range(95, 235) * (index % 2 == 0 ? 1.0 : 0.72)
                return BurstSpark(
                    angle: angle,
                    speed: speed,
                    size: CGFloat(rng.range(1.6, 2.8)),
                    shade: FireworksModel.pickShade(&rng),
                    twinkle: rng.range(0, 6.28)
                )
            }
            return Burst(
                center: CGPoint(x: spec.cx, y: spec.cy),
                launch: spec.launch,
                explode: spec.explode,
                sparks: sparks
            )
        }
    }

    private static func pickShade(_ rng: inout LCG) -> Int {
        let roll = rng.next()
        if roll < 0.58 { return 0 }       // 金色
        if roll < 0.88 { return 1 }       // 暖白
        return 2                          // 主题强调色
    }

    private func color(for shade: Int, accent: Color) -> Color {
        switch shade {
        case 0: return Color(red: 1.0, green: 0.82, blue: 0.42)
        case 1: return Color(red: 1.0, green: 0.95, blue: 0.82)
        default: return accent
        }
    }

    // MARK: - 文字采样

    private static func sampleTextPoints(_ text: String, fontSize: CGFloat) -> (points: [(x: Double, y: Double)], aspect: Double) {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let textSize = string.size()
        let renderSize = CGSize(width: ceil(textSize.width) + 8, height: ceil(textSize.height) + 8)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: renderSize, format: format)
        let image = renderer.image { _ in
            string.draw(at: CGPoint(x: 4, y: 4))
        }

        guard let cgImage = image.cgImage else { return ([], 0.3) }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return ([], 0.3) }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ok: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return ([], 0.3) }

        var points: [(x: Double, y: Double)] = []
        let step = 3
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                let alpha = pixels[(y * width + x) * 4 + 3]
                if alpha > 150 {
                    let nx = Double(x) / Double(width) - 0.5
                    let ny = Double(y) / Double(height) - 0.5
                    points.append((nx, ny))
                }
                x += step
            }
            y += step
        }
        return (points, Double(height) / Double(width))
    }

    // MARK: - 绘制

    func draw(elapsed t: Double, size: CGSize, accent: Color, into context: GraphicsContext) {
        guard t >= 0, size.width > 0, size.height > 0 else { return }
        let screenW = Double(size.width)
        let screenH = Double(size.height)

        // 1) 普通烟花：升空拖尾 → 爆炸成球
        for burst in bursts {
            let cx = Double(burst.center.x) * screenW
            let cy = Double(burst.center.y) * screenH

            if t < burst.explode {
                guard t >= burst.launch else { continue }
                let span = max(0.01, burst.explode - burst.launch)
                let progress = min(1, (t - burst.launch) / span)
                let eased = 1 - pow(1 - progress, 2.2)
                let startX = cx + 16 * sin(progress * 3.0)
                let startY = screenH + 14
                let x = startX + (cx - startX) * eased
                let y = startY + (cy - startY) * eased

                var trail = Path()
                trail.move(to: CGPoint(x: x + 3 * sin(progress * 9), y: y + 18))
                trail.addLine(to: CGPoint(x: x, y: y))
                context.stroke(
                    trail,
                    with: .color(Color(red: 1.0, green: 0.86, blue: 0.55).opacity(0.8)),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )
                let head = CGRect(x: x - 2.4, y: y - 2.4, width: 4.8, height: 4.8)
                context.fill(Path(ellipseIn: head), with: .color(Color(red: 1.0, green: 0.95, blue: 0.8)))
                continue
            }

            let dt = t - burst.explode
            guard dt < 1.45 else { continue }
            for spark in burst.sparks {
                let drag = (1 - exp(-dt * 2.4)) / 2.4
                let travel = spark.speed * drag
                let px = cx + cos(spark.angle) * travel
                let py = cy + sin(spark.angle) * travel + 0.5 * 150 * dt * dt
                let fade = max(0, 1 - dt / 1.38)
                let twinkle = 0.78 + 0.22 * sin(dt * 26 + spark.twinkle)
                let opacity = min(1, fade * 1.15) * twinkle
                guard opacity > 0.02 else { continue }

                let trailDt = max(0, dt - 0.045)
                let trailDrag = (1 - exp(-trailDt * 2.4)) / 2.4
                let trailTravel = spark.speed * trailDrag
                let tx = cx + cos(spark.angle) * trailTravel
                let ty = cy + sin(spark.angle) * trailTravel + 0.5 * 150 * trailDt * trailDt

                let particleColor = color(for: spark.shade, accent: accent)
                var trail = Path()
                trail.move(to: CGPoint(x: tx, y: ty))
                trail.addLine(to: CGPoint(x: px, y: py))
                context.stroke(
                    trail,
                    with: .color(particleColor.opacity(opacity * 0.6)),
                    style: StrokeStyle(lineWidth: spark.size * 0.9, lineCap: .round)
                )

                let s = Double(spark.size)
                let rect = CGRect(x: px - s, y: py - s, width: s * 2, height: s * 2)
                context.fill(Path(ellipseIn: rect), with: .color(particleColor.opacity(opacity)))
            }
        }

        // 2) 「全部完成」四个字：金色粒子拼成，闪烁后熄灭下坠
        let textCenterX = screenW / 2
        let textCenterY = screenH * 0.34
        let textWidth = min(screenW * 0.84, 360)
        let textHeight = textWidth * textAspect

        for spark in textSparks {
            guard t >= spark.appear else { continue }
            let pop = min(1, (t - spark.appear) / 0.22)
            let popEase = 1 - pow(1 - pop, 3)
            let scatter = (1 - popEase) * 26
            var x = textCenterX + Double(spark.base.x) * textWidth + spark.jitterX * scatter
            var y = textCenterY + Double(spark.base.y) * textHeight + spark.jitterY * scatter
            var opacity = popEase

            if t > spark.fallAt {
                let fallDt = t - spark.fallAt
                x += spark.driftX * fallDt
                y += 40 * fallDt + 150 * fallDt * fallDt
                opacity *= max(0, 1 - fallDt / 0.72)
            }
            guard opacity > 0.02 else { continue }
            let twinkle = 0.72 + 0.28 * sin(t * 34 + spark.phase)
            let finalOpacity = opacity * twinkle
            let s = Double(spark.size)
            let rect = CGRect(x: x - s, y: y - s, width: s * 2, height: s * 2)
            context.fill(
                Path(ellipseIn: rect),
                with: .color(color(for: spark.shade, accent: accent).opacity(finalOpacity))
            )
        }
    }

    // MARK: - 确定性随机数（每次烟花形态一致，但不影响观感）

    struct LCG {
        var state: UInt64

        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0xFFFF_FFFF) / Double(0xFFFF_FFFF)
        }

        mutating func range(_ lower: Double, _ upper: Double) -> Double {
            lower + (upper - lower) * next()
        }
    }
}
