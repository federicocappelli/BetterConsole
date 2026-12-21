import Observation
import BCModel

/// A device an MCP tool acted on, for the main window to select (without activating the app
/// or ordering any window front). Kept until the window consumes it, so a request made while
/// the window is closed applies when it reopens.
@MainActor @Observable
final class DeviceSelectionRequest {
    private(set) var deviceID: LogDevice.ID?

    func request(_ id: LogDevice.ID) { deviceID = id }

    func consume() -> LogDevice.ID? {
        defer { deviceID = nil }
        return deviceID
    }
}
