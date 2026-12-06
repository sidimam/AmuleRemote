import Foundation
import Security
import CryptoKit

/// Sincronizzazione dei profili server e delle impostazioni tra i dispositivi
/// dell'utente tramite iCloud (opzionale, spenta di default).
///
/// Dalla 1.5.3 (audit di sicurezza del 5/12/2026, richiesta di Simone: «la
/// configurazione deve essere encrypted su cartella iCloud sincronizzata +
/// password su iCloud password»):
///  - profili (senza password), predefinito, cancellazioni e impostazioni
///    formano un unico documento JSON cifrato con AES-GCM a 256 bit
///    (`ConfigCrypto`), salvato come file nella cartella iCloud dell'app
///    (contenitore `iCloud.com.sdimambro.amule-remote`, `Config/amule-config.enc`);
///  - la stessa busta cifrata va anche nel KVS (`config.enc.v1`): Apple TV non
///    ha cartelle iCloud e legge solo quella. Nel KVS non c'è più nulla in chiaro;
///  - la chiave sta nel Portachiavi iCloud (voce sincronizzata nel gruppo
///    condiviso, `ConfigKeyStore`), le password EC pure (`Keychain`): chi non ha
///    il Portachiavi iCloud attivo non può decifrare la configurazione altrui;
///  - le 1.5.1/1.5.2 scrivevano tutto in chiaro nel KVS (`profiles.v1`,
///    `credentials.v1`, `settings.v1`…): se non esiste ancora un documento
///    cifrato `pull()` legge quei dati una volta, il primo `push()` li cifra e
///    cancella le chiavi vecchie. I dispositivi non aggiornati smettono di
///    sincronizzare finché non passano alla 1.5.3.
/// Nessun dato passa per server di terzi: solo l'account iCloud dell'utente.
enum CloudSync {
    static let enabledKey = KeychainSyncPolicy.enabledKey
    static let containerID = "iCloud.com.sdimambro.amule-remote"
    private static let blobKey = "config.enc.v1"
    // Chiavi in chiaro delle 1.5–1.5.2 (solo lettura per la migrazione, poi cancellate).
    private static let legacyProfilesKey = "profiles.v1"
    private static let legacyDefaultKey = "defaultProfile.v1"
    private static let legacyDeletedKey = "deletedProfiles.v1"
    private static let legacyCredentialsKey = "credentials.v1"
    private static let legacySettingsKey = "settings.v1"
    private static var legacyKeys: [String] {
        [legacyProfilesKey, legacyDefaultKey, legacyDeletedKey, legacyCredentialsKey, legacySettingsKey]
    }

    struct Credentials: Codable, Equatable {
        var password: String
        var modifiedAt: Date?
    }

    /// Interruttore dell'utente (UserDefaults, per dispositivo).
    static var isEnabled: Bool {
        isAvailable && UserDefaults.standard.bool(forKey: enabledKey)
    }

    /// True se il binario ha l'entitlement iCloud KVS: le build App Store
    /// (iOS, iPadOS, visionOS, tvOS, Mac App Store) e il DMG ufficiale (firmato
    /// Developer ID con profilo iCloud + SupportFiles/MacDirect.entitlements).
    /// Una build locale `swift build` senza firma/entitlements non lo ha: lì la
    /// funzione resta disattivata con una nota nelle impostazioni.
    static var isAvailable: Bool { KeychainSyncPolicy.available }

    struct Payload: Equatable {
        var profiles: [ServerProfile]
        var defaultID: UUID?
        var deleted: Set<UUID>
    }

    struct Settings: Codable, Equatable {
        var themeMode: String
        var appLanguage: String
        var idleTimeout: Int
        var iconColor: String
        var updatedAt: Date
    }

    /// Il documento che viaggia cifrato. `ServerProfile` lo codifica senza password.
    struct Document: Codable {
        var profiles: [ServerProfile] = []
        var defaultID: UUID?
        var deleted: [UUID] = []
        var settings: Settings?
        var savedAt: Date = .now
    }

