import Foundation

/// Where an opened file goes: crash and diagnostic reports to a report window, everything else
/// to a log file window. Compiled into the test bundle, so it stays free of app types; the
/// dispatcher is in `ReportFileWindows.swift`.
enum OpenRouting {
    enum Destination: Equatable { case reportWindow, logWindow }

    /// `.ips` and `.diag`, in any case, are reports; everything else is a log.
    static func destination(for url: URL) -> Destination {
        switch url.pathExtension.lowercased() {
        case "ips", "diag": .reportWindow
        default: .logWindow
        }
    }
}
