import SwiftUI

// Lo stesso aspetto dell'interfaccia web (tema Apple, css/apple.css): un colore
// per sezione, stato a pillola, categorie col colore scelto sul server.
// Un solo posto per tutte le piattaforme, così app e web restano uguali.

// MARK: - Sezioni

extension AppSection {
    /// Colore del riquadro della sezione (`--tile` nel tema web).
    var tileColor: Color {
        switch self {
        case .downloads: return .green
        case .search: return .indigo
        case .servers: return .teal
        case .shared: return .cyan
        case .stats: return .orange
        case .log: return .brown
        case .prefs: return .webGraphite
        }
    }
}

extension Color {
    /// `--sys-graphite` del tema web; in modalità scura più chiaro, per staccare dal vetro.
    #if os(iOS) || os(visionOS)
    static let webGraphite = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.45, green: 0.45, blue: 0.47, alpha: 1)
            : UIColor(red: 0.32, green: 0.32, blue: 0.34, alpha: 1)
    })
    #else
    static let webGraphite = Color(red: 0.32, green: 0.32, blue: 0.34)
    #endif
}

/// Icona bianca su riquadro colorato: menu del web, barre laterali e Impostazioni.
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    #if os(macOS)
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 22
    #elseif os(tvOS)
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 48
    #else
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 29
    #endif

    var body: some View {
        Image(systemName: symbol)
            #if os(macOS)
            .font(.caption.weight(.semibold))
            #else
            .font(.subheadline.weight(.semibold))
            #endif
            .imageScale(.medium)
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(color, in: RoundedRectangle(cornerRadius: side * 0.26, style: .continuous))
            // Un'immagine sola: nelle barre laterali di vetro il sistema schiarisce
            // i colori sfusi (vibrancy) e in modalità scura i riquadri sbiadivano.
            #if os(iOS)
            .drawingGroup()
            #endif
            .accessibilityHidden(true)
    }
}

extension Color {
    /// Grigio di schede inattive e fondo delle barre. Sul vetro di visionOS il
    /// grigio trasparente sparisce: lì serve un velo scuro.
    static func webTrack(_ opacity: Double) -> Color {
        #if os(visionOS)
        return .black.opacity(opacity * 1.6)
        #else
        return .gray.opacity(opacity)
        #endif
    }
}

extension ShapeStyle where Self == HierarchicalShapeStyle {
    /// Dettagli secondari delle righe: su visionOS il terziario non si legge.
    static var rowDetail: HierarchicalShapeStyle {
        #if os(visionOS)
        return .secondary
        #else
        return .tertiary
        #endif
    }
}

/// Pallino di stato (rete eD2k, Kad): segue la dimensione del testo.
struct StatusDot: View {
    let color: Color

    var body: some View {
        Image(systemName: "circle.fill")
            .imageScale(.small)
            .font(.caption2)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}

// MARK: - Pillole di stato

/// I toni delle pillole del web (`.badge`): testo scuro sul fondo chiaro dello stesso colore.
enum BadgeTone: String {
    case ok, warn, bad, accent, neutral

    fileprivate func text(_ scheme: ColorScheme) -> Color {
        let dark = scheme == .dark
        switch self {
        case .ok: return dark ? Color(red: 0.298, green: 0.851, blue: 0.392) : Color(red: 0.141, green: 0.541, blue: 0.239)
        case .warn: return dark ? Color(red: 1, green: 0.678, blue: 0.2) : Color(red: 0.769, green: 0.361, blue: 0)
        case .bad: return dark ? Color(red: 1, green: 0.412, blue: 0.38) : Color(red: 0.843, green: 0, blue: 0.082)
        case .accent: return dark ? Color(red: 0.239, green: 0.608, blue: 1) : Color(red: 0.039, green: 0.478, blue: 1)
        case .neutral: return dark ? Color(red: 0.682, green: 0.682, blue: 0.698) : Color(red: 0.424, green: 0.424, blue: 0.439)
        }
    }

