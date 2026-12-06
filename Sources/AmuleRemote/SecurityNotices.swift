import SwiftUI
import Darwin

/// Avvisi di sicurezza della 1.5.3 (audit del 5/12/2026). Come ogni
/// spiegazione dell'app, il testo sta dietro una (i): sullo schermo resta
/// solo un'etichetta breve.

/// Classifica un host: «di casa» (rete locale, VPN) o raggiungibile da Internet.
enum HostExposure {
    /// true se almeno un indirizzo dell'host è pubblico. Nomi senza punto,
    /// `.local`, `.lan`, `.home.arpa` e `.fritz.box` sono di casa; gli altri
    /// nomi si risolvono con il DNS.
    static func isPublic(_ rawHost: String) async -> Bool {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty, host != "demo" else { return false }
        if let v = literalIsPublic(host) { return v }
        if !host.contains(".") { return false }
        for suffix in [".local", ".lan", ".home.arpa", ".fritz.box", ".internal"] where host.hasSuffix(suffix) {
            return false
        }
        return await Task.detached(priority: .utility) { resolvedIsPublic(host) }.value
    }

    /// nil se non è un indirizzo IP letterale.
    static func literalIsPublic(_ host: String) -> Bool? {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        var v4 = in_addr()
        if inet_pton(AF_INET, h, &v4) == 1 { return isPublicV4(UInt32(bigEndian: v4.s_addr)) }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, h, &v6) == 1 { return isPublicV6(v6) }
        return nil
    }

    private static func resolvedIsPublic(_ host: String) -> Bool {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return false }
        defer { freeaddrinfo(first) }
        var p: UnsafeMutablePointer<addrinfo>? = first
        while let ai = p {
            if ai.pointee.ai_family == AF_INET, let sa = ai.pointee.ai_addr {
                let a = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                if isPublicV4(UInt32(bigEndian: a.s_addr)) { return true }
            } else if ai.pointee.ai_family == AF_INET6, let sa = ai.pointee.ai_addr {
                let a = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                if isPublicV6(a) { return true }
            }
            p = ai.pointee.ai_next
        }
        return false
    }

    static func isPublicV4(_ a: UInt32) -> Bool {
        let b0 = a >> 24, b1 = (a >> 16) & 0xff
        if b0 == 10 || b0 == 127 || b0 == 0 { return false }
        if b0 == 172 && (16...31).contains(b1) { return false }
        if b0 == 192 && b1 == 168 { return false }
        if b0 == 169 && b1 == 254 { return false }
        if b0 == 100 && (64...127).contains(b1) { return false }   // CGNAT, Tailscale
        return true
    }

    static func isPublicV6(_ a: in6_addr) -> Bool {
        let b = withUnsafeBytes(of: a) { Array($0) }
        if b.allSatisfy({ $0 == 0 }) { return false }                         // ::
        if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return false }    // ::1
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return false }              // fe80::/10
        if (b[0] & 0xfe) == 0xfc { return false }                              // fc00::/7
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff {  // ::ffff:a.b.c.d
            return isPublicV4(UInt32(b[12]) << 24 | UInt32(b[13]) << 16 | UInt32(b[14]) << 8 | UInt32(b[15]))
        }
        return true
    }
}

/// Etichetta «Connessione non cifrata» con la (i), solo se l'host corrente
/// è pubblico (`AppState.hostIsPublic`). In un Form una vista vuota non viene
/// creata, quindi il calcolo sta in AppState e qui si legge solo il risultato.
struct PublicHostWarning: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if state.hostIsPublic {
            HStack {
                Label("Connessione non cifrata", systemImage: "exclamationmark.shield")
                    .foregroundStyle(.orange)
                Spacer(minLength: 8)
                #if !os(tvOS)
                info
                #endif
            }
            #if os(tvOS)
            info
            #endif
        }
    }

    private var info: InfoButton {
        InfoButton("Questo server è raggiungibile da Internet e il protocollo EC di aMule non è cifrato: chi intercetta il traffico vede i dati e può tentare di indovinare la password.",
                   "Da fuori casa è più sicuro collegarsi con una VPN verso la propria rete e usare l'indirizzo locale del server.")
    }
}

/// Riga mostrata quando su iCloud c'è una configurazione cifrata che questo
/// dispositivo non sa ancora aprire (manca la chiave del Portachiavi iCloud).
struct CloudKeyMissingRow: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if state.iCloudKeyMissing {
            HStack {
                Label("In attesa del Portachiavi iCloud", systemImage: "key.icloud")
                    .foregroundStyle(.orange)
                Spacer(minLength: 8)
                #if !os(tvOS)
                info
                #endif
            }
            #if os(tvOS)
            info
            #endif
        }
    }

    private var info: InfoButton {
        InfoButton("Su iCloud c'è una configurazione cifrata, ma la chiave per aprirla non è ancora arrivata su questo dispositivo.",
                   "Controlla che il Portachiavi iCloud sia attivo (Impostazioni › il tuo nome › iCloud › Password e Portachiavi) e attendi qualche minuto.")
    }
}
