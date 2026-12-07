import Foundation
import Observation

struct MCPServerConfig: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var enabled = true
    var tokenKey: String { "mcp.\(id.uuidString)" }
}

struct MCPToolInfo {
    let name: String
    let description: String
    let schema: [String: Any]
}

enum MCPError: LocalizedError {
    case rpc(String)
    case noResponse
    case tool(String)
    var errorDescription: String? {
        switch self {
        case .rpc(let m): "MCP: \(m)"
        case .noResponse: String(localized: "The MCP server did not answer.")
        case .tool(let m): m
        }
    }
}

/// Model Context Protocol client over the Streamable HTTP transport (JSON or SSE responses).
actor MCPClient {
    let config: MCPServerConfig
    private var sessionID: String?
    private var protocolVersion = "2025-06-18"
    private var nextID = 1
    private var ready = false

    init(config: MCPServerConfig) { self.config = config }

    func ensureReady() async throws {
        guard !ready else { return }
        let result = try await rpc("initialize", [
            "protocolVersion": protocolVersion,
            "capabilities": [String: Any](),
            "clientInfo": ["name": "Nameh", "version": "1.0"],
        ])
        if let v = result.str("protocolVersion") { protocolVersion = v }
        try await notify("notifications/initialized")
        ready = true
    }

    func listTools() async throws -> [MCPToolInfo] {
        try await ensureReady()
        var tools: [MCPToolInfo] = []
        var cursor: String?
        repeat {
            let result = try await rpc("tools/list", cursor.map { ["cursor": $0] } ?? [:])
            for t in result.arr("tools") {
                guard let name = t.str("name") else { continue }
                tools.append(MCPToolInfo(name: name,
                                         description: t.str("description") ?? t.str("title") ?? name,
                                         schema: t.dict("inputSchema") ?? ["type": "object", "properties": [String: Any]()]))
            }
            cursor = result.str("nextCursor")
        } while cursor != nil
        return tools
    }

    func callTool(_ name: String, arguments: [String: Any]) async throws -> (text: String, isError: Bool) {
        try await ensureReady()
        let result = try await rpc("tools/call", ["name": name, "arguments": arguments])
        var text = result.arr("content").map { c -> String in
            switch c.str("type") {
            case "text": return c.str("text") ?? ""
            case "resource": return c.dict("resource")?.str("text") ?? "[resource]"
            default: return "[\(c.str("type") ?? "content")]"
            }
        }.joined(separator: "\n")
        if text.isEmpty, let structured = result["structuredContent"],
           JSONSerialization.isValidJSONObject(structured),
           let data = try? JSONSerialization.data(withJSONObject: structured) {
            text = String(decoding: data, as: UTF8.self)
        }
        return (text, result.bool("isError") ?? false)
    }

    // MARK: Transport

    private func makeRequest(_ body: [String: Any]) throws -> URLRequest {
        guard let url = URL(string: config.url) else { throw MCPError.rpc("Invalid URL") }
        var req = try HTTP.request(url, method: "POST", json: body, timeout: 120)
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let sessionID { req.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        if ready { req.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version") }
        if let token = Keychain.get(config.tokenKey), !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    private func notify(_ method: String) async throws {
        _ = try await URLSession.shared.data(for: try makeRequest(["jsonrpc": "2.0", "method": method]))
    }

    private func rpc(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        let id = nextID
        nextID += 1
        let request = try makeRequest(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw MCPError.noResponse }
        if let sid = http.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionID = sid }

        if http.statusCode == 404, sessionID != nil, method != "initialize" {
            // Session expired on the server: start over once.
            sessionID = nil
            ready = false
            try await ensureReady()
            return try await rpc(method, params)
        }
        guard (200..<300).contains(http.statusCode) else {
            var body = ""
            for try await line in bytes.lines { body += line; if body.count > 400 { break } }
            throw MailError.http(http.statusCode, body)
        }

        if (http.value(forHTTPHeaderField: "Content-Type") ?? "").contains("text/event-stream") {
            var buffer = ""
            for try await line in bytes.lines {
                guard line.hasPrefix("data:") else { continue }
                buffer += line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                guard let message = try? JSONSerialization.jsonObject(with: Data(buffer.utf8)) as? [String: Any] else { continue }
                buffer = ""
                if message.int("id") == id { return try Self.unwrap(message) }
            }
            throw MCPError.noResponse
        }

        var data = Data()
        for try await byte in bytes { data.append(byte) }
        let object = try JSONSerialization.jsonObject(with: data)
        if let message = object as? [String: Any] { return try Self.unwrap(message) }
        if let batch = object as? [[String: Any]], let message = batch.first(where: { $0.int("id") == id }) {
            return try Self.unwrap(message)
        }
        throw MCPError.noResponse
    }

    private static func unwrap(_ message: [String: Any]) throws -> [String: Any] {
        if let error = message.dict("error") { throw MCPError.rpc(error.str("message") ?? "error") }
        return message.dict("result") ?? [:]
    }
}

/// Keeps one client per configured server and exposes their tools to the AI layer.
@Observable
@MainActor
final class MCPManager {
    static let shared = MCPManager()

    enum Status: Equatable {
        case idle, connecting, ready(toolCount: Int), failed(String)
    }

    var status: [UUID: Status] = [:]
    var tools: [UUID: [String]] = [:]
    @ObservationIgnored private var clients: [UUID: MCPClient] = [:]
    @ObservationIgnored private var toolCache: [UUID: [MCPToolInfo]] = [:]

    private func client(for server: MCPServerConfig) -> MCPClient {
        if let c = clients[server.id], c.config == server { return c }
        let c = MCPClient(config: server)
        clients[server.id] = c
        toolCache[server.id] = nil
        return c
    }

    func reset(_ id: UUID) {
        clients[id] = nil
        toolCache[id] = nil
        status[id] = .idle
    }

    @discardableResult
    func connect(_ server: MCPServerConfig) async -> [MCPToolInfo] {
        status[server.id] = .connecting
        do {
            let list = try await client(for: server).listTools()
            toolCache[server.id] = list
            tools[server.id] = list.map(\.name)
            status[server.id] = .ready(toolCount: list.count)
            return list
        } catch {
            status[server.id] = .failed(error.localizedDescription)
            return []
        }
    }

    /// Tools of all enabled servers, namespaced as `server__tool` for the model.
    func toolHandlers(for servers: [MCPServerConfig]) async -> [ToolHandler] {
        var handlers: [ToolHandler] = []
        for server in servers where server.enabled {
            var list = toolCache[server.id] ?? []
            if toolCache[server.id] == nil { list = await connect(server) }
            let client = client(for: server)
            for tool in list {
                let exposed = Self.toolName(server: server.name, tool: tool.name)
                handlers.append(ToolHandler(
                    tool: AITool(name: exposed, description: "[\(server.name)] \(tool.description)", schema: tool.schema),
                    label: "\(server.name) › \(tool.name)"
                ) { args in
                    let result = try await client.callTool(tool.name, arguments: args)
                    if result.isError { throw MCPError.tool(result.text) }
                    return result.text
                })
            }
        }
        return handlers
    }

    static func toolName(server: String, tool: String) -> String {
        func clean(_ s: String) -> String {
            String(s.unicodeScalars.map { scalar -> Character in
                scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-")
                    ? Character(scalar) : "_"
            })
        }
        return String((clean(server).prefix(20) + "__" + clean(tool)).prefix(64))
    }
}
