import SwiftUI

struct SearchView: View {
    @EnvironmentObject var state: AppState

    @State private var query = ""
    @State private var searchType: ECSearchType = .global
    @State private var fileType = ""
    @State private var ext = ""
    @State private var minSize: Double? = nil
    @State private var maxSize: Double? = nil
    @State private var minUnit: SizeUnit = .mb
    @State private var maxUnit: SizeUnit = .mb
    @State private var availability: Int? = nil
    @State private var selection = Set<Data>()
    @State private var sortOrder = [KeyPathComparator(\SearchResultItem.sources, order: .reverse)]
    @State private var resultFilter = ""
    @State private var invertFilter = false
    @State private var hideKnown = false
    /// Categoria scelta a mano nella riga (indice 0 = senza): vince su quella automatica.
    @State private var pickedCategories: [Data: UInt64] = [:]
    // Come su iOS i filtri si mostrano/nascondono col pulsante "slider".
    @AppStorage("macShowSearchFilters") private var showFilters = true
    @ObservedObject private var info = InfoService.shared

    enum SizeUnit: String, CaseIterable, Identifiable {
        case kb = "KB", mb = "MB", gb = "GB"
        var id: String { rawValue }
        var multiplier: Double {
            switch self {
            case .kb: return 1024
            case .mb: return 1024 * 1024
            case .gb: return 1024 * 1024 * 1024
            }
        }
    }

    private static let fileTypes: [(String, String)] = [
        ("", "Qualsiasi"),
        ("Audio", "Audio"),
        ("Video", "Video"),
        ("Image", "Immagini"),
        ("Pro", "Programmi"),
        ("Doc", "Documenti"),
        ("Arc", "Archivi"),
        ("Iso", "Immagini CD/DVD"),
    ]

    private var activeResults: [SearchResultItem] {
        state.activeSearchSession?.results ?? []
    }

    private var searchRunning: Bool {
        state.searchSessions.contains { $0.inProgress }
    }

    /// Risultati filtrati e ordinati, ricalcolati SOLO quando cambiano i
    /// risultati, i filtri o l'ordinamento. Prima erano una proprietà calcolata:
    /// ogni giro di polling (statistiche, coda) li riordinava tutti e la
    /// finestra ferma sulla Ricerca teneva la CPU al 15–20 %.
    @State private var sortedResults: [SearchResultItem] = []

    private struct ResultsKey: Equatable {
        var results: [SearchResultItem]
        var filter: String
        var invert: Bool
        var hideKnown: Bool
        var sort: [KeyPathComparator<SearchResultItem>]
        var infoRevision: Int
    }

    private var resultsKey: ResultsKey {
        ResultsKey(results: activeResults, filter: resultFilter, invert: invertFilter,
                   hideKnown: hideKnown, sort: sortOrder,
                   infoRevision: sortOrder.first?.keyPath == \SearchResultItem.infoScore ? info.revision : 0)
    }