    /// Esito della lettura da iCloud.
    enum ReadResult {
        case none               // nessun documento cifrato
        case document(Document)
        case locked             // c'è, ma la chiave del Portachiavi iCloud non lo apre (ancora)
    }

    private static var store: NSUbiquitousKeyValueStore { .default }

    /// Notifica di cambiamento arrivato da un altro dispositivo (KVS o cartella iCloud).
    static let changeNotification = Notification.Name("AmuleCloudConfigChanged")

    /// True quando su iCloud c'è una configurazione cifrata che questo
    /// dispositivo non riesce ad aprire: manca la chiave del Portachiavi iCloud.
    static var isLocked: Bool { if case .locked = read() { return true }; return false }

    // MARK: Avvio

    private static var started = false

    /// Osserva il KVS e la cartella iCloud; ogni cambiamento diventa `changeNotification`.
    static func start() {
        guard isAvailable, !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: NSUbiquitousKeyValueStore.default, queue: .main) { _ in
            NotificationCenter.default.post(name: changeNotification, object: nil)
        }
        store.synchronize()
        CloudFolder.shared.start {
            NotificationCenter.default.post(name: changeNotification, object: nil)
        }
    }

    // MARK: Lettura e scrittura del documento

    /// Il documento più recente fra il file nella cartella iCloud e la copia nel KVS.
    static func read() -> ReadResult {
        guard isAvailable else { return .none }
        let envelopes = [CloudFolder.shared.read(), store.data(forKey: blobKey)].compactMap { $0 }
        guard !envelopes.isEmpty else { return .none }
        guard let key = ConfigKeyStore.load() else { return .locked }
        let docs = envelopes.compactMap { env -> Document? in
            guard let plain = try? ConfigCrypto.open(env, key: key) else { return nil }
            return try? JSONDecoder().decode(Document.self, from: plain)
        }
        guard let newest = docs.max(by: { $0.savedAt < $1.savedAt }) else { return .locked }
        return .document(newest)
    }

    /// Cifra e scrive il documento nella cartella iCloud e nel KVS; poi
    /// cancella i dati in chiaro delle versioni precedenti. Non scrive nulla se
    /// su iCloud c'è già una configurazione che non sappiamo aprire.
    @discardableResult
    private static func write(_ doc: Document) -> Bool {
        guard isAvailable else { return false }
        let key: SymmetricKey
        if let k = ConfigKeyStore.load() {
            key = k
        } else {
            // Chiave nuova solo se su iCloud non c'è una configurazione cifrata
            // con un'altra chiave (arriverà dal Portachiavi iCloud).
            if case .locked = read() { return false }
            guard let k = ConfigKeyStore.create() else { return false }
            key = k
        }
        var d = doc
        d.savedAt = .now
        guard let plain = try? JSONEncoder().encode(d),
              let env = try? ConfigCrypto.seal(plain, key: key) else { return false }
        store.set(env, forKey: blobKey)
        for k in legacyKeys { store.removeObject(forKey: k) }
        store.synchronize()
        CloudFolder.shared.write(env)
        return true
    }

    private static func currentDocument() -> Document? {
        switch read() {
        case .document(let d): return d
        case .none: return Document()
        case .locked: return nil
        }
    }

    /// Scrive lo stato locale su iCloud (le impostazioni già presenti restano).
    static func push(_ payload: Payload) {
        guard var doc = currentDocument() else { return }
        if doc.settings == nil { doc.settings = legacySettings() }
        doc.profiles = payload.profiles
        doc.defaultID = payload.defaultID
        doc.deleted = Array(payload.deleted)
        write(doc)
    }

    /// Legge lo stato presente su iCloud (nil se non c'è nulla o se è cifrato
    /// con una chiave non ancora arrivata).
    static func pull() -> Payload? {
        guard isAvailable else { return nil }
        switch read() {
        case .document(let d):
            return Payload(profiles: d.profiles, defaultID: d.defaultID, deleted: Set(d.deleted))
        case .locked:
            return nil
        case .none:
            return legacyPull()
        }
    }

    static func pushSettings(_ settings: Settings) {
        guard var doc = currentDocument() else { return }
        if doc.profiles.isEmpty, let legacy = legacyPull() {
            // Primo documento: porta con sé anche i profili delle versioni precedenti.
            doc.profiles = legacy.profiles.map { $0.withoutSecrets }
            doc.defaultID = legacy.defaultID
            doc.deleted = Array(legacy.deleted)
        }
        doc.settings = settings
        write(doc)
    }

    static func pullSettings() -> Settings? {
        guard isAvailable else { return nil }
        switch read() {
        case .document(let d): return d.settings
        case .locked: return nil
        case .none: return legacySettings()
        }
    }

    // MARK: Dati in chiaro delle 1.5–1.5.2 (solo migrazione)

    private static func legacyPull() -> Payload? {
        store.synchronize()
        guard let data = store.data(forKey: legacyProfilesKey),
              var profiles = try? JSONDecoder().decode([ServerProfile].self, from: data) else { return nil }
        // Password in chiaro: si importano (finiscono nel Portachiavi con il
        // salvataggio dei profili) e il primo push le cancella dal KVS.
        if let cdata = store.data(forKey: legacyCredentialsKey),
           let creds = try? JSONDecoder().decode([String: Credentials].self, from: cdata) {
            for i in profiles.indices {
                guard let c = creds[profiles[i].id.uuidString], !c.password.isEmpty else { continue }
                var withCred = profiles[i]
                withCred.password = c.password
                withCred.secretsModifiedAt = c.modifiedAt
                profiles[i] = profiles[i].mergingSecrets(from: withCred)
            }
        }
        let defaultID = store.string(forKey: legacyDefaultKey).flatMap(UUID.init(uuidString:))
        let deleted = Set((store.array(forKey: legacyDeletedKey) as? [String] ?? []).compactMap(UUID.init(uuidString:)))
        return Payload(profiles: profiles, defaultID: defaultID, deleted: deleted)
    }

    private static func legacySettings() -> Settings? {
        guard let data = store.data(forKey: legacySettingsKey) else { return nil }
        return try? JSONDecoder().decode(Settings.self, from: data)
    }
}

