import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 系统文件选择器（UIKit `UIDocumentPickerViewController`）：
/// - 直接由当前页面所在的 UIViewController 以模态方式弹出，不再嵌在 SwiftUI sheet 里，
///   避免 sheet 被系统提前关闭导致 delegate 回调丢失、选完文件回到 App 没有任何反应；
/// - 以导入模式（`asCopy: true`）选择备份 ZIP，系统会把所选文件复制到 App 临时目录，无需额外文件访问权限；
/// - 允许类型放宽为 `.zip + .data`，防止某些来源的 ZIP 被识别成动态类型后变灰不可选；
///   选中后由 `BackupService` 严格校验 ZIP 结构与内容，非备份文件会给出明确提示。
struct ZipDocumentPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    var onPicked: (URL) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.syncPresentation(from: controller)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: ZipDocumentPicker
        private weak var presenter: UIViewController?
        private var isPresenting = false

        init(_ parent: ZipDocumentPicker) {
            self.parent = parent
        }

        func syncPresentation(from controller: UIViewController) {
            guard parent.isPresented, !isPresenting else { return }
            guard controller.viewIfLoaded?.window != nil else { return }
            // 当前页面还有别的东西在弹出（例如切换动画中），稍后再试
            guard controller.presentedViewController == nil else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak controller] in
                    guard let self, let controller else { return }
                    self.syncPresentation(from: controller)
                }
                return
            }
            isPresenting = true
            presenter = controller
            let picker = UIDocumentPickerViewController(
                forOpeningContentTypes: [.zip, .data],
                asCopy: true
            )
            picker.delegate = self
            picker.allowsMultipleSelection = false
            picker.shouldShowFileExtensions = true
            controller.present(picker, animated: true)
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            let picked = urls.first
            // 先确保选择器完全收起，再回调 SwiftUI 更新界面，避免两个界面切换互相打断
            presenter?.dismiss(animated: true) { [weak self] in
                guard let self else { return }
                self.isPresenting = false
                self.parent.isPresented = false
                if let picked {
                    self.parent.onPicked(picked)
                } else {
                    self.parent.onCancel()
                }
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            isPresenting = false
            parent.isPresented = false
            parent.onCancel()
        }
    }
}
