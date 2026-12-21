import SwiftUI
import CryptoKit
#if canImport(AVFoundation)
import AVFoundation
#endif

// Informazioni aggiuntive sui risultati di ricerca: copertina, voto e scheda di film, serie, libri, fumetti e musica, più
// l'avviso «Già scaricato» con il punto in cui si trova oggi il file.
//
// L'app non contiene fonti né chiavi: chiede tutto al servizio amule-info che gira accanto ad aMule (porta 4719, percorso
// /info). Il servizio tiene le chiavi, l'indice delle schede e lo storico dei download; l'app mostra quello che riceve.
// Accesso: intestazione X-Amule-Auth = SHA-256 della password EC del profilo in uso. Se il servizio non c'è, la funzione
// resta invisibile.

// MARK: - JSON generico (le schede del servizio cambiano con la fonte)

enum JSONValue: Codable, Hashable {
    case string(String), number(Double), bool(Bool), array([JSONValue]), object([String: JSONValue]), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        case .null: try c.encodeNil()
        }
    }

    var string: String? { if case .string(let s) = self, !s.isEmpty { return s }; return nil }
    var number: Double? { if case .number(let n) = self { return n }; return nil }
}

// MARK: - Modelli

/// Scheda breve di un risultato (copertina e voto).
struct InfoCard: Hashable {
    let raw: [String: JSONValue]

    var image: URL? { raw["img"]?.string.flatMap(URL.init(string:)) }
    var kind: String { raw["kind"]?.string ?? "" }
    /// Categoria del servizio: film, serie, adulti, spettacoli, musica, libri, fumetti.
    var cat: String { raw["cat"]?.string ?? "" }
    var isSquare: Bool { kind == "song" || kind == "album" }
    /// Voto su 10 calcolato dal servizio (0 = nessuno): serve per ordinare.
    var score: Double { raw["score"]?.number ?? 0 }

    var badge: String? {
        if let v = raw["vote"]?.number {
            let s = v.formatted(.number.precision(.fractionLength(1)))
            return "★ " + s + (raw["scale"]?.number == 5 ? "/5" : "")
        }
        if let c = raw["chart"]?.number { return "#\(Int(c))" }
        return nil
    }
}

/// Già scaricato (storico di aMule) e/o già in libreria (Radarr, Sonarr).
struct InfoHave: Decodable, Hashable {
    struct Download: Decodable, Hashable { let name: String?; let size: Double?; let date: Double? }
    struct Library: Decodable, Hashable {
        let app: String?; let title: String?; let year: Int?; let path: String?
        let quality: String?; let size: Double?; let episodes: Int?
    }
    let downloaded: Download?
    let past: Bool?
    let incoming: Bool?
    let library: Library?

    var wasDownloaded: Bool { downloaded != nil || past == true }
}

/// Scheda completa, già impaginata dal servizio nella lingua richiesta.
struct InfoDetail: Decodable {
    struct Rating: Decodable, Hashable { let logo: String; let value: String; let label: String?; let url: String? }
    struct Link: Decodable, Hashable { let label: String; let url: String }
    let source: String
    let title: String
    let sub: String?
    let meta: [String]?
    let ratings: [Rating]?
    let plot: String?
    let credits: [[String]]?
    let links: [Link]?
    let big: String?
    let square: Bool?
    let preview: String?
}

/// Voti per ordinare le tabelle (letti da `SearchResultItem.infoScore`, anche fuori dal main actor).
final class InfoScores: @unchecked Sendable {
    static let shared = InfoScores()
    private let lock = NSLock()
    private var map: [String: Double] = [:]
    func set(_ v: [String: Double]) { lock.lock(); map.merge(v) { $1 }; lock.unlock() }
    func clear() { lock.lock(); map.removeAll(); lock.unlock() }
    func score(_ name: String) -> Double { lock.lock(); defer { lock.unlock() }; return map[name] ?? 0 }
}

