import SwiftUI
import UserNotifications

@MainActor final class BotStore: ObservableObject {
    @Published private(set) var bots: [Bot] = []
    @Published private(set) var live: [UUID: Snapshot] = [:]
    @Published private(set) var events: [Event] = []
    @Published private(set) var busy = Set<UUID>()
    @Published var demoMode: Bool {
        didSet { UserDefaults.standard.set(demoMode, forKey: "demoMode"); resetDemo() }
    }
    @Published var notifications: Bool {
        didSet { UserDefaults.standard.set(notifications, forKey: "notifications") }
    }
    @Published var error: String?
    private let examples = Bot.demo
    private var refreshing = false
    var visibleBots: [Bot] { demoMode ? examples : bots }
    var online: Int { visibleBots.filter { snapshot($0).state == .running }.count }
    var offline: Int { visibleBots.filter { snapshot($0).state == .offline }.count }
    var other: Int { visibleBots.count - online - offline }
    var allOK: Bool { !visibleBots.isEmpty && online == visibleBots.count }
    init() {
        let d = UserDefaults.standard
        demoMode = d.object(forKey: "demoMode") as? Bool ?? true
        notifications = d.bool(forKey: "notifications")
        if let data = d.data(forKey: "bots"), let saved = try? JSONDecoder().decode([Bot].self, from: data) {
            bots = saved
        }
        resetDemo()
    }
    private func resetDemo() {
        for (i,b) in examples.enumerated() { live[b.id] = .demo(i) }
    }
    func snapshot(_ bot: Bot) -> Snapshot { live[bot.id] ?? Snapshot() }
    func record(_ bot: Bot, _ message: String) {
        events.insert(Event(bot: bot.name, text: message), at: 0)
        if events.count > 200 { events.removeLast(events.count - 200) }
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(bots) { UserDefaults.standard.set(data, forKey: "bots") }
    }
    func add(_ bot: Bot, token: String) async throws {
        // Confirm access before saving; never use an unverified credential later.
        let snap = try await fetch(bot, token: token)
        if !bot.isPanelOnly { try Vault.save(token, id: bot.id) }
        bots.append(bot)
        live[bot.id] = snap
        persist()
        demoMode = false
        record(bot, "Painel conectado")
    }
    private func fetch(_ bot: Bot, token: String? = nil) async throws -> Snapshot {
        switch bot.hosting {
        case .fadehost: return try await FadeAPI.detail(bot, token: token)
        case .wispbyte: return try await MonitorAPI.status(bot, token: token)
        case .pterodactyl: return try await PanelAPI(bot: bot, token: token).resources()
        }
    }
    func personalize(_ bot: Bot, name: String, photo: Data?) {
        guard let index = bots.firstIndex(where: { $0.id == bot.id }), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        bots[index].name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        bots[index].photo = photo
        persist()
    }
    func remove(_ bot: Bot) {
        guard !bot.isDemo, !busy.contains(bot.id) else { return }
        Vault.remove(bot.id)
        bots.removeAll { $0.id == bot.id }
        live.removeValue(forKey: bot.id)
        persist()
    }
    func refresh() async {
        guard !demoMode, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let current = bots
        for bot in current where !busy.contains(bot.id) {
            guard !Task.isCancelled else { return }
            let old = snapshot(bot)
            do {
                let snap = try await fetch(bot)
                guard bots.contains(where: { $0.id == bot.id }), !busy.contains(bot.id) else { continue }
                live[bot.id] = snap
                if old.checked != nil && old.state != snap.state {
                    record(bot, "Estado: \(snap.state.title)")
                    if old.state != .offline && snap.state == .offline && notifications {
                        let n = UNMutableNotificationContent()
                        n.title = "\(bot.name) está offline"
                        n.body = "O painel informou que o processo parou."
                        n.sound = .default
                        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: n, trigger: nil))
                    }
                }
            } catch {
                guard !Task.isCancelled, bots.contains(where: { $0.id == bot.id }), !busy.contains(bot.id) else { continue }
                live[bot.id] = Snapshot(state: .unknown, checked: old.checked, detail: error.localizedDescription)
                if old.state != .unknown { record(bot, "Sem resposta do painel") }
            }
        }
    }
    func power(_ bot: Bot, _ signal: Power) async {
        guard bot.canPower, !busy.contains(bot.id) else { return }
        busy.insert(bot.id)
        defer { busy.remove(bot.id) }
        if bot.isDemo {
            var snap = snapshot(bot)
            snap.state = signal == .stop ? .offline : .running
            snap.ram = signal == .stop ? 0 : 195
            snap.cpu = signal == .stop ? 0 : 12
            snap.seconds = 0
            snap.checked = Date()
            live[bot.id] = snap
            record(bot, "Simulação: \(signal.label)")
            return
        }
        do {
            if bot.hosting == .fadehost { try await FadeAPI.power(bot, signal) } else { try await PanelAPI(bot: bot).power(signal) }
            record(bot, "Comando enviado: \(signal.label)")
            live[bot.id] = Snapshot(state: signal == .stop ? .stopping : .starting, checked: Date(), detail: "Aguardando confirmação do painel")
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            do { live[bot.id] = try await fetch(bot) }
            catch { live[bot.id] = Snapshot(state: .unknown, detail: "Comando enviado; atualização indisponível.") }
        } catch { self.error = error.localizedDescription }
    }
    func reconnect(_ bot: Bot) async {
        guard bot.hosting == .pterodactyl, bot.canPower, !busy.contains(bot.id), !bot.isDemo, !bot.reconnectCommand.isEmpty else { return }
        busy.insert(bot.id)
        defer { busy.remove(bot.id) }
        do {
            try await PanelAPI(bot: bot).reconnect()
            record(bot, "Comando de reconexão enviado")
        } catch { self.error = error.localizedDescription }
    }
    func enableNotifications() async {
        do {
            notifications = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            if !notifications { error = "Notificações não autorizadas nos Ajustes do iPhone." }
        } catch { self.error = error.localizedDescription }
    }
}
