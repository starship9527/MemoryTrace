import SwiftUI
import SwiftData
import UIKit

/// 清单页发起拍照确认的请求：
/// itemId 为 nil → 连续拍完整套清单的未确认事项；有值 → 只拍这一项
struct ChecklistCaptureRequest: Identifiable {
    let id = UUID()
    let checklistId: UUID
    let itemId: UUID?
}

/// 清单连续确认：按事项顺序一口气把所有未确认事项拍完。
/// 顶部列出全部事项名（当前高亮、已完成打勾），取景框中央低透明度大字显示当前事项名；
/// 每拍一张自动切到下一项，全部拍完显示绿色「全部完成」后回到清单页。
struct ChecklistCaptureFlow: View {
    let checklistId: UUID
    let startItemId: UUID?

    init(checklistId: UUID, startItemId: UUID? = nil) {
        self.checklistId = checklistId
        self.startItemId = startItemId
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Checklist.sortOrder) private var checklists: [Checklist]
    @Query(sort: \ChecklistItem.sortOrder) private var allItems: [ChecklistItem]
    @Query(sort: \Confirmation.capturedAt, order: .reverse) private var allConfirmations: [Confirmation]

    @StateObject private var camera = CameraController()
    @State private var queue: [ChecklistItem] = []
    @State private var currentIndex = 0
    @State private var didPrepare = false
    @State private var finished = false
    @AppStorage(AppSettings.checklistAccentKey) private var checklistHex = ThemePalette.defaultChecklistHex

    private var checklist: Checklist? {
        checklists.first { $0.id == checklistId }
    }

    private var accent: Color { Color(hex: checklistHex) }

