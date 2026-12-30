import SwiftUI
import SwiftData
import UIKit

/// 记录页的两种拍照模式
enum RecordCaptureMode: String, Identifiable, CaseIterable {
    case free
    case item

    var id: String { rawValue }

    var title: String {
        switch self {
        case .free: return "自由记录"
        case .item: return "事项记录"
        }
    }

    var hint: String {
        switch self {
        case .free: return "拍完直接保存"
        case .item: return "拍完选择或输入事项"
        }
    }
}

/// 记录页拍照流程：
/// - 自由记录：拍完直接存为「随手拍」并回到记录页，不弹任何窗；
/// - 事项记录：拍完进入现有确认页（选预设事项或手动命名）。
/// 画面中间的模式胶囊可轻点切换两种模式。
struct RecordCaptureFlow: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @StateObject private var camera = CameraController()
    @State private var mode: RecordCaptureMode
    @State private var capturedImage: UIImage?
    @State private var capturedDate: Date?

    init(initialMode: RecordCaptureMode = .free) {
        _mode = State(initialValue: initialMode)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = capturedImage, let date = capturedDate {
                ConfirmView(
                    image: image,
                    capturedAt: date,
                    onRetake: {
                        withAnimation(.snappy) {
                            capturedImage = nil
                            capturedDate = nil
                        }
                    },
                    onFinished: { dismiss() }
                )
            } else {
                cameraLayer
            }
        }
    }

    // MARK: - 相机层

    private var cameraLayer: some View {
        ZStack {
            switch camera.authState {
            case .authorized:
                CameraPreview(session: camera.session)
                    .ignoresSafeArea()
                controls
            case .denied:
                CameraDeniedView()
            case .unknown:
                ProgressView()
                    .tint(.white)
            }
        }
        .task {
            camera.watermarkEnabled = UserDefaults.standard.bool(forKey: AppSettings.watermarkKey)
            camera.prepareAuthorization()
            if camera.authState == .authorized {
                camera.start()
            }
        }
        .onChange(of: camera.authState) { _, newValue in
            if newValue == .authorized {
                camera.start()
            }
        }
        .onDisappear {
            camera.stop()
        }
    }

    /// 顶层控件：每个玻璃按钮各自独立成圆，不再放进同一个 GlassEffectContainer（避免融合成水滴形）
    private var controls: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            shutterButton
                .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var topBar: some View {
        ZStack {
            HStack(spacing: 12) {
                GlassCircleIconButton(systemName: "xmark", label: "关闭相机") {
                    dismiss()
                }
                Spacer()
                GlassCircleIconButton(
                    systemName: camera.isTorchOn ? "bolt.fill" : "bolt.slash.fill",
                    label: camera.isTorchOn ? "关闭闪光灯" : "打开闪光灯"
                ) {
                    Haptics.impact(.light)
                    camera.toggleTorch()
                }
                GlassCircleIconButton(systemName: "arrow.triangle.2.circlepath.camera", label: "切换前后镜头") {
                    Haptics.impact(.light)
                    camera.switchCamera()
                }
            }

            modeSwitchButton
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    /// 画面中间（闪光灯按钮左侧）显示当前模式，轻点切换
    private var modeSwitchButton: some View {
        Button {
            Haptics.impact(.light)
            withAnimation(.snappy) {
                mode = mode == .free ? .item : .free
            }
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: 5) {
                    Text(mode.title)
                        .font(.headline.weight(.semibold))
                        .contentTransition(.opacity)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .opacity(0.8)
                }
                .foregroundStyle(.white)
                Text(mode.hint)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.black.opacity(0.32), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: mode)
        .accessibilityLabel("当前模式：\(mode.title)")
        .accessibilityHint("轻点切换为\(mode == .free ? "事项记录" : "自由记录")")
        .accessibilityAddTraits(.isButton)
    }

    private var shutterButton: some View {
        Button {
            Haptics.impact(.medium)
            camera.capture { image in
                guard let image else {
                    Haptics.warning()
                    return
                }
                handleCapture(image)
            }
        } label: {
            Circle()
                .fill(.white)
                .frame(width: 64, height: 64)
                .frame(width: 88, height: 88)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.clear.tint(.black.opacity(0.12)).interactive(), in: Circle())
        .disabled(camera.isCapturing || !camera.isSessionRunning)
        .opacity(camera.isCapturing ? 0.6 : 1)
        .accessibilityLabel(mode == .free ? "拍照，直接保存" : "拍照，选择事项")
    }

    // MARK: - 拍照与保存

    private func handleCapture(_ image: UIImage) {
        let date = Date()
        if mode == .free {
            saveFreeRecord(image: image, date: date)
        } else {
            Haptics.impact(.light)
            withAnimation(.snappy) {
                capturedImage = image
                capturedDate = date
            }
        }
    }

    /// 自由记录：拍完直接保存为一条「随手拍」，不弹窗，回到记录页
    private func saveFreeRecord(image: UIImage, date: Date) {
        guard let fileName = try? PhotoStore.save(image) else {
            Haptics.warning()
            return
        }
        let record = Confirmation(
            title: "随手拍",
            photoFileName: fileName,
            capturedAt: date,
            source: .record
        )
        modelContext.insert(record)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(record)
            PhotoStore.delete(fileName)
            Haptics.warning()
            return
        }
        Haptics.success()
        dismiss()
    }
}
