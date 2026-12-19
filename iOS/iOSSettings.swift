import SwiftUI

// «Altro» organizzato come Impostazioni di iOS/iPadOS.
//
// - iPhone (e iPhone Duo chiuso): un elenco di argomenti con l'icona colorata;
//   toccando un argomento si entra nella sua pagina, e le scelte (Lingua,
//   Aspetto, Vai offline…) aprono a loro volta l'elenco delle opzioni.
// - iPad (e Duo aperto): colonne come Impostazioni di iPadOS — argomenti a
//   sinistra, pagina dell'argomento a destra, con lo stesso drill-down
//   (vedi `iOSSplitLayout`).

/// Gli argomenti di «Altro».
enum SettingsTopic: String, CaseIterable, Identifiable, Hashable {
    case connection, stats, log, test, serverLists, profiles
    case general, appearance, notifications, icloud, security, about
    var id: String { rawValue }

    /// Gruppi dell'elenco, come le sezioni di Impostazioni.
    static let groups: [[SettingsTopic]] = [
        [.connection],
        [.stats, .log, .test, .serverLists],
        [.profiles],
        [.general, .appearance, .notifications, .icloud, .security],
        [.about],
    ]

    var title: LocalizedStringKey {
        switch self {
        case .connection: return "Connessione"
        case .stats: return "Statistiche"
        case .log: return "Log del server"
        case .test: return "Test connessione"
        case .serverLists: return "Elenchi server (server.met)"
        case .profiles: return "Profili server"
        case .general: return "Generale"
        case .appearance: return "Aspetto"
        case .notifications: return "Notifiche"
        case .icloud: return "iCloud"
        case .security: return LocalizedStringKey(BiometricAuth.biometryLabel)
        case .about: return "Informazioni app"
        }
    }

    var symbol: String {
        switch self {
        case .connection: return "server.rack"
        case .stats: return "chart.bar.fill"
        case .log: return "doc.text.fill"
        case .test: return "stethoscope"
        case .serverLists: return "list.bullet.rectangle.fill"
        case .profiles: return "person.2.fill"
        case .general: return "gearshape.fill"
        case .appearance: return "paintpalette.fill"
        case .notifications: return "bell.badge.fill"
        case .icloud: return "icloud.fill"
        case .security: return BiometricAuth.biometryIcon
        case .about: return "info.circle.fill"
        }
    }

    /// Colori di sistema Apple, come le icone di Impostazioni.
    var color: Color {
        switch self {
        case .connection: return .green
        case .stats: return .blue
        case .log: return .gray
        case .test: return .teal
        case .serverLists: return .indigo
        case .profiles: return .orange
        case .general: return .gray
        case .appearance: return .blue
        case .notifications: return .red
        case .icloud: return .cyan
        case .security: return .green
        case .about: return .gray
        }
    }
}

/// Icona bianca su quadrato colorato, come in Impostazioni.
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 29

    var body: some View {
        Image(systemName: symbol)
            .font(.subheadline.weight(.semibold))
            .imageScale(.medium)
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: side * 0.24, style: .continuous))
    }
}

/// Riga dell'elenco degli argomenti.
struct SettingsTopicRow: View {
    @EnvironmentObject var state: AppState
    let topic: SettingsTopic

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: topic.symbol, color: topic.color)
            if topic == .connection {
                // In cima, come il riquadro dell'account in Impostazioni.
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.demoMode ? "Demo" : (state.currentProfile?.name ?? state.host))
                        .font(.headline)
                        .lineLimit(1)
                    Text(state.demoMode ? "DEMO (dati di esempio)" : "\(state.host):\(state.port)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Text(topic.title)
            }
            Spacer(minLength: 0)
            trailing?.foregroundStyle(.secondary).lineLimit(1)
        }
    }

    /// Il valore attuale a destra, come «Wi‑Fi  Casa» in Impostazioni.
    private var trailing: Text? {
        switch topic {
        case .profiles:
            return state.profiles.isEmpty ? nil : Text(verbatim: "\(state.profiles.count)")
        case .appearance:
            return Text(state.themeMode.label)
        case .notifications:
            return Text(SystemSettings.statusLabel(state.notificationStatus))
        case .icloud:
            return Text(state.iCloudSyncEnabled ? "Attivo" : "Disattivo")
        case .security:
            return Text(state.biometricLockEnabled ? "Attivo" : "Disattivo")
        default:
            return nil
        }
    }
}

/// L'elenco degli argomenti: pagina principale su iPhone (senza selezione,
/// righe con NavigationLink) e colonna centrale su iPad (con selezione).
struct SettingsTopicList<Row: View>: View {
    var selection: Binding<SettingsTopic?>? = nil
    @ViewBuilder let row: (SettingsTopic) -> Row

    var body: some View {
        Group {
            if let selection {
                List(selection: selection) { sections }
            } else {
                List { sections }
            }
        }
        .navigationTitle("Altro")
    }

    @ViewBuilder private var sections: some View {
        ForEach(SettingsTopic.groups.indices, id: \.self) { i in
            Section {
                ForEach(SettingsTopic.groups[i]) { topic in
                    row(topic)
                }
            }
        }
    }
}

/// La pagina di un argomento.
struct SettingsTopicDetail: View {
    @EnvironmentObject var state: AppState
    let topic: SettingsTopic

