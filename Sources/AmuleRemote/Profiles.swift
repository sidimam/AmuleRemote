import Foundation

/// Un profilo di connessione: un server amuled salvato con nome.
///
/// Dalla 1.5.1 la configurazione completa del server, password compresa, vive
/// NEL PROFILO (come in Unraid Drive): si salva con i profili e, con la
/// sincronizzazione attiva, viaggia su iCloud insieme a loro. Un iPhone nuovo
/// o un'Apple TV ricevono così server e password in un colpo solo.
/// Le build precedenti tenevano la password nel Portachiavi con account
/// "host:port": quelle voci restano (le leggono ancora le versioni vecchie)
/// e vengono importate nel profilo al primo avvio (`migrateLegacyPasswords`).
struct ServerProfile: Identifiable, Codable, Equatable, Hashable {
    var id = UUID()
    var name: String
    var host: String
    var port: Int
    /// Ultima modifica (per la fusione dei profili sincronizzati via iCloud:
    /// vince la versione più recente). Assente nei profili delle build < 18.
    var updatedAt: Date? = nil
    /// Password EC del server (dalla 1.5.1). nil = non ancora nota.
    var password: String? = nil
    /// Ultima modifica della password: nella fusione vince la più recente e
    /// una copia senza password non cancella mai quella nota.
    var secretsModifiedAt: Date? = nil

    var address: String { "\(host):\(port)" }

    var hasPassword: Bool { !(password ?? "").isEmpty }

    /// Copia senza credenziali.
    var withoutSecrets: ServerProfile {
        var p = self
        p.password = nil
        p.secretsModifiedAt = nil
        return p
    }

    /// Questo profilo con la password più recente fra la propria e quella di
    /// `other` (stesso server). Una copia senza password non cancella nulla.
    func mergingSecrets(from other: ServerProfile) -> ServerProfile {
        guard other.hasPassword else { return self }
        guard hasPassword else {
            var p = self
            p.password = other.password
            p.secretsModifiedAt = other.secretsModifiedAt
            return p
        }
        if (other.secretsModifiedAt ?? .distantPast) > (secretsModifiedAt ?? .distantPast) {
            var p = self
            p.password = other.password
            p.secretsModifiedAt = other.secretsModifiedAt
            return p
        }
        return self
    }
}

enum ProfileStore {
    private static let profilesKey = "serverProfiles"
    private static let defaultKey = "defaultProfileID"

    static func load() -> [ServerProfile] {
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let list = try? JSONDecoder().decode([ServerProfile].self, from: data) else { return [] }
        return list
    }

    static func save(_ profiles: [ServerProfile]) {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
    }

    static var defaultID: UUID? {
        get {
            guard let s = UserDefaults.standard.string(forKey: defaultKey) else { return nil }
            return UUID(uuidString: s)
        }
        set {
            if let id = newValue {
                UserDefaults.standard.set(id.uuidString, forKey: defaultKey)
            } else {
                UserDefaults.standard.removeObject(forKey: defaultKey)
            }
        }
    }

    /// Password nota per un server: quella del profilo, altrimenti la voce del
    /// Portachiavi delle build precedenti (importazione pigra).
    static func password(host: String, port: Int, in profiles: [ServerProfile]? = nil) -> String? {
        let list = profiles ?? load()
        if let p = list.first(where: { $0.host == host && $0.port == port }), p.hasPassword {
            return p.password
        }
        if let legacy = Keychain.loadPassword(account: "\(host):\(port)"), !legacy.isEmpty {
            return legacy
        }
        return nil
    }

    /// Profilo predefinito (o, in mancanza, quello dei campi host/porta salvati)
    /// con la sua password: per i controlli in background e le azioni rapide.
    static func defaultConnection() -> (host: String, port: Int, password: String)? {
        let defaults = UserDefaults.standard
        var host = defaults.string(forKey: "host") ?? ""
        var port = defaults.object(forKey: "port") as? Int ?? 4712
        let list = load()
        if let def = defaultID, let p = list.first(where: { $0.id == def }) {
            host = p.host
            port = p.port
        }
        guard !host.isEmpty, host.uppercased() != "DEMO",
              let pw = password(host: host, port: port, in: list), !pw.isEmpty else { return nil }
        return (host, port, pw)
    }
}
