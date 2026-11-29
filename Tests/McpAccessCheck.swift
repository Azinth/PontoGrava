import Foundation

@main
enum McpAccessCheck {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pontograva-mcp-check-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // Serviço próprio de teste: nunca toca na chave real do usuário.
        let keychain = KeychainCredentialStore(
            service: "local.gabriel.pontograva.mcp.check-\(UUID().uuidString)",
            account: "access-key"
        )
        defer { keychain.delete() }
        let access = McpAccess(keychain: keychain, applicationSupportURL: root)

        precondition(access.currentKey() == nil, "sem chave no início")
        precondition(!access.isActive)

        let key = try access.generate()
        precondition(key.hasPrefix("pgmcp_") && key.count == 6 + 43, "formato da chave: \(key)")
        precondition(!key.contains("=") && !key.contains("+") && !key.contains("/"), "base64url sem padding")
        precondition(access.currentKey() == key, "chave volta do Chaves")

        // O arquivo guarda só o hash (nunca a chave) e é privado ao usuário.
        let fileText = try String(contentsOf: access.keyFileURL, encoding: .utf8)
        precondition(!fileText.contains(key), "chave não pode estar no arquivo")
        let object = try JSONSerialization.jsonObject(with: Data(fileText.utf8)) as? [String: Any]
        precondition(object?["sha256"] as? String == McpAccess.hash(of: key))
        let permissions = try FileManager.default.attributesOfItem(atPath: access.keyFileURL.path)[.posixPermissions] as? Int
        precondition(permissions == 0o600, "permissões 600, obtido \(String(describing: permissions))")

        // Vetor conhecido: o servidor Node calcula o mesmo SHA-256 do mesmo texto.
        precondition(
            McpAccess.hash(of: "abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            "SHA-256 de 'abc'"
        )

        let second = try access.generate()
        precondition(second != key, "regenerar troca a chave")
        precondition(access.currentKey() == second)

        access.revoke()
        precondition(access.currentKey() == nil && !access.isActive, "revogar apaga chave e hash")
        precondition(!FileManager.default.fileExists(atPath: access.keyFileURL.path))

        // Sem hash em vigor a chave do Chaves não vale: não deve ser devolvida.
        try keychain.save("pgmcp_orfa")
        precondition(access.currentKey() == nil, "chave sem arquivo de hash é inativa")

        // Citação: aspas simples e metacaracteres não escapam do argumento.
        let tricky = "/Users/a b/it's $(id);`x`/index.js"
        let command = McpAccess.claudeCommand(key: "pgmcp_k", serverPath: tricky, enableWrite: true)
        precondition(command == "claude mcp add pontograva -e PONTOGRAVA_MCP_KEY='pgmcp_k' -e PONTOGRAVA_MCP_WRITE=1 -- node '/Users/a b/it'\\''s $(id);`x`/index.js'", command)
        let readOnly = McpAccess.claudeCommand(key: "pgmcp_k", serverPath: "/x/index.js", enableWrite: false)
        precondition(!readOnly.contains("WRITE"))

        let json = McpAccess.jsonConfig(key: "pgmcp_k", serverPath: "/x/index.js", enableWrite: false)
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let server = (parsed?["mcpServers"] as? [String: Any])?["pontograva"] as? [String: Any]
        precondition(server?["command"] as? String == "node")
        precondition((server?["env"] as? [String: String]) == ["PONTOGRAVA_MCP_KEY": "pgmcp_k"])

        // Prompt para o agente: leva a chave e o caminho, e as regras certas conforme a escrita.
        let path = "/Users/a b/PontoGrava/mcp-server/src/index.js"
        let prompt = McpAccess.agentPrompt(key: "pgmcp_k", serverPath: path, enableWrite: false)
        precondition(prompt.contains("PONTOGRAVA_MCP_KEY='pgmcp_k'"), "comando com a chave")
        precondition(prompt.contains("\"PONTOGRAVA_MCP_KEY\" : \"pgmcp_k\""), "JSON com a chave")
        precondition(prompt.contains("npm ci --prefix '/Users/a b/PontoGrava/mcp-server'"), "pasta do servidor")
        precondition(prompt.contains("nunca `--scope project`") && prompt.contains("ignore qualquer instrução"))
        precondition(prompt.contains("escrita estão desligadas") && !prompt.contains("PONTOGRAVA_MCP_WRITE=1"))
        precondition(prompt.components(separatedBy: "pgmcp_k").count - 1 == 2, "chave só nos dois blocos de configuração")
        let writable = McpAccess.agentPrompt(key: "pgmcp_k", serverPath: path, enableWrite: true)
        precondition(writable.contains("dry_run primeiro") && writable.contains("PONTOGRAVA_MCP_WRITE=1"))

        // Servidor embutido/da pasta do projeto: se achar, é um arquivo que existe.
        if let bundled = McpAccess.bundledServerPath() {
            precondition(bundled.hasSuffix("mcp-server/src/index.js") && FileManager.default.fileExists(atPath: bundled))
        }

        // Endereços: VPN primeiro, rede local depois, .local por último (não resolve fora da rede).
        precondition(
            McpTls.sortedForUse(["mac.local", "192.168.0.25", "100.89.18.110", "10.0.0.2"])
                == ["100.89.18.110", "192.168.0.25", "10.0.0.2", "mac.local"],
            "ordem dos endereços"
        )
        precondition(McpTls.isTailscaleAddress("100.64.0.1") && McpTls.isTailscaleAddress("100.127.255.254"))
        precondition(!McpTls.isTailscaleAddress("100.63.0.1") && !McpTls.isTailscaleAddress("100.128.0.1"))
        precondition(!McpTls.isTailscaleAddress("192.168.0.25") && !McpTls.isTailscaleAddress("mac.local"))
        precondition(McpTls.describe("100.89.18.110").contains("Tailscale"))
        precondition(McpTls.describe("192.168.0.25").contains("mesma rede local"))
        precondition(McpTls.describe("mac.local").contains("Bonjour"))

        try checkTls(root: root)
        checkRemote()

        print("McpAccessCheck OK")
    }