extension SearchResultItem {
    /// Voto su 10 delle informazioni aggiuntive (0 = nessuno).
    var infoScore: Double { InfoScores.shared.score(name) }
}

// MARK: - Servizio

@MainActor
final class InfoService: ObservableObject {
    static let shared = InfoService()

    enum Status: Equatable { case idle, searching, active, unavailable, denied }

    @Published private(set) var status: Status = .idle
    /// Cresce a ogni nuova scheda: le liste lo usano per riordinare.
    @Published private(set) var revision = 0
    private(set) var cards: [String: InfoCard] = [:]
    private(set) var haves: [String: InfoHave] = [:]

    private var done = Set<String>()
    private var asked = Set<String>()
    private var queue: [String] = []
    private var hashes: [String: String] = [:]
    private var flushTask: Task<Void, Never>?
    private var discovery: Task<URL?, Never>?
    private var base: URL?
    private var token = ""
    private var host = ""
    private var lang = "it"
    private var lastTry = Date.distantPast

    private static let media = try! NSRegularExpression(
        pattern: #"\.(mkv|avi|mp4|m4v|mov|wmv|mpe?g|m2ts|ts|webm|divx|xvid|ogm|vob|pdf|epub|mobi|azw3?|djvu|fb2|lit|cbr|cbz|cb7|cbt|mp3|flac|m4a|aac|ogg|oga|opus|wav|wma|ape|alac)$"#,
        options: .caseInsensitive)

    static func isMedia(_ name: String) -> Bool {
        media.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    func card(for name: String) -> InfoCard? { cards[name] }
    func have(for name: String) -> InfoHave? { haves[name] }

    /// Aggiorna server, password e lingua dal profilo in uso; se cambiano, si riparte da zero.
    func configure(_ state: AppState) {
        let code: String
        if state.appLanguage == .system { code = Locale.current.language.languageCode?.identifier ?? "en" }
        else { code = state.appLanguage.rawValue }
        let newLang = code.hasPrefix("it") ? "it" : "en"
        var newHost = state.demoMode ? "" : state.host.trimmingCharacters(in: .whitespaces)
        var password = state.password
        // Collaudo (`-demo -infoService <url> -infoPassword <pw>`): in modalità demo usa un servizio di prova.
        let args = ProcessInfo.processInfo.arguments
        var testURL: URL?
        if state.demoMode, let i = args.firstIndex(of: "-infoService"), i + 1 < args.count,
           let u = URL(string: args[i + 1]) {
            testURL = u
            newHost = "collaudo"
            if let j = args.firstIndex(of: "-infoPassword"), j + 1 < args.count { password = args[j + 1] }
        }
        let newToken = password.isEmpty ? "" :
            SHA256.hash(data: Data(password.utf8)).map { String(format: "%02x", $0) }.joined()
        guard newHost != host || newToken != token || newLang != lang else { return }
        host = newHost; token = newToken; lang = newLang
        base = testURL; discovery?.cancel(); discovery = nil
        cards = [:]; haves = [:]; done = []; asked = []; queue = []
        InfoScores.shared.clear()
        status = host.isEmpty || token.isEmpty ? .idle : .searching
        lastTry = .distantPast
        revision += 1
    }

    /// Chiede copertine, voti e storico per questi risultati (solo quelli non ancora chiesti).
    func want(_ items: [SearchResultItem], state: AppState) {
        configure(state)
        guard !host.isEmpty, !token.isEmpty, status != .denied else { return }
        for r in items where !done.contains(r.name) && !asked.contains(r.name) {
            hashes[r.name] = r.hash.map { String(format: "%02x", $0) }.joined()
            asked.insert(r.name)
            queue.append(r.name)
        }
        if !queue.isEmpty && flushTask == nil {
            flushTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                await self?.flush()
            }
        }
    }