#if DEBUG
extension CloudSync {
    /// Prova della cifratura (`-cloudSelfTest`): giro completo, chiave sbagliata,
    /// busta manomessa, nessuna password e nessun host in chiaro.
    static func selfTest() -> String {
        var out: [String] = []
        func check(_ name: String, _ ok: Bool) { out.append("\(ok ? "OK " : "KO ") \(name)") }
        let k1 = SymmetricKey(size: .bits256), k2 = SymmetricKey(size: .bits256)
        let prof = ServerProfile(name: "Casa", host: "selftest.example", port: 4712, updatedAt: .now,
                                 password: "SegretoDiProva", secretsModifiedAt: .now)
        let doc = Document(profiles: [prof], defaultID: prof.id, deleted: [],
                           settings: Settings(themeMode: "system", appLanguage: "system", idleTimeout: 120, iconColor: "default", updatedAt: .now))
        do {
            let plain = try JSONEncoder().encode(doc)
            check("documento senza password", !String(decoding: plain, as: UTF8.self).contains("SegretoDiProva"))
            let env = try ConfigCrypto.seal(plain, key: k1)
            let envText = String(decoding: env, as: UTF8.self)
            check("busta senza host né password in chiaro", !envText.contains("selftest.example") && !envText.contains("SegretoDiProva"))
            let back = try JSONDecoder().decode(Document.self, from: ConfigCrypto.open(env, key: k1))
            check("giro completo", back.profiles.first?.host == "selftest.example" && back.profiles.first?.password == nil && back.defaultID == prof.id)
            do { _ = try ConfigCrypto.open(env, key: k2); check("chiave sbagliata rifiutata", false) }
            catch { check("chiave sbagliata rifiutata", (error as? ConfigCrypto.CryptoError) == .wrongKey) }
            var e = try JSONDecoder().decode(ConfigCrypto.Envelope.self, from: env)
            e.box[e.box.count - 1] ^= 0x01
            do { _ = try ConfigCrypto.open(try JSONEncoder().encode(e), key: k1); check("busta manomessa rifiutata", false) }
            catch { check("busta manomessa rifiutata", true) }
        } catch {
            out.append("KO errore \(error)")
        }
        return out.joined(separator: "\n")
    }
}
#endif