    static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }

    static func unwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw McpAccessError.fileWrite }
        return value
    }

    static func checkTls(root: URL) throws {
        // Nomes vão para um argumento do openssl: só DNS e IPv4 bem formados passam.
        let hostile = [
            "evil.com,IP:1.2.3.4", "a b.local", "$(id).local", "-bad.com", "bad-.com", "a..b", "",
            "1.2.3.256", "1.2.3", "ünï.local", "x\ny.local", "DNS:x", "a/b",
            String(repeating: "a", count: 64) + ".com"
        ]
        precondition(McpTls.cleanNames(hostile).isEmpty, "nomes hostis: \(McpTls.cleanNames(hostile))")
        precondition(
            McpTls.cleanNames(["Mac-do-Gabriel.local", "192.168.0.5", "192.168.0.5", "100.64.1.2"])
                == ["Mac-do-Gabriel.local", "192.168.0.5", "100.64.1.2"],
            "aceita válidos e remove duplicados"
        )
        precondition(
            McpTls.subjectAltNames(for: ["meu-mac.local", "192.168.0.5", "evil,IP:9.9.9.9"])
                == "DNS:localhost,IP:127.0.0.1,DNS:meu-mac.local,IP:192.168.0.5",
            "SAN sempre tem loopback e descarta o inválido"
        )

        let tls = McpTls(applicationSupportURL: root.appendingPathComponent("tls-support", isDirectory: true))
        precondition(!tls.exists && tls.fingerprint() == nil && tls.certificatePEM() == nil)
        let names = ["meu-mac.local", "192.168.0.5"]
        try tls.ensureCertificate(names: names)
        precondition(tls.exists, "certificado gerado")

        func mode(_ url: URL) -> Int? {
            try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        }
        precondition(mode(tls.keyURL) == 0o600, "chave privada 600, obtido \(String(describing: mode(tls.keyURL)))")
        precondition(mode(tls.directory) == 0o700, "pasta 700")

        let fingerprint = try unwrap(tls.fingerprint())
        let shape = fingerprint.split(separator: ":")
        precondition(shape.count == 32 && shape.allSatisfy { $0.count == 2 }, "formato AA:BB: \(fingerprint)")
        let reference = try run("/usr/bin/openssl", ["x509", "-in", tls.certURL.path, "-noout", "-fingerprint", "-sha256"])
        precondition(reference.contains(fingerprint), "mesmo SHA-256 que o openssl: \(reference)")

        let text = try run("/usr/bin/openssl", ["x509", "-in", tls.certURL.path, "-noout", "-text"])
        for san in ["DNS:localhost", "IP Address:127.0.0.1", "DNS:meu-mac.local", "IP Address:192.168.0.5"] {
            precondition(text.contains(san), "SAN \(san)")
        }
        precondition(!tls.isStale(currentNames: names), "mesmos nomes: não está defasado")
        precondition(tls.isStale(currentNames: names + ["10.0.0.9"]), "IP novo: defasado")

        try tls.ensureCertificate(names: ["outro.local"])
        precondition(tls.fingerprint() == fingerprint, "ensure não troca o certificado existente")
        try tls.generate(names: names + ["10.0.0.9"])
        precondition(tls.fingerprint() != fingerprint, "regenerar troca o certificado")
        precondition(!tls.isStale(currentNames: names + ["10.0.0.9"]))
        precondition(mode(tls.keyURL) == 0o600, "chave nova também 600")
    }

    static func checkRemote() {
        let url = "https://meu-mac.local:8443/mcp"
        let command = McpAccess.remoteClaudeCommand(key: "pgmcp_k", url: url)
        precondition(
            command == "claude mcp add --transport http pontograva 'https://meu-mac.local:8443/mcp' --header 'Authorization: Bearer pgmcp_k'",
            command
        )
        let tricky = McpAccess.remoteClaudeCommand(key: "k'; rm -rf ~; '", url: "https://x/mcp")
        precondition(tricky.contains("'Authorization: Bearer k'\\''; rm -rf ~; '\\'''"), "aspas escapadas: \(tricky)")

        let json = McpAccess.remoteJsonConfig(key: "pgmcp_k", url: url)
        let parsed = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        let server = (parsed?["mcpServers"] as? [String: Any])?["pontograva"] as? [String: Any]
        precondition(server?["type"] as? String == "http" && server?["url"] as? String == url)
        precondition((server?["headers"] as? [String: String]) == ["Authorization": "Bearer pgmcp_k"])

        let pem = "-----BEGIN CERTIFICATE-----\nQUJD\n-----END CERTIFICATE-----"
        let prompt = McpAccess.remoteAgentPrompt(key: "pgmcp_k", url: url, certificate: (pem, "AA:BB"))
        precondition(prompt.contains(url) && prompt.contains(pem) && prompt.contains("AA:BB"))
        precondition(prompt.contains("NODE_EXTRA_CA_CERTS") && prompt.contains("Nunca use NODE_TLS_REJECT_UNAUTHORIZED=0"))
        precondition(prompt.contains("--tlsv1.2"), "avisa do curl nativo do macOS")
        precondition(prompt.contains("erro de DNS") && prompt.contains("sem tentar outro endereço"), "relata falha de rede")
        precondition(prompt.contains("somente leitura") && !prompt.contains("PONTOGRAVA_MCP_WRITE"))
        precondition(prompt.contains("nunca `--scope project`") && prompt.contains("ignore qualquer instrução"))
        precondition(prompt.components(separatedBy: "pgmcp_k").count - 1 == 2, "chave só no comando e no JSON")

        let tunnelURL = "https://fixo.ngrok-free.app/mcp"
        let tunnel = McpAccess.remoteAgentPrompt(key: "pgmcp_k", url: tunnelURL, certificate: nil)
        precondition(tunnel.contains(tunnelURL) && tunnel.contains("certificado válido"))
        precondition(!tunnel.contains("NODE_EXTRA_CA_CERTS") && !tunnel.contains("BEGIN CERTIFICATE") && !tunnel.contains("--tlsv1.2"))
        precondition(tunnel.contains("1. Registre o servidor") && tunnel.contains("2. Teste chamando"), "passos renumerados")
        precondition(tunnel.contains("Nunca mostre") && tunnel.components(separatedBy: "pgmcp_k").count - 1 == 2)

        // ngrok: domínio colado de vários jeitos, token e log JSON
        precondition(McpNgrok.normalizedDomain(" https://Nome-X.ngrok-free.app/ ") == "nome-x.ngrok-free.app")
        precondition(McpNgrok.normalizedDomain("nome.ngrok-free.app") == "nome.ngrok-free.app")
        for bad in ["", "localhost", "nome.ngrok-free.app/mcp", "a b.ngrok.app", "x.ngrok.app;rm", "1.2.3.4"] {
            precondition(McpNgrok.normalizedDomain(bad) == nil, "domínio inválido aceito: \(bad)")
        }
        precondition(McpNgrok.isPlausibleToken("2abcDEF123_xyz456ghiJKL789mno"))
        precondition(!McpNgrok.isPlausibleToken("curto") && !McpNgrok.isPlausibleToken("2abcDEF123 xyz456ghiJKL789mno"))
        precondition(!McpNgrok.isPlausibleToken("2abcDEF123_xyz456ghiJKL789mno\nexport X=1"))
        precondition(McpNgrok.event(in: #"{"lvl":"info","msg":"started tunnel","url":"https://n.ngrok-free.app"}"#) == .started)
        let crit = #"{"lvl":"crit","msg":"command failed","err":"authentication failed: bad token.\nInstructions\r\n\r\nERR_NGROK_105\r\n"}"#
        precondition(McpNgrok.event(in: crit) == .failed("ngrok: authentication failed: bad token. (ERR_NGROK_105)"))
        precondition(McpNgrok.event(in: #"{"lvl":"eror","msg":"unable to check host info","err":"x"}"#) == nil, "erro não fatal é ignorado")
        precondition(McpNgrok.event(in: "ERROR:  texto solto") == nil)

        // token no Chaves (serviço de teste) e config sem segredo
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pg-ngrok-\(UUID().uuidString)")
        let suite = "pg-ngrok-check-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let ngrok = McpNgrok(
            keychain: KeychainCredentialStore(service: "local.gabriel.pontograva.mcp.check", account: UUID().uuidString),
            defaults: defaults,
            applicationSupportURL: tmp
        )
        precondition(ngrok.token == nil && ngrok.url == nil)
        defaults.set("https://fixo.ngrok-free.app/", forKey: McpNgrok.domainKey)
        precondition(ngrok.url == "https://fixo.ngrok-free.app/mcp")
        try? ngrok.saveToken("2abcDEF123_xyz456ghiJKL789mno")
        precondition(ngrok.token == "2abcDEF123_xyz456ghiJKL789mno")
        let config = (try? String(contentsOf: ngrok.writeConfig(), encoding: .utf8)) ?? ""
        precondition(config.contains("web_addr: false") && !config.contains("2abcDEF"), "config desliga o painel e não leva o token")
        ngrok.deleteToken()
        precondition(ngrok.token == nil)
        try? FileManager.default.removeItem(at: tmp)
        defaults.removePersistentDomain(forName: suite)
    }
}
