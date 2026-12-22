import Foundation
import SwiftUI
import UserNotifications

enum AppSection: String, CaseIterable, Identifiable {
    case downloads = "Trasferimenti"
    case search = "Ricerca"
    case servers = "Server"
    case shared = "Condivisi"
    case stats = "Statistiche"
    case log = "Log"
    case prefs = "Impostazioni aMule"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .downloads: return "tray.and.arrow.down.fill"
        case .search: return "magnifyingglass"
        case .servers: return "server.rack"
        case .shared: return "folder.fill"
        case .stats: return "chart.bar.fill"
        case .log: return "doc.text.fill"
        case .prefs: return "gearshape.fill"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    let client = ECClient()

    // Connection settings. Backed by UserDefaults manually (not @AppStorage):
    // @AppStorage inside an ObservableObject does not fire objectWillChange,
    // which left bound controls like the idle-timeout Picker "stuck".
    @Published var host: String {
        didSet {
            UserDefaults.standard.set(host, forKey: "host")
            if host != oldValue { refreshHostExposure() }
        }
    }
    /// L'host corrente è raggiungibile da Internet (EC non è cifrato: avviso dietro la (i)).
    @Published var hostIsPublic = false
    private var hostExposureTask: Task<Void, Never>?

    /// Ricalcola `hostIsPublic` (con una piccola attesa: non risolvere il DNS a ogni tasto).
    func refreshHostExposure() {
        hostExposureTask?.cancel()
        let h = host
        hostExposureTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            let v = await HostExposure.isPublic(h)
            guard !Task.isCancelled else { return }
            await MainActor.run { if self?.hostIsPublic != v { self?.hostIsPublic = v } }
        }
    }
    @Published var port: Int { didSet { UserDefaults.standard.set(port, forKey: "port") } }
    @Published var autoConnect: Bool { didSet { UserDefaults.standard.set(autoConnect, forKey: "autoConnect") } }
    // Auto-disconnect after this many seconds of inactivity (0 = disabled).
    @Published var idleTimeout: Int { didSet { UserDefaults.standard.set(idleTimeout, forKey: "idleTimeout"); pushSettingsToCloud() } }
    @Published var password: String = ""

    // Profili server (default = quello proposto all'avvio e usato in background).
    @Published var profiles: [ServerProfile] {
        didSet {
            ProfileStore.save(profiles)
            if profiles != oldValue { pushProfilesToCloud() }
        }
    }
    @Published var defaultProfileID: UUID? {
        didSet {
            ProfileStore.defaultID = defaultProfileID
            if defaultProfileID != oldValue { pushProfilesToCloud() }
        }
    }
    // Sincronizzazione iCloud dei profili (opzionale, spenta di default; CloudSync.swift).
    @Published var iCloudSyncEnabled: Bool { didSet { UserDefaults.standard.set(iCloudSyncEnabled, forKey: CloudSync.enabledKey) } }
    /// Profili trovati su iCloud da un dispositivo senza profili (banner "Ripristina").
    @Published var cloudProfilesAvailable = 0
    /// Su iCloud c'è una configurazione cifrata ma la chiave del Portachiavi
    /// iCloud non è (ancora) su questo dispositivo.
    @Published var iCloudKeyMissing = false

    // Aspetto: chiaro / scuro / sistema.
    @Published var themeMode: ThemeMode {
        didSet {
            UserDefaults.standard.set(themeMode.rawValue, forKey: "themeMode")
            themeMode.applyToApplication()   // macOS: NSApp.appearance (fix transizioni)
            pushSettingsToCloud()
        }
    }

    // Lingua: di sistema o forzata (cambio live per la UI, completo al riavvio).
    @Published var appLanguage: AppLanguage {
        didSet {
            UserDefaults.standard.set(appLanguage.rawValue, forKey: "appLanguage")
            appLanguage.applySystemOverride()
            pushSettingsToCloud()
        }
    }

    // Blocco biometrico (Face ID / Touch ID) opzionale.
    @Published var biometricLockEnabled: Bool { didSet { UserDefaults.standard.set(biometricLockEnabled, forKey: "biometricLock") } }
    @Published var locked = false

    // Notifiche (dalla 1.4): nessun interruttore nell'app, si gestiscono nelle
    // Impostazioni di sistema. Qui solo lo stato del permesso, per la riga
    // «Notifiche» e per il walkthrough.
    @Published var notificationStatus: UNAuthorizationStatus = .notDetermined

    // Walkthrough (presentazione + iCloud + notifiche): al primo avvio e al
    // primo avvio dopo un aggiornamento che lo rinnova.
    static let walkthroughVersion = 1
    @Published var showWalkthrough = false
    /// Colore dell'icona dell'app ("default" oppure il nome del colore).
    @Published var iconColor: String {
        didSet {
            UserDefaults.standard.set(iconColor, forKey: "iconColor")
            AppIconColor.apply(iconColor)
            pushSettingsToCloud()
        }
    }

    // Connection state
    @Published var connected = false
    @Published var connecting = false
    // Modalità demo (login DEMO/DEMO): dati di esempio, nessuna rete.
    @Published var demoMode = false
    @Published var serverVersion = ""
    @Published var lastError: String?
    // Shown as a banner on the connection screen when the server drops the
    // connection (e.g. amuled stopped) — instead of a raw network-error alert.
    @Published var connectionLostMessage: String?

    // Stato "Offline": dopo l'inattività (o quando l'app va in background) la
    // connessione EC viene chiusa, ma i dati restano in vista dall'ultimo
    // snapshot su disco; al ritorno dell'utente la connessione riparte da sola.
    @Published var offline = false
    @Published var offlineSince: Date?
    @Published var offlineError: String?
    /// Messaggio informativo non bloccante (es. esito di un'azione rapida).
    @Published var infoMessage: String?
    /// Richiesta di aprire "Aggiungi link eD2k" (azioni rapide / menu).
    @Published var addLinkRequested = false
    /// La finestra principale va mostrata: connesso, oppure offline con dati in cache.
    var sessionActive: Bool { connected || offline }

    @Published var selectedSection: AppSection? = .downloads

    // Data
    @Published var stats = StatsSnapshot()
    @Published var connState = ConnState()
    @Published var downloads: [DownloadItem] = [] { didSet { rebuildDownloadIndex() } }
    @Published var uploads: [UploadItem] = []
    @Published var servers: [ServerItem] = []
    @Published var sharedFiles: [SharedFileItem] = []
    @Published var searchSessions: [SearchSession] = []
    @Published var activeSearchID: UUID?
    // The daemon runs one search at a time: only this session receives updates.
    private var liveSearchID: UUID?

    var activeSearchSession: SearchSession? {
        searchSessions.first { $0.id == activeSearchID }
    }
    @Published var logText = ""
    @Published var prefs = RemotePrefs()
    @Published var prefsLoaded = false
    /// Il server («host:porta») da cui vengono `prefs`.
    private var prefsServer = ""

    private var pollTask: Task<Void, Never>?
    private var pollCounter = 0

    // MARK: - Idle auto-disconnect
    private var idleTask: Task<Void, Never>?
    private var lastActivity = ContinuousClock.now

    /// Call on any user interaction to reset the inactivity timer.
    func markActivity() {
        lastActivity = ContinuousClock.now
        // Offline: il primo tocco/clic dell'utente fa ripartire la connessione.
        if offline && !connecting {
            Task { await resumeFromOffline() }
        }
    }

    private func startIdleWatcher() {
        idleTask?.cancel()
        // Su tvOS e watchOS non c'è un timer di inattività: l'app va offline
        // quando passa in background (scenePhase). Su iOS/iPadOS/visionOS il
        // tocco e su macOS clic/tasti azzerano il timer (markActivity).
        #if os(tvOS) || os(watchOS)
        return
        #else
        guard idleTimeout > 0 else { return }
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, self.connected, !self.demoMode, self.idleTimeout > 0 else { continue }
                let elapsed = ContinuousClock.now - self.lastActivity
                if elapsed > .seconds(self.idleTimeout) {
                    // Non più una disconnessione: l'app passa in stato Offline
                    // con i dati in cache e si riconnette da sola al ritorno.
                    await self.enterOffline()
                }
            }
        }
        #endif
    }

    // Both the SwiftUI primaryAction and the AppKit double-click monitor can
    // fire for one physical double-click: collapse duplicates within 1 s.
    private var actionStamps: [String: Date] = [:]
    private func firstFire(_ key: String) -> Bool {
        let now = Date()
        if let last = actionStamps[key], now.timeIntervalSince(last) < 1.0 { return false }
        actionStamps[key] = now
        return true
    }

    init() {
        let defaults = UserDefaults.standard
        #if DEBUG
        // Collaudo della migrazione 1.5 → 1.5.1: `-seedLegacyProfile <host> <porta> <password>`
        // ricrea lo stato di una 1.5 (profilo senza password, password nel
        // Portachiavi con account "host:port"); al lancio successivo, senza
        // argomento, la password deve comparire nel profilo.
        let seedArgs = ProcessInfo.processInfo.arguments
        if let i = seedArgs.firstIndex(of: "-seedLegacyProfile"), i + 3 < seedArgs.count, let sp = Int(seedArgs[i + 2]) {
            let legacy = ServerProfile(name: "Legacy test", host: seedArgs[i + 1], port: sp, updatedAt: Date())
            ProfileStore.save([legacy])
            ProfileStore.defaultID = legacy.id
            defaults.set(legacy.host, forKey: "host")
            defaults.set(sp, forKey: "port")
            defaults.set(99, forKey: "walkthroughVersion")
            Keychain.savePassword(seedArgs[i + 3], account: legacy.address, synchronizable: false)
        }
        if seedArgs.contains("-cloudSelfTest") {
            let report = CloudSync.selfTest()
            print(report)
            try? report.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("cloudSelfTest.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
        // Collaudo della migrazione 1.5.2 → 1.5.3: `-seedPlaintextProfile <host> <porta> <password>`
        // scrive i profili come le 1.5.1/1.5.2 (password in chiaro negli
        // UserDefaults, niente Portachiavi); al lancio successivo, senza
        // argomento, la password deve stare solo nel Portachiavi.
        if let i = seedArgs.firstIndex(of: "-seedPlaintextProfile"), i + 3 < seedArgs.count, let sp = Int(seedArgs[i + 2]) {
            let old = ServerProfile(name: "Plaintext test", host: seedArgs[i + 1], port: sp, updatedAt: Date(),
                                    password: seedArgs[i + 3], secretsModifiedAt: Date())
            let enc = JSONEncoder()
            enc.userInfo[ServerProfile.keepSecretsKey] = Set([old.id])
            defaults.set(try? enc.encode([old]), forKey: "serverProfiles")
            ProfileStore.defaultID = old.id
            defaults.set(old.host, forKey: "host")
            defaults.set(sp, forKey: "port")
            defaults.set(99, forKey: "walkthroughVersion")
            Keychain.deletePassword(account: old.address)
            exit(0)
        }
        #endif
        host = defaults.string(forKey: "host") ?? ""
        port = defaults.object(forKey: "port") as? Int ?? 4712
        autoConnect = defaults.bool(forKey: "autoConnect")
        // Su Mac e Apple TV il timer parte disattivato (la finestra resta in
        // vista per monitorare); su iPhone/iPad/Vision 120 s come sempre.
        #if os(macOS) || os(tvOS)
        idleTimeout = defaults.object(forKey: "idleTimeout") as? Int ?? 0
        #else
        idleTimeout = defaults.object(forKey: "idleTimeout") as? Int ?? 120
        #endif
        iCloudSyncEnabled = CloudSync.isAvailable && defaults.bool(forKey: CloudSync.enabledKey)
        themeMode = ThemeMode(rawValue: defaults.string(forKey: "themeMode") ?? "") ?? .system
        appLanguage = AppLanguage(rawValue: defaults.string(forKey: "appLanguage") ?? "") ?? .system
        biometricLockEnabled = defaults.bool(forKey: "biometricLock")
        iconColor = defaults.string(forKey: "iconColor") ?? "default"
        profiles = ProfileStore.load()
        defaultProfileID = ProfileStore.defaultID

        // Migrazione: il server già configurato nelle build precedenti ai
        // profili diventa il primo profilo (e quello predefinito). Solo se i
        // profili non sono mai stati salvati: dopo che l'utente ha eliminato
        // l'ultimo profilo l'elenco salvato è vuoto ma esiste, e il server
        // rimasto nei campi host/porta non deve tornare come profilo.
        if profiles.isEmpty && !ProfileStore.everSaved && !host.isEmpty && host.uppercased() != "DEMO" {
            let p = ServerProfile(name: host, host: host, port: port)
            profiles = [p]
            defaultProfileID = p.id
        }
        // Voci storiche del Portachiavi (build ≤ 1.5): la password torna nel
        // profilo in memoria; dalla 1.5.3 resta comunque solo nel Portachiavi.
        profiles = Self.importLegacyPasswords(profiles)
        // All'avvio comanda il profilo predefinito, se esiste.
        if let def = profiles.first(where: { $0.id == defaultProfileID }) {
            Keychain.saveSharedProfile(host: def.host, port: def.port, name: def.name,
                                       password: def.password)
            host = def.host
            port = def.port
        }

        locked = biometricLockEnabled

        // Mostra le notifiche anche con l'app in primo piano.
        Notifier.activate()
        // macOS: applica il tema scelto a NSApp appena l'app è pronta.
        themeMode.applyToApplication()
        // Riallinea l'icona al colore scelto (idempotente; utile dopo
        // reinstallazioni o su piattaforme senza persistenza dell'alternativa).
        AppIconColor.apply(iconColor)

        if !host.isEmpty {
            password = ProfileStore.password(host: host, port: port, in: profiles) ?? ""
        }
        // Riapertura: se c'è uno snapshot dell'ultimo server, l'app parte
        // subito in stato Offline con i dati in cache e si riconnette da sola
        // (con il blocco attivo, dopo lo sblocco).
        if autoConnect, !host.isEmpty, !password.isEmpty,
           let snap = OfflineCache.load(server: "\(host):\(port)") {
            applySnapshot(snap)
            offline = true
            offlineSince = snap.savedAt
        }
        let launchArgs = ProcessInfo.processInfo.arguments
        // Con il blocco attivo la connessione automatica parte dopo lo sblocco.
        // Con -demo (screenshot/collaudo) la connessione automatica non parte:
        // fallendo, butterebbe fuori dalla demo.
        if !locked && autoConnect && !host.isEmpty && !password.isEmpty && !launchArgs.contains("-demo") {
            Task { await connect() }
        }
        // iCloud: osserva i cambiamenti (e propone il ripristino sui dispositivi nuovi).
        startCloudSync()
        refreshHostExposure()
        // Walkthrough: SOLO al primo avvio di un'installazione nuova (nessun
        // server configurato e nessun profilo), mai dopo un aggiornamento di
        // un'app già configurata (regola dell'utente, 21 ott 2026): chi ha già
        // un server non deve rivedere la presentazione, che resta disponibile
        // da Informazioni app → «Rivedi la presentazione». Con -demo si salta
        // (screenshot/collaudo) a meno di -walkthrough esplicito.
        let seen = defaults.integer(forKey: "walkthroughVersion")
        let configured = !host.isEmpty || !profiles.isEmpty
        if seen < Self.walkthroughVersion && configured {
            // Aggiornamento di un'installazione già in uso: segna come vista.
            defaults.set(Self.walkthroughVersion, forKey: "walkthroughVersion")
        }
        if (seen < Self.walkthroughVersion && !configured && !launchArgs.contains("-demo")) || launchArgs.contains("-walkthrough") {
            // Presentazione differita al giro di run loop successivo: impostare
            // isPresented durante la primissima costruzione della vista radice
            // può far cadere in silenzio il fullScreenCover/sheet (es. dopo una
            // reinstallazione con dati già presenti nel Portachiavi o su iCloud).
            DispatchQueue.main.async { [weak self] in self?.showWalkthrough = true }
        }
        Task { await refreshNotificationStatus() }

        // Avvio diretto in modalità demo (per screenshot e collaudo):
        // argomento di lancio -demo, con -section <search|servers|shared|stats|prefs>
        // per aprire una sezione specifica.
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-demo") {
            locked = false
            enterDemoMode()
            // Collaudo prestazioni: `-demoSearch N` apre una ricerca con N risultati.
            if let i = args.firstIndex(of: "-demoSearch"), i + 1 < args.count, let n = Int(args[i + 1]) {
                var session = SearchSession(query: "prova", type: .global)
                session.results = DemoData.bulkSearchResults(count: n)
                session.progress = 1
                searchSessions.append(session)
                activeSearchID = session.id
                selectedSection = .search
            }
            // Collaudo e screenshot: `-demoQuery <testo>` apre una ricerca con i risultati di esempio.
            if let i = args.firstIndex(of: "-demoQuery"), i + 1 < args.count {
                var session = SearchSession(query: args[i + 1], type: .global)
                session.results = DemoData.searchResults(query: args[i + 1])
                session.progress = 1
                searchSessions.append(session)
                activeSearchID = session.id
                selectedSection = .search
            }
            if let i = args.firstIndex(of: "-section"), i + 1 < args.count {
                switch args[i + 1] {
                case "search": selectedSection = .search
                case "servers": selectedSection = .servers
                case "shared": selectedSection = .shared
                case "stats": selectedSection = .stats
                case "prefs": selectedSection = .prefs
                default: selectedSection = .downloads
                }
            }
        }
    }

    // MARK: - Profili

    /// Il profilo che corrisponde ai valori di connessione correnti (se esiste).
    var currentProfile: ServerProfile? {
        profiles.first { $0.host == host && $0.port == port }
    }

    /// Carica host/porta/password di un profilo nei campi correnti (senza connettere).
    func applyProfile(_ p: ServerProfile) {
        host = p.host
        port = p.port
        password = p.hasPassword ? (p.password ?? "") : (ProfileStore.password(host: p.host, port: p.port, in: profiles) ?? "")
        Keychain.saveSharedProfile(host: p.host, port: p.port, name: p.name, password: password)
    }

    /// Importa nei profili le password che le build ≤ 1.5 tenevano nel
    /// Portachiavi (account "host:port"). Data di modifica all'epoca: qualunque
    /// password cambiata in seguito, su qualunque dispositivo, prevale.
    static func importLegacyPasswords(_ list: [ServerProfile]) -> [ServerProfile] {
        var out = list
        var changed = false
        for i in out.indices where !out[i].hasPassword {
            if let pw = Keychain.loadPassword(account: out[i].address), !pw.isEmpty {
                out[i].password = pw
                out[i].secretsModifiedAt = Date(timeIntervalSince1970: 0)
                changed = true
            }
        }
        if changed { ProfileStore.save(out) }
        return out
    }

    /// Dopo una connessione riuscita la password usata diventa quella del profilo.
    private func storePasswordInCurrentProfile() {
        guard !password.isEmpty,
              let i = profiles.firstIndex(where: { $0.host == host && $0.port == port }) else { return }
        if profiles[i].password != password {
            profiles[i].password = password
            profiles[i].secretsModifiedAt = Date()
        }
        Keychain.saveSharedProfile(host: host, port: port, name: profiles[i].name, password: password)
    }

    /// Cambio rapido: disconnette dal server corrente e connette al profilo scelto.
    func switchProfile(to p: ServerProfile) async {
        if connected || demoMode || offline { await disconnect() }
        applyProfile(p)
        if !password.isEmpty {
            await connect()
        }
    }

    func upsertProfile(_ p: ServerProfile) {
        var p = p
        p.updatedAt = Date()
        if let i = profiles.firstIndex(where: { $0.id == p.id }) {
            profiles[i] = p
        } else {
            profiles.append(p)
        }
        if defaultProfileID == nil { defaultProfileID = p.id }
    }

    func deleteProfile(_ p: ServerProfile) {
        profiles.removeAll { $0.id == p.id }
        if defaultProfileID == p.id { defaultProfileID = profiles.first?.id }
        // Tombstone: la cancellazione si propaga via iCloud agli altri dispositivi.
        var deleted = deletedProfileIDs
        deleted.insert(p.id)
        deletedProfileIDs = deleted
        pushProfilesToCloud()
        OfflineCache.delete(server: p.address)
        let stillListed = profiles.contains(where: { $0.address == p.address })
        // Via anche l'eventuale voce storica, che altrimenti la ricerca della
        // password ritroverebbe se il server venisse aggiunto di nuovo.
        if !stillListed {
            Keychain.deletePassword(account: p.address)
        }
        // Il server eliminato era quello corrente: si passa al nuovo profilo
        // predefinito oppure, se non ne restano, si svuotano i campi. Prima
        // host e porta restavano salvati e al riavvio l'app li riproponeva
        // (chiedendo la password).
        if !stillListed && host == p.host && port == p.port {
            if connected || offline || connecting { Task { await disconnect() } }
            if let next = profiles.first(where: { $0.id == defaultProfileID }) ?? profiles.first {
                applyProfile(next)
            } else {
                host = ""
                password = ""
                Keychain.deleteSharedProfile()
            }
        }
    }

    func setDefaultProfile(_ p: ServerProfile) {
        defaultProfileID = p.id
    }

    // MARK: - Link ed2k:// aperti dal sistema

    /// Link ed2k ricevuto da un clic esterno (Safari, Mail…), in attesa di
    /// conferma dall'utente prima di essere accodato.
    @Published var pendingEd2kLink: String?

    func handleIncomingURL(_ url: URL) {
        let s = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        // amuleremote://addlink: dal controllo «Aggiungi link» del Centro di Controllo.
        if url.scheme?.lowercased() == "amuleremote" {
            if url.host?.lowercased() == "addlink" { addLinkRequested = true }
            return
        }
        guard s.lowercased().hasPrefix("ed2k://") else { return }
        pendingEd2kLink = s
    }

    /// Nome file leggibile da un link ed2k://|file|nome|size|hash|/
    nonisolated static func ed2kLinkName(_ link: String) -> String { Ed2kLink.name(link) }

    /// Conferma del link in attesa: connette se serve, poi accoda.
    func confirmPendingEd2kLink() async {
        guard let link = pendingEd2kLink else { return }
        pendingEd2kLink = nil
        if !connected {
            await connect()
        }
        guard connected else { return }
        await addEd2kLink(link)
    }

    /// Dopo una connessione riuscita, un server nuovo entra da solo nei profili.
    private func autoCreateProfileIfNeeded() {
        guard currentProfile == nil, !host.isEmpty else { return }
        let p = ServerProfile(name: host, host: host, port: port, updatedAt: Date())
        profiles.append(p)
        if defaultProfileID == nil { defaultProfileID = p.id }
    }

    // MARK: - Notifiche (permesso di sistema)

    /// Rilegge lo stato del permesso (all'avvio e al ritorno in primo piano).
    func refreshNotificationStatus() async {
        notificationStatus = await Notifier.authorizationStatus()
    }

    /// Chiede il consenso di sistema (walkthrough o riga «Notifiche»); con il
    /// consenso appena concesso manda la notifica di prova. Ritorna true se
    /// le notifiche sono autorizzate.
    func requestNotificationConsent() async -> Bool {
        let before = await Notifier.authorizationStatus()
        let granted = await Notifier.requestPermissionGranted()
        await refreshNotificationStatus()
        if granted && before == .notDetermined { Notifier.postTest() }
        return granted
    }

    /// Chiusura del walkthrough: non si ripresenta finché non cambia versione.
    func finishWalkthrough() {
        UserDefaults.standard.set(Self.walkthroughVersion, forKey: "walkthroughVersion")
        // Scrittura immediata: se l'app viene chiusa subito dopo, il flag resta.
        UserDefaults.standard.synchronize()
        showWalkthrough = false
    }

    // MARK: - Backup iCloud (walkthrough)

    /// Riepilogo del backup presente su iCloud: numero di profili e data
    /// dell'ultima modifica (nil se non c'è nulla o iCloud non è disponibile).
    func cloudBackupSummary() -> (count: Int, latest: Date?)? {
        guard CloudSync.isAvailable, let remote = CloudSync.pull() else { return nil }
        let usable = remote.profiles.filter { !remote.deleted.contains($0.id) }
        guard !usable.isEmpty else { return nil }
        return (usable.count, usable.compactMap(\.updatedAt).max())
    }

    // MARK: - Link eD2k da testo/Appunti

    /// Tutti i link ed2k:// contenuti in un testo (uno per riga, incollati
    /// insieme, dentro una nota…), senza doppioni e nell'ordine di apparizione.
    nonisolated static func extractEd2kLinks(_ text: String) -> [String] { Ed2kLink.extract(text) }

    /// Accoda tutti i link trovati nel testo; ritorna quanti.
    func addEd2kLinks(from text: String) async -> Int {
        let links = Self.extractEd2kLinks(text)
        for link in links { await addEd2kLink(link) }
        return links.count
    }

    // MARK: - Blocco biometrico

    func unlock() async {
        guard locked else { return }
        guard await BiometricAuth.authenticate(reason: "Sblocca aMule Remote") else { return }
        locked = false
        if offline {
            await resumeFromOffline()
        } else if autoConnect && !connected && !host.isEmpty && !password.isEmpty {
            await connect()
        }
    }

    func lockNow() {
        if biometricLockEnabled { locked = true }
    }

    /// Attiva/disattiva il blocco: entrambe le direzioni richiedono
    /// un'autenticazione riuscita, così nessuno può spegnerlo al posto tuo.
    func setBiometricLock(_ enabled: Bool) async {
        guard enabled != biometricLockEnabled else { return }
        let reason = enabled
            ? "Attiva il blocco di aMule Remote"
            : "Disattiva il blocco di aMule Remote"
        guard await BiometricAuth.authenticate(reason: reason) else { return }
        biometricLockEnabled = enabled
        if !enabled { locked = false }
    }

    // MARK: - Connection

    func connect() async {
        guard !connecting else { return }
        // Trim stray spaces/newlines from the host (a leading space pasted into
        // the field makes DNS resolution fail with NWError -65554 NoSuchRecord).
        host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        // Credenziali demo per la revisione App Store e per provare l'app
        // senza un server: tutto simulato in locale, nessuna connessione.
        if isDemoLogin {
            enterDemoMode()
            return
        }
        connecting = true
        lastError = nil
        connectionLostMessage = nil
        do {
            try await client.connect(host: host, port: UInt16(clamping: port), password: password)
            serverVersion = await client.serverVersion
            connected = true
            offline = false
            offlineSince = nil
            offlineError = nil
            stopOfflineMonitor()
            lastNetState = nil
            autoCreateProfileIfNeeded()
            storePasswordInCurrentProfile()
            loadCompletedCache()
            loadFirstSeen()
            // Un altro server: le preferenze lette prima non valgono più.
            if prefsServer != "\(host):\(port)" {
                prefsLoaded = false
                prefs = RemotePrefs()
            }
            markActivity()
            startPolling()
            Task { await loadCategories() }
            startIdleWatcher()
            await refreshAll()
            await refreshServerReconnectFlag()
            queueLoadedOnce = false
            pushWatchSnapshot()
        } catch {
            if offline {
                // Riconnessione automatica fallita: si resta offline con i dati
                // in cache, senza alert; il banner mostra il motivo.
                offlineError = error.localizedDescription
            } else {
                lastError = error.localizedDescription
            }
            connected = false
        }
        connecting = false
    }

    /// Re-fill the password from the Keychain when host/port change to a known
    /// server — but ONLY if the field is empty, so it never clobbers a value the
    /// user (or iOS AutoFill from the Passwords app) has just entered.
    func reloadStoredPassword() {
        guard password.isEmpty else { return }
        if let p = ProfileStore.password(host: host, port: port, in: profiles), !p.isEmpty {
            password = p
        }
    }

    func disconnect() async {
        pollTask?.cancel()
        pollTask = nil
        idleTask?.cancel()
        idleTask = nil
        stopOfflineMonitor()
        if demoMode {
            exitDemoMode()
        } else {
            await client.disconnectNow()
        }
        connected = false
        offline = false
        offlineSince = nil
        offlineError = nil
        serverVersion = ""
        lastNetState = nil
        pushWatchSnapshot()
    }

    // MARK: - Stato Offline (cache locale + riconnessione automatica)

    /// Snapshot dei dati correnti, salvato su disco per server.
    func saveSnapshot() {
        guard connected, !demoMode, !host.isEmpty else { return }
        let snap = OfflineSnapshot(savedAt: Date(), serverVersion: serverVersion, stats: stats,
                                   connState: connState, downloads: downloads, uploads: uploads,
                                   servers: servers, sharedFiles: sharedFiles, logText: logText)
        OfflineCache.save(snap, server: "\(host):\(port)")
    }

    func applySnapshot(_ snap: OfflineSnapshot) {
        serverVersion = snap.serverVersion
        stats = snap.stats
        connState = snap.connState
        downloads = snap.downloads
        uploads = snap.uploads
        servers = snap.servers
        sharedFiles = snap.sharedFiles
        logText = snap.logText
    }

    /// Chiude la connessione EC ma tiene i dati in vista (stato Offline):
    /// dopo il periodo di inattività o quando l'app va in background.
    func enterOffline() async {
        guard connected, !demoMode else { return }
        saveSnapshot()
        pollTask?.cancel()
        pollTask = nil
        idleTask?.cancel()
        idleTask = nil
        await client.disconnectNow()
        connected = false
        offline = true
        offlineSince = Date()
        offlineError = nil
        lastNetState = nil
        // I controlli con notifiche continuano come dopo una disconnessione.
        startOfflineMonitor()
        pushWatchSnapshot()
    }

    /// Riconnessione automatica (ritorno in primo piano, tocco, "Riconnetti").
    func resumeFromOffline() async {
        guard offline, !connecting, !host.isEmpty, !password.isEmpty else { return }
        await connect()
    }

    /// Mette in pausa tutti i download attivi; ritorna quanti.
    func pauseAll() async -> Int {
        let items = downloads.filter { !$0.isPaused && !$0.isComplete }
        for item in items { await pause(item) }
        return items.count
    }

    /// Riprende tutti i download in pausa; ritorna quanti.
    func resumeAll() async -> Int {
        let items = downloads.filter { $0.isPaused }
        for item in items { await resume(item) }
        return items.count
    }

    // MARK: - Monitor offline (tutte le piattaforme)
    // Da offline o disconnessi (inattività, background, server caduto) l'app
    // continua a controllare il server ogni 5 minuti finché resta aperta e
    // manda le notifiche del caso (se il sistema le consente). Su iOS, in
    // background, subentra il Background App Refresh (BackgroundRefresh.swift).
    private var offlineMonitorTask: Task<Void, Never>?

    func startOfflineMonitor() {
        guard !demoMode, !host.isEmpty, !password.isEmpty else { return }
        let h = host, p = port, pw = password
        offlineMonitorTask?.cancel()
        offlineMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: BackgroundMonitor.foregroundInterval * 1_000_000_000)
                guard let self, !Task.isCancelled, !self.connected else { return }
                guard await Notifier.isAuthorized() else { continue }
                await BackgroundMonitor.checkOnce(host: h, port: p, password: pw)
            }
        }
    }

    func stopOfflineMonitor() {
        offlineMonitorTask?.cancel()
        offlineMonitorTask = nil
    }

    // MARK: - Snapshot per Apple Watch

    /// Pubblica lo stato corrente sull'Apple Watch (solo iOS; no-op su macOS).
    func pushWatchSnapshot() {
        #if os(iOS)
        let items: [[String: Any]] = downloads.prefix(20).map {
            var d: [String: Any] = ["n": $0.name, "p": $0.progress, "s": $0.speed, "c": $0.isComplete,
                                    "t": String(localized: String.LocalizationValue($0.statusLabel)),
                                    "tn": $0.statusTone.rawValue]
            if let cat = category(of: $0) { d["g"] = cat.title; d["gc"] = Int(cat.color) }
            return d
        }
        let payload: [String: Any] = [
            "connected": connected,
            "profile": currentProfile?.name ?? (demoMode ? "Demo" : host),
            "dl": stats.dlSpeed,
            "ul": stats.ulSpeed,
            "ed2k": connState.ed2kConnected,
            "kad": connState.kadOK,
            "items": items,
        ]
        WatchBridge.shared.push(payload)
        #endif
    }

    private func handle(_ error: Error) {
        // Offline (socket chiuso di proposito): nessun alert, un'azione
        // dell'utente fa semplicemente ripartire la connessione.
        if offline {
            if !connecting { Task { await resumeFromOffline() } }
            return
        }
        // Already showing the "server stopped" banner: ignore the follow-up
        // errors from other in-flight requests in the same failure cascade.
        if connectionLostMessage != nil { return }

        // Distinguish a real network/socket drop (server stopped) from a
        // one-off protocol/parse error on a single reply. Parse errors keep the
        // stream aligned (we already consumed the framed bytes), so they must
        // NOT tear down an otherwise healthy session.
        let isNetworkDrop: Bool
        if let ec = error as? ECError {
            let m = ec.message
            isNetworkDrop = m.contains("Connessione chiusa")
                || m.contains("Non connesso")
                || m.contains("Timeout")
                || m.contains("non raggiungibile")
        } else {
            let ns = error as NSError
            isNetworkDrop = ns.domain == "NWErrorDomain"
                || ns.domain == NSPOSIXErrorDomain
                || ns.domain == (kCFErrorDomainCFNetwork as String)
        }

        if isNetworkDrop, connected {
            connectionLostMessage = "Server interrotto: la connessione al server aMule è stata chiusa."
            Notifier.postServerConnectionLost(host: host)
            Task {
                await disconnect()
                // La connessione è caduta da sola: il monitoraggio continua
                // in autonomia, come dopo il timeout di inattività.
                startOfflineMonitor()
            }
        } else if !connected {
            lastError = error.localizedDescription
        }
        // A parse error while still connected is ignored: the next poll retries.
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollTick()
                let wait = self?.pollPace.interval ?? 3_000_000_000
                try? await Task.sleep(nanoseconds: wait)
            }
        }
    }

    /// Ritmo del polling. 3 s con l'app in uso; più lento quando nessuno la
    /// guarda, così ferma o dietro ad altre finestre non consuma CPU per
    /// aggiornare viste che nessuno vede. Le notifiche (download completati,
    /// reti cadute) continuano ad arrivare, solo con qualche secondo di ritardo.
    enum PollPace: Equatable {
        /// In primo piano e visibile.
        case active
        /// Visibile ma non in primo piano (Mac: un'altra app attiva; iOS: Centro di Controllo, multitasking).
        case inactive
        /// Nessuna finestra visibile (ridotta nel Dock, coperta, app nascosta).
        case hidden

        var interval: UInt64 {
            switch self {
            case .active: return 3_000_000_000
            case .inactive: return 6_000_000_000
            case .hidden: return 20_000_000_000
            }
        }
    }
    private(set) var pollPace: PollPace = .active

    func setPollPace(_ pace: PollPace) {
        guard pace != pollPace else { return }
        let speedingUp = pace.interval < pollPace.interval
        pollPace = pace
        // Tornando in vista: un giro subito, senza aspettare la pausa lunga.
        if speedingUp, connected, pollTask != nil { startPolling() }
    }

    private func pollTick() async {
        guard connected else { return }
        if demoMode { demoTick(); return }
        await refreshStats()
        await refreshDownloads()
        if selectedSection == .downloads { await refreshUploads() }
        if searchSessions.contains(where: { $0.inProgress }) { await refreshSearch() }
        if selectedSection == .log { await refreshLog() }
        pushWatchSnapshot()
        // Snapshot su disco ogni ~30 s (10 giri): pronto per l'apertura successiva.
        pollCounter += 1
        if pollCounter % 10 == 0 { saveSnapshot() }
    }

    func refreshAll() async {
        await refreshStats()
        await refreshDownloads()
        await refreshServers()
    }

    // MARK: - Stats

    func refreshStats() async {
        if demoMode { return }
        do {
            let statsReply = try await client.request(
                ECPacket(.statReq, tags: [.uint8(.detailLevel, ECDetailLevel.web.rawValue)]))
            let newStats = StatsSnapshot.parse(statsReply)
            if newStats != stats { stats = newStats }

            let connReply = try await client.request(
                ECPacket(.getConnState, tags: [.uint8(.detailLevel, ECDetailLevel.web.rawValue)]))
            let newConn = ConnState.parse(connReply)
            if newConn != connState { connState = newConn }
            notifyNetworkTransitions()
        } catch {
            handle(error)
        }
    }

    // Ultimo stato delle reti visto in QUESTA sessione, per rilevare le
    // transizioni connesso → disconnesso (mai notificare lo stato iniziale).
    private var lastNetState: (ed2k: Bool, kad: Bool)?

    private func notifyNetworkTransitions() {
        let current = (ed2k: connState.ed2kConnected, kad: connState.kadOK)
        let server = "\(host):\(port)"
        defer {
            lastNetState = current
            // Persistito anche per i controlli in background.
            Notifier.recordNetState(server: server, ed2k: current.ed2k, kad: current.kad)
        }
        guard let prev = lastNetState else { return }
        Notifier.notifyNetworkTransition(server: server, host: host, serverName: connState.serverName,
                                         previous: prev, current: current)
    }

    /// Legge dal server il flag "Riconnetti automaticamente" (solo la sezione
    /// Connessione delle preferenze) e lo cachea per il gating delle notifiche.
    private func refreshServerReconnectFlag() async {
        guard !demoMode else { return }
        do {
            let reply = try await client.request(ECPacket(.getPreferences, tags: [
                .uint32(.selectPrefs, ECPrefs.connections),
                .uint8(.detailLevel, ECDetailLevel.full.rawValue),
            ]))
            let p = RemotePrefs.parse(reply)
            Notifier.recordServerReconnect(server: "\(host):\(port)", enabled: p.reconnect)
        } catch {
            // Non bloccante: si riprova alla prossima connessione o al check offline.
        }
    }

    // MARK: - Downloads

    // The daemon drops finished files from its queue; like aMuleGUI we keep
    // them visible client-side until the user clicks "Rimuovi completati".
    // Persisted to disk (per server) so they survive app relaunches on iOS.
    private var completedCache: [Data: DownloadItem] = [:]

    /// Whether a search result hash is already downloading or was downloaded.
    /// Used to colour search rows (red = in transfer, green = already done).
    func matchState(for hash: Data) -> SearchMatch {
        if completedCache[hash] != nil { return .completed }
        if let complete = downloadIndex[hash] {
            return complete ? .completed : .downloading
        }
        return .none
    }

    /// Indice hash → completato della coda, per matchState: la Ricerca lo
    /// interroga per ogni riga a ogni ridisegno (centinaia di risultati), una
    /// scansione lineare della coda per riga costava parecchia CPU.
    private var downloadIndex: [Data: Bool] = [:]
    private func rebuildDownloadIndex() {
        var idx: [Data: Bool] = [:]
        idx.reserveCapacity(downloads.count)
        for d in downloads { idx[d.hash] = d.isComplete }
        downloadIndex = idx
    }
    // Last progress seen for every hash, to detect completion even when a fast
    // download vanishes from the queue between two polls without ever being
    // observed at 100%.
    private var lastProgress: [Data: Double] = [:]

    // Prima volta che l'app ha visto ogni file nella coda download (per server),
    // per stimarne l'età. amuled non espone la data di inizio via EC.
    private var firstSeen: [Data: Date] = [:]

    private var completedKey: String { "completed-\(host):\(port)" }
    private var firstSeenKey: String { "firstseen-\(host):\(port)" }

    private func loadFirstSeen() {
        firstSeen.removeAll()
        guard let data = UserDefaults.standard.data(forKey: firstSeenKey),
              let dict = try? JSONDecoder().decode([String: Double].self, from: data) else { return }
        for (hex, epoch) in dict {
            if let h = dataFromHex(hex) { firstSeen[h] = Date(timeIntervalSince1970: epoch) }
        }
        savedFirstSeen = firstSeen
    }

    private var savedFirstSeen: [Data: Date]?
    private func saveFirstSeen() {
        // Scritto solo se cambia: prima ogni giro di polling (3 s) riscriveva
        // UserDefaults e teneva occupato anche cfprefsd.
        guard savedFirstSeen != firstSeen else { return }
        var dict: [String: Double] = [:]
        for (h, d) in firstSeen { dict[hexString(h)] = d.timeIntervalSince1970 }
        if let data = try? JSONEncoder().encode(dict) {
            UserDefaults.standard.set(data, forKey: firstSeenKey)
            savedFirstSeen = firstSeen
        }
    }

    private func loadCompletedCache() {
        completedCache.removeAll()
        guard let data = UserDefaults.standard.data(forKey: completedKey),
              let items = try? JSONDecoder().decode([DownloadItem].self, from: data) else { return }
        for item in items { completedCache[item.hash] = item }
        savedCompletedKeys = Set(completedCache.keys)
    }

    private var savedCompletedKeys: Set<Data>?
    private func saveCompletedCache() {
        let keys = Set(completedCache.keys)
        guard savedCompletedKeys != keys else { return }
        if let data = try? JSONEncoder().encode(Array(completedCache.values)) {
            UserDefaults.standard.set(data, forKey: completedKey)
            savedCompletedKeys = keys
        }
    }

    func refreshDownloads() async {
        if demoMode { return }
        do {
            let reply = try await client.request(
                ECPacket(.getDloadQueue, tags: [.uint8(.detailLevel, ECDetailLevel.web.rawValue)]))
            let fresh = reply.allTags(.partfile).compactMap(DownloadItem.parse)
            let freshHashes = Set(fresh.map(\.hash))

            // A file that vanished from the queue is treated as completed when
            // it was clearly near the end. We use the highest progress ever
            // seen for that hash (not just the last row) to survive fast
            // downloads that jump from ~90% to gone between two polls.
            let previous = downloads.filter { completedCache[$0.hash] == nil }
            for old in previous where !freshHashes.contains(old.hash) {
                let seenProgress = max(old.progress, lastProgress[old.hash] ?? 0)
                let finished = old.isComplete
                    || old.status == PartFileStatus.completing.rawValue
                    || seenProgress >= 0.90
                if finished && completedCache[old.hash] == nil {
                    var done = old
                    done.status = PartFileStatus.complete.rawValue
                    done.sizeDone = done.sizeFull
                    done.speed = 0
                    done.stopped = false
                    completedCache[old.hash] = done
                    notifyDownloadCompleted(done)
                }
            }
            // Download avviati: hash nuovi rispetto al giro precedente (non al
            // primo caricamento dopo la connessione, che porterebbe tutta la coda).
            if queueLoadedOnce {
                let known = Set(downloads.map(\.hash))
                for f in fresh where !known.contains(f.hash) && !f.isComplete {
                    Notifier.postDownloadStarted(server: "\(host):\(port)", name: f.name, hashHex: hexString(f.hash))
                }
            }
            queueLoadedOnce = true
            // Remember progress for the files still in the queue.
            for f in fresh { lastProgress[f.hash] = f.progress }

            // Snapshot persistito per i controlli in background (nome incluso,
            // per il testo delle notifiche di completamento).
            var bgEntries: [String: Notifier.QueueEntry] = [:]
            for f in fresh {
                let hex = hexString(f.hash)
                bgEntries[hex] = .init(p: max(f.progress, lastProgress[f.hash] ?? 0), n: f.name)
            }
            Notifier.recordQueue(server: "\(host):\(port)", entries: bgEntries)

            // Track first-seen date per hash (download age). New files get "now";
            // files that left the queue are forgotten.
            let now = Date()
            for h in freshHashes where firstSeen[h] == nil { firstSeen[h] = now }
            for h in Array(firstSeen.keys) where !freshHashes.contains(h) { firstSeen.removeValue(forKey: h) }
            saveFirstSeen()

            // If the daemon still reports a file, its live row wins.
            for h in freshHashes { completedCache.removeValue(forKey: h) }
            saveCompletedCache()

            let freshWithAge = fresh.map { item -> DownloadItem in
                var i = item; i.firstSeen = firstSeen[item.hash]; return i
            }
            let newDownloads = (freshWithAge + completedCache.values)
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            // Pubblicato solo se cambia: un'assegnazione identica invaliderebbe
            // comunque tutte le viste che osservano AppState (CPU sprecata).
            if newDownloads != downloads { downloads = newDownloads }
        } catch {
            handle(error)
        }
    }

    func refreshUploads() async {
        if demoMode { return }
        do {
            let reply = try await client.request(
                ECPacket(.getUloadQueue, tags: [.uint8(.detailLevel, ECDetailLevel.web.rawValue)]))
            let newUploads = reply.allTags(.client).enumerated().map { UploadItem.parse($0.element, index: $0.offset) }
            if newUploads != uploads { uploads = newUploads }
        } catch {
            handle(error)
        }
    }

    /// Primo caricamento della coda dopo la connessione già avvenuto (per non
    /// notificare come «avviati» i file già presenti).
    private var queueLoadedOnce = false

    /// Local notification on download completion; iOS mirrors it to Apple Watch.
    /// Il registro per-server evita doppioni tra polling in foreground e
    /// controlli in background sullo stesso completamento.
    private func notifyDownloadCompleted(_ item: DownloadItem) {
        Notifier.postDownloadCompleted(server: "\(host):\(port)", name: item.name, hashHex: hexString(item.hash))
    }

    private func partfileCommand(_ op: ECOp, hash: Data, children: [ECTag] = []) async {
        if demoMode { demoPartfileCommand(op, hash: hash, children: children); return }
        do {
            var tag = ECTag.hash16(.partfile, hash)
            tag.children = children
            let reply = try await client.request(ECPacket(op, tags: [tag]))
            if reply.opcode == .failed {
                lastError = reply.tag(.string)?.stringValue ?? "Operazione fallita"
            }
            await refreshDownloads()
        } catch {
            handle(error)
        }
    }

    func pause(_ item: DownloadItem) async { await partfileCommand(.partfilePause, hash: item.hash) }
    func resume(_ item: DownloadItem) async { await partfileCommand(.partfileResume, hash: item.hash) }
    func stop(_ item: DownloadItem) async { await partfileCommand(.partfileStop, hash: item.hash) }

    func delete(_ item: DownloadItem) async {
        // A cached completed row no longer exists on the daemon: just drop it.
        if completedCache.removeValue(forKey: item.hash) != nil {
            saveCompletedCache()
            downloads.removeAll { $0.hash == item.hash }
            return
        }
        await partfileCommand(.partfileDelete, hash: item.hash)
    }

    func setPriority(_ item: DownloadItem, _ prio: FilePriority) async {
        await partfileCommand(.partfilePrioSet, hash: item.hash,
                              children: [.uint8(.partfilePrio, prio.rawValue)])
    }

    func setCategory(_ item: DownloadItem, _ cat: UInt64) async {
        await partfileCommand(.partfileSetCat, hash: item.hash,
                              children: [.number(.partfileCat, cat)])
    }

    func clearCompleted() async {
        completedCache.removeAll()
        saveCompletedCache()
        downloads.removeAll { $0.isComplete }
        if demoMode { return }
        do {
            _ = try await client.request(ECPacket(.clearCompleted))
            await refreshDownloads()
        } catch { handle(error) }
    }

    func addEd2kLink(_ link: String, category: UInt64 = 0) async {
        if demoMode { demoAddEd2kLink(link); return }
        do {
            var tag = ECTag.string(.string, link.trimmingCharacters(in: .whitespacesAndNewlines))
            tag.children = [.number(.partfileCat, category)]
            let reply = try await client.request(ECPacket(.addLink, tags: [tag]))
            if reply.opcode == .failed {
                lastError = reply.tag(.string)?.stringValue ?? "Link non valido"
            }
            await refreshDownloads()
        } catch { handle(error) }
    }

    // MARK: - Search

    func startSearch(text: String, type: ECSearchType, fileType: String,
                     extension ext: String, minSizeBytes: UInt64, maxSizeBytes: UInt64, availability: Int) async {
        if demoMode { demoStartSearch(text: text, type: type); return }
        do {
            // Il daemon accetta UNA ricerca alla volta: se ne è rimasta una
            // "fantasma" attiva (ricerca precedente non chiusa, o EC appena
            // riconnesso), la nuova searchStart viene scartata in silenzio ed
            // è quello che costringe a ripetere la ricerca. Ripuliamo prima con
            // un searchStop (ignorato se non c'è nulla da fermare).
            _ = try? await client.request(ECPacket(.searchStop))

            var tag = ECTag(.searchType, type: .uint32, value: {
                var be = UInt32(type.rawValue).bigEndian
                return Data(bytes: &be, count: 4)
            }())
            var children: [ECTag] = [
                .string(.searchName, text),
                .string(.searchFileType, fileType),
            ]
            if !ext.isEmpty { children.append(.string(.searchExtension, ext)) }
            if availability > 0 { children.append(.uint32(.searchAvailability, UInt32(availability))) }
            if minSizeBytes > 0 { children.append(.uint64(.searchMinSize, minSizeBytes)) }
            if maxSizeBytes > 0 { children.append(.uint64(.searchMaxSize, maxSizeBytes)) }
            tag.children = children

            let reply = try await client.request(ECPacket(.searchStart, tags: [tag]))
            if reply.opcode == .failed {
                lastError = reply.tag(.string)?.stringValue ?? "Ricerca fallita"
                return
            }
            // The daemon replaced any running search: freeze the old live tab.
            if let liveID = liveSearchID,
               let i = searchSessions.firstIndex(where: { $0.id == liveID }) {
                searchSessions[i].inProgress = false
            }
            var session = SearchSession(query: text, type: type)
            session.inProgress = true
            searchSessions.append(session)
            activeSearchID = session.id
            liveSearchID = session.id

            // Hard timeout: a search never runs longer than 120 s.
            searchTimeoutTask?.cancel()
            let sid = session.id
            searchTimeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 120_000_000_000)
                guard !Task.isCancelled, let self else { return }
                if self.searchSessions.first(where: { $0.id == sid })?.inProgress == true {
                    await self.stopSearch()
                }
            }
        } catch { handle(error) }
    }

    private var searchTimeoutTask: Task<Void, Never>?

    func refreshSearch() async {
        guard let liveID = liveSearchID else { return }
        // Re-resolve the session by ID after every await: the array can change
        // (tab closed, new search started) while a request is in flight, so a
        // cached index would go out of range. Returns nil if it's gone.
        func indexOfLive() -> Int? { searchSessions.firstIndex { $0.id == liveID } }

        guard let start = indexOfLive(), searchSessions[start].inProgress else { return }
        do {
            let prog = try await client.request(ECPacket(.searchProgress))
            if let i = indexOfLive(), let v = prog.tag(.searchStatus)?.numberValue {
                // 0xffff = progress unknown (Kad); 100 = finished
                if v <= 100, searchSessions[i].progress != Double(v) / 100 { searchSessions[i].progress = Double(v) / 100 }
                if v >= 100 && v != 0xFFFF { searchSessions[i].inProgress = false }
            }
            let res = try await client.request(
                ECPacket(.searchResults, tags: [.uint8(.detailLevel, ECDetailLevel.web.rawValue)]))
            let items = res.allTags(.searchFile).compactMap(SearchResultItem.parse)
            if let i = indexOfLive(), !items.isEmpty || !searchSessions[i].inProgress {
                let sorted = items.sorted { $0.sources > $1.sources }
                if sorted != searchSessions[i].results { searchSessions[i].results = sorted }
            }
        } catch { handle(error) }
    }

    func stopSearch() async {
        if demoMode {
            for i in searchSessions.indices { searchSessions[i].inProgress = false }
            return
        }
        do {
            _ = try await client.request(ECPacket(.searchStop))
            if let liveID = liveSearchID,
               let i = searchSessions.firstIndex(where: { $0.id == liveID }) {
                searchSessions[i].inProgress = false
            }
        } catch { handle(error) }
    }

    func closeSearchSession(_ id: UUID) async {
        if id == liveSearchID,
           searchSessions.first(where: { $0.id == id })?.inProgress == true {
            await stopSearch()
        }
        searchSessions.removeAll { $0.id == id }
        if id == liveSearchID { liveSearchID = nil }
        if activeSearchID == id {
            activeSearchID = searchSessions.last?.id
        }
    }

    /// Categoria scelta in automatico dal tipo di file (nil = senza categoria).
    func autoCategory(for item: SearchResultItem) -> CategoryItem? {
        AutoCategory.category(name: item.name, cardCat: InfoService.shared.card(for: item.name)?.cat,
                              in: prefs.categories)
    }

    /// Categorie da proporre nei menu di download (senza quella predefinita, indice 0).
    var downloadCategories: [CategoryItem] { prefs.categories.filter { $0.index != 0 } }

    /// `category` nil = automatica dal tipo di file; 0 = senza categoria.
    func downloadResult(_ item: SearchResultItem, category: UInt64? = nil) async {
        guard firstFire("dl-\(hexString(item.hash))") else { return }
        if demoMode { demoDownloadResult(item); return }
        if category == nil && !prefsLoaded { await loadPrefs() }
        let cat = category ?? autoCategory(for: item)?.index ?? 0
        do {
            var tag = ECTag.hash16(.knownfile, item.hash)
            tag.children = [.number(.partfileCat, cat)]
            let reply = try await client.request(ECPacket(.downloadSearchResult, tags: [tag]))
            if reply.opcode == .failed {
                lastError = reply.tag(.string)?.stringValue ?? "Download non avviato"
            }
        } catch { handle(error) }
    }

    // MARK: - Servers

    func refreshServers() async {
        if demoMode { return }
        do {
            let reply = try await client.request(
                ECPacket(.getServerList, tags: [.uint8(.detailLevel, ECDetailLevel.web.rawValue)]))
            let newServers = reply.allTags(.server).compactMap(ServerItem.parse)
                .sorted { $0.users > $1.users }
            if newServers != servers { servers = newServers }
        } catch { handle(error) }
    }

    private func serverCommand(_ op: ECOp, _ server: ServerItem?) async {
        if demoMode { demoServerCommand(op, server); return }
        do {
            var tags: [ECTag] = []
            if let server {
                tags.append(.ipv4(.server, ip: server.ip, port: server.port))
            }
            let reply = try await client.request(ECPacket(op, tags: tags))
            if reply.opcode == .failed {
                lastError = reply.tag(.string)?.stringValue ?? "Comando server fallito"
            }
            await refreshStats()
            await refreshServers()
        } catch { handle(error) }
    }

    func connectToServer(_ s: ServerItem) async {
        guard firstFire("srv-\(s.id)") else { return }
        await serverCommand(.serverConnect, s)
    }
    func connectToAnyServer() async { await serverCommand(.serverConnect, nil) }
    func disconnectFromServer() async { await serverCommand(.serverDisconnect, nil) }
    func removeServer(_ s: ServerItem) async { await serverCommand(.serverRemove, s) }

    func addServer(address: String, port: String, name: String) async {
        if demoMode { demoAddServer(address: address, port: port, name: name); return }
        do {
            let reply = try await client.request(ECPacket(.serverAdd, tags: [
                .string(.serverAddress, "\(address.trimmingCharacters(in: .whitespaces)):\(port.trimmingCharacters(in: .whitespaces))"),
                .string(.serverName, name),
            ]))
            if reply.opcode == .failed {
                lastError = reply.tag(.string)?.stringValue ?? "Server non aggiunto"
            }
            await refreshServers()
        } catch { handle(error) }
    }

    func updateServerListFromURL(_ url: String) async {
        if demoMode { demoAppendLogLine("Lista server aggiornata da \(url) (demo)."); return }
        do {
            _ = try await client.request(ECPacket(.serverUpdateFromURL, tags: [.string(.string, url)]))
            await refreshServers()
        } catch { handle(error) }
    }

    // ed2k / Kad network controls

    func ed2kConnect() async { await serverCommand(.serverConnect, nil) }
    func kadStart() async {
        if demoMode { demoKad(start: true); return }
        do { _ = try await client.request(ECPacket(.kadStart)); await refreshStats() } catch { handle(error) }
    }
    func kadStop() async {
        if demoMode { demoKad(start: false); return }
        do { _ = try await client.request(ECPacket(.kadStop)); await refreshStats() } catch { handle(error) }
    }
    func connectAll() async {
        if demoMode { demoEd2k(connect: true); demoKad(start: true); return }
        do { _ = try await client.request(ECPacket(.connect)); await refreshStats() } catch { handle(error) }
    }
    func disconnectAll() async {
        if demoMode { demoEd2k(connect: false); demoKad(start: false); return }
        do { _ = try await client.request(ECPacket(.disconnect)); await refreshStats() } catch { handle(error) }
    }

    // MARK: - Shared files

    func refreshShared() async {
        if demoMode { return }
        do {
            let reply = try await client.request(
                ECPacket(.getSharedFiles, tags: [.uint8(.detailLevel, ECDetailLevel.web.rawValue)]))
            sharedFiles = reply.allTags(.knownfile).compactMap(SharedFileItem.parse)
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch { handle(error) }
    }

    func reloadSharedFiles() async {
        if demoMode { return }
        do {
            _ = try await client.request(ECPacket(.sharedFilesReload))
            await refreshShared()
        } catch { handle(error) }
    }

    func setSharedPriority(_ item: SharedFileItem, _ prio: FilePriority) async {
        if demoMode { demoSetSharedPriority(item, prio); return }
        do {
            var tag = ECTag.hash16(.knownfile, item.hash)
            tag.children = [.uint8(.knownfilePrio, prio.rawValue)]
            _ = try await client.request(ECPacket(.sharedSetPrio, tags: [tag]))
            await refreshShared()
        } catch { handle(error) }
    }

    // MARK: - Log

    func refreshLog() async {
        if demoMode { return }
        do {
            let reply = try await client.request(ECPacket(.getLog))
            let lines = reply.allTags(.string).compactMap(\.stringValue)
            let newLog = lines.joined()
            if newLog != logText { logText = newLog }
        } catch { handle(error) }
    }

    func resetLog() async {
        if demoMode {
            logText = ""
            demoAppendLogLine("Log azzerato.")
            return
        }
        do {
            _ = try await client.request(ECPacket(.resetLog))
            await refreshLog()
        } catch { handle(error) }
    }

    // MARK: - Preferences

    func loadPrefs() async {
        if demoMode { prefsLoaded = true; return }
        do {
            let reply = try await client.request(ECPacket(.getPreferences, tags: [
                .uint32(.selectPrefs, ECPrefs.all),
                .uint8(.detailLevel, ECDetailLevel.full.rawValue),
            ]))
            prefs = RemotePrefs.parse(reply)
            prefsLoaded = true
            prefsServer = "\(host):\(port)"
            Notifier.recordServerReconnect(server: "\(host):\(port)", enabled: prefs.reconnect)
        } catch { handle(error) }
    }

    /// Solo nomi e colori delle categorie, per i Trasferimenti: non tocca le altre
    /// preferenze (che si leggono, fresche, quando servono). Un errore non disturba.
    func loadCategories() async {
        guard !demoMode, connected else { return }
        guard let reply = try? await client.request(ECPacket(.getPreferences, tags: [
            .uint32(.selectPrefs, ECPrefs.categories),
            .uint8(.detailLevel, ECDetailLevel.full.rawValue),
        ])) else { return }
        let fresh = RemotePrefs.parse(reply).categories
        prefsServer = "\(host):\(port)"
        if fresh != prefs.categories { prefs.categories = fresh }
    }

    func savePrefs() async {
        if demoMode { return }   // le modifiche restano visibili in locale
        do {
            let reply = try await client.request(prefs.buildSetPacket())
            if reply.opcode == .failed {
                lastError = reply.tag(.string)?.stringValue ?? "Salvataggio impostazioni fallito"
            }
            await loadPrefs()
        } catch { handle(error) }
    }

    func shutdownDaemon() async {
        if demoMode { await disconnect(); return }
        do {
            _ = try await client.request(ECPacket(.shutdown))
        } catch {
            // The daemon may close the socket without replying.
        }
        await disconnect()
    }
}
