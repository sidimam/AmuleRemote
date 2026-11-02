import Foundation
import Security

/// Sincronizzazione dei profili server tra i dispositivi dell'utente tramite
/// iCloud (opzionale, spenta di default):
///  - l'elenco dei profili, il profilo predefinito e le cancellazioni viaggiano
///    nell'iCloud Key-Value Storage (NSUbiquitousKeyValueStore);
///  - dalla 1.5.1 la password fa parte del profilo e viaggia con lui: dentro
///    `profiles.v1` e, a parte, in `credentials.v1` (id → password), che le
///    build ≤ 1.5 non conoscono e quindi non riscrivono: se una di quelle
///    ripubblica `profiles.v1` senza password, le credenziali non si perdono.
/// Nessun dato passa per server di terzi: solo l'account iCloud dell'utente.
enum CloudSync {
    static let enabledKey = KeychainSyncPolicy.enabledKey
    private static let profilesKey = "profiles.v1"
    private static let defaultKey = "defaultProfile.v1"
    private static let deletedKey = "deletedProfiles.v1"
    private static let credentialsKey = "credentials.v1"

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

    private static var store: NSUbiquitousKeyValueStore { .default }

    /// Scrive lo stato locale su iCloud.
    static func push(_ payload: Payload) {
        guard isAvailable else { return }
        if let data = try? JSONEncoder().encode(payload.profiles) {
            store.set(data, forKey: profilesKey)
        }
        var creds: [String: Credentials] = [:]
        for p in payload.profiles where p.hasPassword {
            creds[p.id.uuidString] = Credentials(password: p.password ?? "", modifiedAt: p.secretsModifiedAt)
        }
        if let data = try? JSONEncoder().encode(creds) {
            store.set(data, forKey: credentialsKey)
        }
        if let id = payload.defaultID {
            store.set(id.uuidString, forKey: defaultKey)
        } else {
            store.removeObject(forKey: defaultKey)
        }
        store.set(payload.deleted.map(\.uuidString), forKey: deletedKey)
        store.synchronize()
    }

    /// Legge lo stato presente su iCloud (nil se non c'è nulla).
    static func pull() -> Payload? {
        guard isAvailable else { return nil }
        store.synchronize()
        guard let data = store.data(forKey: profilesKey),
              var profiles = try? JSONDecoder().decode([ServerProfile].self, from: data) else { return nil }
        // Credenziali a parte: vince la più recente fra profilo e mappa.
        if let cdata = store.data(forKey: credentialsKey),
           let creds = try? JSONDecoder().decode([String: Credentials].self, from: cdata) {
            for i in profiles.indices {
                guard let c = creds[profiles[i].id.uuidString], !c.password.isEmpty else { continue }
                var withCred = profiles[i]
                withCred.password = c.password
                withCred.secretsModifiedAt = c.modifiedAt
                profiles[i] = profiles[i].mergingSecrets(from: withCred)
            }
        }
        let defaultID = store.string(forKey: defaultKey).flatMap(UUID.init(uuidString:))
        let deleted = Set((store.array(forKey: deletedKey) as? [String] ?? []).compactMap(UUID.init(uuidString:)))
        return Payload(profiles: profiles, defaultID: defaultID, deleted: deleted)
    }

    // MARK: Impostazioni dell'app (dalla 1.5): aspetto, lingua, timeout offline, colore.

    private static let settingsKey = "settings.v1"

    struct Settings: Codable, Equatable {
        var themeMode: String
        var appLanguage: String
        var idleTimeout: Int
        var iconColor: String
        var updatedAt: Date
    }

    static func pushSettings(_ settings: Settings) {
        guard isAvailable, let data = try? JSONEncoder().encode(settings) else { return }
        store.set(data, forKey: settingsKey)
    }

    static func pullSettings() -> Settings? {
        guard isAvailable, let data = store.data(forKey: settingsKey) else { return nil }
        return try? JSONDecoder().decode(Settings.self, from: data)
    }

    /// Notifica di cambiamento arrivato da un altro dispositivo.
    static var changeNotification: Notification.Name {
        NSUbiquitousKeyValueStore.didChangeExternallyNotification
    }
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
                                               object: NSUbiquitousKeyValueStore.default,
                                               queue: .main) { [weak self] _ in
            Task { @MainActor in self?.cloudStoreChanged() }
        }
        cloudStoreChanged()
    }

    /// Reagisce a un cambiamento del KVS (o all'avvio).
    func cloudStoreChanged() {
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

    /// Attiva/disattiva la sincronizzazione. Le password fanno parte dei
    /// profili (dalla 1.5.1) e viaggiano con loro: il Portachiavi non c'entra più.
    func setCloudSync(_ enabled: Bool) {
        guard CloudSync.isAvailable, enabled != iCloudSyncEnabled else { return }
        iCloudSyncEnabled = enabled
        if enabled {
            cloudProfilesAvailable = 0
            if let remote = CloudSync.pull() {
                mergeFromCloud(remote)
            } else {
                pushProfilesToCloud()
            }
            applyCloudSettingsIfNewer()
        }
    }

    /// Pulsante "Ripristina da iCloud" del banner sulla schermata di connessione.
    func restoreProfilesFromCloud() {
        setCloudSync(true)
        if let def = profiles.first(where: { $0.id == defaultProfileID }) ?? profiles.first {
            applyProfile(def)
        }
    }
}
