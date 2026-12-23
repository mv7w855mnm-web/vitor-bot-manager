import SwiftUI
import UIKit
import UserNotifications

final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

enum Palette {
    static let background = Color(red: 0.036, green: 0.042, blue: 0.052)
    static let surface = Color(red: 0.078, green: 0.088, blue: 0.106)
    static let inset = Color(red: 0.106, green: 0.119, blue: 0.145)
    static let border = Color(red: 0.22, green: 0.24, blue: 0.29)
    static let secondary = Color(red: 0.74, green: 0.77, blue: 0.82)
    static let blue = Color(red: 0.04, green: 0.56, blue: 1)
    static let green = Color(red: 0.12, green: 0.86, blue: 0.36)
    static let red = Color(red: 1, green: 0.31, blue: 0.35)
}

@main struct VitorBotManagerApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var notificationDelegate
    @StateObject private var store = BotStore()
    var body: some Scene {
        WindowGroup { Dashboard(store: store).preferredColorScheme(.dark) }
    }
}

enum Tab: String, CaseIterable {
    case home = "Início", bots = "Bots", logs = "Logs", settings = "Ajustes"
    var icon: String {
        switch self {
        case .home: return "house"
        case .bots: return "server.rack"
        case .logs: return "doc.text"
        case .settings: return "gearshape"
        }
    }
}
enum ScreenSheet: Identifiable {
    case add, details(Bot), console(Bot), activity
    var id: String {
        switch self {
        case .add: return "add"
        case .details(let bot): return "detail-\(bot.id)"
        case .console(let bot): return "console-\(bot.id)"
        case .activity: return "activity"
        }
    }
}
struct Confirmation: Identifiable {
    let bot: Bot
    let action: Power
    var id: String { "\(bot.id)-\(action.rawValue)" }
}
struct Dashboard: View {
    @ObservedObject var store: BotStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = Tab.home
    @State private var sheet: ScreenSheet?
    @State private var confirmation: Confirmation?
    @StateObject private var updater = UpdateService()

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    if store.demoMode {
                        HStack(spacing: 7) {
                            Image(systemName: "info.circle")
                            Text("Modo demonstração • dados simulados")
                            Spacer(minLength: 0)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Palette.secondary)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 10)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
                    }
                    switch tab {
                    case .home: home
                    case .bots: bots
                    case .logs: logs
                    case .settings: settings
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: 540)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await store.refresh() }
            tabBar
        }
        .background(Palette.background.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(Palette.blue)
        .sheet(item: $sheet) { value in
            switch value {
            case .add: AddBotView(store: store)
            case .details(let bot): BotDetail(store: store, bot: bot)
            case .console(let bot): ConsoleView(bot: bot)
            case .activity: NavigationStack { ActivityList(events: store.events).navigationTitle("Atividade").toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { sheet = nil } } } }.preferredColorScheme(.dark)
            }
        }
        .alert(item: $confirmation) { prompt in
            Alert(title: Text("\(prompt.action.label) \(prompt.bot.name)?"),
                  message: Text(prompt.bot.isDemo ? "Esta ação será apenas simulada." : "O processo do bot será afetado e poderá sair da chamada."),
                  primaryButton: .destructive(Text(prompt.action.label)) { Task { await store.power(prompt.bot, prompt.action) } },
                  secondaryButton: .cancel(Text("Cancelar")))
        }
        .alert("Aviso", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if updater.lastChecked == nil { await updater.check() }
            while !Task.isCancelled {
                await store.refresh()
                do { try await Task.sleep(nanoseconds: UInt64(updater.refreshSeconds) * 1_000_000_000) } catch { break }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 15) {
            Image(systemName: "server.rack")
                .font(.system(size: 34, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Palette.secondary)
                .frame(width: 46)
            Text("Vitor\nBot Manager")
                .font(.system(size: 23, weight: .bold))
                .lineSpacing(0)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { sheet = .activity } label: {
                Image(systemName: "bell").font(.system(size: 24, weight: .medium)).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Atividade e avisos")
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var home: some View {
        Group {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Olá, Vitor").font(.system(size: 30, weight: .bold))
                    Text(store.visibleBots.isEmpty ? "Adicione seu primeiro bot" : store.allOK ? "Seus bots estão online" : "Acompanhe seus bots")
                        .font(.subheadline).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 4)
                if store.allOK {
                    Label("Tudo ok", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.green)
                        .padding(.horizontal, 11).padding(.vertical, 12)
                        .background(Palette.green.opacity(0.095), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            if let announcement = updater.announcement, !announcement.isEmpty {
                Text(announcement).font(.footnote).foregroundStyle(Palette.secondary).padding(12).frame(maxWidth: .infinity, alignment: .leading).panel()
            }
            HStack(spacing: 12) {
                SummaryTile(icon: "server.rack", count: store.online, label: "Online", active: true)
                SummaryTile(icon: "wifi.slash", count: store.offline, label: "Offline", active: false)
            }
            if store.other > 0 {
                Label("\(store.other) em transição ou sem sinal", systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(Palette.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Bots")
                if store.visibleBots.isEmpty { emptyBots }
                ForEach(store.visibleBots) { bot in
                    Button { sheet = .details(bot) } label: {
                        HStack(spacing: 12) {
                            Avatar(bot: bot)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(bot.name).font(.headline)
                                if !bot.isDemo { Text(bot.hosting.title).font(.caption).foregroundStyle(Palette.secondary) }
                                StatusLabel(state: store.snapshot(bot).state)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.headline).foregroundStyle(Palette.secondary)
                        }
                        .padding(13)
                        .panel()
                    }.buttonStyle(.plain)
                }
            }
            if !store.visibleBots.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Monitoramento")
                    if store.visibleBots.count > 1 {
                        Text("Recursos por bot").font(.caption).foregroundStyle(Palette.secondary)
                    }
                    ForEach(store.visibleBots) { bot in
                        UsagePanel(bot: bot, snapshot: store.snapshot(bot), showName: store.visibleBots.count > 1)
                    }
                }
            }
        }
    }

    private var bots: some View {
        Group {
            HStack {
                SectionTitle("Bots (\(store.visibleBots.count))", large: true)
                Spacer()
                Button { sheet = .add } label: {
                    Image(systemName: "plus").font(.title2.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(Palette.inset, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("Adicionar bot")
            }
            if store.visibleBots.isEmpty { emptyBots }
            ForEach(store.visibleBots) { bot in
                VStack(alignment: .leading, spacing: 15) {
                    Button { sheet = .details(bot) } label: {
                        HStack(spacing: 12) {
                            Avatar(bot: bot)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(bot.name).font(.title3.bold()).lineLimit(1)
                                StatusLabel(state: store.snapshot(bot).state)
                            }
                            Spacer(minLength: 5)
                            Text(formatTime(store.snapshot(bot).seconds))
                                .font(.footnote.weight(.medium)).monospacedDigit()
                                .padding(.horizontal, 9).padding(.vertical, 8)
                                .background(Palette.inset, in: Capsule())
                        }
                    }.buttonStyle(.plain)
                    HStack(spacing: 7) {
                        ForEach([Power.start, .restart, .stop], id: \.rawValue) { action in
                            ActionTile(label: action.label, symbol: action.symbol, color: action.color) {
                                confirmation = Confirmation(bot: bot, action: action)
                            }
                            .disabled(!bot.canPower || store.busy.contains(bot.id) || (action == .start && store.snapshot(bot).state == .running) || (action != .start && store.snapshot(bot).state == .offline))
                        }
                        ActionTile(label: "Logs", symbol: "doc.text", color: Palette.secondary) { sheet = .console(bot) }.disabled(!bot.canConsole)
                    }
                    if !bot.isDemo && bot.hosting == .wispbyte {
                        Link("Abrir painel Wispbyte", destination: URL(string: "https://wispbyte.com/client")!).font(.subheadline)
                    }
                    if let message = store.snapshot(bot).detail {
                        Text(message).font(.caption).foregroundStyle(Palette.secondary)
                    }
                }
                .padding(13)
                .panel()
            }
            if !store.visibleBots.isEmpty {
                SectionTitle("Uso dos bots")
                ForEach(store.visibleBots) { bot in UsagePanel(bot: bot, snapshot: store.snapshot(bot), showName: true) }
            }
        }
    }
    private var emptyBots: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nenhum bot conectado").font(.headline)
            Text("Adicione um painel compatível para consultar e controlar seu bot.").font(.subheadline).foregroundStyle(Palette.secondary)
            Button("Adicionar bot") { sheet = .add }.buttonStyle(.borderedProminent)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).panel()
    }
    private var logs: some View {
        Group {
            SectionTitle("Logs", large: true)
            Text("Selecione um bot para abrir o console.").foregroundStyle(Palette.secondary).font(.subheadline)
            ForEach(store.visibleBots.filter { $0.canConsole }) { bot in
                Button { sheet = .console(bot) } label: {
                    HStack(spacing: 12) {
                        Avatar(bot: bot)
                        VStack(alignment: .leading, spacing: 4) { Text(bot.name).font(.headline); Text("Console").font(.caption).foregroundStyle(Palette.secondary) }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Palette.secondary)
                    }.padding(12).panel()
                }.buttonStyle(.plain)
            }
            SectionTitle("Atividade do aplicativo")
            ActivityList(events: store.events)
        }
    }
    private var settings: some View {
        Group {
            SectionTitle("Ajustes", large: true)
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Modo demonstração", isOn: $store.demoMode)
                Text("Dados fictícios, sem comandos enviados para suas hospedagens.").font(.caption).foregroundStyle(Palette.secondary)
                Divider()
                Toggle("Avisos de bot offline", isOn: Binding(get: { store.notifications }, set: { enabled in
                    if enabled { Task { await store.enableNotifications() } } else { store.notifications = false }
                }))
                Text("Avisos locais enquanto o aplicativo monitora os bots em primeiro plano.").font(.caption).foregroundStyle(Palette.secondary)
            }.padding(16).panel()
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Conexões")
                Button { sheet = .add } label: { Label("Adicionar bot", systemImage: "plus.circle").frame(minHeight: 44) }
                ForEach(store.bots) { bot in
                    Divider()
                    Button { sheet = .details(bot) } label: {
                        HStack { Text(bot.name); Spacer(); Image(systemName: "chevron.right") }.frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
                Text("As chaves são armazenadas no Chaves do iPhone. Nenhuma chave do Discord é solicitada.").font(.caption).foregroundStyle(Palette.secondary)
            }.padding(16).panel()
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Atualizações")
                Text("Versão instalada: \(UpdateService.currentVersion)").foregroundStyle(Palette.secondary)
                Button { Task { await updater.check() } } label: {
                    Label(updater.checking ? "Verificando…" : "Verificar atualizações", systemImage: "arrow.triangle.2.circlepath")
                }.disabled(updater.checking)
                Text(updater.status).font(.caption).foregroundStyle(Palette.secondary)
                if let manifest = updater.manifest {
                    Text("Versão disponível: \(manifest.version)").font(.headline)
                    Text(manifest.notes).font(.subheadline)
                    if updater.hasUpdate, let url = updater.downloadURL {
                        Link(destination: url) { Label("Baixar novo IPA", systemImage: "arrow.down.circle").frame(minHeight: 44) }
                        Text("A instalação requer assinatura pelo Sideloadly ou ferramenta compatível.").font(.caption)
                    }
                }
                Link("Histórico de versões no GitHub", destination: URL(string: "https://github.com/mv7w855mnm-web/vitor-bot-manager/tree/updates")!)
                Text("Intervalo de monitoramento: \(updater.refreshSeconds)s").font(.caption)
            }.padding(16).panel()
            Text("iOS 16 ou superior").font(.caption).foregroundStyle(Palette.secondary)
        }
    }
    private var tabBar: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Palette.border).frame(height: 1)
            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button { tab = item } label: {
                        VStack(spacing: 5) {
                            Image(systemName: item.icon).font(.system(size: 24, weight: tab == item ? .semibold : .regular))
                            Text(item.rawValue).font(.caption.weight(tab == item ? .semibold : .regular))
                        }
                        .foregroundStyle(tab == item ? Palette.blue : Palette.secondary)
                        .frame(maxWidth: .infinity, minHeight: 59)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }.padding(.horizontal, 8)
        }.background(Palette.background.ignoresSafeArea(edges: .bottom))
    }
}

