import SwiftUI
import SwiftData
import UIKit

/// 清单事项拍照页。
/// target 有值：默认「清单事项确认」模式，拍完立即打勾并返回；
/// target 为 nil：直接以「自由记录」模式打开。
/// 顶部「切换记录」按钮可在两种模式间切换。
struct ChecklistCaptureView: View {
    let target: CaptureTarget?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @StateObject private var camera = CameraController()
    @State private var isFreeMode: Bool
    @State private var capturedImage: UIImage?
    @State private var capturedDate: Date?

    init(target: CaptureTarget?) {
        self.target = target
        _isFreeMode = State(initialValue: target == nil)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let image = capturedImage, let date = capturedDate, isFreeMode {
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
                overlay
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

    private var overlay: some View {
        GlassEffectContainer(spacing: 20) {
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                bottomBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 顶部：关闭、当前事项名、「切换记录」

    private var topBar: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                GlassCircleIconButton(systemName: "xmark", label: "关闭") {
                    dismiss()
                }

                Spacer()

                Button {
                    Haptics.impact(.light)
                    withAnimation(.snappy) {
                        isFreeMode.toggle()
                    }
                } label: {
                    Text(isFreeMode ? "切换为清单确认" : "切换记录")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .glassEffect(.clear.tint(.black.opacity(0.28)).interactive(), in: Capsule())
                .accessibilityLabel(isFreeMode ? "切换为清单事项确认" : "切换为自由记录")
            }
            .padding(.horizontal, 20)

            if !isFreeMode, let target = target {
                VStack(spacing: 4) {
                    Text(target.checklist.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.78))
                    Text(target.item.name)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("正在确认：\(target.checklist.name)的\(target.item.name)")
            } else {
                VStack(spacing: 4) {
                    Text("自由记录")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("拍完选择或输入事项名称")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.78))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .padding(.top, 8)
    }

    // MARK: - 底部：快门

    private var bottomBar: some View {
        VStack(spacing: 10) {
            Button {
                Haptics.impact(.medium)
                capturePhoto()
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
            .accessibilityLabel(isFreeMode ? "拍照记录" : "拍照确认")

            if !isFreeMode, target != nil {
                Text("拍完立即打勾并返回清单")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.78))
            }
        }
        .padding(.bottom, 24)
    }

    // MARK: - 拍照与保存

    private func capturePhoto() {
        let captureDate = Date()
        camera.capture { image in
            guard let image else {
                Haptics.warning()
                return
            }
            if isFreeMode {
                Haptics.impact(.light)
                withAnimation(.snappy) {
                    capturedImage = image
                    capturedDate = captureDate
                }
            } else {
                saveChecklistConfirmation(image: image, date: captureDate)
            }
        }
    }

    /// 清单事项确认：当天已有记录则覆盖（保留最近一次），否则新增
    private func saveChecklistConfirmation(image: UIImage, date: Date) {
        guard let target = target else { return }
        guard let fileName = try? PhotoStore.save(image) else {
            Haptics.warning()
            return
        }

        let allConfirmations = (try? modelContext.fetch(FetchDescriptor<Confirmation>())) ?? []
        if let existing = Queries.todayConfirmation(for: target.item, in: allConfirmations, on: date) {
            let oldFileName = existing.photoFileName
            existing.title = target.item.name
            existing.photoFileName = fileName
            existing.capturedAt = date
            existing.sourceRaw = ConfirmationSource.checklist.rawValue
            existing.checklistId = target.checklist.id
            existing.checklistItemId = target.item.id
            if oldFileName != fileName {
                PhotoStore.delete(oldFileName)
            }
        } else {
            let record = Confirmation(
                title: target.item.name,
                photoFileName: fileName,
                capturedAt: date,
                source: .checklist,
                checklistId: target.checklist.id,
                checklistItemId: target.item.id
            )
            modelContext.insert(record)
        }
        try? modelContext.save()
        Haptics.success()
        dismiss()
    }
}