    private func flush() async {
        defer { flushTask = nil }
        while !queue.isEmpty {
            let names = Array(queue.prefix(150))
            queue.removeFirst(names.count)
            guard let url = await serviceURL() else {
                names.forEach { asked.remove($0) }
                queue.removeAll()
                return
            }
            var body: [String: Any] = ["names": names, "lang": lang, "wait": 3]
            body["hashes"] = Dictionary(uniqueKeysWithValues: names.compactMap { n in hashes[n].map { (n, $0) } })
            do {
                let data = try await request(url.appendingPathComponent("v1/lookup"), json: body)
                struct Reply: Decodable {
                    let results: [String: JSONValue]?
                    let pending: [String]?
                    let have: [String: InfoHave]?
                }
                let reply = try JSONDecoder().decode(Reply.self, from: data)
                var scores: [String: Double] = [:]
                for (n, v) in reply.results ?? [:] {
                    done.insert(n); asked.remove(n)
                    if case .object(let o) = v {
                        let c = InfoCard(raw: o)
                        cards[n] = c
                        scores[n] = c.score
                    }
                }
                for (n, h) in reply.have ?? [:] { haves[n] = h }
                for n in names where !Self.isMedia(n) { done.insert(n); asked.remove(n) }
                InfoScores.shared.set(scores)
                status = .active
                revision += 1
                let pending = reply.pending ?? []
                if !pending.isEmpty {
                    // il servizio sta ancora cercando: si richiede fra poco (restano in `asked`, niente doppioni)
                    Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        guard let self else { return }
                        self.queue.append(contentsOf: pending.filter { !self.done.contains($0) })
                        if self.flushTask == nil && !self.queue.isEmpty { self.flushTask = Task { await self.flush() } }
                    }
                }
            } catch InfoError.denied {
                status = .denied
                names.forEach { asked.remove($0) }
                queue.removeAll()
                return
            } catch {
                names.forEach { asked.remove($0) }
                base = nil
                status = .unavailable
                return
            }
        }
    }

    /// Scheda completa di un risultato.
    func detail(_ card: InfoCard) async throws -> InfoDetail {
        guard let url = await serviceURL() else { throw InfoError.unavailable }
        let body: [String: Any] = ["card": try JSONSerialization.jsonObject(with: JSONEncoder().encode(card.raw)), "lang": lang]
        return try JSONDecoder().decode(InfoDetail.self, from: try await request(url.appendingPathComponent("v1/detail"), json: body))
    }

    // MARK: rete

    enum InfoError: Error { case unavailable, denied }

    private func request(_ url: URL, json: [String: Any]) async throws -> Data {
        var r = URLRequest(url: url, timeoutInterval: 12)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(token, forHTTPHeaderField: "X-Amule-Auth")
        r.httpBody = try JSONSerialization.data(withJSONObject: json)
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 || code == 429 { throw InfoError.denied }
        guard code == 200 else { throw InfoError.unavailable }
        return data
    }

    private var savedKey: String { "infoServiceURL." + host.lowercased() }

    /// Indirizzo del servizio: quello che ha funzionato l'ultima volta, poi la porta 4719 dello stesso server, poi
    /// l'indirizzo pubblico che il servizio stesso comunica.
    private func serviceURL() async -> URL? {
        if let base { return base }
        if let discovery { return await discovery.value }
        guard Date().timeIntervalSince(lastTry) > 60 else { return nil }
        lastTry = Date()
        let h = host, key = savedKey
        let task = Task<URL?, Never> {
            var candidates: [URL] = []
            if let s = UserDefaults.standard.string(forKey: key), let u = URL(string: s) { candidates.append(u) }
            let bare = h.contains(":") && !h.hasPrefix("[") ? "[\(h)]" : h
            if let u = URL(string: "http://\(bare):4719/info") { candidates.append(u) }
            if let s = UserDefaults.standard.string(forKey: key + ".public"), let u = URL(string: s) { candidates.append(u) }
            for u in candidates {
                if let pub = await Self.hello(u) {
                    UserDefaults.standard.set(u.absoluteString, forKey: key)
                    if let pub { UserDefaults.standard.set(pub, forKey: key + ".public") }
                    return u
                }
            }
            return nil
        }
        discovery = task
        let found = await task.value
        discovery = nil
        base = found
        if found == nil { status = .unavailable }
        return found
    }

    /// `nil` = non è amule-info; `.some(public_url)` = è lui.
    private static func hello(_ base: URL) async -> String?? {
        var r = URLRequest(url: base.appendingPathComponent("v1/hello"), timeoutInterval: 4)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: r),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              o["service"] as? String == "amule-info" else { return nil }
        return .some(o["public_url"] as? String)
    }
}