    private func computeSortedResults() -> [SearchResultItem] {
        var items = activeResults
        if !resultFilter.isEmpty {
            items = items.filter {
                $0.name.localizedCaseInsensitiveContains(resultFilter) != invertFilter
            }
        }
        if hideKnown {
            items = items.filter { !$0.alreadyKnown }
        }
        return items.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search bar
            VStack(spacing: 12) {
                // Stessa barra di iOS: campo, Cerca, filtri; sotto il tipo
                // di ricerca segmentato e "Ferma" mentre la ricerca è in corso.
                HStack {
                    TextField("Cerca file…", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { startSearch() }

                    Button {
                        startSearch()
                    } label: {
                        Label("Cerca", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(query.isEmpty)

                    Button {
                        showFilters.toggle()
                    } label: {
                        Label("Filtri", systemImage: "slider.horizontal.3")
                    }
                    .help("Mostra o nascondi i filtri di ricerca")
                }

                HStack {
                    Picker("Tipo ricerca", selection: $searchType) {
                        ForEach(ECSearchType.allCases) { t in
                            Text(t.label).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 420)
                    Spacer()
                    if searchRunning {
                        Button {
                            Task { await state.stopSearch() }
                        } label: {
                            Label("Ferma", systemImage: "stop.fill")
                        }
                        .controlSize(.small)
                    }
                }

                // Filters, clearly labeled
                if showFilters {
                HStack(alignment: .bottom, spacing: 14) {
                    filterField("Tipo di file", width: 150) {
                        Picker("", selection: $fileType) {
                            ForEach(Self.fileTypes, id: \.0) { v, label in
                                Text(label).tag(v)
                            }
                        }
                        .labelsHidden()
                    }
                    filterField("Estensione", width: 100) {
                        TextField("", text: $ext, prompt: Text("es. mkv"))
                    }
                    filterField("Dimensione minima", width: 150) {
                        HStack(spacing: 4) {
                            TextField("", value: $minSize, format: .number, prompt: Text("nessuna"))
                            Picker("", selection: $minUnit) {
                                ForEach(SizeUnit.allCases) { u in Text(u.rawValue).tag(u) }
                            }
                            .labelsHidden()
                            .frame(width: 62)
                        }
                    }
                    filterField("Dimensione massima", width: 150) {
                        HStack(spacing: 4) {
                            TextField("", value: $maxSize, format: .number, prompt: Text("nessuna"))
                            Picker("", selection: $maxUnit) {
                                ForEach(SizeUnit.allCases) { u in Text(u.rawValue).tag(u) }
                            }
                            .labelsHidden()
                            .frame(width: 62)
                        }
                    }
                    filterField("Disponibilità min", width: 100) {
                        TextField("", value: $availability, format: .number, prompt: Text("tutte"))
                    }
                    Button("Azzera filtri") {
                        fileType = ""; ext = ""; minSize = nil; maxSize = nil; availability = nil
                        resultFilter = ""; invertFilter = false; hideKnown = false
                    }
                    .controlSize(.small)
                    Spacer()
                }
                .textFieldStyle(.roundedBorder)
                }

                // Client-side filtering of results, like aMuleGUI's "Filtra risultati"
                HStack(spacing: 14) {
                    Text("Filtra risultati:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("", text: $resultFilter, prompt: Text("testo nel nome"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                    Toggle("Inverti risultati", isOn: $invertFilter)
                        .disabled(resultFilter.isEmpty)
                    Toggle("Nascondi file già in coda", isOn: $hideKnown)
                    Spacer()
                    Button {
                        let items = sortedResults.filter { selection.contains($0.hash) }
                        download(items)
                    } label: {
                        Label("Scarica", systemImage: "tray.and.arrow.down")
                    }
                    .disabled(selection.isEmpty)
                }
                .toggleStyle(.checkbox)
                .font(.callout)

                if let active = state.activeSearchSession, active.inProgress {
                    ProgressView(value: active.progress > 0 ? active.progress : nil)
                        .progressViewStyle(.linear)
                }
            }
            .padding(12)

            Divider()

            // Search tabs, one per launched search (results cached per tab)
            if !state.searchSessions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(state.searchSessions) { session in
                            SearchTabView(session: session,
                                          isActive: state.activeSearchID == session.id,
                                          select: {
                                              state.activeSearchID = session.id
                                              selection = []
                                          },
                                          close: {
                                              Task { await state.closeSearchSession(session.id) }
                                          })
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
                .background(.bar)
                Divider()
            }

            Table(sortedResults, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Nome", value: \.name) { r in
                    HStack(spacing: 6) {
                        InfoThumb(name: r.name)
                        let m = state.matchState(for: r.hash)
                        Text(r.name)
                            .help(m == .completed ? "Già scaricato in precedenza"
                                  : m == .downloading ? "Già nei trasferimenti" : r.name)
                        Spacer(minLength: 0)
                        InfoHaveButton(name: r.name)
                    }
                }
                .width(min: 260, ideal: 360)

                TableColumn("Giudizio", value: \.infoScore) { r in
                    InfoBadge(name: r.name)
                }
                .width(70)

                TableColumn("Dimensione", value: \.size) { r in
                    Text(formatBytes(r.size))
                }
                .width(95)

                TableColumn("Fonti", value: \.sources) { r in
                    Text("\(r.sources)")
                }
                .width(60)

                TableColumn("Complete", value: \.completeSources) { r in
                    Text("\(r.completeSources)")
                }
                .width(70)

                TableColumn("Stato") { r in
                    if let pill = state.matchState(for: r.hash).pill { StatusPill(pill.text, pill.tone) }
                }
                .width(90)

                // Categoria e scarica nella riga, come la colonna Azioni del web.
                TableColumn("Categoria") { r in
                    categoryCell(r)
                }
                .width(min: 130, ideal: 150)

                TableColumn("Hash") { r in
                    Text(hexString(r.hash))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 120)
            }
            .onChange(of: resultsKey, initial: true) { _, _ in sortedResults = computeSortedResults() }
            .onChange(of: activeResults, initial: true) { _, results in info.want(results, state: state) }
            .contextMenu(forSelectionType: Data.self) { hashes in
                let items = activeResults.filter { hashes.contains($0.hash) }
                if items.count == 1, let auto = targetCategory(items[0]) {
                    Button("Scarica in \(auto.title)") { download(items) }
                } else {
                    Button("Scarica") { download(items) }
                }
                if !state.downloadCategories.isEmpty {
                    Menu("Scarica nella categoria") {
                        ForEach(state.downloadCategories) { cat in
                            Button(cat.title) {
                                Task { for i in items { await state.downloadResult(i, category: cat.index) } }
                            }
                        }
                        Divider()
                        Button("Senza categoria") {
                            Task { for i in items { await state.downloadResult(i, category: 0) } }
                        }
                    }
                }
            } primaryAction: { hashes in
                download(activeResults.filter { hashes.contains($0.hash) })
            }
            .onTableDoubleClick {
                let items = sortedResults.filter { selection.contains($0.hash) }
                guard !items.isEmpty else { return }
                download(items)
            }
        }
        .navigationTitle("Ricerca")
        .task { if !state.prefsLoaded { await state.loadPrefs() } }   // categorie per la scelta automatica
        .navigationSubtitle(activeResults.isEmpty ? "" : "\(activeResults.count) risultati — doppio clic per scaricare")
        .infoSheetHost()
    }

    private struct SearchTabView: View {
        let session: SearchSession
        let isActive: Bool
        let select: () -> Void
        let close: () -> Void

        var body: some View {
            HStack(spacing: 6) {
                if session.inProgress {
                    ProgressView()
                        .controlSize(.mini)
                }
                Text(session.query)
                    .lineLimit(1)
                    .frame(maxWidth: 160)
                TabCount(count: session.results.count, active: isActive)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold)).imageScale(.small)
                }
                .buttonStyle(.plain)
                .opacity(0.7)
                .help("Chiudi questa ricerca")
            }
            .font(.callout.weight(isActive ? .semibold : .medium))
            .modifier(WebTabStyle(active: isActive))
            .onTapGesture(perform: select)
        }
    }

