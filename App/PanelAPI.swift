import Foundation

final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct PanelAPI {
    let bot: Bot
    let token: String
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)

    static func normalize(_ input: String) throws -> String {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: raw), c.scheme?.lowercased() == "https",
              let host = c.host, !host.isEmpty, c.user == nil, c.password == nil,
              c.query == nil, c.fragment == nil, c.path == "" || c.path == "/" else {
            throw AppError.invalidPanel
        }
        var clean = c
        clean.scheme = "https"
        clean.path = ""
        guard let url = clean.url else { throw AppError.invalidPanel }
        return url.absoluteString
    }
    static func validID(_ id: String) -> Bool {
        id.range(of: "^[A-Za-z0-9_-]{4,80}$", options: .regularExpression) != nil
    }
    init(bot: Bot, token: String? = nil) throws {
        self.bot = bot
        _ = try Self.normalize(bot.panel)
        guard Self.validID(bot.serverID) else { throw AppError.invalidID }
        let key = try token ?? Vault.load(bot.id)
        guard !key.isEmpty, !key.contains(where: { $0.isWhitespace || $0.isNewline }) else { throw AppError.missingToken }
        self.token = key
    }
    private func request(_ endpoint: String, body: [String:String]? = nil) async throws -> Data {
        let origin = try Self.normalize(bot.panel)
        guard let url = URL(string: "\(origin)/api/client/servers/\(bot.serverID)/\(endpoint)") else {
            throw AppError.invalidPanel
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("Application/vnd.pterodactyl.v1+json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await Self.session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw AppError.badData }
        guard (200..<300).contains(http.statusCode) else { throw AppError.badResponse(http.statusCode) }
        return data
    }
    struct ResourceResponse: Decodable {
        struct Attributes: Decodable {
            struct Resources: Decodable {
                let memory_bytes: Double?
                let cpu_absolute: Double?
                let uptime: Double?
            }
            let current_state: String
            let is_suspended: Bool?
            let resources: Resources?
        }
        let attributes: Attributes
    }
    func resources() async throws -> Snapshot {
        let data = try await request("resources")
        guard let a = try? JSONDecoder().decode(ResourceResponse.self, from: data).attributes else {
            throw AppError.badData
        }
        let state = a.is_suspended == true ? BotState.offline : BotState(rawValue: a.current_state) ?? .unknown
        let uptime = a.resources?.uptime.flatMap { $0.isFinite && $0 >= 0 && $0 < 1e14 ? Int($0 / 1000) : nil }
        return Snapshot(state: state, ram: a.resources?.memory_bytes.map { $0 / 1048576 },
                        cpu: a.resources?.cpu_absolute, seconds: uptime, checked: Date(),
                        detail: a.is_suspended == true ? "Servidor suspenso" : nil)
    }
    func power(_ signal: Power) async throws {
        _ = try await request("power", body: ["signal":signal.rawValue])
    }
    func reconnect() async throws {
        guard !bot.reconnectCommand.isEmpty else { throw AppError.badData }
        _ = try await request("command", body: ["command": bot.reconnectCommand])
    }
    struct Credentials: Decodable {
        let socket: URL
        let token: String
    }
    private struct Envelope: Decodable { let data: Credentials }
    func consoleCredentials() async throws -> Credentials {
        let data = try await request("websocket")
        let creds = try JSONDecoder().decode(Envelope.self, from: data).data
        guard creds.socket.scheme?.lowercased() == "wss", creds.socket.host != nil,
              creds.socket.user == nil, creds.socket.password == nil else { throw AppError.insecureSocket }
        return creds
    }
    func socket(_ creds: Credentials) throws -> URLSessionWebSocketTask {
        var req = URLRequest(url: creds.socket)
        req.setValue(try Self.normalize(bot.panel), forHTTPHeaderField: "Origin")
        return Self.session.webSocketTask(with: req)
    }
}
