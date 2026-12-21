import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Opened report files (`.ips`, `.diag`): one read-only text window each, titled with the file
/// name and representing the file. Opening a file again brings its window to the front.
@MainActor
enum ReportFileWindows {
    private static var controllers: [String: ReportFileWindowController] = [:]
    private static var cascadePoint = NSPoint.zero

    /// The report types File ▸ Open… accepts besides logs.
    static let openableTypes: [UTType] = [
        UTType("com.apple.ips") ?? UTType(filenameExtension: "ips", conformingTo: .plainText),
        UTType(importedAs: "app.betterconsole.diag", conformingTo: .plainText),
    ].compactMap { $0 }

    /// Opens each file in its own window, or brings its open window to the front. A file that
    /// is missing or unreadable gets an alert and no window.
    static func open(_ urls: [URL]) {
        for url in urls where url.isFileURL {
            let key = url.standardizedFileURL.resolvingSymlinksInPath().path
            if let existing = controllers[key] {
                RecentLogFiles.shared.note(url)
                existing.showWindow(nil)
                existing.window?.makeKeyAndOrderFront(nil)
                continue
            }
            do {
                try FileHandle(forReadingFrom: url).close()
            } catch {
                showOpenFailure(url: url, error: error)
                continue
            }
            RecentLogFiles.shared.note(url)
            let controller = ReportFileWindowController(url: url)
            controller.onClose = { controllers[key] = nil }
            controllers[key] = controller
            if let window = controller.window {
                if cascadePoint == .zero { window.center() }
                cascadePoint = window.cascadeTopLeft(from: cascadePoint)
            }
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
        }
        NSApp.activate()
    }

    private static func showOpenFailure(url: URL, error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "“\(url.lastPathComponent)” couldn't be opened."
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
            nsError.code == NSFileReadNoSuchFileError || nsError.code == NSFileNoSuchFileError
        {
            alert.informativeText = "It no longer exists."
        } else if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileReadNoPermissionError {
            alert.informativeText = "You don't have permission to read it."
        } else {
            alert.informativeText = error.localizedDescription
        }
        alert.runModal()
    }
}

extension OpenRouting {
    /// Files from Finder, File ▸ Open… and Open Recent: reports to report windows, the rest to
    /// log file windows.
    @MainActor
    static func open(_ urls: [URL], environment: AppEnvironment) {
        let reports = urls.filter { destination(for: $0) == .reportWindow }
        let logs = urls.filter { destination(for: $0) == .logWindow }
        if !reports.isEmpty { ReportFileWindows.open(reports) }
        if !logs.isEmpty { LogFileWindows.open(logs, environment: environment) }
    }
}

/// One report file's window: the report's full text, as in the Crash Reports pane.
final class ReportFileWindowController: NSWindowController, NSWindowDelegate {
    var onClose: () -> Void = {}

    init(url: URL) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 400, height: 300)
        window.title = url.lastPathComponent
        window.representedURL = url
        super.init(window: window)
        let hosting = NSHostingController(rootView: ReportTextView(url: url))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 800, height: 700))
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // Save Logs… stays disabled while a report window is in front, as for log file windows.
    func windowDidBecomeKey(_ notification: Notification) {
        KeyLogFileWindow.shared.isKey = true
    }

    func windowDidResignKey(_ notification: Notification) {
        KeyLogFileWindow.shared.isKey = false
    }

    func windowWillClose(_ notification: Notification) {
        windowDidResignKey(notification)
        window?.contentViewController = nil
        onClose()
    }
}
