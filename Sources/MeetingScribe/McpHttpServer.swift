import AppKit
import Foundation

/// Sobe e para o servidor MCP por HTTPS (`mcp-server/src/http.js`) como processo filho do app.
///
/// Liga por clique em Ajustes > MCP e volta a ligar ao abrir o app se estava ligado quando ele foi fechado.
/// Morre junto com o app (encerramento, e o próprio servidor confere se o pai ainda existe).
@MainActor
final class McpHttpServer: ObservableObject {
    static let shared = McpHttpServer()

    enum Mode: String {
        /// HTTPS direto na rede (ou VPN), com certificado próprio.
        case network
        /// HTTP só em loopback + ngrok com domínio fixo (URL pública estável e certificado válido).
        case tunnel
    }

    enum State: Equatable {
        case stopped
        case starting
        case running(port: Int)
        case failed(String)
    }

    @Published private(set) var state: State = .stopped

    private var process: Process?
    private var tunnelProcess: Process?
    private var stopRequested = false
    private var lastError = ""

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.process?.terminate()
                self?.tunnelProcess?.terminate()
            }
        }
    }

    var isActive: Bool {
        switch state {
        case .starting, .running: true
        case .stopped, .failed: false
        }
    }

    static func isValidPort(_ port: Int) -> Bool { (1024...65535).contains(port) }


    /// Chave do UserDefaults: o servidor estava ligado quando o app foi fechado (ligar/desligar na aba MCP a atualiza).
    static let autoStartKey = "mcpServerAutoStart"

    /// Religa o servidor ao abrir o app se o usuário o deixou ligado. Sem chave ativa não faz nada.
    func autoStartIfEnabled(outputFolder: URL, defaults: UserDefaults = .standard) {
        guard state == .stopped, defaults.bool(forKey: Self.autoStartKey), McpAccess().isActive else { return }
        let mode = Mode(rawValue: defaults.string(forKey: "mcpRemoteMode") ?? "") ?? .tunnel
        let port = defaults.object(forKey: "mcpHttpPort") as? Int ?? 8443
        start(mode: mode, port: port, outputFolder: outputFolder)
    }

    func start(
        mode: Mode = .network,
        port: Int,
        outputFolder: URL,
        access: McpAccess = McpAccess(),
        tls: McpTls = McpTls(),
        ngrok: McpNgrok = McpNgrok()
    ) {
        guard process == nil else { return }
        guard Self.isValidPort(port) else {
            state = .failed("Use uma porta entre 1024 e 65535.")
            return
        }
        guard access.isActive else {
            state = .failed("Gere uma chave antes de ligar o servidor.")
            return
        }
        let fm = FileManager.default
        guard let node = ["/opt/homebrew/bin/node", "/usr/local/bin/node"].first(where: fm.fileExists(atPath:)) else {
            state = .failed("Node.js não encontrado em /opt/homebrew/bin ou /usr/local/bin.")
            return
        }
        guard let helper = McpAccess.bundledHttpServerPath() else {
            state = .failed("O servidor MCP (mcp-server/src/http.js) não foi encontrado.")
            return
        }
        var tunnel: TunnelLaunch?
        if mode == .tunnel {
            guard let executable = McpNgrok.executablePath() else {
                state = .failed("ngrok não encontrado. Instale com: brew install --cask ngrok")
                return
            }
            guard let domain = ngrok.domain else {
                state = .failed("Informe o domínio fixo do ngrok (ex.: nome.ngrok-free.app).")
                return
            }
            guard let token = ngrok.token else {
                state = .failed("Salve o token do ngrok antes de ligar o túnel.")
                return
            }
            do {
                tunnel = TunnelLaunch(executable: executable, domain: domain, token: token, config: try ngrok.writeConfig())
            } catch {
                state = .failed(error.localizedDescription)
                return
            }
        } else {
            do {
                try tls.ensureCertificate(names: McpTls.candidateNames())
            } catch {
                state = .failed(error.localizedDescription)
                return
            }
        }

        let child = Process()
        child.executableURL = URL(fileURLWithPath: node)
        child.arguments = [helper]
        // Ambiente explícito: o servidor não herda nada do app além do que precisa.
        var environment = [
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
            "HOME": NSHomeDirectory(),
            "PONTOGRAVA_ROOT": outputFolder.path,
            "PONTOGRAVA_MCP_PORT": String(port),
            "PONTOGRAVA_PARENT_PID": String(ProcessInfo.processInfo.processIdentifier)
        ]
        switch mode {
        case .network:
            environment["PONTOGRAVA_MCP_HOST"] = "0.0.0.0"
            environment["PONTOGRAVA_TLS_CERT"] = tls.certURL.path
            environment["PONTOGRAVA_TLS_KEY"] = tls.keyURL.path
        case .tunnel:
            // Só loopback e sem TLS: quem fala com a internet é o ngrok, que repassa o IP real do cliente.
            environment["PONTOGRAVA_MCP_HOST"] = "127.0.0.1"
            environment["PONTOGRAVA_MCP_TRUST_PROXY"] = "1"
        }
        child.environment = environment
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        child.standardError = errors
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.consume(text, port: port, tunnel: tunnel) }
        }
        child.terminationHandler = { [weak self] ended in
            Task { @MainActor in self?.processEnded(ended) }
        }

        lastError = ""
        stopRequested = false
        state = .starting
        do {
            try child.run()
            process = child
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        stopRequested = true
        tunnelProcess?.terminate()
        tunnelProcess = nil
        process?.terminate()
        process = nil
        state = .stopped
    }

    private func consume(_ text: String, port: Int, tunnel: TunnelLaunch?) {
        for line in text.split(separator: "\n") {
            let message = String(line)
            if message.contains("pronto http") {
                if let tunnel {
                    startTunnel(tunnel, port: port)
                } else {
                    state = .running(port: port)
                }
            } else if message.hasPrefix("pontograva-mcp-http:") {
                lastError = message.replacingOccurrences(of: "pontograva-mcp-http: ", with: "")
            }
            // Linhas de log por requisição ("ip POST 200") não são guardadas nem mostradas.
        }
    }

    private struct TunnelLaunch {
        let executable: String
        let domain: String
        let token: String
        let config: URL
    }

    /// Sobe o ngrok no domínio fixo apontando para o servidor em loopback.
    private func startTunnel(_ launch: TunnelLaunch, port: Int) {
        guard tunnelProcess == nil else { return }
        let tunnel = Process()
        tunnel.executableURL = URL(fileURLWithPath: launch.executable)
        tunnel.arguments = [
            "http", "127.0.0.1:\(port)", "--url", "https://\(launch.domain)",
            "--config", launch.config.path, "--inspect=false", "--log", "stdout", "--log-format", "json"
        ]
        // Token só no ambiente do processo filho (nunca em argumento, que aparece no `ps`).
        tunnel.environment = [
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin",
            "HOME": NSHomeDirectory(),
            "NGROK_AUTHTOKEN": launch.token
        ]
        tunnel.standardInput = FileHandle.nullDevice
        tunnel.standardError = FileHandle.nullDevice
        let output = Pipe()
        tunnel.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in
                guard let self else { return }
                for line in text.split(separator: "\n") {
                    switch McpNgrok.event(in: String(line)) {
                    case .started: self.state = .running(port: port)
                    case let .failed(reason): self.lastError = reason
                    case nil: break
                    }
                }
            }
        }
        tunnel.terminationHandler = { [weak self] ended in
            Task { @MainActor in
                guard let self, self.tunnelProcess === ended else { return }
                self.tunnelProcess = nil
                guard !self.stopRequested else { return }
                if self.lastError.isEmpty { self.lastError = "O túnel do ngrok encerrou. Ligue o servidor de novo." }
                self.process?.terminate() // processEnded mostra lastError
            }
        }
        do {
            try tunnel.run()
            tunnelProcess = tunnel
        } catch {
            lastError = error.localizedDescription
            process?.terminate()
        }
    }

    private func processEnded(_ ended: Process) {
        // Um processo antigo que termina depois de um novo "ligar" não pode derrubar o estado do novo.
        if let current = process, current !== ended { return }
        process = nil
        tunnelProcess?.terminate()
        tunnelProcess = nil
        if stopRequested {
            state = .stopped
        } else {
            state = .failed(lastError.isEmpty ? "O servidor encerrou inesperadamente." : lastError)
        }
    }
}