// MARK: - Viste

/// Apre la scheda informazioni dalla vista che contiene la lista (vedi `infoSheetHost()`).
private struct OpenInfoKey: EnvironmentKey {
    static let defaultValue: ((String) -> Void)? = nil
}

extension EnvironmentValues {
    var openInfo: ((String) -> Void)? {
        get { self[OpenInfoKey.self] }
        set { self[OpenInfoKey.self] = newValue }
    }
}

private struct InfoSheetTarget: Identifiable {
    let name: String
    var id: String { name }
}

/// La scheda presentata sopra la lista e non dalla riga: mentre una ricerca
/// è in corso le righe si riordinano a ogni aggiornamento e una scheda legata
/// alla riga si chiudeva e si riapriva di continuo (copertina e trama che
/// comparivano e sparivano).
private struct InfoSheetHost: ViewModifier {
    @State private var target: InfoSheetTarget?

    func body(content: Content) -> some View {
        content
            .environment(\.openInfo) { name in target = InfoSheetTarget(name: name) }
            #if !os(tvOS)
            .sheet(item: $target) { InfoDetailSheet(name: $0.name) }
            #endif
    }
}

extension View {
    /// Le copertine e le (i) «Già scaricato» al suo interno aprono la scheda da qui.
    func infoSheetHost() -> some View { modifier(InfoSheetHost()) }
}

/// Copertina piccola accanto al nome; un tocco apre la scheda.
struct InfoThumb: View {
    let name: String
    @ObservedObject private var info = InfoService.shared
    #if os(macOS)
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 16   // righe della tabella basse come le altre
    #elseif os(tvOS)
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 40
    #else
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 26
    #endif
    @State private var shown = false
    @Environment(\.openInfo) private var openInfo

    var body: some View {
        let _ = info.revision
        if let c = info.card(for: name) {
            let w = width, h = c.isSquare ? width : width * 1.45
            let image = AsyncImage(url: c.image) { phase in
                if let img = phase.image { img.resizable().scaledToFill() }
                else {
                    ZStack {
                        Color.secondary.opacity(0.12)
                        // scheda trovata ma senza copertina: la (i) dice che c'è comunque la scheda
                        if c.image == nil { Image(systemName: "info.circle").imageScale(.small).foregroundStyle(.secondary) }
                    }
                }
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: c.isSquare ? 4 : 3, style: .continuous))
            .accessibilityHidden(true)
            #if os(tvOS)
            image
            #else
            Button { if let openInfo { openInfo(name) } else { shown = true } } label: { image }
                .buttonStyle(.borderless)
                .help(Text("Informazioni aggiuntive"))
                .accessibilityLabel(Text("Informazioni aggiuntive"))
                .sheet(isPresented: $shown) { InfoDetailSheet(name: name) }
            #endif
        }
    }
}

/// Voto (★ 8,4 · ★ 4,1/5 · #3 in classifica).
struct InfoBadge: View {
    let name: String
    @ObservedObject private var info = InfoService.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let _ = info.revision
        if let b = info.card(for: name)?.badge {
            // stessi colori della pagina web di aMule (--warn e --warn-fill del tema Apple)
            Text(b)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 6).padding(.vertical, 1)
                .foregroundStyle(scheme == .dark ? Color(red: 1, green: 0.678, blue: 0.2) : Color(red: 0.769, green: 0.361, blue: 0))
                .background(Color(red: 1, green: 0.584, blue: 0).opacity(0.16), in: Capsule())
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// (i) blu: il file è già stato scaricato (o è già in libreria).
struct InfoHaveButton: View {
    let name: String
    @ObservedObject private var info = InfoService.shared
    @State private var shown = false
    @Environment(\.openInfo) private var openInfo