    var body: some View {
        content
            .navigationTitle(topic.title)
            .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var content: some View {
        switch topic {
        case .stats: iOSStatsView()
        case .log: iOSLogView()
        case .test: iOSServerTestView()
        case .serverLists: ServerListsView()
        default: Form { formSections }
        }
    }

    @ViewBuilder private var formSections: some View {
        switch topic {
        case .connection:
            Section {
                LabeledContent {
                    Text(state.demoMode ? "DEMO (dati di esempio)" : "\(state.host):\(state.port)")
                } label: {
                    Label("Server", systemImage: "server.rack")
                }
                LabeledContent {
                    Text(state.serverVersion.isEmpty ? "—" : state.serverVersion)
                } label: {
                    Label("Versione aMule", systemImage: "info.circle")
                }
                InfoServiceRow()
            }
            Section {
                NavigationLink {
                    iOSServerTestView().navigationTitle("Test connessione")
                } label: {
                    Label("Test connessione", systemImage: "stethoscope")
                }
            }
            Section {
                Button(role: .destructive) {
                    Task { await state.disconnect() }
                } label: {
                    Label("Disconnetti", systemImage: "xmark.circle")
                }
            }

        case .profiles:
            if !state.profiles.isEmpty {
                Section {
                    Picker("Profilo attivo", selection: Binding(
                        get: { state.currentProfile?.id },
                        set: { newID in
                            if let id = newID, let p = state.profiles.first(where: { $0.id == id }) {
                                Task { await state.switchProfile(to: p) }
                            }
                        }
                    )) {
                        ForEach(state.profiles) { p in
                            if p.id == state.defaultProfileID {
                                Label(p.name, systemImage: "star.fill").tag(Optional(p.id))
                            } else {
                                Text(p.name).tag(Optional(p.id))
                            }
                        }
                        if state.currentProfile == nil {
                            Text(state.demoMode ? "Demo" : "—").tag(Optional<UUID>.none)
                        }
                    }
                    .pickerStyle(.navigationLink)
                } header: {
                    InfoHeader("Profili server", info: InfoButton("Cambiando profilo l'app si disconnette dal server corrente e si connette a quello scelto."))
                }
            }
            Section {
                NavigationLink {
                    iOSProfilesView()
                } label: {
                    Label("Gestisci profili", systemImage: "person.2.badge.gearshape")
                }
            }

        case .general:
            Section {
                Picker(selection: $state.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.label).tag(lang)
                    }
                } label: {
                    Label("Lingua", systemImage: "globe")
                }
                .pickerStyle(.navigationLink)
                Picker(selection: $state.idleTimeout) {
                    Text("Mai").tag(0)
                    Text("60 secondi").tag(60)
                    Text("120 secondi").tag(120)
                    Text("5 minuti").tag(300)
                    Text("10 minuti").tag(600)
                    Text("30 minuti").tag(1800)
                } label: {
                    Label("Vai offline dopo inattività", systemImage: "zzz")
                }
                .pickerStyle(.navigationLink)
            } header: {
                InfoHeader(info: InfoButton("Dopo il periodo di inattività scelto (e quando l'app va in background) la connessione al server si chiude per risparmiare batteria e dati, ma i dati restano visibili in stato Offline: la connessione riparte da sola al primo tocco o al ritorno in primo piano."))
            }

        case .appearance:
            Section {
                Picker(selection: $state.themeMode) {
                    ForEach(ThemeMode.allCases) { mode in
                        Label(mode.label, systemImage: mode.icon).tag(mode)
                    }
                } label: {
                    Label("Aspetto", systemImage: "circle.lefthalf.filled")
                }
                .pickerStyle(.navigationLink)
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Colore app", systemImage: "paintpalette")
                    IconColorPicker(selection: $state.iconColor)
                }
            } header: {
                InfoHeader(info: InfoButton("Il colore dell'app tinge pulsanti e link su tutti i dispositivi e cambia l'icona su iPhone, iPad e Apple Vision Pro; su Apple Watch resta l'icona originale (limite di watchOS)."))
            }

        case .notifications:
            Section {
                NotificationsSettingsRow()
            } header: {
                InfoHeader(info: InfoButton("Le notifiche (download avviati e completati, server non raggiungibile, cadute e riconnessioni eD2k/Kad) si gestiscono nelle Impostazioni di sistema: la riga Notifiche ti porta lì."))
            }

        case .icloud:
            Section {
                Toggle(isOn: Binding(
                    get: { state.iCloudSyncEnabled },
                    set: { state.setCloudSync($0) }
                )) {
                    Label("Sincronizza profili con iCloud", systemImage: "icloud")
                }
                .disabled(!CloudSync.isAvailable)
                CloudKeyMissingRow()
            } header: {
                InfoHeader(info: InfoButton("Attivando la sincronizzazione, profili server e impostazioni viaggiano cifrati nella cartella iCloud dell'app; password e chiave di cifratura stanno nel Portachiavi iCloud, che deve essere attivo su ogni dispositivo. Nessun dato passa da terzi."))
            }

        case .security:
            Section {
                Toggle(isOn: Binding(
                    get: { state.biometricLockEnabled },
                    set: { newValue in Task { await state.setBiometricLock(newValue) } }
                )) {
                    Label("Richiedi \(BiometricAuth.biometryLabel)", systemImage: BiometricAuth.biometryIcon)
                }
                .disabled(!BiometricAuth.isAvailable)
            } header: {
                InfoHeader(info: InfoButton("Con il blocco attivo, all'apertura l'app chiede \(BiometricAuth.biometryLabel) prima di mostrare i contenuti."))
            }

        case .about:
            AppInfoSection()

        case .stats, .log, .test, .serverLists:
            EmptyView()
        }
    }
}

/// iPhone: elenco degli argomenti e drill-down nella stessa pila.
struct iOSMoreView: View {
    var body: some View {
        NavigationStack {
            SettingsTopicList { topic in
                NavigationLink(value: topic) { SettingsTopicRow(topic: topic) }
            }
            .navigationDestination(for: SettingsTopic.self) { topic in
                SettingsTopicDetail(topic: topic)
            }
        }
    }
}
