import SwiftUI
import UIKit

/// 记录页拍照流程：相机取景 → 确认页（选事项 / 手动输入 / 保存）
struct RecordCaptureFlow: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CameraController()
    @State private var capturedImage: UIImage?
    @State private var capturedDate: Date?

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

    /// 顶层控件：关闭 / 闪光灯 / 切换镜头 + 快门，全部放在同一个 GlassEffectContainer 里
    private var controls: some View {
        GlassEffectContainer(spacing: 20) {
            VStack(spacing: 0) {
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
                .padding(.horizontal, 20)
                .padding(.top, 8)

                Spacer(minLength: 0)

                shutterButton
                    .padding(.bottom, 28)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shutterButton: some View {
        Button {
            Haptics.impact(.medium)
            camera.capture { image in
                guard let image else {
                    Haptics.warning()
                    return
                }
                Haptics.impact(.light)
                withAnimation(.snappy) {
                    capturedImage = image
                    capturedDate = Date()
                }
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
        .accessibilityLabel("拍照")
    }
}
