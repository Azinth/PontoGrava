import CryptoKit
import Darwin
import Foundation

enum McpTlsError: LocalizedError {
    case opensslMissing
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
        case .opensslMissing:
            "O openssl do macOS (/usr/bin/openssl) não foi encontrado."
        case let .generationFailed(detail):
            "Não foi possível gerar o certificado: \(detail)"
        }
    }
}

/// Certificado TLS autoassinado do servidor MCP por HTTPS.
///
/// Fica em `Application Support/PontoGrava/mcp-tls/` (pasta 700, chave privada 600).
/// Os nomes/IPs da máquina vão no SAN; se eles mudarem, o certificado precisa ser regenerado.
struct McpTls {
    static let validityDays = 825

    let directory: URL
    var certURL: URL { directory.appendingPathComponent("cert.pem") }
    var keyURL: URL { directory.appendingPathComponent("key.pem") }
    private var namesURL: URL { directory.appendingPathComponent("names.txt") }

    init(applicationSupportURL: URL? = nil) {
        let root = applicationSupportURL ?? FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0].appendingPathComponent("PontoGrava", isDirectory: true)
        directory = root.appendingPathComponent("mcp-tls", isDirectory: true)
    }

    var exists: Bool {
        FileManager.default.fileExists(atPath: certURL.path)
            && FileManager.default.fileExists(atPath: keyURL.path)
    }

    /// Gera o certificado se ainda não existir.
    func ensureCertificate(names: [String]) throws {
        if !exists { try generate(names: names) }
    }

    /// Gera (ou substitui) o certificado. Clientes que confiavam no anterior precisam do novo.
    func generate(names: [String]) throws {
        let openssl = "/usr/bin/openssl"
        guard FileManager.default.isExecutableFile(atPath: openssl) else { throw McpTlsError.opensslMissing }

        let sans = Self.subjectAltNames(for: names)
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("pontograva-tls-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: staging,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: staging) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: openssl)
        process.arguments = [
            "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1",
            "-nodes", "-sha256", "-days", String(Self.validityDays),
            "-subj", "/CN=PontoGrava MCP",
            "-addext", "subjectAltName=\(sans)",
            "-keyout", staging.appendingPathComponent("key.pem").path,
            "-out", staging.appendingPathComponent("cert.pem").path
        ]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw McpTlsError.generationFailed(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let fm = FileManager.default
        try fm.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.appendingPathComponent("key.pem").path)
        for (name, destination) in [("key.pem", keyURL), ("cert.pem", certURL)] {
            try? fm.removeItem(at: destination)
            try fm.moveItem(at: staging.appendingPathComponent(name), to: destination)
        }
        try Data(Self.cleanNames(names).joined(separator: "\n").utf8).write(to: namesURL, options: .atomic)
    }

    func certificatePEM() -> String? {
        try? String(contentsOf: certURL, encoding: .utf8)
    }

    /// SHA-256 do certificado em DER, no formato do openssl (`AA:BB:…`).
    func fingerprint() -> String? {
        guard let pem = certificatePEM() else { return nil }
        let base64 = pem.split(separator: "\n")
            .filter { !$0.hasPrefix("-----") }
            .joined()
        guard let der = Data(base64Encoded: base64) else { return nil }
        return SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    /// Nomes/IPs com os quais o certificado foi gerado.
    func certificateNames() -> [String] {
        ((try? String(contentsOf: namesURL, encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    /// `true` se algum endereço atual da máquina não está coberto pelo certificado.
    func isStale(currentNames: [String]) -> Bool {
        let covered = Set(certificateNames())
        return !Set(Self.cleanNames(currentNames)).isSubset(of: covered)
    }

    // MARK: - Nomes e endereços

    /// IPv4 e hostname da máquina, em ordem de preferência para montar a URL.
    static func candidateNames() -> [String] {
        sortedForUse(localIPv4Addresses() + [ProcessInfo.processInfo.hostName])
    }

    /// IPs de VPN (Tailscale) primeiro, depois os da rede local e por último o nome `.local`,
    /// que só resolve na mesma rede (mDNS) e falha para agentes em outras redes.
    static func sortedForUse(_ names: [String]) -> [String] {
        func rank(_ name: String) -> Int {
            if isTailscaleAddress(name) { return 0 }
            return isIPv4(name) ? 1 : 2
        }
        let cleaned = cleanNames(names)
        return cleaned.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// 100.64.0.0/10, faixa que o Tailscale usa.
    static func isTailscaleAddress(_ value: String) -> Bool {
        guard isIPv4(value) else { return false }
        let parts = value.split(separator: ".").compactMap { Int($0) }
        return parts[0] == 100 && (64...127).contains(parts[1])
    }

    /// Texto do seletor de endereço: diz onde cada um alcança.
    static func describe(_ name: String) -> String {
        if isTailscaleAddress(name) { return "\(name) (Tailscale: funciona entre redes)" }
        if isIPv4(name) { return "\(name) (só na mesma rede local)" }
        return "\(name) (só na mesma rede, via Bonjour)"
    }

    static func localIPv4Addresses() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var addresses: [String] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            let flags = Int32(interface.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                address, socklen_t(address.pointee.sa_len),
                &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST
            ) == 0 else { continue }
            let ip = String(cString: buffer)
            if !ip.hasPrefix("169.254.") { addresses.append(ip) }
        }
        return addresses
    }

    /// Só aceita nomes DNS e IPv4 bem formados: o resultado vai para um argumento do openssl.
    static func cleanNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { name in
            (isIPv4(name) || isDNSName(name)) && seen.insert(name).inserted
        }
    }

    static func subjectAltNames(for names: [String]) -> String {
        var entries = ["DNS:localhost", "IP:127.0.0.1"]
        for name in cleanNames(names) where name != "localhost" && name != "127.0.0.1" {
            entries.append(isIPv4(name) ? "IP:\(name)" : "DNS:\(name)")
        }
        return entries.joined(separator: ",")
    }

    static func isIPv4(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            !part.isEmpty && part.count <= 3 && part.allSatisfy(\.isASCII) && part.allSatisfy(\.isNumber)
                && (Int(part) ?? 256) < 256
        }
    }

    static func isDNSName(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 253, !isIPv4(value) else { return false }
        let labels = value.split(separator: ".", omittingEmptySubsequences: false)
        // Último rótulo só com dígitos é um IP malformado (ex.: 1.2.3.256), não um nome.
        if labels.last?.allSatisfy(\.isNumber) == true { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
                && !label.hasPrefix("-") && !label.hasSuffix("-")
        }
    }
}
