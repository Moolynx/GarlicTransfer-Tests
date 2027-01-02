import SwiftUI
import UIKit
import UniformTypeIdentifiers
import GarlicCore

/// The system's window for picking something from the Files app.
struct FilePicker: UIViewControllerRepresentable {
    /// Whole folders can be picked, too. The system copies files for the app, but no folders, so
    /// then the app gets the thing itself and has to copy it with PickedFile.
    var folders = false
    /// Nothing in it means that the window was closed.
    let picked: ([URL]) -> Void

    func makeCoordinator() -> Answer { Answer(picked) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let window = UIDocumentPickerViewController(forOpeningContentTypes: folders ? [.data, .folder] : [.data], asCopy: !folders)
        // One at a time. Picking several got stuck on some system versions.
        window.allowsMultipleSelection = false
        window.delegate = context.coordinator
        return window
    }
    func updateUIViewController(_ window: UIDocumentPickerViewController, context: Context) {}

    final class Answer: NSObject, UIDocumentPickerDelegate {
        /// Used up after one answer. Some system versions give two.
        private var picked: (([URL]) -> Void)?
        init(_ picked: @escaping ([URL]) -> Void) { self.picked = picked }

        private func answer(_ files: [URL]) {
            picked?(files)
            picked = nil
        }
        func documentPicker(_ window: UIDocumentPickerViewController, didPickDocumentsAt files: [URL]) { answer(files) }
        func documentPickerWasCancelled(_ window: UIDocumentPickerViewController) { answer([]) }
    }
}

/// Something that was picked in the Files app and is still where it was.
enum PickedFile {
    /// A copy of it, and of a folder a ZIP. What is only in a cloud is downloaded for it.
    static func take(_ source: URL, to place: URL) throws -> URL {
        let open = source.startAccessingSecurityScopedResource()
        defer { if open { source.stopAccessingSecurityScopedResource() } }
        var trouble: NSError?, result: Result<URL, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &trouble) { file in result = Result { try SaveImport.take(file, to: place) } }
        if let trouble { throw trouble }
        return try result?.get() ?? { throw GarlicError.told("“\(source.lastPathComponent)” could not be read.") }()
    }
}
