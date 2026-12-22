import Foundation

/// One HTTP/1.1 request, as the loopback server reads it.
public struct HTTPRequest: Sendable, Equatable {
    public var method: String
    /// Without the query.
    public var path: String
    /// Names lower-cased.
    public var headers: [String: String]
    public var body: Data

    public init(method: String, path: String, headers: [String: String], body: Data) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    /// Status line, headers (plus Content-Length and Connection: close), blank line, body.
    public func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            head += "\(name): \(value)\r\n"
        }
        head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + body
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 202: "Accepted"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 411: "Length Required"
        case 408: "Request Timeout"
        case 413: "Content Too Large"
        case 431: "Request Header Fields Too Large"
        case 503: "Service Unavailable"
        default: "Error"
        }
    }
}

/// Reads one request from the bytes received so far on a connection.
public enum HTTPRequestParser {
    public enum Result: Sendable, Equatable {
        /// Wait for more bytes.
        case incomplete
        case complete(HTTPRequest)
        /// Answer with this status and close.
        case invalid(status: Int)
    }

    /// The request line and headers, before the body has arrived.
    public enum HeadResult: Sendable, Equatable {
        case incomplete
        /// `request` has an empty body; `bodyLength` bytes follow the head.
        case head(HTTPRequest, bodyLength: Int)
        case invalid(status: Int)
    }

    public static let maxHeaderBytes = 65_536

    public static func parseHead(_ buffer: Data, maxBody: Int = 1_048_576) -> HeadResult {
        switch readHead(buffer, maxBody: maxBody) {
        case .incomplete: .incomplete
        case .invalid(let status): .invalid(status: status)
        case .head(let request, let length, _): .head(request, bodyLength: length)
        }
    }

    public static func parse(_ buffer: Data, maxBody: Int = 1_048_576) -> Result {
        switch readHead(buffer, maxBody: maxBody) {
        case .incomplete: return .incomplete
        case .invalid(let status): return .invalid(status: status)
        case .head(var request, let length, let bodyStart):
            guard buffer.endIndex - bodyStart >= length else { return .incomplete }
            request.body = Data(buffer[bodyStart..<bodyStart + length])
            return .complete(request)
        }
    }

    private enum Head {
        case incomplete
        case invalid(Int)
        case head(HTTPRequest, length: Int, bodyStart: Data.Index)
    }

    private static func readHead(_ buffer: Data, maxBody: Int) -> Head {
        let separator = Data("\r\n\r\n".utf8)
        guard let end = buffer.range(of: separator) else {
            return buffer.count > maxHeaderBytes ? .invalid(431) : .incomplete
        }
        guard end.lowerBound - buffer.startIndex <= maxHeaderBytes else { return .invalid(431) }
        guard let head = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else {
            return .invalid(400)
        }
        let lines = head.components(separatedBy: "\r\n")
        let requestLine = lines[0].split(separator: " ")
        guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/1.") else { return .invalid(400) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .invalid(400) }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let method = String(requestLine[0])
        let target = String(requestLine[1])
        let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? target

        if headers["transfer-encoding"] != nil { return .invalid(411) }
        let length: Int
        if let value = headers["content-length"] {
            guard let n = Int(value), n >= 0 else { return .invalid(400) }
            length = n
        } else if method == "POST" {
            return .invalid(411)
        } else {
            length = 0
        }
        guard length <= maxBody else { return .invalid(413) }
        return .head(HTTPRequest(method: method, path: path, headers: headers, body: Data()), length: length, bodyStart: end.upperBound)
    }
}
