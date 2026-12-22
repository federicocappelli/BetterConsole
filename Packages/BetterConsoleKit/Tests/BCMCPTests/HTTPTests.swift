import Foundation
import Testing
import BCModel
@testable import BCMCP

@Suite struct HTTPRequestParserTests {
    private func raw(_ s: String) -> Data { Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8) }

    @Test func incompleteHeaders() {
        #expect(HTTPRequestParser.parse(raw("POST /mcp HTTP/1.1\nHost: x\n")) == .incomplete)
    }

    @Test func completeRequest() {
        let r = HTTPRequestParser.parse(raw("POST /mcp HTTP/1.1\nHost: x\nContent-Length: 2\nX-A: b\n\n") + Data("{}".utf8))
        guard case .complete(let req) = r else { Issue.record("\(r)"); return }
        #expect(req.method == "POST")
        #expect(req.path == "/mcp")
        #expect(req.headers["x-a"] == "b")
        #expect(req.body == Data("{}".utf8))
    }

    /// Review Focus 4.
    @Test func bodySplitAcrossReads() {
        let head = raw("POST /mcp HTTP/1.1\nContent-Length: 10\n\n")
        #expect(HTTPRequestParser.parse(head + Data("12345".utf8)) == .incomplete)
        guard case .complete(let req) = HTTPRequestParser.parse(head + Data("1234567890".utf8)) else {
            Issue.record("not complete"); return
        }
        #expect(req.body.count == 10)
    }

    @Test func queryIsNotPartOfPath() {
        guard case .complete(let req) = HTTPRequestParser.parse(raw("GET /mcp?x=1 HTTP/1.1\n\n")) else {
            Issue.record("not complete"); return
        }
        #expect(req.path == "/mcp")
    }

    @Test func oversizedBodyIs413() {
        #expect(HTTPRequestParser.parse(raw("POST /mcp HTTP/1.1\nContent-Length: 1048577\n\n")) == .invalid(status: 413))
    }

    @Test func oversizedHeadersAre431() {
        let big = String(repeating: "a", count: 70_000)
        #expect(HTTPRequestParser.parse(raw("POST /mcp HTTP/1.1\nX: \(big)")) == .invalid(status: 431))
    }

    @Test func chunkedIs411() {
        #expect(HTTPRequestParser.parse(raw("POST /mcp HTTP/1.1\nTransfer-Encoding: chunked\n\n")) == .invalid(status: 411))
    }

    @Test func postWithoutLengthIs411() {
        #expect(HTTPRequestParser.parse(raw("POST /mcp HTTP/1.1\nHost: x\n\n")) == .invalid(status: 411))
    }

    @Test func garbageIs400() {
        #expect(HTTPRequestParser.parse(raw("hello\n\n")) == .invalid(status: 400))
        #expect(HTTPRequestParser.parse(raw("POST /mcp HTTP/1.1\nContent-Length: abc\n\n")) == .invalid(status: 400))
    }

    @Test func headIsAvailableBeforeTheBody() {
        let r = HTTPRequestParser.parseHead(raw("POST /mcp HTTP/1.1\nContent-Length: 10\nExpect: 100-continue\n\n"))
        guard case .head(let head, let length) = r else { Issue.record("\(r)"); return }
        #expect(head.headers["expect"] == "100-continue")
        #expect(length == 10)
        #expect(HTTPRequestParser.parseHead(raw("POST /mcp HTTP/1.1\n")) == .incomplete)
    }

    @Test func responseSerialization() {
        let r = HTTPResponse(status: 200, headers: ["Content-Type": "application/json"], body: Data("{}".utf8))
        let text = String(decoding: r.serialized(), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("Content-Length: 2\r\n"))
        #expect(text.contains("Connection: close\r\n"))
        #expect(text.hasSuffix("\r\n\r\n{}"))
    }
}

@MainActor @Suite struct MCPHTTPHandlerTests {
    let token = "secret-token"
    let handler: MCPHTTPHandler