    fileprivate func fill(_ scheme: ColorScheme) -> Color {
        let dark = scheme == .dark
        switch self {
        case .ok: return .green.opacity(dark ? 0.2 : 0.15)
        case .warn: return .orange.opacity(dark ? 0.22 : 0.16)
        case .bad: return .red.opacity(dark ? 0.22 : 0.13)
        case .accent: return .blue.opacity(dark ? 0.24 : 0.12)
        case .neutral: return .gray.opacity(dark ? 0.3 : 0.16)
        }
    }
}

struct StatusPill: View {
    let text: LocalizedStringKey
    let tone: BadgeTone
    /// Riga evidenziata su Apple TV (fondo bianco): si usano i colori del tema chiaro.
    var onLight = false
    @Environment(\.colorScheme) private var scheme

    init(_ text: String, _ tone: BadgeTone, onLight: Bool = false) {
        self.text = LocalizedStringKey(text)
        self.tone = tone
        self.onLight = onLight
    }

    var body: some View {
        let s: ColorScheme = onLight ? .light : scheme
        Text(text)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(tone.text(s))
            .padding(.horizontal, pillPadding)
            .padding(.vertical, 2)
            .background(tone.fill(s), in: Capsule())
    }
}

#if os(tvOS)
private let pillPadding: CGFloat = 14
#else
private let pillPadding: CGFloat = 8
#endif

extension DownloadItem {
    /// Stessa corrispondenza stato → colore di `statusBadge` nella pagina web.
    var statusTone: BadgeTone {
        if stopped { return .bad }
        switch PartFileStatus(rawValue: status) {
        case .error, .insufficient: return .bad
        case .ready: return speed > 0 ? .ok : .warn
        case .empty, .waitingForHash, .hashing: return .warn
        default: return .neutral
        }
    }
}

extension SearchMatch {
    /// «In coda» / «Scaricato», come la colonna Stato del web; nil se il file è nuovo.
    var pill: (text: String, tone: BadgeTone)? {
        switch self {
        case .none: return nil
        case .downloading: return ("In coda", .warn)
        case .completed: return ("Scaricato", .ok)
        }
    }
}

// MARK: - Schede

/// Scheda del web (`.tab`): rettangolo arrotondato, pieno di colore quando è attiva.
struct WebTabStyle: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .foregroundStyle(active ? Color.white : Color.primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(active ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.webTrack(0.16)),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// Il numero dentro la scheda (`.tab-badge`).
struct TabCount: View {
    let count: Int
    let active: Bool

    var body: some View {
        Text(verbatim: "\(count)")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background((active ? Color.white : Color.gray).opacity(0.25), in: Capsule())
    }
}

// MARK: - Avanzamento

/// La barra del web: capsula grigia, riempimento blu e percentuale dentro.
struct WebProgressBar: View {
    let value: Double
    @ScaledMetric(relativeTo: .caption2) private var height: CGFloat = 16

    private var fraction: Double { min(1, max(0, value)) }

    var body: some View {
        GeometryReader { geo in
            let label = Text(fraction, format: .percent.precision(.fractionLength(1)))
                .font(.caption2.weight(.medium).monospacedDigit())
                .frame(width: geo.size.width, height: geo.size.height)
            ZStack(alignment: .leading) {
                Color.webTrack(0.2)
                label.foregroundStyle(.primary)
                // La stessa scritta in bianco, visibile solo sopra il riempimento.
                ZStack(alignment: .leading) {
                    Color.blue
                    label.foregroundStyle(.white)
                }
                .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * fraction) }
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(Text("Avanzamento"))
        .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
    }
}

// MARK: - Categorie

extension CategoryItem {
    /// Colore scelto in aMule. Il server lo manda come 0x00BBGGRR (rosso nel byte basso).
    var swatch: Color {
        Color(red: Double(color & 0xFF) / 255,
              green: Double((color >> 8) & 0xFF) / 255,
              blue: Double((color >> 16) & 0xFF) / 255)
    }
}

extension AppState {
    /// La categoria di un download; nil = «Senza categoria» (indice 0 o non ancora letta).
    func category(of item: DownloadItem) -> CategoryItem? {
        item.category == 0 ? nil : downloadCategories.first { $0.index == item.category }
    }

}

/// Quadratino col colore della categoria (`.color-swatch` nel web).
struct CategorySwatch: View {
    let category: CategoryItem
    /// Sulla scheda attiva serve un bordo bianco: il blu di «Film» sparirebbe nel blu.
    var outlined = false
    @ScaledMetric(relativeTo: .caption) private var side: CGFloat = swatchSide

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
            .fill(category.swatch)
            .overlay(RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
                .strokeBorder(outlined ? Color.white : Color.primary.opacity(0.15), lineWidth: outlined ? 1.5 : 0.5))
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

#if os(tvOS)
private let swatchSide: CGFloat = 22
#else
private let swatchSide: CGFloat = 11
#endif

/// Quadratino + nome.
struct CategoryLabel: View {
    let category: CategoryItem

    var body: some View {
        HStack(spacing: swatchSide * 0.45) {
            CategorySwatch(category: category)
            Text(verbatim: category.title).lineLimit(1)
        }
    }
}

/// Le schede «Tutti · Film · Musica…» sopra i Trasferimenti, col numero di file.
/// `selection` nil = tutti.
struct CategoryTabs: View {
    @EnvironmentObject var state: AppState
    @Binding var selection: UInt64?

    var body: some View {
        if !state.downloadCategories.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: tabSpacing) {
                    CategoryTab(category: nil, count: state.downloads.count, active: selection == nil) {
                        selection = nil
                    }
                    ForEach(state.downloadCategories) { cat in
                        CategoryTab(category: cat,
                                    count: state.downloads.filter { $0.category == cat.index }.count,
                                    active: selection == cat.index) {
                            selection = cat.index
                        }
                    }
                }
                .padding(.horizontal, tabInset)
                .padding(.vertical, tabInsetV)
            }
            #if os(tvOS)
            .scrollClipDisabled()
            .focusSection()
            #endif
            // Una categoria cancellata sul server non deve lasciare l'elenco vuoto.
            .onChange(of: state.downloadCategories.map(\.index)) { _, indexes in
                if let s = selection, !indexes.contains(s) { selection = nil }
            }
        }
    }
}

