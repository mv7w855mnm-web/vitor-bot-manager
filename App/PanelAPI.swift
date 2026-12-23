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
        guard bot.hosting == .pterodactyl else { throw AppError.unsupported }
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

// Adaptador da API oficial usada por fadehost-cli 0.1.4. Sem fallback para hosts arbitrários.
struct FadeAPI {
    static let origin = "https://api.fadehost.com"
    struct AppInfo: Decodable, Identifiable {
        let id: String
        let name: String
        let status: String?
        let liveStatus: String?
        let memoryMb: Double?
        let cpus: Double?
        let mem_used_mb: Double?
        let mem_limit_mb: Double?
        let restarts: Int?
        var snapshot: Snapshot {
            let state: BotState
            switch (liveStatus ?? status ?? "").lowercased() {
            case "running", "online": state = .running
            case "stopped", "offline", "exited": state = .offline
            case "starting", "deploying", "building", "restarting": state = .starting
            case "stopping": state = .stopping
            default: state = .unknown
            }
            return Snapshot(state: state, ram: mem_used_mb.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
                            checked: Date(), detail: restarts.map { "Reinícios informados pelo painel: \($0)" })
        }
    }
    struct ListResponse: Decodable { let bots: [AppInfo] }
    struct BotResponse: Decodable { let bot: AppInfo }
    struct LogsResponse: Decodable { let logs: String? }
    struct Device: Decodable {
        let code: String
        let verification_url: URL
        let interval: Int?
        let expires_in: Int?
    }
    struct Approval: Decodable { let status: String; let token: String?; let scope: String? }
    static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    static func request(_ path: String, token: String? = nil, method: String = "GET", body: Data? = nil) async throws -> Data {
        guard let url = URL(string: origin + path), url.host == "api.fadehost.com" else { throw AppError.invalidPanel }
        var req = URLRequest(url: url); req.httpMethod = method; req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { guard !token.isEmpty, !token.contains(where: { $0.isWhitespace }) else { throw AppError.missingToken }; req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { req.httpBody = body; req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw AppError.badData }
        guard (200..<300).contains(http.statusCode) else { throw AppError.badResponse(http.statusCode) }
        guard data.count < 2_000_000 else { throw AppError.badData }
        return data
    }
    static func list(_ token: String) async throws -> [AppInfo] {
        let data = try await request("/api/bots", token: token)
        return try JSONDecoder().decode(ListResponse.self, from: data).bots.filter { PanelAPI.validID($0.id) && $0.id.hasPrefix("bot_") }
    }
    static func detail(_ bot: Bot, token: String? = nil) async throws -> Snapshot {
        guard PanelAPI.validID(bot.serverID), bot.serverID.hasPrefix("bot_") else { throw AppError.invalidID }
        let data = try await request("/api/bots/\(bot.serverID)", token: try token ?? Vault.load(bot.id))
        return try JSONDecoder().decode(BotResponse.self, from: data).bot.snapshot
    }
    static func power(_ bot: Bot, _ action: Power) async throws {
        guard bot.canPower, PanelAPI.validID(bot.serverID), bot.serverID.hasPrefix("bot_") else { throw AppError.unsupported }
        _ = try await request("/api/bots/\(bot.serverID)/\(action.rawValue)", token: Vault.load(bot.id), method: "POST")
    }
    static func logs(_ bot: Bot) async throws -> [String] {
        guard PanelAPI.validID(bot.serverID), bot.serverID.hasPrefix("bot_") else { throw AppError.invalidID }
        let data = try await request("/api/bots/\(bot.serverID)/logs?tail=150", token: Vault.load(bot.id))
        let response = try JSONDecoder().decode(LogsResponse.self, from: data)
        return (response.logs ?? "").split(separator: "\n").suffix(150).map { String($0.prefix(4000)) }
    }
    static func beginDevice() async throws -> Device {
        let body = try JSONEncoder().encode(["client":"cli","version":"1.1","hostname":"Vitor Bot Manager","os":"iOS"])
        let data = try await request("/api/cli/device", method: "POST", body: body)
        let d = try JSONDecoder().decode(Device.self, from: data)
        guard d.verification_url.scheme == "https", d.verification_url.host == "laplace.fadehost.com",
              d.verification_url.user == nil, d.verification_url.password == nil,
              !d.code.isEmpty, d.code.count < 128 else { throw AppError.badData }
        return d
    }
    static func poll(_ device: Device) async throws -> Approval {
        guard let code = device.code.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw AppError.badData }
        return try JSONDecoder().decode(Approval.self, from: await request("/api/cli/device/\(code)"))
    }
}

// Wispbyte: integração opcional com endpoint HTTPS próprio, somente leitura.
// Não tenta acessar a API privada do painel nem usa cookies da conta.
struct MonitorAPI {
    struct Status: Decodable {
        let state: String; let ramMB: Double?; let cpuPercent: Double?; let uptimeSeconds: Int?
    }
    static func endpoint(_ raw: String) throws -> URL {
        guard let c = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme == "https", let host = c.host, !host.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil, let url = c.url else { throw AppError.invalidPanel }
        return url
    }
    static func status(_ bot: Bot, token: String? = nil) async throws -> Snapshot {
        guard let raw = bot.monitorURL, !raw.isEmpty else { return Snapshot(detail: "Abra o painel oficial para consultar o servidor.") }
        var req = URLRequest(url: try endpoint(raw)); req.timeoutInterval = 12
        let key = try token ?? Vault.load(bot.id)
        guard !key.isEmpty, !key.contains(where: { $0.isWhitespace }) else { throw AppError.missingToken }
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await FadeAPI.session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw AppError.badData }
        guard (200..<300).contains(http.statusCode) else { throw AppError.badResponse(http.statusCode) }
        guard data.count < 100_000 else { throw AppError.badData }
        let s = try JSONDecoder().decode(Status.self, from: data)
        return Snapshot(state: BotState(rawValue: s.state) ?? .unknown,
                        ram: s.ramMB.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
                        cpu: s.cpuPercent.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
                        seconds: s.uptimeSeconds.flatMap { $0 >= 0 ? $0 : nil }, checked: Date(),
                        detail: "Dados do monitor configurado; não confirmam chamada do Discord.")
    }
}