extension View {
    func panel(stroke: Color = Palette.border) -> some View {
        background(Palette.surface, in: RoundedRectangle(cornerRadius: 15))
            .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(stroke, lineWidth: 1) }
    }
}
struct SectionTitle: View {
    let title: String
    var large: Bool = false
    init(_ title: String, large: Bool = false) { self.title = title; self.large = large }
    var body: some View { Text(title).font(large ? .title.bold() : .title2.bold()).accessibilityAddTraits(.isHeader) }
}
struct Avatar: View {
    let bot: Bot
    var body: some View {
        Group {
            if let data = bot.photo, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: bot.icon).font(.system(size: 23, weight: .medium))
                    .foregroundStyle(bot.icon == "headphones" ? .white : Palette.blue)
            }
        }.frame(width: 48, height: 48)
            .background(bot.icon == "headphones" ? Color(red: 0.19, green: 0.23, blue: 0.31) : Palette.blue.opacity(0.13), in: Circle())
            .clipShape(Circle())
            .overlay { Circle().strokeBorder(Palette.border, lineWidth: 1) }
            .accessibilityHidden(true)
    }
}
struct StatusLabel: View {
    let state: BotState
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(state.color).frame(width: 9, height: 9)
            Text(state.title).font(.subheadline.weight(.medium))
        }.foregroundStyle(state.color)
    }
}
struct SummaryTile: View {
    let icon: String
    let count: Int
    let label: String
    let active: Bool
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 28, weight: .medium)).foregroundStyle(Palette.secondary).accessibilityHidden(true)
            Text("\(count)").font(.system(size: 31, weight: .bold)).monospacedDigit()
            Text(label).font(.subheadline.weight(.medium))
        }
        .frame(maxWidth: .infinity, minHeight: 112)
        .padding(.vertical, 7)
        .panel(stroke: active ? Palette.green.opacity(0.65) : Palette.border)
    }
}
struct ActionTile: View {
    let label: String
    let symbol: String
    let color: Color
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 19, weight: .semibold)).foregroundStyle(color)
                Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 57)
            .background(Palette.inset, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.42)
        }.buttonStyle(.plain)
    }
}
struct UsagePanel: View {
    let bot: Bot
    let snapshot: Snapshot
    var showName: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if showName { Text(bot.name).font(.headline) }
            Metric(label: "RAM", value: snapshot.ram, limit: bot.ramLimit, suffix: "MB")
            Divider()
            Metric(label: "CPU", value: snapshot.cpu, limit: bot.cpuLimit, suffix: "%")
        }.padding(15).panel()
    }
}
struct Metric: View {
    let label: String
    let value: Double?
    let limit: Double
    let suffix: String
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(label).font(.subheadline.bold())
                Spacer()
                Text(value.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) \(suffix)" } ?? "—")
                    .font(.subheadline).monospacedDigit()
                if suffix == "MB", limit > 0 { Text("/ \(Int(limit)) MB").font(.caption).foregroundStyle(Palette.secondary) }
            }
            GeometryReader { proxy in
                Capsule().fill(Palette.inset)
                    .overlay(alignment: .leading) {
                        if let value, value.isFinite, limit.isFinite, limit > 0 {
                            Capsule().fill(Palette.blue).frame(width: proxy.size.width * CGFloat(max(0, min(1, value / limit))))
                        }
                    }
            }.frame(height: 10)
        }
    }
}
struct ActivityList: View {
    let events: [Event]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if events.isEmpty {
                Text("Nenhuma atividade registrada nesta sessão.").font(.subheadline).foregroundStyle(Palette.secondary).padding(14)
            }
            ForEach(events) { event in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(event.bot).font(.headline)
                        Text(event.text).font(.subheadline).foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                    Text(event.date, style: .time).font(.caption).foregroundStyle(Palette.secondary).monospacedDigit()
                }.padding(14)
                if event.id != events.last?.id { Divider().padding(.horizontal, 14) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }
}
func formatTime(_ seconds: Int?) -> String {
    guard let seconds, seconds >= 0 else { return "—" }
    return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
}