    var body: some View {
        let _ = info.revision
        if let h = info.have(for: name) {
            let icon = Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
                .accessibilityLabel(h.wasDownloaded ? Text("Già scaricato") : Text("Già in libreria"))
            #if os(tvOS)
            icon
            #else
            Button { if let openInfo { openInfo(name) } else { shown = true } } label: { icon }
                .buttonStyle(.borderless)
                .help(h.wasDownloaded ? Text("Già scaricato") : Text("Già in libreria"))
                .sheet(isPresented: $shown) { InfoDetailSheet(name: name) }
            #endif
        }
    }
}

/// Scheda completa di un risultato: copertina, voti, trama, crediti, anteprima e «Già scaricato».
struct InfoDetailSheet: View {
    let name: String
    @ObservedObject private var info = InfoService.shared
    @Environment(\.dismiss) private var dismiss
    @State private var detail: InfoDetail?
    @State private var failed = false
    @ScaledMetric(relativeTo: .body) private var coverWidth: CGFloat = 120
    #if canImport(AVFoundation) && !os(watchOS)
    @State private var player: AVPlayer?
    @State private var playing = false
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let h = info.have(for: name) { haveSection(h) }
                    if let c = info.card(for: name) {
                        if let d = detail { detailSection(d, card: c) }
                        else if failed { Label("Scheda non disponibile", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
                        else { ProgressView().frame(maxWidth: .infinity) }
                    }
                    Text(name)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .selectableText()
                }
                .padding()
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(Text("Informazioni aggiuntive"))
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 460)
        #endif
        .task {
            guard detail == nil, let c = info.card(for: name) else { return }
            do { detail = try await info.detail(c) } catch { failed = true }
        }
    }

