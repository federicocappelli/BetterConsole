import AppKit
import SwiftUI

/// A report file's full text: monospaced, selectable, read-only, scrollable. The file is
/// read off the main thread, so a large report doesn't stall the UI.
struct ReportTextView: NSViewRepresentable {
    let url: URL?

    init(url: URL?) {
        self.url = url
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        textView.textContainerInset = NSSize(width: 4, height: 6)
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.show(url)
    }

    @MainActor
    final class Coordinator {
        weak var textView: NSTextView?
        private var shownURL: URL?
        private var loading: Task<Void, Never>?

        func show(_ url: URL?) {
            guard url != shownURL else { return }
            shownURL = url
            loading?.cancel()
            textView?.string = ""
            guard let url else { return }
            loading = Task { [weak self] in
                let text = await Self.read(url)
                guard !Task.isCancelled, let self, self.shownURL == url else { return }
                self.textView?.string = text
                self.textView?.scroll(.zero)
            }
        }

        private nonisolated static func read(_ url: URL) async -> String {
            await Task.detached(priority: .userInitiated) {
                do {
                    let data = try Data(contentsOf: url)
                    return String(decoding: data, as: UTF8.self)
                } catch {
                    return "Couldn't read \(url.lastPathComponent): \(error.localizedDescription)"
                }
            }.value
        }
    }
}
