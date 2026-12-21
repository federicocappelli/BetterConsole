import CoreServices
import Foundation
import Synchronization

/// Watches a folder with FSEvents and calls back after changes under it. While the folder
/// is missing it watches the parent instead and switches to the folder once it appears (and
/// back to the parent if the folder goes away).
final class DiagnosticReportsWatcher: Sendable {
    /// Unchecked: the stream is only touched under the lock.
    private struct State: @unchecked Sendable {
        var stream: FSEventStreamRef?
        var watchedPath: String?
    }

    private let folder: URL
    private let onChange: @Sendable () -> Void
    /// Stream callbacks and all stream changes run here.
    private let queue = DispatchQueue(label: "app.betterconsole.crash-reports.watcher")
    private let state = Mutex(State())
    private static let queueKey = DispatchSpecificKey<Void>()

    /// Calls `onChange` (on a background queue) after changes under `folder`, latency 0.5 s.
    init(folder: URL, onChange: @escaping @Sendable () -> Void) {
        self.folder = folder
        self.onChange = onChange
        queue.setSpecific(key: Self.queueKey, value: ())
    }

    /// Invalidates on `queue`, so no callback of the stream can be running meanwhile.
    deinit {
        if DispatchQueue.getSpecific(key: Self.queueKey) != nil {
            state.withLock { Self.invalidate(&$0) }
        } else {
            queue.sync { state.withLock { Self.invalidate(&$0) } }
        }
    }

    /// Starts watching. Idempotent.
    func start() {
        queue.async { [self] in
            guard state.withLock({ $0.stream == nil }) else { return }
            attach()
        }
    }

    /// Stops watching; `start()` may be called again later.
    func stop() {
        queue.sync { state.withLock { Self.invalidate(&$0) } }
    }

    /// Watches the folder if it exists, else its parent. Runs on `queue`.
    private func attach() {
        let path = folderExists ? folder.path : folder.deletingLastPathComponent().path
        state.withLock { Self.invalidate(&$0) }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<DiagnosticReportsWatcher>.fromOpaque(info).takeUnretainedValue().handleEvents()
        }
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer))
        else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }
        state.withLock {
            $0.stream = stream
            $0.watchedPath = path
        }
    }

    /// Runs on `queue`.
    private func handleEvents() {
        let watchingFolder = state.withLock { $0.watchedPath == folder.path }
        if watchingFolder != folderExists {
            // The folder appeared (or vanished): move the stream to the right path, after this
            // callback returns, since attaching releases the stream delivering it.
            queue.async { [self] in
                attach()
                onChange()
            }
        } else if watchingFolder {
            onChange()
        }
        // Watching the parent and the folder is still missing: nothing to report.
    }

    private var folderExists: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    private static func invalidate(_ state: inout State) {
        guard let stream = state.stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        state.stream = nil
        state.watchedPath = nil
    }
}
