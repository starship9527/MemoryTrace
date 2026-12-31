import SwiftUI
import SwiftData
import UIKit

/// 清单页发起拍照确认的请求：
/// itemId 为 nil → 从第一项未确认事项开始连续拍；
/// 有值 → 从该项开始，拍完自动切到其他未确认事项继续拍（与右下角拍照按钮同一套逻辑）
struct ChecklistCaptureRequest: Identifiable {
    let id = UUID()
    let checklistId: UUID
    let itemId: UUID?
}

/// 清单确认拍照页：按顺序连续拍完所有未确认事项。
/// 顶部胶囊列出全部事项（当前高亮、已完成打勾），点击任意胶囊可切换当前事项，已确认的可再次拍摄重拍；
/// 取景框中央低透明度大字显示当前事项名；每拍一张自动切到下一项未确认事项，全部拍完显示绿色「全部完成」后回到清单页。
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
    /// 还没拍照确认的事项 id（按清单顺序）；每拍完一个未确认事项就从中移除
    @State private var pendingIds: [UUID] = []
    /// 当前取景拍的事项 id（可点顶部胶囊切到任意事项，含已确认的重拍）
    @State private var currentId: UUID?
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
        guard let currentId else { return nil }
        return orderedItems.first { $0.id == currentId }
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
        let records = (try? modelContext.fetch(FetchDescriptor<Confirmation>())) ?? []
        pendingIds = items
            .filter { Queries.todayConfirmation(for: $0, in: records) == nil }
            .map(\.id)
        if let startItemId, pendingIds.contains(startItemId) {
            // 从清单行点「拍照确认」进入：先拍这一项，拍完自动接着拍其他未确认项
            currentId = startItemId
        } else {
            currentId = pendingIds.first
        }
        if currentId == nil {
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
            .onChange(of: currentId) { _, newValue in
                guard let newValue else { return }
                withAnimation(.snappy) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
            .onAppear {
                if let currentId {
                    DispatchQueue.main.async {
                        proxy.scrollTo(currentId, anchor: .center)
                    }
                }
            }
        }
    }

    private func stripChip(_ item: ChecklistItem) -> some View {
        let isDone = Queries.todayConfirmation(for: item, in: allConfirmations) != nil
        let isCurrent = currentId == item.id
        return Button {
            select(item)
        } label: {
            Group {
                if isCurrent {
                    chipLabel(item, isDone: isDone, isCurrent: true)
                        .background(accent, in: Capsule())
                } else {
                    chipLabel(item, isDone: isDone, isCurrent: false)
                        .glassEffect(.clear.tint(.black.opacity(0.22)).interactive(), in: Capsule())
                }
            }
            .overlay(
                Capsule()
                    .stroke(isDone && !isCurrent ? Color.green.opacity(0.7) : Color.clear, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(camera.isCapturing)
        .accessibilityLabel("\(item.name)\(isDone ? "，已确认" : (isCurrent ? "，当前事项" : "，待确认"))")
        .accessibilityHint(isDone ? "轻点切换到该事项重新拍摄" : "轻点切换到该事项")
    }

    private func chipLabel(_ item: ChecklistItem, isDone: Bool, isCurrent: Bool) -> some View {
        HStack(spacing: 4) {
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
                : Color.white.opacity(isDone ? 0.78 : 0.94)
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    /// 点击顶部胶囊切换当前事项（已确认的也可切过去重拍）
    private func select(_ item: ChecklistItem) {
        guard !camera.isCapturing, currentId != item.id else { return }
        Haptics.impact(.light)
        withAnimation(.snappy) {
            currentId = item.id
        }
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
                Text(pendingIds.contains(item.id) ? "待确认 \(pendingIds.count) 项" : "重拍已确认事项")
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
                    .foregroundStyle(.white.opacity(0.86))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .glassEffect(.clear.tint(.black.opacity(0.22)), in: Capsule())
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
            let fileName: String
            do {
                fileName = try PhotoStore.save(image)
            } catch {
                Haptics.warning()
                return
            }
            if saveConfirmation(fileName: fileName, for: item, checklist: checklist, date: captureDate) {
                advance(from: item)
            } else {
                // 保存失败：删掉刚写入的新照片，停留在当前事项，不误切到下一项
                PhotoStore.delete(fileName)
                Haptics.warning()
            }
        }
    }

    /// 清单事项确认：当天已有记录则覆盖（保留最近一次），否则新增。
    /// 先确认数据库保存成功，再删除被覆盖的旧照片；失败时恢复原有字段并返回 false。
    @discardableResult
    private func saveConfirmation(fileName: String, for item: ChecklistItem, checklist: Checklist, date: Date) -> Bool {
        let records = (try? modelContext.fetch(FetchDescriptor<Confirmation>())) ?? []
        if let existing = Queries.todayConfirmation(for: item, in: records, on: date) {
            let oldFileName = existing.photoFileName
            let oldTitle = existing.title
            let oldCapturedAt = existing.capturedAt
            let oldSourceRaw = existing.sourceRaw
            let oldChecklistId = existing.checklistId
            let oldChecklistItemId = existing.checklistItemId
            existing.title = item.name
            existing.photoFileName = fileName
            existing.capturedAt = date
            existing.sourceRaw = ConfirmationSource.checklist.rawValue
            existing.checklistId = checklist.id
            existing.checklistItemId = item.id
            do {
                try modelContext.save()
            } catch {
                existing.title = oldTitle
                existing.photoFileName = oldFileName
                existing.capturedAt = oldCapturedAt
                existing.sourceRaw = oldSourceRaw
                existing.checklistId = oldChecklistId
                existing.checklistItemId = oldChecklistItemId
                return false
            }
            if oldFileName != fileName {
                PhotoStore.delete(oldFileName)
            }
            return true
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
            do {
                try modelContext.save()
                return true
            } catch {
                modelContext.delete(record)
                return false
            }
        }
    }

    /// 拍完一项后：若它是未确认事项则从待拍列表移除；
    /// 还有未确认事项就按顺序切到下一项未确认事项（没有后续则回到最前），全部确认后才显示「全部完成」
    private func advance(from item: ChecklistItem) {
        pendingIds.removeAll { $0 == item.id }
        guard !pendingIds.isEmpty else {
            Haptics.success()
            withAnimation(.snappy) {
                finished = true
            }
            Task {
                try? await Task.sleep(nanoseconds: 900_000_000)
                dismiss()
            }
            return
        }

        let orderedIds = orderedItems.map(\.id)
        let nextId: UUID
        if let index = orderedIds.firstIndex(of: item.id),
           let following = orderedIds[(index + 1)...].first(where: { pendingIds.contains($0) }) {
            nextId = following
        } else if let first = pendingIds.first {
            nextId = first
        } else {
            return
        }
        Haptics.impact(.light)
        withAnimation(.snappy) {
            currentId = nextId
        }
    }
}
