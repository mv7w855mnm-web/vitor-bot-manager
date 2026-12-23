import SwiftUI
import Foundation

struct AddBotView: View {
    @ObservedObject var store: BotStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var provider: Hosting = .fadehost
    @State private var name = ""
    @State private var panel = ""
    @State private var identifier = ""
    @State private var token = ""
    @State private var ram = "1024"
    @State private var cpu = "100"
    @State private var command = ""
    @State private var monitor = ""
    @State private var readOnly = true
    @State private var loading = false
    @State private var error: String?
    @State private var apps: [FadeAPI.AppInfo] = []
    @State private var device: FadeAPI.Device?
    @State private var authTask: Task<Void, Never>?
    var body: some View {
        NavigationStack {
            Form {
                Section("Hospedagem") {
                    Picker("Hospedagem", selection: $provider) {
                        ForEach(Hosting.allCases) { Text($0.title).tag($0) }
                    }.disabled(loading)
                    TextField("Nome do bot", text: $name)
                }
                if provider == .fadehost {
                    Section("Conta FadeHost") {
                        Button("Conectar pelo painel oficial") { connectFade() }.disabled(loading)
                        if let device {
                            Text("Código: \(device.code)").font(.headline.monospaced())
                            Button("Abrir página de autorização") { openURL(device.verification_url) }
                            Button("Cancelar autorização", role: .cancel) { authTask?.cancel(); authTask = nil; self.device = nil; loading = false }
                        }
                        SecureField("Token de acesso FadeHost (alternativo)", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Buscar meus servidores") { Task { await listFade() } }.disabled(loading || token.isEmpty)
                        if !apps.isEmpty {
                            Picker("Servidor", selection: $identifier) {
                                Text("Selecione").tag("")
                                ForEach(apps) { Text($0.name).tag($0.id) }
                            }
                            .onChange(of: identifier) { id in
                                if let app = apps.first(where: { $0.id == id }) {
                                    if name.isEmpty { name = app.name }
                                    if let n = app.mem_limit_mb ?? app.memoryMb, n.isFinite, n > 0 { ram = String(n) }
                                }
                            }
                        } else { TextField("ID bot_…", text: $identifier).textInputAutocapitalization(.never).autocorrectionDisabled() }
                        Toggle("Somente leitura", isOn: $readOnly)
                        Text("Autorize apenas leitura para monitorar. Controle requer permissão de gerenciamento. Não use o token do Discord.").font(.footnote)
                    }
                } else if provider == .wispbyte {
                    Section("Wispbyte") {
                        Text("A API antiga foi desativada. Acesse o painel oficial para status, console e comandos.")
                        Link("Abrir painel oficial", destination: URL(string: "https://wispbyte.com/client")!)
                        Text("Opcional: se já possuir um monitor HTTPS próprio, informe o endpoint e sua chave. Não é necessário instalar nada no servidor para salvar o acesso ao painel.").font(.footnote)
                        TextField("URL do monitor (opcional)", text: $monitor).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        if !monitor.isEmpty { SecureField("Chave do monitor", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled() }
                    }
                } else {
                    Section("Painel Pterodactyl") {
                        TextField("https://painel.exemplo.com", text: $panel).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("ID do servidor", text: $identifier).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Chave da API Client", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Toggle("Somente leitura", isOn: $readOnly)
                        TextField("Comando de reconexão (opcional)", text: $command).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                if provider != .wispbyte || !monitor.isEmpty {
                    Section("Limites para o gráfico") {
                        TextField("RAM (MB)", text: $ram).keyboardType(.decimalPad)
                        TextField("CPU (%)", text: $cpu).keyboardType(.decimalPad)
                    }
                }
                if let error { Section { Text(error).foregroundStyle(Palette.red) } }
                Section {
                    Button { Task { await save() } } label: {
                        HStack { if loading { ProgressView() }; Text(provider == .wispbyte && monitor.isEmpty ? "Salvar acesso ao painel" : "Testar e adicionar").fontWeight(.semibold) }.frame(maxWidth: .infinity)
                    }.disabled(loading || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (provider != .wispbyte && (identifier.isEmpty || token.isEmpty)) || (provider == .wispbyte && !monitor.isEmpty && token.isEmpty))
                }
            }
            .navigationTitle("Adicionar bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { authTask?.cancel(); dismiss() } } }
            .onChange(of: provider) { _ in token = ""; identifier = ""; apps = []; readOnly = true; error = nil }
            .onDisappear { authTask?.cancel() }
            .scrollContentBackground(.hidden).background(Palette.background)
        }.preferredColorScheme(.dark).tint(Palette.blue)
    }
    @MainActor private func connectFade() {
        loading = true; error = nil; token = ""; apps = []
        authTask = Task {
            defer { loading = false; device = nil }
            do {
                let d = try await FadeAPI.beginDevice()
                try Task.checkCancellation()
                device = d
                openURL(d.verification_url)
                let end = Date().addingTimeInterval(Double(min(900, max(30, d.expires_in ?? 900))))
                while Date() < end {
                    try await Task.sleep(nanoseconds: UInt64(min(30, max(5, d.interval ?? 5))) * 1_000_000_000)
                    let a: FadeAPI.Approval
                    do { a = try await FadeAPI.poll(d) } catch AppError.badResponse(429) { continue }
                    switch a.status {
                    case "approved":
                        guard let key = a.token else { throw AppError.badData }
                        token = key; readOnly = a.scope != "manage"
                        apps = try await FadeAPI.list(key)
                        return
                    case "denied", "expired", "used": throw AppError.missingToken
                    default: break
                    }
                }
                throw AppError.missingToken
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
    @MainActor private func listFade() async {
        loading = true; error = nil; defer { loading = false }
        do { apps = try await FadeAPI.list(token.trimmingCharacters(in: .whitespacesAndNewlines)); if apps.isEmpty { error = "Nenhum servidor retornado." } }
        catch { self.error = error.localizedDescription }
    }
    @MainActor private func save() async {
        loading = true; error = nil; defer { loading = false }
        do {
            let r = Double(ram.replacingOccurrences(of: ",", with: ".")) ?? 0
            let c = Double(cpu.replacingOccurrences(of: ",", with: ".")) ?? 0
            guard r.isFinite, r > 0, r < 1e8, c.isFinite, c > 0, c < 1e6 else { throw AppError.invalidLimits }
            let url: String
            switch provider {
            case .fadehost: url = FadeAPI.origin
            case .wispbyte: url = "https://wispbyte.com/client"
            case .pterodactyl: url = try PanelAPI.normalize(panel)
            }
            let id = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
            if provider != .wispbyte { guard PanelAPI.validID(id) else { throw AppError.invalidID } }
            let monitorURL = monitor.trimmingCharacters(in: .whitespacesAndNewlines)
            if provider == .wispbyte && !monitorURL.isEmpty { _ = try MonitorAPI.endpoint(monitorURL) }
            let b = Bot(name: name.trimmingCharacters(in: .whitespacesAndNewlines), panel: url, serverID: id,
                        ramLimit: r, cpuLimit: c, reconnectCommand: provider == .pterodactyl ? command : "",
                        provider: provider, readOnly: provider == .wispbyte || readOnly,
                        monitorURL: provider == .wispbyte && !monitorURL.isEmpty ? monitorURL : nil)
            try await store.add(b, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
            token = ""; dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct BotDetail: View {
    @ObservedObject var store: BotStore
    let originalBot: Bot
    init(store: BotStore, bot: Bot) { self.store = store; originalBot = bot }
    private var bot: Bot { store.bots.first(where: { $0.id == originalBot.id }) ?? originalBot }
    @State private var showEdit = false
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
                    if !bot.isDemo {
                        Button { showEdit = true } label: { Label("Personalizar bot", systemImage: "pencil") }.buttonStyle(.bordered)
                        if bot.hosting == .wispbyte {
                            Link(destination: URL(string: "https://wispbyte.com/client")!) { Label("Abrir painel Wispbyte", systemImage: "safari").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.borderedProminent)
                        }
                    }
                    SectionTitle("Controles")
                    HStack(spacing: 8) {
                        ForEach([Power.start, .restart, .stop], id: \.rawValue) { action in
                            ActionTile(label: action.label, symbol: action.symbol, color: action.color) {
                                pending = action; showConfirm = true
                            }
                            .disabled(!bot.canPower || store.busy.contains(bot.id) || (action == .start && snap.state == .running) || (action != .start && snap.state == .offline))
                        }
                        ActionTile(label: "Logs", symbol: "doc.text", color: Palette.secondary) { showConsole = true }.disabled(!bot.canConsole)
                    }
                    if !bot.isDemo && bot.hosting == .pterodactyl && bot.canPower && !bot.reconnectCommand.isEmpty {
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
                .sheet(isPresented: $showEdit) { PersonalizeView(store: store, bot: bot) }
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
            do {
                if bot.hosting == .fadehost {
                    while !Task.isCancelled {
                        self.lines = try await FadeAPI.logs(bot)
                        self.status = "FadeHost • atualização periódica"
                        try await Task.sleep(nanoseconds: 10_000_000_000)
                    }
                } else if bot.hosting == .wispbyte {
                    self.status = "Use o painel oficial Wispbyte"
                } else { try await self.run(bot) }
            }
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

import UIKit
struct PersonalizeView: View {
    @ObservedObject var store: BotStore
    let bot: Bot
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var photo: Data?
    @State private var showPhoto = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("Nome e foto") {
                    TextField("Nome do bot", text: $name)
                    if let photo, let image = UIImage(data: photo) {
                        Image(uiImage: image).resizable().scaledToFit().frame(height: 100).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Button { showPhoto = true } label: { Label("Escolher foto", systemImage: "photo") }
                    Button("Remover foto", role: .destructive) { photo = nil }
                    if let error { Text(error).foregroundStyle(Palette.red) }
                }
                Button("Salvar") { store.personalize(bot, name: name, photo: photo); dismiss() }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.navigationTitle("Personalizar")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
                .onAppear { name = bot.name; photo = bot.photo }
                .sheet(isPresented: $showPhoto) {
                    PhotoLibraryPicker { image in
                        guard let image, image.size.width > 0, image.size.height > 0 else { return }
                        let size = CGSize(width: 180, height: 180)
                        let ratio = max(size.width / image.size.width, size.height / image.size.height)
                        let scaled = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
                        let resized = UIGraphicsImageRenderer(size: size).image { _ in
                            image.draw(in: CGRect(x: (size.width-scaled.width)/2, y: (size.height-scaled.height)/2, width: scaled.width, height: scaled.height))
                        }
                        photo = resized.jpegData(compressionQuality: 0.75)
                    }
                }
        }.preferredColorScheme(.dark)
    }
}
struct PhotoLibraryPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    var selected: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: PhotoLibraryPicker
        init(parent: PhotoLibraryPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.selected(info[.originalImage] as? UIImage); parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
