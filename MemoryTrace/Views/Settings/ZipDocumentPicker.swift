import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 系统文件选择器（UIKit `UIDocumentPickerViewController`）：
/// - 以导入模式（`asCopy: true`）选择备份 ZIP，系统会把所选文件复制到 App 临时目录，无需额外的文件访问权限；
/// - 不再使用 SwiftUI 的 `fileImporter`，避免在 iOS 26 上出现文件选择器无法选中 ZIP、右上角没有确认按钮的问题；
/// - 允许类型放宽为 `.zip + .data`，防止某些来源的 ZIP 被系统识别成动态类型后变灰不可选；
///   选中后由 `BackupService` 严格校验 ZIP 结构与内容，非备份文件会给出明确提示。
struct ZipDocumentPicker: UIViewControllerRepresentable {
    var onPicked: (URL) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.zip, .data],
            asCopy: true
        )
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: ZipDocumentPicker

        init(_ parent: ZipDocumentPicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first {
                parent.onPicked(url)
            } else {
                parent.onCancel()
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
