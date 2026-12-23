import SwiftUI
import Foundation

struct AddBotView: View {
    @ObservedObject var store: BotStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var panel = ""
    @State private var identifier = ""
    @State private var token = ""
    @State private var ram = "1024"
    @State private var cpu = "100"
    @State private var command = ""
    @State private var loading = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("Identificação") {
                    TextField("Nome do bot", text: $name)
                    TextField("https://painel.exemplo.com", text: $panel).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("ID do servidor (ex. a1b2c3d4)", text: $identifier).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Chave da API Client", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("Use a chave pessoal da API do painel, não o token do bot do Discord.").font(.footnote).foregroundStyle(Palette.secondary)
                }
                Section("Limites para o gráfico") {
                    TextField("RAM (MB)", text: $ram).keyboardType(.decimalPad)
                    TextField("CPU (%)", text: $cpu).keyboardType(.decimalPad)
                }
                Section("Reconexão de chamada (opcional)") {
                    TextField("Comando aceito pelo seu bot", text: $command).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("Deixe vazio caso o bot não aceite esse comando pelo console.").font(.footnote).foregroundStyle(Palette.secondary)
                }
                if let error { Section { Text(error).foregroundStyle(Palette.red) } }
                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            if loading { ProgressView() }
                            Text(loading ? "Verificando…" : "Testar e adicionar").fontWeight(.semibold)
                        }.frame(maxWidth: .infinity)
                    }.disabled(loading || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || token.isEmpty)
                }
            }
            .navigationTitle("Adicionar bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() }.disabled(loading) } }
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .interactiveDismissDisabled(loading)
        }.preferredColorScheme(.dark).tint(Palette.blue)
    }
    @MainActor private func save() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let url = try PanelAPI.normalize(panel)
            let id = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard PanelAPI.validID(id) else { throw AppError.invalidID }
            guard let r = Double(ram.replacingOccurrences(of: ",", with: ".")), r.isFinite, r > 0, r < 1e8,
                  let c = Double(cpu.replacingOccurrences(of: ",", with: ".")), c.isFinite, c > 0, c < 1e6 else { throw AppError.invalidLimits }
            let b = Bot(name: name.trimmingCharacters(in: .whitespacesAndNewlines), panel: url,
                        serverID: id, ramLimit: r, cpuLimit: c,
                        reconnectCommand: command.trimmingCharacters(in: .whitespacesAndNewlines))
            try await store.add(b, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
            token = ""
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct BotDetail: View {
    @ObservedObject var store: BotStore
    let bot: Bot
    @Environment(\.dismiss) private var dismiss
    @State private var pending: Power?
    @State private var showConfirm = false
    @State private var removeConfirm = false
    @State private var showConsole = false
    @State private var reconnectConfirm = false
    private var snap: Snapshot { store.snapshot(bot) }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        Avatar(bot: bot)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(bot.name).font(.largeTitle.bold())
                            StatusLabel(state: snap.state)
                        }
                        Spacer()
                    }
                    VStack(alignment: .leading, spacing: 11) {
                        detail("Tempo do processo", formatTime(snap.seconds))
                        Divider()
                        detail("Chamada do Discord", bot.isDemo ? "Simulada" : "Não monitorada")
                        Divider()
                        detail("Última consulta", snap.checked?.formatted(date: .omitted, time: .shortened) ?? "—")
                        if let message = snap.detail { Text(message).font(.caption).foregroundStyle(Palette.secondary) }
                    }.padding(15).panel()
                    UsagePanel(bot: bot, snapshot: snap, showName: false)
                    SectionTitle("Controles")
                    HStack(spacing: 8) {
                        ForEach([Power.start, .restart, .stop], id: \.rawValue) { action in
                            ActionTile(label: action.label, symbol: action.symbol, color: action.color) {
                                pending = action; showConfirm = true
                            }
                            .disabled(store.busy.contains(bot.id) || (action == .start && snap.state == .running) || (action != .start && snap.state == .offline))
                        }
                        ActionTile(label: "Logs", symbol: "doc.text", color: Palette.secondary) { showConsole = true }
                    }
                    if !bot.isDemo && !bot.reconnectCommand.isEmpty {
                        Button { reconnectConfirm = true } label: {
                            Label("Reconectar à chamada", systemImage: "arrow.triangle.2.circlepath")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.bordered).disabled(store.busy.contains(bot.id) || snap.state != .running)
                    }
                    if !bot.isDemo {
                        Text(bot.panel).font(.caption).foregroundStyle(Palette.secondary).textSelection(.enabled)
                        Button("Remover conexão", role: .destructive) { removeConfirm = true }.disabled(store.busy.contains(bot.id))
                    }
                    if bot.isDemo { Text("Este bot é fictício. Ações e métricas são exemplos.").font(.footnote).foregroundStyle(Palette.secondary) }
                }.padding(20)
            }.background(Palette.background)
                .navigationTitle("Detalhes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
                .sheet(isPresented: $showConsole) { ConsoleView(bot: bot) }
                .confirmationDialog("Confirmar ação", isPresented: $showConfirm, titleVisibility: .visible) {
                    if let action = pending { Button(action.label, role: action == .start ? nil : .destructive) { Task { await store.power(bot, action) } } }
                    Button("Cancelar", role: .cancel) {}
                } message: { Text(bot.isDemo ? "Ação simulada." : "O processo do bot será afetado.") }
                .alert("Remover \(bot.name)?", isPresented: $removeConfirm) {
                    Button("Remover", role: .destructive) { store.remove(bot); dismiss() }
                    Button("Cancelar", role: .cancel) {}
                } message: { Text("A conexão local e a chave serão apagadas. O bot não será desligado.") }
                .alert("Enviar reconexão?", isPresented: $reconnectConfirm) {
                    Button("Enviar") { Task { await store.reconnect(bot) } }
                    Button("Cancelar", role: .cancel) {}
                } message: { Text("O comando será enviado ao console. O resultado depende do próprio bot.") }
        }.preferredColorScheme(.dark).tint(Palette.blue)
    }
    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundStyle(Palette.secondary)
            Spacer(minLength: 10)
            Text(value).multilineTextAlignment(.trailing).monospacedDigit()
        }.font(.subheadline)
    }
}

