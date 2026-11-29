import AppKit
import SwiftUI

struct McpSettingsPane: View {
    private enum PendingAction: Identifiable {
        case regenerate, revoke
        var id: Self { self }
    }

    private let access = McpAccess()

    @AppStorage("mcpServerPath") private var serverPath = ""
    @State private var key: String?
    @State private var showKey = false
    @State private var enableWrite = false
    @State private var message: String?
    @State private var pending: PendingAction?

    var body: some View {
        Form {
            Section("Chave de acesso") {
                if let key {
                    HStack {
                        Group {
                            if showKey {
                                Text(key).textSelection(.enabled)
                            } else {
                                Text(String(repeating: "•", count: 24))
                            }
                        }
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)

                        Spacer()

                        Button(showKey ? "Ocultar" : "Mostrar") { showKey.toggle() }
                        Button("Copiar") { copy(key, label: "Chave copiada") }
                    }

                    HStack {
                        Button("Gerar nova chave…") { pending = .regenerate }
                        Button("Revogar acesso", role: .destructive) { pending = .revoke }
                        Spacer()
                        Label("Acesso MCP ativo", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.green)
                    }
                } else {
                    HStack {
                        Button("Gerar chave") { generate() }
                            .buttonStyle(.borderedProminent)
                        Spacer()
                        Label("Acesso MCP desativado", systemImage: "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(
                    "Sem uma chave válida o servidor MCP não responde. A chave fica no Chaves do macOS; o servidor só vê o hash dela. Revogar bloqueia o acesso imediatamente, mesmo com o cliente aberto."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                if let message {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }

            if let key {
                Section("Configurar o cliente") {
                    HStack {
                        TextField(
                            McpAccess.bundledServerPath() ?? "Caminho do mcp-server/src/index.js",
                            text: $serverPath
                        )
                        .textFieldStyle(.roundedBorder)
                        Button("Escolher…") { chooseServer() }
                    }

                    if effectivePath.isEmpty {
                        Label(
                            "Informe o caminho de mcp-server/src/index.js para liberar os botões de copiar.",
                            systemImage: "info.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                    } else if trimmedPath.isEmpty {
                        Text("Usando o servidor que acompanha o app. Preencha o campo só para usar outro.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("Incluir ferramentas de escrita (renomear e Lixeira)", isOn: $enableWrite)

                    if enableWrite {
                        Label(
                            "O cliente poderá renomear e mover reuniões para a Lixeira, sempre com o PontoGrava fechado.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                    }

                    HStack {
                        Button("Copiar comando do Claude Code") {
                            copy(
                                McpAccess.claudeCommand(key: key, serverPath: effectivePath, enableWrite: enableWrite),
                                label: "Comando copiado"
                            )
                        }
                        Button("Copiar JSON (.mcp.json)") {
                            copy(
                                McpAccess.jsonConfig(key: key, serverPath: effectivePath, enableWrite: enableWrite),
                                label: "JSON copiado"
                            )
                        }
                    }
                    .disabled(effectivePath.isEmpty)

                    Text(
                        "O que você copia contém a chave. Cole direto no cliente e não compartilhe. A área de transferência é limpa após 60 segundos."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            if let key {
                Section("Configurar pelo chat") {
                    Button("Copiar prompt para o agente") {
                        copy(
                            McpAccess.agentPrompt(key: key, serverPath: effectivePath, enableWrite: enableWrite),
                            label: "Prompt copiado"
                        )
                    }
                    .disabled(effectivePath.isEmpty)

                    Text(
                        "Cole no chat do seu agente de IA (Claude Code, Codex etc.) e ele configura o MCP sozinho. O prompt traz a chave: ao colar, ela é enviada ao provedor desse chat. Se não quiser isso, use o comando acima direto no terminal."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            if let key {
                McpRemoteSection(key: key)
            }

            Section("O que o servidor expõe") {
                Text(
                    "Transcrições, resumos e reports semanais, sempre como dado não confiável. Nunca expõe áudio nem IDs do Discord."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 12)
        .onAppear { key = access.currentKey() }
        .confirmationDialog(
            pending == .revoke ? "Revogar o acesso MCP?" : "Gerar uma nova chave?",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible
        ) {
            if pending == .revoke {
                Button("Revogar", role: .destructive) { revoke() }
            } else {
                Button("Gerar nova chave", role: .destructive) { generate() }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Clientes configurados com a chave atual deixarão de funcionar.")
        }
    }

    private var trimmedPath: String { serverPath.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Caminho digitado ou, se vazio, o servidor que acompanha o app.
    private var effectivePath: String { trimmedPath.isEmpty ? (McpAccess.bundledServerPath() ?? "") : trimmedPath }

    private func generate() {
        do {
            key = try access.generate()
            showKey = false
            message = "Chave gerada. Copie o comando e configure o cliente."
        } catch {
            message = error.localizedDescription
        }
    }

    private func revoke() {
        McpHttpServer.shared.stop() // sem chave não há o que servir
        access.revoke()
        key = nil
        showKey = false
        message = "Acesso revogado."
    }

    private func chooseServer() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Escolha o arquivo mcp-server/src/index.js"
        if panel.runModal() == .OK, let url = panel.url { serverPath = url.path }
    }

    private func copy(_ text: String, label: String) {
        copyClearingLater(text)
        message = label
    }
}

/// Copia para a área de transferência e limpa depois de 60 s, se ninguém copiou outra coisa.
private func copyClearingLater(_ text: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
    let count = pasteboard.changeCount
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
        if pasteboard.changeCount == count { pasteboard.clearContents() }
    }
}

/// Servidor HTTPS para agentes em outras máquinas. Só leitura; liga só por clique.
private struct McpRemoteSection: View {
    let key: String

    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var server = McpHttpServer.shared
    @AppStorage("mcpHttpPort") private var port = 8443
    @AppStorage(McpHttpServer.autoStartKey) private var autoStart = false
    @AppStorage("mcpRemoteMode") private var modeRaw = McpHttpServer.Mode.tunnel.rawValue
    @AppStorage(McpNgrok.domainKey) private var ngrokDomain = ""
    @State private var tokenInput = ""
    @State private var hasToken = false
    @State private var names: [String] = []
    @State private var host = ""
    @State private var message: String?
    @State private var confirmRegenerate = false

    private let tls = McpTls()
    private let ngrok = McpNgrok()

    private var mode: McpHttpServer.Mode { McpHttpServer.Mode(rawValue: modeRaw) ?? .tunnel }
    private var isTunnel: Bool { mode == .tunnel }
    /// Endereço base do servidor (sem /mcp): URL pública do túnel ou host:porta da rede.
    private var url: String? {
        isTunnel
            ? McpNgrok.normalizedDomain(ngrokDomain).map { "https://\($0)/mcp" }
            : (host.isEmpty ? nil : "https://\(host):\(port)/mcp")
    }
    private var canCopy: Bool { url != nil && (isTunnel || tls.exists) }
    private var isStale: Bool { !isTunnel && tls.exists && tls.isStale(currentNames: names) }

    var body: some View {
        Section("Acesso remoto (HTTPS)") {
            Picker("Como o agente chega aqui", selection: $modeRaw) {
                Text("Túnel público (ngrok)").tag(McpHttpServer.Mode.tunnel.rawValue)
                Text("Rede local ou VPN").tag(McpHttpServer.Mode.network.rawValue)
            }
            .pickerStyle(.segmented)
            .disabled(server.isActive)

            HStack {
                Button(server.isActive ? "Desligar servidor" : "Ligar servidor") { toggle() }
                    .buttonStyle(.borderedProminent)
                    .tint(server.isActive ? .red : InterfaceStyle.accent)
                    .disabled(!server.isActive && !McpHttpServer.isValidPort(port))
                Spacer()
                statusLabel
            }

            HStack {
                TextField("Porta", value: $port, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                    .disabled(server.isActive)
                if !isTunnel {
                    Picker("Endereço", selection: $host) {
                        ForEach(names, id: \.self) { Text(McpTls.describe($0)).tag($0) }
                    }
                    .disabled(names.isEmpty)
                }
            }

            if isTunnel {
                tunnelDetails
            } else {
                networkDetails
            }

            HStack {
                Button("Copiar URL") { if let url { copy(url, label: "URL copiada") } }
                Button("Copiar comando") {
                    if let url { copy(McpAccess.remoteClaudeCommand(key: key, url: url), label: "Comando copiado") }
                }
                Button("Copiar JSON") {
                    if let url { copy(McpAccess.remoteJsonConfig(key: key, url: url), label: "JSON copiado") }
                }
            }
            .disabled(!canCopy)

            HStack {
                Button("Copiar prompt para o agente remoto") { copyPrompt() }
                if !isTunnel {
                    Button("Copiar certificado") {
                        if let pem = tls.certificatePEM() { copy(pem, label: "Certificado copiado (público)") }
                    }
                    Button("Regenerar certificado…") { confirmRegenerate = true }
                        .disabled(server.isActive)
                }
            }
            .disabled(!canCopy)

            Text("Se o servidor estava ligado quando você fechou o app, ele liga sozinho na próxima abertura, com o mesmo endereço. Use Desligar para parar de ligar sozinho.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("Somente leitura e protegido pela chave. O PontoGrava precisa estar aberto com o servidor ligado. Os botões levam a chave, então cole só em lugares de confiança.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            refreshNames()
            hasToken = ngrok.token != nil
        }
        .confirmationDialog(
            "Regenerar o certificado?",
            isPresented: $confirmRegenerate,
            titleVisibility: .visible
        ) {
            Button("Regenerar", role: .destructive) { regenerate() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Agentes que confiavam no certificado atual precisarão do novo.")
        }
    }

    @ViewBuilder
    private var tunnelDetails: some View {
        if McpNgrok.executablePath() == nil {
            Label("Instale o ngrok para usar o túnel: brew install --cask ngrok", systemImage: "arrow.down.circle")
                .font(.caption)
                .foregroundStyle(Color.orange)
                .textSelection(.enabled)
        }

        TextField("Domínio fixo do ngrok", text: $ngrokDomain, prompt: Text("nome.ngrok-free.app"))
            .textFieldStyle(.roundedBorder)
            .disabled(server.isActive)
        if !ngrokDomain.isEmpty, McpNgrok.normalizedDomain(ngrokDomain) == nil {
            Text("Domínio inválido. Use só o nome, ex.: nome.ngrok-free.app.")
                .font(.caption)
                .foregroundStyle(Color.red)
        }

        HStack {
            if hasToken {
                Label("Token do ngrok salvo no Chaves do macOS", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.green)
                Spacer()
                Button("Remover token", role: .destructive) {
                    ngrok.deleteToken()
                    hasToken = false
                    message = "Token do ngrok removido."
                }
                .disabled(server.isActive)
            } else {
                SecureField("Authtoken do ngrok", text: $tokenInput)
                    .textFieldStyle(.roundedBorder)
                Button("Salvar token") { saveToken() }
                    .disabled(tokenInput.isEmpty)
            }
        }

        if let url {
            LabeledContent("URL fixa") {
                Text(url).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }

        Text("Funciona de qualquer rede, sem VPN e sem abrir porta no roteador, e a URL não muda: configure o agente uma vez. Na conta grátis do ngrok, copie o authtoken (Your Authtoken) e o domínio grátis (Domains) do painel em dashboard.ngrok.com. O ngrok termina o HTTPS, então o conteúdo que o agente lê passa pela infraestrutura dele, e o plano grátis tem limite de tráfego. Qualquer pessoa na internet alcança a URL, mas sem a chave recebe 401, e há limite de tentativas por IP.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var networkDetails: some View {
        if McpTls.isTailscaleAddress(host) == false {
            Label(
                "Agente em outra rede ou na nuvem não alcança IPs locais nem nomes .local. Para isso use o túnel público ou uma VPN (por exemplo Tailscale, com o IP dela escolhido aqui).",
                systemImage: "network"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        if tls.exists {
            LabeledContent("Certificado (SHA-256)") {
                Text(tls.fingerprint() ?? "indisponível")
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(2)
            }
        }

        if isStale {
            Label(
                "Os endereços deste Mac mudaram e o certificado não os cobre. Regenere o certificado e reconfigure os clientes.",
                systemImage: "exclamationmark.triangle"
            )
            .font(.caption)
            .foregroundStyle(Color.orange)
        }

        Text("O servidor escuta nesta rede: use só em redes que você confia ou por VPN, e nunca com redirecionamento de porta para a internet. O macOS pode perguntar se o node aceita conexões de entrada. O certificado é autoassinado: o agente remoto precisa confiar nele (o prompt já explica).")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch server.state {
        case .stopped:
            Label("Desligado", systemImage: "circle").font(.caption).foregroundStyle(.secondary)
        case .starting:
            Label(isTunnel ? "Abrindo túnel…" : "Iniciando…", systemImage: "hourglass")
                .font(.caption).foregroundStyle(.secondary)
        case let .running(port):
            Label(isTunnel ? "Túnel ativo" : "Ligado na porta \(port)", systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(Color.green)
        case let .failed(reason):
            Label(reason, systemImage: "exclamationmark.circle")
                .font(.caption).foregroundStyle(Color.red).lineLimit(2)
        }
    }

    private func refreshNames() {
        names = McpTls.candidateNames()
        if !names.contains(host) { host = names.first ?? "" }
    }

    private func toggle() {
        if server.isActive {
            autoStart = false
            server.stop()
        } else {
            message = nil
            autoStart = true
            server.start(mode: mode, port: port, outputFolder: settings.outputFolderURL)
        }
    }

    private func saveToken() {
        do {
            try ngrok.saveToken(tokenInput)
            tokenInput = ""
            hasToken = true
            message = "Token do ngrok salvo."
        } catch {
            message = error.localizedDescription
        }
    }

    private func copyPrompt() {
        guard let url else { return }
        if isTunnel {
            copy(McpAccess.remoteAgentPrompt(key: key, url: url, certificate: nil), label: "Prompt copiado")
        } else if let pem = tls.certificatePEM(), let fingerprint = tls.fingerprint() {
            copy(McpAccess.remoteAgentPrompt(key: key, url: url, certificate: (pem, fingerprint)), label: "Prompt copiado")
        }
    }

    private func regenerate() {
        do {
            try tls.generate(names: McpTls.candidateNames())
            refreshNames()
            message = "Certificado regenerado. Reconfigure os agentes remotos."
        } catch {
            message = error.localizedDescription
        }
    }

    private func copy(_ text: String, label: String) {
        copyClearingLater(text)
        message = "\(label). A área de transferência é limpa em 60 s."
    }
}