    private var orderedItems: [ChecklistItem] {
        allItems
            .filter { $0.checklistId == checklistId }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    private var currentItem: ChecklistItem? {
        guard currentIndex >= 0, currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch camera.authState {
            case .authorized:
                CameraPreview(session: camera.session)
                    .ignoresSafeArea()
                if finished {
                    finishedOverlay
                } else {
                    overlay
                }
            case .denied:
                CameraDeniedView()
            case .unknown:
                ProgressView()
                    .tint(.white)
            }
        }
        .task {
            camera.watermarkEnabled = UserDefaults.standard.bool(forKey: AppSettings.watermarkKey)
            prepareQueue()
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

    private func prepareQueue() {
        guard !didPrepare else { return }
        didPrepare = true
        let items = orderedItems
        if let startItemId, let target = items.first(where: { $0.id == startItemId }) {
            queue = [target]
        } else {
            let records = (try? modelContext.fetch(FetchDescriptor<Confirmation>())) ?? []
            queue = items.filter { Queries.todayConfirmation(for: $0, in: records) == nil }
        }
        if queue.isEmpty {
            dismiss()
        }
    }

    // MARK: - 取景画面上的控件

    private var overlay: some View {
        VStack(spacing: 12) {
            topBar
            itemStrip
            Spacer(minLength: 0)
            bottomBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            currentItemHint
        }
    }

    private var topBar: some View {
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
    }

    /// 屏幕上方列出当前清单的全部事项名：已完成打勾、当前高亮、待拍半透明
    private var itemStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(orderedItems) { item in
                        stripChip(item)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 2)
            }
            .onChange(of: currentIndex) { _, newValue in
                guard newValue >= 0, newValue < queue.count else { return }
                withAnimation(.snappy) {
                    proxy.scrollTo(queue[newValue].id, anchor: .center)
                }
            }
            .onAppear {
                if let first = currentItem {
                    DispatchQueue.main.async {
                        proxy.scrollTo(first.id, anchor: .center)
                    }
                }
            }
        }
    }

    private func stripChip(_ item: ChecklistItem) -> some View {
        let isDone = Queries.todayConfirmation(for: item, in: allConfirmations) != nil
        let isCurrent = currentItem?.id == item.id
        return HStack(spacing: 4) {
            if isDone {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(isCurrent ? Color.contrastingText(on: checklistHex) : Color.green)
            }
            Text(item.name)
                .font(.footnote.weight(isCurrent ? .bold : .medium))
                .lineLimit(1)
        }
        .foregroundStyle(
            isCurrent
                ? Color.contrastingText(on: checklistHex)
                : Color.white.opacity(isDone ? 0.72 : 0.92)
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            isCurrent ? accent : Color.black.opacity(0.36),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .stroke(isDone && !isCurrent ? Color.green.opacity(0.7) : Color.clear, lineWidth: 1)
        )
        .accessibilityLabel("\(item.name)\(isDone ? "，已确认" : (isCurrent ? "，当前事项" : "，待确认"))")
    }

    /// 取景框中央：低透明度大字显示当前事项名
    @ViewBuilder
    private var currentItemHint: some View {
        if let item = currentItem {
            VStack(spacing: 10) {
                Text(item.name)
                    .font(.system(size: 58, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(0.34))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                Text("正在确认 \(currentIndex + 1) / \(queue.count)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .padding(.horizontal, 24)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            Button {
                Haptics.impact(.medium)
                captureCurrent()
            } label: {
                ZStack {
                    Circle()
                        .stroke(accent, lineWidth: 5)
                        .frame(width: 82, height: 82)
                    Circle()
                        .fill(.white)
                        .frame(width: 62, height: 62)
                }
                .frame(width: 90, height: 90)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.clear.tint(.black.opacity(0.12)).interactive(), in: Circle())
            .disabled(camera.isCapturing || !camera.isSessionRunning)
            .opacity(camera.isCapturing ? 0.6 : 1)
            .accessibilityLabel("拍照确认：\(currentItem?.name ?? "")")

            if let checklist {
                Text("\(checklist.emoji) \(checklist.name) · 拍完自动下一项")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(.bottom, 24)
    }

    /// 全部拍完的完成状态：绿色「全部完成」
    private var finishedOverlay: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(Color.green)
                Text("全部完成")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.green)
                if let checklist {
                    Text(checklist.name)
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(28)
        }
        .transition(.opacity)
    }

    // MARK: - 拍照与保存

    private func captureCurrent() {
        guard let item = currentItem, let checklist else { return }
        let captureDate = Date()
        camera.capture { image in
            guard let image else {
                Haptics.warning()
                return
            }
            guard let fileName = try? PhotoStore.save(image) else {
                Haptics.warning()
                return
            }
            saveConfirmation(fileName: fileName, for: item, checklist: checklist, date: captureDate)
            advance()
        }
    }

    /// 清单事项确认：当天已有记录则覆盖（保留最近一次），否则新增
    private func saveConfirmation(fileName: String, for item: ChecklistItem, checklist: Checklist, date: Date) {
        let records = (try? modelContext.fetch(FetchDescriptor<Confirmation>())) ?? []
        if let existing = Queries.todayConfirmation(for: item, in: records, on: date) {
            let oldFileName = existing.photoFileName
            existing.title = item.name
            existing.photoFileName = fileName
            existing.capturedAt = date
            existing.sourceRaw = ConfirmationSource.checklist.rawValue
            existing.checklistId = checklist.id
            existing.checklistItemId = item.id
            if oldFileName != fileName {
                PhotoStore.delete(oldFileName)
            }
        } else {
            let record = Confirmation(
                title: item.name,
                photoFileName: fileName,
                capturedAt: date,
                source: .checklist,
                checklistId: checklist.id,
                checklistItemId: item.id
            )
            modelContext.insert(record)
        }
        try? modelContext.save()
    }

    private func advance() {
        if currentIndex + 1 < queue.count {
            Haptics.impact(.light)
            withAnimation(.snappy) {
                currentIndex += 1
            }
        } else {
            Haptics.success()
            withAnimation(.snappy) {
                finished = true
            }
            Task {
                try? await Task.sleep(nanoseconds: 900_000_000)
                dismiss()
            }
        }
    }
}