    init() {
        let ping = MCPTool(name: "noop", description: "", inputSchema: .object([:])) { _ in .ok(.object([:])) }
        let server = MCPServer(name: "BetterConsole", version: "1", instructions: "", tools: [ping])
        handler = MCPHTTPHandler(server: server, token: token, port: 47823)
    }

    private func request(
        _ method: String = "POST", path: String = "/mcp", auth: String? = "Bearer secret-token",
        origin: String? = nil, host: String = "127.0.0.1:47823", body: String = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
    ) -> HTTPRequest {
        var headers = ["content-type": "application/json", "host": host]
        if let auth { headers["authorization"] = auth }
        if let origin { headers["origin"] = origin }
        return HTTPRequest(method: method, path: path, headers: headers, body: Data(body.utf8))
    }

    @Test func missingTokenIs401() async {
        #expect(await handler.respond(to: request(auth: nil)).status == 401)
    }

    @Test func wrongTokenIs401() async {
        #expect(await handler.respond(to: request(auth: "Bearer nope")).status == 401)
        #expect(await handler.respond(to: request(auth: "secret-token")).status == 401)
    }

    @Test func bearerSchemeIsCaseInsensitive() async {
        #expect(await handler.respond(to: request(auth: "bearer secret-token")).status == 200)
        #expect(await handler.respond(to: request(auth: "BEARER secret-token")).status == 200)
    }

    /// DNS rebinding: a page on another name that resolves to 127.0.0.1.
    @Test func foreignHostIs403() async {
        #expect(await handler.respond(to: request(host: "evil.example:47823")).status == 403)
        #expect(await handler.respond(to: request(host: "127.0.0.1:9999")).status == 403)
    }

    @Test func localHostNamesAllowed() async {
        #expect(await handler.respond(to: request(host: "localhost:47823")).status == 200)
        #expect(await handler.respond(to: request(host: "127.0.0.1:47823")).status == 200)
    }

    @Test func missingHostIs400() async {
        var r = request()
        r.headers["host"] = nil
        #expect(await handler.respond(to: r).status == 400)
    }

    /// The gate needs only the head, so the server can refuse before reading a body.
    @Test func gateRefusesFromHeadersAlone() {
        let gate = MCPRequestGate(token: token, port: 47823)
        let head = HTTPRequest(method: "POST", path: "/mcp", headers: ["host": "127.0.0.1:47823"], body: Data())
        #expect(gate.check(head)?.status == 401)
        var ok = head
        ok.headers["authorization"] = "Bearer secret-token"
        #expect(gate.check(ok) == nil)
    }

    @Test func foreignOriginIs403() async {
        #expect(await handler.respond(to: request(origin: "https://evil.example")).status == 403)
        #expect(await handler.respond(to: request(origin: "http://127.0.0.1:9999")).status == 403)
    }

    @Test func localhostOriginAllowed() async {
        #expect(await handler.respond(to: request(origin: "http://localhost:47823")).status == 200)
        #expect(await handler.respond(to: request(origin: "http://127.0.0.1:47823")).status == 200)
    }

    @Test func getIs405() async {
        #expect(await handler.respond(to: request("GET", body: "")).status == 405)
    }

    @Test func deleteIs405() async {
        #expect(await handler.respond(to: request("DELETE", body: "")).status == 405)
    }

    @Test func otherPathIs404() async {
        #expect(await handler.respond(to: request(path: "/other")).status == 404)
    }

    @Test func notificationIs202() async {
        let r = await handler.respond(to: request(body: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        #expect(r.status == 202)
        #expect(r.body.isEmpty)
    }

    @Test func initializeIs200WithSessionHeader() async {
        let r = await handler.respond(to: request(body: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#))
        #expect(r.status == 200)
        #expect(r.headers["Content-Type"] == "application/json")
        #expect(r.headers["Mcp-Session-Id"]?.isEmpty == false)
    }

    @Test func toolsCallIs200() async {
        let r = await handler.respond(to: request(body: #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"noop"}}"#))
        #expect(r.status == 200)
        #expect(String(decoding: r.body, as: UTF8.self).contains(#""isError":false"#))
    }
}
