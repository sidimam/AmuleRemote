import SwiftUI
import Network

// L'elenco di «Altro» (iOSMoreView) è in iOSSettings.swift, organizzato come Impostazioni.

// MARK: - Test connessione

struct iOSServerTestView: View {
    @EnvironmentObject var state: AppState
    // Il dominio del webserver viene ricordato SOLO dopo un test riuscito
    // dall'utente: di default il campo è vuoto.
    @AppStorage("webTestHost") private var savedWebHost = ""
    @State private var webHost = ""
    @State private var running = false
    @State private var ecDone = false
    @State private var ecOK = false
    @State private var ecDetail = ""
    @State private var webDone = false
    @State private var webOK = false
    @State private var webDetail = ""

    var body: some View {
        Form {
            Section {
                LabeledContent("Indirizzo", value: state.demoMode ? "DEMO (dati di esempio)" : "\(state.host):\(state.port)")
                resultRow("Porta EC raggiungibile", done: ecDone, ok: ecOK, detail: ecDetail)
            } header: {
                InfoHeader("Server EC (External Connections)", info: InfoButton("Verifica che l'app possa aprire una connessione TCP alla porta EC del server aMule."))
            }

            Section {
                TextField("Dominio webserver", text: $webHost)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                resultRow("Webserver risponde", done: webDone, ok: webOK, detail: webDetail)
            } header: {
                InfoHeader("Webserver aMule (facoltativo)", info: InfoButton("Verifica se un eventuale webserver aMule (amuleweb) risponde all'indirizzo indicato, via HTTPS o HTTP."))
            }

            Section {
                Button {
                    Task { await runTests() }
                } label: {
                    HStack {
                        Spacer()
                        if running { ProgressView() } else { Text("Esegui test").bold() }
                        Spacer()
                    }
                }
                .disabled(running || state.host.isEmpty)
            }
        }
        .navigationTitle("Test connessione")
        .navigationBarTitleDisplayMode(.inline)
        // Pre-compila solo con un dominio già testato in precedenza.
        .onAppear { if webHost.isEmpty { webHost = savedWebHost } }
    }

    @ViewBuilder
    private func resultRow(_ title: String, done: Bool, ok: Bool, detail: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            if done {
                Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(ok ? .green : .red)
                Text(detail).foregroundStyle(.secondary)
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
    }

    private func runTests() async {
        running = true
        ecDone = false; webDone = false
        // In modalità demo il test è simulato (nessuna rete coinvolta).
        if state.demoMode {
            try? await Task.sleep(nanoseconds: 700_000_000)
            ecOK = true; ecDetail = "raggiungibile (demo)"; ecDone = true
            let host = webHost.trimmingCharacters(in: .whitespaces)
            webOK = !host.isEmpty
            webDetail = host.isEmpty ? "nessun dominio" : "HTTPS 200 (demo)"
            webDone = true
            if !host.isEmpty { savedWebHost = host }
            running = false
            return
        }
        let ec = await ServerTest.tcpReachable(host: state.host.trimmingCharacters(in: .whitespaces),
                                               port: UInt16(clamping: state.port))
        ecOK = ec; ecDetail = ec ? "raggiungibile" : "non raggiungibile"; ecDone = true
        let host = webHost.trimmingCharacters(in: .whitespaces)
        if host.isEmpty {
            webOK = false; webDetail = "nessun dominio"; webDone = true
        } else {
            let r = await ServerTest.httpResponds(host: host)
            webOK = r.ok; webDetail = r.detail; webDone = true
            savedWebHost = host   // ricordato solo ora, dopo un test reale
        }
        running = false
    }
}

enum ServerTest {
    /// Apre una connessione TCP e riporta se il server accetta entro il timeout.
    static func tcpReachable(host: String, port: UInt16, timeout: Double = 8) async -> Bool {
        guard !host.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        return await withCheckedContinuation { cont in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            nonisolated(unsafe) var finished = false
            @Sendable func finish(_ v: Bool) {
                if finished { return }
                finished = true
                conn.cancel()
                cont.resume(returning: v)
            }
            let deadline = DispatchWorkItem { finish(false) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
            conn.stateUpdateHandler = { st in
                switch st {
                case .ready: deadline.cancel(); finish(true)
                case .failed, .cancelled, .waiting: deadline.cancel(); finish(false)
                default: break
                }
            }
            conn.start(queue: .global())
        }
    }

    /// GET su https:// poi http://; qualsiasi risposta HTTP = "risponde".
    static func httpResponds(host: String) async -> (ok: Bool, detail: String) {
        for scheme in ["https", "http"] {
            guard let url = URL(string: "\(scheme)://\(host)") else { continue }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.httpMethod = "GET"
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse {
                    return (true, "\(scheme.uppercased()) \(http.statusCode)")
                }
                return (true, "\(scheme.uppercased()) risponde")
            } catch {
                continue
            }
        }
        return (false, "nessuna risposta")
    }
}

struct iOSStatsView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        List {
            Section("Velocità") {
                statRow("Download", "arrow.down", formatSpeed(state.stats.dlSpeed))
                statRow("Upload", "arrow.up", formatSpeed(state.stats.ulSpeed))
                statRow("Limite download", "speedometer", state.stats.dlSpeedLimit > 0 ? "\(state.stats.dlSpeedLimit) kB/s" : String(localized: "Illimitato"))
                statRow("Limite upload", "speedometer", state.stats.ulSpeedLimit > 0 ? "\(state.stats.ulSpeedLimit) kB/s" : String(localized: "Illimitato"))
            }
            Section("Reti") {
                statRow("eD2k", "server.rack", state.connState.ed2kLabel)
                statRow("Utenti eD2k", "person.2", "\(state.stats.ed2kUsers)")
                statRow("File eD2k", "doc.on.doc", "\(state.stats.ed2kFiles)")
                statRow("Kad", "point.3.connected.trianglepath.dotted", state.connState.kadLabel)
                statRow("Utenti Kad", "person.2", "\(state.stats.kadUsers)")
                statRow("Nodi Kad", "circle.hexagongrid", "\(state.stats.kadNodes)")
            }
            Section("Trasferimenti") {
                statRow("Fonti totali", "person.3", "\(state.stats.totalSources)")
                statRow("Coda upload", "list.number", "\(state.stats.uploadQueueLength)")
                statRow("File condivisi", "folder", "\(state.stats.sharedFileCount)")
                statRow("Totale inviato", "tray.and.arrow.up", formatBytes(state.stats.totalSent))
                statRow("Totale ricevuto", "tray.and.arrow.down", formatBytes(state.stats.totalReceived))
            }
        }
        .navigationTitle("Statistiche")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func statRow(_ title: LocalizedStringKey, _ icon: String, _ value: String) -> some View {
        LabeledContent {
            Text(value)
        } label: {
            Label(title, systemImage: icon)
        }
    }
}

struct iOSLogView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            Text(state.logText.isEmpty ? "Nessuna riga di log." : state.logText)
                .font(.caption.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .textSelection(.enabled)
        }
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .task { await state.refreshLog() }
        .refreshable { await state.refreshLog() }
    }
}
