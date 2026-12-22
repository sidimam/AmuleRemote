import SwiftUI

struct iOSTransfersView: View {
    @EnvironmentObject var state: AppState
    @State private var showAddLink = false
    @State private var selection = Set<Data>()
    @State private var editMode: EditMode = .inactive
    @State private var confirmDelete = false
    @AppStorage("iosSortTransfers") private var sortKey = "nome"
    @AppStorage("iosSortTransfersAsc") private var sortAsc = true

    private var selectedItems: [DownloadItem] {
        state.downloads.filter { selection.contains($0.hash) }
    }

    /// Scheda della categoria scelta sopra l'elenco; nil = tutti.
    @State private var categoryFilter: UInt64?

    private var sortedDownloads: [DownloadItem] {
        let items = categoryFilter.map { c in state.downloads.filter { $0.category == c } } ?? state.downloads
        let sorted: [DownloadItem]
        switch sortKey {
        case "avanzamento": sorted = items.sorted { $0.progress < $1.progress }
        case "dimensione": sorted = items.sorted { $0.sizeFull < $1.sizeFull }
        case "velocita": sorted = items.sorted { $0.speed < $1.speed }
        case "stato": sorted = items.sorted { $0.status < $1.status }
        case "fonti": sorted = items.sorted { $0.sources < $1.sources }
        case "priorita": sorted = items.sorted { $0.priority < $1.priority }
        case "aggiunti": sorted = items.sorted { $0.partmetID > $1.partmetID } // nuovi prima
        case "eta": sorted = items.sorted { $0.ageDays > $1.ageDays } // più vecchi prima
        default: sorted = items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return sortAsc ? sorted : sorted.reversed()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                iOSStatusBar()
                CategoryTabs(selection: $categoryFilter)
                List(sortedDownloads, selection: $selection) { item in
                    DownloadRow(item: item)
                        .swipeActions(edge: .leading) {
                            if item.isPaused {
                                Button {
                                    Task { await state.resume(item) }
                                } label: { Label("Riprendi", systemImage: "play.fill") }
                                .tint(.green)
                            } else {
                                Button {
                                    Task { await state.pause(item) }
                                } label: { Label("Pausa", systemImage: "pause.fill") }
                                .tint(.orange)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { await state.delete(item) }
                            } label: { Label("Elimina", systemImage: "trash") }
                        }
                        .contextMenu {
                            Button("Riprendi") { Task { await state.resume(item) } }
                            Button("Pausa") { Task { await state.pause(item) } }
                            Button("Ferma") { Task { await state.stop(item) } }
                            Divider()
                            Menu("Priorità") {
                                ForEach([FilePriority.low, .normal, .high, .auto]) { p in
                                    Button(p.label) { Task { await state.setPriority(item, p) } }
                                }
                            }
                            if !state.downloadCategories.isEmpty {
                                Menu("Categoria") {
                                    CategoryMenuItems { cat in Task { await state.setCategory(item, cat) } }
                                }
                            }
                            if !item.ed2kLink.isEmpty {
                                Button("Copia link eD2k") {
                                    UIPasteboard.general.string = item.ed2kLink
                                }
                                ShareLink(item: item.ed2kLink) {
                                    Label("Condividi link eD2k", systemImage: "square.and.arrow.up")
                                }
                            }
                            Divider()
                            Button("Elimina", role: .destructive) {
                                Task { await state.delete(item) }
                            }
                        }
                }
                .listStyle(.plain)
                .environment(\.editMode, $editMode)
                .refreshable { await state.refreshDownloads(); await state.loadCategories() }

                if editMode == .active && !selection.isEmpty {
                    selectionBar
                }
            }
            .navigationTitle("Trasferimenti (\(state.downloads.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SortMenu(options: [("aggiunti", "Appena aggiunti"), ("eta", "Età (giorni)"),
                                       ("nome", "Nome"), ("avanzamento", "Avanzamento"),
                                       ("dimensione", "Dimensione"), ("velocita", "Velocità"),
                                       ("stato", "Stato"), ("fonti", "Fonti"), ("priorita", "Priorità")],
                             sortKey: $sortKey, ascending: $sortAsc)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if editMode == .active {
                        // In selezione il "visto" pieno chiude la modalità.
                        Button {
                            withAnimation { editMode = .inactive; selection = [] }
                        } label: { Image(systemName: "checkmark.circle.fill") }
                            .accessibilityLabel(Text("Fine"))
                    } else {
                        Button {
                            showAddLink = true
                        } label: { Image(systemName: "plus.circle") }
                            .accessibilityLabel(Text("Aggiungi link eD2k"))
                        Menu {
                            Button {
                                withAnimation { editMode = .active }
                            } label: {
                                Label("Seleziona", systemImage: "checkmark.circle")
                            }
                            Button {
                                Task { await state.clearCompleted() }
                            } label: {
                                Label("Rimuovi completati", systemImage: "text.badge.checkmark")
                            }
                            .disabled(!state.downloads.contains { $0.isComplete })
                        } label: {
                            Image(systemName: "checkmark.circle")
                        }
                        .accessibilityLabel(Text("Seleziona"))
                    }
                }
            }
            .onChange(of: categoryFilter) { _, _ in selection = [] }
            .onChange(of: state.addLinkRequested) { _, requested in
                if requested { showAddLink = true; state.addLinkRequested = false }
            }
            .onAppear {
                if state.addLinkRequested { showAddLink = true; state.addLinkRequested = false }
            }
            .sheet(isPresented: $showAddLink) {
                AddLinkSheet().environmentObject(state)
                    .presentationDetents([.medium, .large])
            }
            .confirmationDialog("Eliminare \(selectedItems.count) file dal server?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Elimina \(selectedItems.count) file", role: .destructive) {
                    let items = selectedItems
                    selection = []
                    Task { for i in items { await state.delete(i) } }
                }
                Button("Annulla", role: .cancel) {}
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 0) {
            bulkButton("Riprendi", "play.fill") { for i in $0 { await state.resume(i) } }
            bulkButton("Pausa", "pause.fill") { for i in $0 { await state.pause(i) } }
            bulkButton("Ferma", "stop.fill") { for i in $0 { await state.stop(i) } }
            Menu {
                ForEach([FilePriority.low, .normal, .high, .auto]) { p in
                    Button(p.label) {
                        let items = selectedItems
                        Task { for i in items { await state.setPriority(i, p) } }
                    }
                }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "slider.horizontal.3")
                    Text("Priorità").font(.caption2)
                }
                .frame(maxWidth: .infinity)
            }
            if !state.downloadCategories.isEmpty {
                Menu {
                    CategoryMenuItems { cat in
                        let items = selectedItems
                        Task { for i in items { await state.setCategory(i, cat) } }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "tag")
                        Text("Categoria").font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            ShareLink(item: selectedItems.map(\.ed2kLink).filter { !$0.isEmpty }.joined(separator: "\n")) {
                VStack(spacing: 3) {
                    Image(systemName: "square.and.arrow.up")
                    Text("Condividi").font(.caption2)
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(!selectedItems.contains { !$0.ed2kLink.isEmpty })
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "trash")
                    Text("Elimina").font(.caption2)
                }
                .frame(maxWidth: .infinity)
            }
            .tint(.red)
        }
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func bulkButton(_ title: String, _ icon: String,
                            action: @escaping ([DownloadItem]) async -> Void) -> some View {
        Button {
            let items = selectedItems
            Task { await action(items) }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct DownloadRow: View {
    @EnvironmentObject var state: AppState
    let item: DownloadItem

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.name)
                .font(.subheadline)
                .lineLimit(2)
            WebProgressBar(value: item.progress)
            HStack(spacing: 8) {
                StatusPill(item.statusLabel, item.statusTone)
                if let cat = state.category(of: item) { CategoryLabel(category: cat) }
                Spacer(minLength: 0)
                if item.speed > 0 { Text(formatSpeed(item.speed)).foregroundStyle(.primary) }
                Text(formatBytes(item.sizeFull))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            HStack {
                Text("Fonti: \(item.sourcesXfer)/\(item.sources)")
                if !item.isComplete, item.firstSeen != nil {
                    if item.ageDays <= 0 { Text("• \(item.ageText)") } else { Text("• da \(item.ageText)") }
                }
                Spacer()
                Text(FilePriority.describe(item.priority))
                if !item.etaLabel.isEmpty {
                    Text("• \(item.etaLabel)")
                }
            }
            .font(.caption2)
            .foregroundStyle(.rowDetail)
        }
        .padding(.vertical, 2)
    }
}