// MARK: - Cifratura

/// Busta cifrata: AES-GCM 256 (nonce + testo + tag in `box`) e un'impronta
/// della chiave (`kid`) per riconoscere una chiave diversa senza tentare.
enum ConfigCrypto {
    struct Envelope: Codable {
        var v: Int
        var kid: String
        var box: Data
    }

    enum CryptoError: Error { case wrongKey, unsupported }

    static func keyID(_ key: SymmetricKey) -> String {
        let digest = key.withUnsafeBytes { SHA256.hash(data: Data($0)) }
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func seal(_ plain: Data, key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.seal(plain, using: key)
        guard let combined = box.combined else { throw CryptoError.unsupported }
        return try JSONEncoder().encode(Envelope(v: 1, kid: keyID(key), box: combined))
    }

    static func open(_ data: Data, key: SymmetricKey) throws -> Data {
        let env = try JSONDecoder().decode(Envelope.self, from: data)
        guard env.v == 1 else { throw CryptoError.unsupported }
        guard env.kid == keyID(key) else { throw CryptoError.wrongKey }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: env.box), using: key)
    }
}

/// Chiave della configurazione nel Portachiavi iCloud: voce sincronizzata nel
/// gruppo condiviso da tutte le varianti dell'app (App Store, DMG, Apple TV).
enum ConfigKeyStore {
    private static let service = "aMule Remote Config"
    private static let account = "config-key-v1"

    private static func query() -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanTrue!,
            kSecAttrAccessGroup as String: Keychain.sharedAccessGroup,
        ]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = kCFBooleanTrue
        #endif
        return q
    }

    static func load() -> SymmetricKey? {
        var q = query()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data, data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    /// Crea e salva una chiave nuova; nil se il Portachiavi non la accetta.
    static func create() -> SymmetricKey? {
        let key = SymmetricKey(size: .bits256)
        var add = query()
        add[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        add[kSecAttrLabel as String] = "aMule Remote — chiave della configurazione iCloud"
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return load() }
        return key
    }
}

// MARK: - Cartella iCloud

/// File cifrato nella cartella iCloud dell'app. Apple TV non ha cartelle
/// iCloud: lì questa parte non esiste e conta solo la copia nel KVS.
final class CloudFolder: NSObject {
    static let shared = CloudFolder()
    static let fileName = "amule-config.enc"

    #if os(tvOS)
    func start(onChange: @escaping () -> Void) {}
    func read() -> Data? { nil }
    func write(_ data: Data) {}
    #else
    private var fileURL: URL?
    private var query: NSMetadataQuery?
    private var onChange: (() -> Void)?

