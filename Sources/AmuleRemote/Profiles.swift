import Foundation

/// Un profilo di connessione: un server amuled salvato con nome.
///
/// La password è un campo del profilo IN MEMORIA, ma dalla 1.5.3 non viene mai
/// scritta negli UserDefaults né in iCloud KVS (erano in chiaro: audit di
/// sicurezza del 5/12/2026). Vive solo nel Portachiavi, voce "host:port"
/// (`Keychain`), sincronizzata nel gruppo condiviso quando la sincronizzazione
/// iCloud è attiva: così arriva sugli altri dispositivi col Portachiavi iCloud.
/// Le 1.5.1 e 1.5.2 la scrivevano nel profilo: `ProfileStore.load()` la sposta
/// nel Portachiavi al primo avvio e riscrive i profili senza.
struct ServerProfile: Identifiable, Codable, Equatable, Hashable {
    var id = UUID()
    var name: String
    var host: String
    var port: Int
    /// Ultima modifica (per la fusione dei profili sincronizzati via iCloud:
    /// vince la versione più recente). Assente nei profili delle build < 18.
    var updatedAt: Date? = nil
    /// Password EC del server, solo in memoria (vedi sopra). nil = non ancora nota.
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

extension ServerProfile {
    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, updatedAt, password, secretsModifiedAt
    }

    /// Chiave di `JSONEncoder.userInfo`: id dei profili da scrivere ANCORA con
    /// la password, perché il Portachiavi non l'ha accettata (non si perde mai
    /// una password nota). Senza questa chiave la password non viene scritta.
    static let keepSecretsKey = CodingUserInfoKey(rawValue: "amule.keepSecrets")!

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        host = try c.decode(String.self, forKey: .host)
        port = try c.decode(Int.self, forKey: .port)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        // Letta solo per la migrazione dai dati delle 1.5.1/1.5.2.
        password = try c.decodeIfPresent(String.self, forKey: .password)
        secretsModifiedAt = try c.decodeIfPresent(Date.self, forKey: .secretsModifiedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(host, forKey: .host)
        try c.encode(port, forKey: .port)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
        if let keep = encoder.userInfo[Self.keepSecretsKey] as? Set<UUID>, keep.contains(id) {
            try c.encodeIfPresent(password, forKey: .password)
            try c.encodeIfPresent(secretsModifiedAt, forKey: .secretsModifiedAt)
        }
    }
}

enum ProfileStore {
    private static let profilesKey = "serverProfiles"
    private static let defaultKey = "defaultProfileID"

    /// Profili salvati, con la password presa dal Portachiavi. Se i dati
    /// contengono ancora password in chiaro (1.5.1/1.5.2) le sposta nel
    /// Portachiavi e riscrive i profili senza.
    static func load() -> [ServerProfile] {
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              var list = try? JSONDecoder().decode([ServerProfile].self, from: data) else { return [] }
        var plaintext = false
        for i in list.indices {
            if list[i].hasPassword {
                plaintext = true
            } else if let pw = Keychain.loadPassword(account: list[i].address), !pw.isEmpty {
                list[i].password = pw
            }
        }
        if plaintext { save(list) }
        return list
    }

    /// Scrive i profili senza password; le password vanno nel Portachiavi.
    /// Una password che il Portachiavi rifiuta resta nel profilo, come prima.
    static func save(_ profiles: [ServerProfile]) {
        var keep = Set<UUID>()
        for p in profiles where p.hasPassword {
            let pw = p.password ?? ""
            if Keychain.loadPassword(account: p.address) == pw { continue }
            Keychain.savePassword(pw, account: p.address)
            if Keychain.loadPassword(account: p.address) != pw { keep.insert(p.id) }
        }
        let encoder = JSONEncoder()
        encoder.userInfo[ServerProfile.keepSecretsKey] = keep
        if let data = try? encoder.encode(profiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
    }

    /// I profili sono già stati salvati almeno una volta (anche come elenco
    /// vuoto): serve a non ripetere la migrazione dai campi host/porta.
    static var everSaved: Bool { UserDefaults.standard.object(forKey: profilesKey) != nil }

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

    /// Password nota per un server: quella del profilo in memoria, altrimenti
    /// la voce del Portachiavi (anche se è arrivata da iCloud dopo l'avvio).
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
