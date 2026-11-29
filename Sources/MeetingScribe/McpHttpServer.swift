import AppKit
import Foundation

/// Sobe e para o servidor MCP por HTTPS (`mcp-server/src/http.js`) como processo filho do app.
///
/// Só roda por vontade do usuário (botão em Ajustes > MCP), nunca sozinho ao abrir o app,
/// e morre junto com o app (encerramento, e o próprio servidor confere se o pai ainda existe).
@MainActor
final class McpHttpServer: ObservableObject {
    static let shared = McpHttpServer()

    enum Mode: String {
        /// HTTPS direto na rede (ou VPN), com certificado próprio.
        case network
        /// HTTP só em loopback + `cloudflared` (túnel rápido da Cloudflare) com URL pública e certificado válido.
        case tunnel
    }

    enum State: Equatable {
        case stopped
        case starting
        case running(port: Int)
        case failed(String)
    }

    @Published private(set) var state: State = .stopped
    /// URL pública (`https://….trycloudflare.com`) enquanto o túnel está ativo.
    @Published private(set) var tunnelURL: String?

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

    static func cloudflaredPath() -> String? {
        ["/opt/homebrew/bin/cloudflared", "/usr/local/bin/cloudflared"]
            .first(where: FileManager.default.isExecutableFile(atPath:))
    }

    /// Primeira URL `https://….trycloudflare.com` encontrada no texto, se houver.
    nonisolated static func tunnelURL(in text: String) -> String? {
        guard let range = text.range(of: #"https://[a-z0-9-]+\.trycloudflare\.com"#, options: .regularExpression) else {
            return nil
        }
        return String(text[range])
    }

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
        tls: McpTls = McpTls()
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
        let cloudflared = Self.cloudflaredPath()
        if mode == .tunnel, cloudflared == nil {
            state = .failed("cloudflared não encontrado. Instale com: brew install cloudflared")
            return
        }
        if mode == .network {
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
            // Só loopback e sem TLS: quem fala com a internet é o cloudflared, que repassa o IP real do cliente.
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
            Task { @MainActor in self?.consume(text, port: port, mode: mode, cloudflared: cloudflared) }
        }
        child.terminationHandler = { [weak self] ended in
            Task { @MainActor in self?.processEnded(ended) }
        }

        lastError = ""
        stopRequested = false
        tunnelURL = nil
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
        tunnelURL = nil
        state = .stopped
    }

    private func consume(_ text: String, port: Int, mode: Mode, cloudflared: String?) {
        for line in text.split(separator: "\n") {
            let message = String(line)
            if message.contains("pronto http") {
                if mode == .tunnel, let cloudflared {
                    startTunnel(executable: cloudflared, port: port)
                } else {
                    state = .running(port: port)
                }
            } else if message.hasPrefix("pontograva-mcp-http:") {
                lastError = message.replacingOccurrences(of: "pontograva-mcp-http: ", with: "")
            }
            // Linhas de log por requisição ("ip POST 200") não são guardadas nem mostradas.
        }
    }

    /// Sobe o túnel rápido da Cloudflare apontando para o servidor em loopback e espera a URL pública.
    private func startTunnel(executable: String, port: Int) {
        guard tunnelProcess == nil else { return }
        let tunnel = Process()
        tunnel.executableURL = URL(fileURLWithPath: executable)
        tunnel.arguments = ["tunnel", "--no-autoupdate", "--url", "http://127.0.0.1:\(port)"]
        tunnel.environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": NSHomeDirectory()]
        tunnel.standardInput = FileHandle.nullDevice
        tunnel.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        tunnel.standardError = errors
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in
                guard let self, let url = Self.tunnelURL(in: text), self.tunnelURL == nil else { return }
                self.tunnelURL = url
                self.state = .running(port: port)
            }
        }
        tunnel.terminationHandler = { [weak self] ended in
            Task { @MainActor in
                guard let self, self.tunnelProcess === ended else { return }
                self.tunnelProcess = nil
                if !self.stopRequested {
                    self.process?.terminate()
                    self.state = .failed("O túnel da Cloudflare encerrou. Ligue o servidor de novo.")
                    self.tunnelURL = nil
                }
            }
        }
        do {
            try tunnel.run()
            tunnelProcess = tunnel
        } catch {
            process?.terminate()
            state = .failed(error.localizedDescription)
        }
    }

    private func processEnded(_ ended: Process) {
        // Um processo antigo que termina depois de um novo "ligar" não pode derrubar o estado do novo.
        if let current = process, current !== ended { return }
        process = nil
        tunnelProcess?.terminate()
        tunnelProcess = nil
        tunnelURL = nil
        if stopRequested {
            state = .stopped
        } else {
            state = .failed(lastError.isEmpty ? "O servidor encerrou inesperadamente." : lastError)
        }
    }
}