@MainActor final class ConsoleFeed: ObservableObject {
    @Published var lines: [String] = []
    @Published var status = "Conectando…"
    private var task: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private struct Message: Codable {
        let event: String
        let args: [String?]?
    }
    func start(_ bot: Bot) {
        stop()
        lines = []
        if bot.isDemo {
            status = "Simulação"
            lines = ["[DEMO] Processo iniciado.", "[DEMO] Gateway conectado.", "[DEMO] Reconexão automática ativa.", "[DEMO] Aguardando eventos."]
            return
        }
        status = "Conectando…"
        task = Task { [weak self] in
            guard let self else { return }
            do { try await self.run(bot) }
            catch {
                guard !Task.isCancelled else { return }
                self.status = "Console indisponível"
                self.append(error.localizedDescription)
                self.socket?.cancel(with: .goingAway, reason: nil)
                self.socket = nil
            }
        }
    }
    func stop() {
        task?.cancel(); task = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
    }
    private func send(_ event: String, args: [String?], to ws: URLSessionWebSocketTask) async throws {
        let data = try JSONEncoder().encode(Message(event: event, args: args))
        try await ws.send(.string(String(decoding: data, as: UTF8.self)))
    }
    private func append(_ text: String) {
        let cleaned = text.replacingOccurrences(of: "\u{001B}\\[[0-?]*[ -/]*[@-~]", with: "", options: .regularExpression)
        lines.append(String(cleaned.prefix(4000)))
        if lines.count > 250 { lines.removeFirst(lines.count - 250) }
    }
    private func run(_ bot: Bot) async throws {
        let api = try PanelAPI(bot: bot)
        let creds = try await api.consoleCredentials()
        try Task.checkCancellation()
        let ws = try api.socket(creds)
        socket = ws
        ws.maximumMessageSize = 1_000_000
        ws.resume()
        try await send("auth", args: [creds.token], to: ws)
        while !Task.isCancelled {
            let value = try await ws.receive()
            try Task.checkCancellation()
            let data: Data
            switch value {
            case .data(let d): data = d
            case .string(let s): data = Data(s.utf8)
            @unknown default: continue
            }
            guard let message = try? JSONDecoder().decode(Message.self, from: data) else { continue }
            switch message.event {
            case "auth success":
                status = "Conectado"
                try await send("send logs", args: [nil], to: ws)
            case "console output", "install output":
                if let first = message.args?.first, let line = first { append(line) }
            case "token expiring", "token expired":
                let updated = try await api.consoleCredentials()
                guard updated.socket == creds.socket else { throw AppError.insecureSocket }
                try await send("auth", args: [updated.token], to: ws)
            case "jwt error", "daemon error":
                status = "Erro no console"
                append("O painel recusou ou interrompeu a sessão.")
                ws.cancel(with: .goingAway, reason: nil)
                socket = nil
                return
            default: break
            }
        }
    }
}

struct ConsoleView: View {
    let bot: Bot
    @StateObject private var feed = ConsoleFeed()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(feed.status).font(.caption.weight(.medium)).foregroundStyle(Palette.secondary)
                    Spacer()
                    Button { feed.start(bot) } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }.accessibilityLabel("Reconectar console")
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 7) {
                            if feed.lines.isEmpty { Text("Aguardando linhas do console…").foregroundStyle(Palette.secondary) }
                            ForEach(Array(feed.lines.enumerated()), id: \.offset) { _, line in
                                Text(line).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            }
                            Color.clear.frame(height: 1).id("end")
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    }.panel()
                    .onChange(of: feed.lines.last) { _ in proxy.scrollTo("end", anchor: .bottom) }
                }
                Text("As linhas ficam apenas nesta sessão do app.").font(.caption).foregroundStyle(Palette.secondary)
            }.padding(16).background(Palette.background)
                .navigationTitle("\(bot.name) • Console").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
                .onAppear { feed.start(bot) }.onDisappear { feed.stop() }
        }.preferredColorScheme(.dark).tint(Palette.blue)
    }
}