    func start(onChange: @escaping () -> Void) {
        self.onChange = onChange
        // url(forUbiquityContainerIdentifier:) può bloccare: mai sul main thread.
        DispatchQueue.global(qos: .utility).async {
            guard FileManager.default.ubiquityIdentityToken != nil,
                  let base = FileManager.default.url(forUbiquityContainerIdentifier: CloudSync.containerID) else { return }
            let dir = base.appendingPathComponent("Config", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(Self.fileName)
            DispatchQueue.main.async {
                self.fileURL = url
                self.startQuery()
                onChange()
            }
        }
    }

    private func startQuery() {
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        q.predicate = NSPredicate(format: "%K == %@", NSMetadataItemFSNameKey, Self.fileName)
        NotificationCenter.default.addObserver(self, selector: #selector(queryChanged),
                                               name: .NSMetadataQueryDidUpdate, object: q)
        NotificationCenter.default.addObserver(self, selector: #selector(queryChanged),
                                               name: .NSMetadataQueryDidFinishGathering, object: q)
        q.start()
        query = q
    }

    @objc private func queryChanged() {
        if let url = fileURL { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }
        onChange?()
    }

    func read() -> Data? {
        guard let url = fileURL else { return nil }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var out: Data?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in
            out = try? Data(contentsOf: u)
        }
        return out
    }

    func write(_ data: Data) {
        guard let url = fileURL else { return }
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &err) { u in
            try? data.write(to: u, options: .atomic)
        }
    }
    #endif
}

// MARK: - Logica di fusione (AppState)

extension AppState {
    /// ID dei profili cancellati localmente (tombstone), così una cancellazione
    /// si propaga agli altri dispositivi invece di essere "risuscitata".
    var deletedProfileIDs: Set<UUID> {
        get {
            Set((UserDefaults.standard.stringArray(forKey: "deletedProfileIDs") ?? []).compactMap(UUID.init(uuidString:)))
        }
        set {
            UserDefaults.standard.set(newValue.map(\.uuidString), forKey: "deletedProfileIDs")
        }
    }

