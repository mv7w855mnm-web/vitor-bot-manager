import Foundation
import Security
import UserNotifications
import SwiftUI

enum BotState: String, Codable {
    case running, offline, starting, stopping, unknown
    var title: String {
        switch self {
        case .running: return "Online"
        case .offline: return "Offline"
        case .starting: return "Iniciando"
        case .stopping: return "Parando"
        case .unknown: return "Sem sinal"
        }
    }
    var color: Color {
        switch self {
        case .running: return Palette.green
        case .offline: return Palette.red
        case .starting, .stopping: return .orange
        case .unknown: return Palette.secondary
        }
    }
}

enum Hosting: String, Codable, CaseIterable, Identifiable {
    case fadehost, wispbyte, pterodactyl
    var id: String { rawValue }
    var title: String {
        switch self { case .fadehost: return "FadeHost"; case .wispbyte: return "Wispbyte"; case .pterodactyl: return "Pterodactyl" }
    }
}
struct Bot: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var panel: String
    var serverID: String
    var ramLimit: Double
    var cpuLimit: Double
    var reconnectCommand: String = ""
    var icon: String = "server.rack"
    var isDemo: Bool = false
    var provider: Hosting? = nil
    var photo: Data? = nil
    var readOnly: Bool? = nil
    var monitorURL: String? = nil
    var hosting: Hosting { provider ?? .pterodactyl }
    var canPower: Bool { isDemo || (hosting != .wispbyte && readOnly != true) }
    var canConsole: Bool { isDemo || hosting != .wispbyte }
    var isPanelOnly: Bool { !isDemo && hosting == .wispbyte && (monitorURL ?? "").isEmpty }
    static let demo = [
        Bot(name: "gaby", panel: "Demonstração", serverID: "", ramLimit: 1024, cpuLimit: 100, icon: "headphones", isDemo: true),
        Bot(name: "AFK-02", panel: "Demonstração", serverID: "", ramLimit: 1024, cpuLimit: 100, icon: "waveform", isDemo: true)
    ]
}
struct Snapshot {
    var state: BotState = .unknown
    var ram: Double? = nil
    var cpu: Double? = nil
    var seconds: Int? = nil
    var checked: Date? = nil
    var detail: String? = nil
    static func demo(_ index: Int) -> Snapshot {
        Snapshot(state: .running, ram: index == 0 ? 195 : 124, cpu: index == 0 ? 12 : 5,
                 seconds: index == 0 ? 222720 : 560400, checked: Date(), detail: nil)
    }
}
enum Power: String {
    case start, restart, stop
    var label: String {
        switch self {
        case .start: return "Iniciar"
        case .restart: return "Reiniciar"
        case .stop: return "Parar"
        }
    }
    var symbol: String {
        switch self {
        case .start: return "play.fill"
        case .restart: return "arrow.clockwise"
        case .stop: return "stop.fill"
        }
    }
    var color: Color {
        switch self {
        case .start: return Palette.green
        case .restart: return Palette.blue
        case .stop: return Palette.red
        }
    }
}
struct Event: Identifiable {
    let id = UUID()
    let date = Date()
    let bot: String
    let text: String
}

enum AppError: LocalizedError {
    case unsupported, invalidPanel, invalidID, invalidLimits, missingToken, keychain, badResponse(Int), badData, insecureSocket
    var errorDescription: String? {
        switch self {
        case .unsupported: return "Função indisponível nesta conexão. Use o painel oficial."
        case .invalidPanel: return "Informe o endereço HTTPS do painel, sem caminho, usuário ou senha."
        case .invalidID: return "Identificador do servidor inválido."
        case .invalidLimits: return "Informe limites numéricos de RAM e CPU."
        case .missingToken: return "Informe uma chave da API Client do painel."
        case .keychain: return "Não foi possível acessar as credenciais do iPhone."
        case .badResponse(let n):
            switch n {
            case 401,403: return "Chave inválida ou sem permissão (HTTP \(n))."
            case 404: return "Servidor ou API não encontrados (HTTP 404)."
            case 429: return "Limite de consultas atingido. Tente novamente mais tarde."
            default: return "O painel retornou HTTP \(n)."
            }
        case .badData: return "Resposta incompatível com a API esperada."
        case .insecureSocket: return "O console não forneceu uma conexão WSS segura."
        }
    }
}

enum Vault {
    private static let service = "com.vitor.botmanager.panel"
    private static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString]
    }
    static func save(_ value: String, id: UUID) throws {
        let data = Data(value.utf8)
        let q = query(id)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(q as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var new = q
            new[kSecValueData as String] = data
            new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(new as CFDictionary, nil) == errSecSuccess else { throw AppError.keychain }
        } else if status != errSecSuccess { throw AppError.keychain }
    }
    static func load(_ id: UUID) throws -> String {
        var q = query(id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw AppError.missingToken
        }
        return value
    }
    static func remove(_ id: UUID) { SecItemDelete(query(id) as CFDictionary) }
}
