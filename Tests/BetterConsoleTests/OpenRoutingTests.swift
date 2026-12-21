import Foundation
import Testing

@Suite struct OpenRoutingTests {
    /// Crash and diagnostic reports, whatever the case of the extension, open in a report window.
    @Test(arguments: ["a.ips", "B.IPS", "x.cpu_resource.diag", "y.DIAG"])
    func reportFiles(name: String) {
        let url = URL(fileURLWithPath: "/tmp/\(name)")
        #expect(OpenRouting.destination(for: url) == .reportWindow)
    }

    /// Everything else opens as a log file, as before.
    @Test(arguments: ["a.log", "a.json", "a.txt", "ips", "a.ips.log"])
    func logFiles(name: String) {
        let url = URL(fileURLWithPath: "/tmp/\(name)")
        #expect(OpenRouting.destination(for: url) == .logWindow)
    }
}