    /// Da chiamare all'avvio: osserva iCloud (anche con la sincronizzazione
    /// spenta, per proporre il ripristino) e, se attiva, fonde subito.
    func startCloudSync() {
        guard CloudSync.isAvailable else { return }
        NotificationCenter.default.addObserver(forName: CloudSync.changeNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.cloudStoreChanged() }
        }
        CloudSync.start()
        cloudStoreChanged()
    }

    /// Reagisce a un cambiamento del KVS (o all'avvio).
    func cloudStoreChanged() {
        iCloudKeyMissing = iCloudSyncEnabled && CloudSync.isLocked
        guard let remote = CloudSync.pull() else { return }
        if iCloudSyncEnabled {
            mergeFromCloud(remote)
            applyCloudSettingsIfNewer()
        } else if profiles.isEmpty {
            // Dispositivo nuovo: proponi il ripristino dei profili trovati su iCloud.
            let usable = remote.profiles.filter { !remote.deleted.contains($0.id) }
            cloudProfilesAvailable = usable.count
        }
    }

    /// Fusione: vince il profilo modificato più di recente; le cancellazioni
    /// (di qualunque dispositivo) prevalgono; server uguali (host:porta)
    /// creati separatamente sui due lati non vengono duplicati.
    func mergeFromCloud(_ remote: CloudSync.Payload) {
        var deleted = deletedProfileIDs.union(remote.deleted)
        var merged = profiles.filter { !deleted.contains($0.id) }
        for r in remote.profiles where !deleted.contains(r.id) {
            if let i = merged.firstIndex(where: { $0.id == r.id }) {
                if (r.updatedAt ?? .distantPast) > (merged[i].updatedAt ?? .distantPast) {
                    // Campi del remoto, ma la password più recente fra le due:
                    // una copia senza password non cancella quella nota.
                    merged[i] = r.mergingSecrets(from: merged[i])
                } else {
                    merged[i] = merged[i].mergingSecrets(from: r)
                }
            } else if let j = merged.firstIndex(where: { $0.host == r.host && $0.port == r.port }) {
                // Stesso server, id diverso: resta la copia locale (con la
                // password del remoto se più recente o se a noi manca).
                merged[j] = merged[j].mergingSecrets(from: r)
                deleted.insert(r.id)
            } else {
                merged.append(r)
            }
        }
        deletedProfileIDs = deleted
        if merged != profiles { profiles = merged }
        if defaultProfileID == nil || !merged.contains(where: { $0.id == defaultProfileID }) {
            if let rid = remote.defaultID, merged.contains(where: { $0.id == rid }) {
                defaultProfileID = rid
            } else {
                defaultProfileID = merged.first?.id
            }
        }
        // Riallinea anche il lato remoto (tombstone e profili fusi).
        pushProfilesToCloud()
        // Campi di connessione vuoti (primo avvio): proponi il predefinito.
        if host.isEmpty, let def = merged.first(where: { $0.id == defaultProfileID }) {
            applyProfile(def)
        } else if password.isEmpty, let cur = currentProfile, cur.hasPassword {
            // Password arrivata da iCloud per il server già impostato.
            applyProfile(cur)
        }
    }

    func pushProfilesToCloud() {
        guard iCloudSyncEnabled else { return }
        CloudSync.push(.init(profiles: profiles, defaultID: defaultProfileID, deleted: deletedProfileIDs))
    }

    /// Data dell'ultima modifica locale delle impostazioni sincronizzate.
    private static let settingsUpdatedKey = "settingsUpdatedAt"
    private static var applyingCloudSettings = false

    private var currentCloudSettings: CloudSync.Settings {
        CloudSync.Settings(themeMode: themeMode.rawValue, appLanguage: appLanguage.rawValue,
                           idleTimeout: idleTimeout, iconColor: iconColor,
                           updatedAt: UserDefaults.standard.object(forKey: Self.settingsUpdatedKey) as? Date ?? .distantPast)
    }

    /// Chiamata dai didSet di aspetto, lingua, timeout offline e colore app.
    func pushSettingsToCloud() {
        guard !Self.applyingCloudSettings else { return }
        UserDefaults.standard.set(Date.now, forKey: Self.settingsUpdatedKey)
        guard iCloudSyncEnabled else { return }
        CloudSync.pushSettings(currentCloudSettings)
    }

    /// Applica le impostazioni presenti su iCloud se più recenti di quelle locali.
    func applyCloudSettingsIfNewer() {
        guard iCloudSyncEnabled, let remote = CloudSync.pullSettings() else { return }
        let local = currentCloudSettings
        guard remote.updatedAt > local.updatedAt else {
            if remote != local { CloudSync.pushSettings(local) }
            return
        }
        Self.applyingCloudSettings = true
        defer { Self.applyingCloudSettings = false }
        if let t = ThemeMode(rawValue: remote.themeMode), t != themeMode { themeMode = t }
        if let l = AppLanguage(rawValue: remote.appLanguage), l != appLanguage { appLanguage = l }
        if remote.idleTimeout != idleTimeout { idleTimeout = remote.idleTimeout }
        if remote.iconColor != iconColor { iconColor = remote.iconColor }
        UserDefaults.standard.set(remote.updatedAt, forKey: Self.settingsUpdatedKey)
    }

    /// Attiva/disattiva la sincronizzazione. I profili viaggiano nel KVS, le
    /// password nel Portachiavi iCloud: le voci passano alla variante
    /// sincronizzata (o tornano locali) insieme all'interruttore.
    func setCloudSync(_ enabled: Bool) {
        guard CloudSync.isAvailable, enabled != iCloudSyncEnabled else { return }
        iCloudSyncEnabled = enabled
        Keychain.setSynchronizable(enabled, accounts: Array(Set(profiles.map(\.address))))
        if enabled {
            cloudProfilesAvailable = 0
            if let remote = CloudSync.pull() {
                mergeFromCloud(remote)
            } else {
                pushProfilesToCloud()
            }
            applyCloudSettingsIfNewer()
        }
        iCloudKeyMissing = enabled && CloudSync.isLocked
    }

    /// Pulsante "Ripristina da iCloud" del banner sulla schermata di connessione.
    func restoreProfilesFromCloud() {
        setCloudSync(true)
        if let def = profiles.first(where: { $0.id == defaultProfileID }) ?? profiles.first {
            applyProfile(def)
        }
    }
}