struct UpdateManifest: Codable {
    let version: String
    let notes: String
    let file: String
    let refreshSeconds: Int?
    let announcement: String?
}
@MainActor final class UpdateService: ObservableObject {
    static let currentVersion = "1.1"
    static let manifestURL = URL(string: "https://raw.githubusercontent.com/mv7w855mnm-web/vitor-bot-manager/updates/update.json")!
    @Published private(set) var manifest: UpdateManifest?
    @Published private(set) var status = "Verificação pendente"
    @Published private(set) var checking = false
    @Published private(set) var lastChecked: Date?
    var refreshSeconds: Int { min(120, max(20, manifest?.refreshSeconds ?? 20)) }
    var announcement: String? { manifest?.announcement.map { String($0.prefix(300)) } }
    var hasUpdate: Bool { manifest.map { Self.compare($0.version, Self.currentVersion) == .orderedDescending } ?? false }
    var downloadURL: URL? {
        guard let f = manifest?.file, f.range(of: "^VitorBotManager-[0-9]+(\\.[0-9]+){1,2}\\.ipa$", options: .regularExpression) != nil else { return nil }
        return URL(string: "https://github.com/mv7w855mnm-web/vitor-bot-manager/raw/updates/" + f)
    }
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(rhs, options: .numeric)
    }
    func check() async {
        guard !checking else { return }
        checking = true; defer { checking = false; lastChecked = Date() }
        do {
            var req = URLRequest(url: Self.manifestURL); req.timeoutInterval = 12; req.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await FadeAPI.session.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 32_000 else { throw AppError.badData }
            let value = try JSONDecoder().decode(UpdateManifest.self, from: data)
            guard value.version.range(of: "^[0-9]{1,4}(\\.[0-9]{1,4}){1,2}$", options: .regularExpression) != nil,
                  value.file == "VitorBotManager-\(value.version).ipa", value.notes.count <= 4000 else { throw AppError.badData }
            manifest = value
            status = hasUpdate ? "Nova versão disponível" : "Você está atualizado"
        } catch { status = "Não foi possível verificar agora. Tente novamente."; }
    }
}