#if os(tvOS)
private let tabSpacing: CGFloat = 18
private let tabInset: CGFloat = 60
private let tabInsetV: CGFloat = 14
#else
private let tabSpacing: CGFloat = 6
private let tabInset: CGFloat = 12
private let tabInsetV: CGFloat = 8
#endif

private struct CategoryTab: View {
    let category: CategoryItem?
    let count: Int
    let active: Bool
    let action: () -> Void
    #if os(tvOS)
    @FocusState private var focused: Bool
    #endif

    var body: some View {
        #if os(tvOS)
        Button(action: action) {
            content.foregroundStyle(focused ? Color.black : (active ? Color.white : Color.primary))
        }
        .tint(active ? Color.accentColor : Color.gray.opacity(0.4))
        .focused($focused)
        .font(.callout)
        #else
        Button(action: action) {
            content
                .font(.callout.weight(active ? .semibold : .medium))
                .modifier(WebTabStyle(active: active))
        }
        .buttonStyle(.plain)
        #if os(visionOS)
        .hoverEffect()
        #endif
        .accessibilityAddTraits(active ? .isSelected : [])
        #endif
    }

    private var content: some View {
        HStack(spacing: 6) {
            if let category {
                CategorySwatch(category: category, outlined: active)
                Text(verbatim: category.title)
            } else {
                Text("Tutti")
            }
            TabCount(count: count, active: active)
        }
    }
}

/// Le voci «Categoria» dei menu contestuali e delle barre di selezione.
struct CategoryMenuItems: View {
    @EnvironmentObject var state: AppState
    let assign: (UInt64) -> Void

    var body: some View {
        Button("Senza categoria") { assign(0) }
        ForEach(state.downloadCategories) { cat in
            Button(cat.title) { assign(cat.index) }
        }
    }
}