    @ViewBuilder
    private func filterField(_ label: String, width: CGFloat, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
                .frame(width: width)
        }
    }

    /// La categoria in cui finirà il file: scelta dal tipo di file, o a mano dal menu.
    private func targetCategory(_ r: SearchResultItem) -> CategoryItem? {
        if let picked = pickedCategories[r.hash] { return state.downloadCategories.first { $0.index == picked } }
        return state.autoCategory(for: r)
    }

    private func download(_ items: [SearchResultItem]) {
        Task { for i in items { await state.downloadResult(i, category: pickedCategories[i.hash]) } }
    }

    private func categoryCell(_ r: SearchResultItem) -> some View {
        HStack(spacing: 5) {
            if !state.downloadCategories.isEmpty {
                let cat = targetCategory(r)
                if let cat { CategorySwatch(category: cat) }
                Menu {
                    CategoryMenuItems { pickedCategories[r.hash] = $0 }
                } label: {
                    if let cat { Text(verbatim: cat.title) } else { Text("Senza categoria") }
                }
                .menuStyle(.borderlessButton)
            }
            Spacer(minLength: 0)
            Button { download([r]) } label: {
                Image(systemName: "tray.and.arrow.down").foregroundStyle(.tint)
            }
            .buttonStyle(.borderless)
            .help("Scarica")
            .accessibilityLabel(Text("Scarica"))
        }
    }

    private func startSearch() {
        guard !query.isEmpty else { return }
        Task {
            await state.startSearch(text: query, type: searchType, fileType: fileType,
                                    extension: ext,
                                    minSizeBytes: UInt64((minSize ?? 0) * minUnit.multiplier),
                                    maxSizeBytes: UInt64((maxSize ?? 0) * maxUnit.multiplier),
                                    availability: availability ?? 0)
        }
    }
}