/// Túnel público do ngrok com domínio fixo (o domínio grátis da conta, ex.: `nome.ngrok-free.app`).
/// O token da conta fica no Chaves do macOS; o domínio, que não é segredo, no UserDefaults.
struct McpNgrok {
    static let domainKey = "mcpNgrokDomain"

    enum Event: Equatable {
        case started
        case failed(String)
    }

    let keychain: KeychainCredentialStore
    let defaults: UserDefaults
    let configURL: URL

    init(
        keychain: KeychainCredentialStore = KeychainCredentialStore(
            service: "local.gabriel.pontograva.mcp",
            account: "ngrok-authtoken"
        ),
        defaults: UserDefaults = .standard,
        applicationSupportURL: URL? = nil
    ) {
        self.keychain = keychain
        self.defaults = defaults
        let root = applicationSupportURL ?? FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0].appendingPathComponent("PontoGrava", isDirectory: true)
        configURL = root.appendingPathComponent("ngrok.yml")
    }

    static func executablePath() -> String? {
        ["/opt/homebrew/bin/ngrok", "/usr/local/bin/ngrok"].first(where: FileManager.default.isExecutableFile(atPath:))
    }

    /// Domínio salvo, já validado; `nil` se ausente ou inválido.
    var domain: String? { Self.normalizedDomain(defaults.string(forKey: Self.domainKey) ?? "") }
    var token: String? { keychain.load().flatMap { $0.isEmpty ? nil : $0 } }
    var url: String? { domain.map { "https://\($0)/mcp" } }

    func saveToken(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isPlausibleToken(trimmed) else { throw McpNgrokError.invalidToken }
        try keychain.save(trimmed)
    }

    func deleteToken() { keychain.delete() }

    /// Aceita o que a pessoa colar (com ou sem https:// e barra final) e devolve só o nome DNS.
    static func normalizedDomain(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://"] where value.hasPrefix(prefix) { value.removeFirst(prefix.count) }
        while value.hasSuffix("/") { value.removeLast() }
        guard value.contains("."), McpTls.isDNSName(value) else { return nil }
        return value
    }

    /// Tokens do ngrok são longos e só têm letras, números e `_`. Barra lixo e quebras de linha.
    static func isPlausibleToken(_ value: String) -> Bool {
        (20...200).contains(value.count) && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    /// Configuração sem segredo: desliga o painel local (127.0.0.1:4040), que mostraria o conteúdo das requisições.
    func writeConfig() throws -> URL {
        try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("version: \"3\"\nagent:\n  web_addr: false\n".utf8).write(to: configURL, options: .atomic)
        return configURL
    }

    /// Lê uma linha do log JSON do ngrok: túnel no ar ou erro fatal (mensagem curta, sem o resto do texto).
    static func event(in line: String) -> Event? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return nil }
        let message = object["msg"] as? String ?? ""
        if message == "started tunnel" { return .started }
        guard object["lvl"] as? String == "crit", let err = object["err"] as? String else { return nil }
        let first = err.split(whereSeparator: \.isNewline).first.map(String.init) ?? err
        let code = err.range(of: #"ERR_NGROK_[0-9]+"#, options: .regularExpression).map { " (\(err[$0]))" } ?? ""
        return .failed("ngrok: \(first.trimmingCharacters(in: .whitespaces))\(code)")
    }
}

enum McpNgrokError: LocalizedError {
    case invalidToken

    var errorDescription: String? {
        "Esse não parece um token do ngrok. Copie o authtoken em dashboard.ngrok.com > Your Authtoken."
    }
}