    @ViewBuilder
    private func haveSection(_ h: InfoHave) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(h.wasDownloaded ? LocalizedStringKey("Già scaricato") : LocalizedStringKey("Già in libreria"),
                  systemImage: "info.circle.fill")
                .font(.headline)
                .foregroundStyle(.blue)
            if let d = h.downloaded {
                let date = Date(timeIntervalSince1970: d.date ?? 0).formatted(date: .long, time: .omitted)
                Text("Scaricato come «\(d.name ?? "")» (\(formatBytes(UInt64(d.size ?? 0)))).")
                Text("Data del download: \(date)")
                Text(h.incoming == true ? LocalizedStringKey("È ancora nella cartella dei download.")
                                        : LocalizedStringKey("Non è più nella cartella dei download."))
                    .foregroundStyle(.secondary)
            } else if h.past == true {
                Text("Scaricato in passato: aMule ricorda solo l'impronta del file, non il nome né la data.")
            }
            if let l = h.library {
                VStack(alignment: .leading, spacing: 4) {
                    Text("In libreria con \(l.app ?? ""): \(l.title ?? "")\(l.year.map { " (\($0))" } ?? "")")
                    let extra = [l.quality, l.episodes.map { String(localized: "\($0) episodi") },
                                 l.size.map { formatBytes(UInt64($0)) }].compactMap { $0 }
                    if !extra.isEmpty { Text(extra.joined(separator: " · ")).foregroundStyle(.secondary) }
                    if let p = l.path {
                        Text(p).font(.footnote.monospaced()).foregroundStyle(.secondary).selectableText()
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func detailSection(_ d: InfoDetail, card: InfoCard) -> some View {
        HStack(alignment: .top, spacing: 16) {
            if let s = d.big, let u = URL(string: s) {
                let square = d.square == true
                AsyncImage(url: u) { phase in
                    if let img = phase.image { img.resizable().scaledToFill() } else { Color.secondary.opacity(0.15) }
                }
                .frame(width: coverWidth, height: square ? coverWidth : coverWidth * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(d.title).font(.title2.weight(.semibold))
                if let s = d.sub { Text(s).foregroundStyle(.secondary) }
                if let m = d.meta, !m.isEmpty { Text(m.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary) }
                ratings(d, card: card)
                #if canImport(AVFoundation) && !os(watchOS)
                if let p = d.preview, let u = URL(string: p) {
                    Button {
                        if player == nil { player = AVPlayer(url: u) }
                        if playing { player?.pause() } else { player?.play() }
                        playing.toggle()
                    } label: {
                        Label(playing ? LocalizedStringKey("Pausa") : LocalizedStringKey("Anteprima"),
                              systemImage: playing ? "pause.circle.fill" : "play.circle.fill")
                    }
                    .buttonStyle(.bordered)
                }
                #endif
            }
        }
        if let plot = d.plot, !plot.isEmpty { Text(plot) }
        if let credits = d.credits, !credits.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(credits.filter { $0.count == 2 }, id: \.self) { kv in
                    (Text(kv[0] + " ").foregroundColor(.secondary) + Text(kv[1])).font(.subheadline)
                }
            }
        }
        #if !os(tvOS)
        if let links = d.links, !links.isEmpty {
            HStack {
                ForEach(links, id: \.self) { l in
                    if let u = URL(string: l.url) { Link(l.label, destination: u).buttonStyle(.bordered) }
                }
            }
        }
        #endif
        Text("Fonte: \(d.source)").font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func ratings(_ d: InfoDetail, card: InfoCard) -> some View {
        let list = d.ratings ?? []
        let chart = card.raw["chart"]?.number.map { Int($0) }
        if !list.isEmpty || chart != nil {
            HStack(spacing: 8) {
                ForEach(list, id: \.self) { r in
                    #if os(tvOS)
                    chip(r.logo, r.value, r.label)
                    #else
                    if let s = r.url, let u = URL(string: s) {
                        Link(destination: u) { chip(r.logo, r.value, r.label) }.buttonStyle(.plain)
                    } else { chip(r.logo, r.value, r.label) }
                    #endif
                }
                if let chart { chip("Apple Music", "#\(chart)", String(localized: "in classifica")) }
            }
        }
    }

    private static let logos = ["imdb": "IMDb", "rt": "RT", "mc": "MC", "tmdb": "TMDB", "ol": "OL", "gb": "Google"]

    private func chip(_ logo: String, _ value: String, _ label: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(Self.logos[logo] ?? logo).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
            if let label { Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Riga delle impostazioni: stato del servizio delle informazioni aggiuntive, spiegazione dietro la (i).
struct InfoServiceRow: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var info = InfoService.shared

    var body: some View {
        HStack {
            Label("Informazioni aggiuntive", systemImage: "photo.on.rectangle.angled")
            Spacer()
            Text(statusText).foregroundStyle(.secondary)
            InfoButton("Copertine, voti e schede accanto ai risultati di ricerca, e l'avviso «Già scaricato» con il punto in cui si trova oggi il file.",
                       "Arrivano dal servizio amule-info installato accanto ad aMule (porta 4719): fonti e chiavi si impostano lì, dalla pagina web di aMule, e valgono per tutti i dispositivi. L'app non salva chiavi.",
                       "Se il servizio non c'è, la ricerca funziona come sempre.")
        }
        .onAppear { info.configure(state) }
    }

    private var statusText: LocalizedStringKey {
        switch info.status {
        case .idle: return "—"
        case .searching: return "In attesa della prima ricerca"
        case .active: return "Attive"
        case .unavailable: return "Servizio non trovato"
        case .denied: return "Accesso rifiutato"
        }
    }
}

private extension View {
    /// Testo selezionabile dove il sistema lo permette (non su tvOS).
    @ViewBuilder func selectableText() -> some View {
        #if os(tvOS)
        self
        #else
        self.textSelection(.enabled)
        #endif
    }
}
