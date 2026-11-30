import SwiftUI

/// Pulsante (i) con le spiegazioni di una schermata o di una sezione.
///
/// Regola dell'utente (30/11/2026): nelle app le spiegazioni e gli avvisi non
/// stanno in vista sotto i controlli, ma dietro un pulsante (i); in vista
/// restano solo etichette brevi che si capiscono da sole.
/// - iPhone, iPad, Mac, Apple Vision Pro: popover (anche su iPhone, grazie a
///   `presentationCompactAdaptation`), con i paragrafi uno sotto l'altro.
/// - Apple TV: pulsante «Informazioni» raggiungibile col telecomando, che apre
///   un avviso con il testo (un popover non esiste su tvOS).
struct InfoButton: View {
    private let paragraphs: [Text]
    @State private var shown = false

    init(_ keys: LocalizedStringKey...) {
        paragraphs = keys.map { Text($0) }
    }

    init(_ keys: [LocalizedStringKey]) {
        paragraphs = keys.map { Text($0) }
    }

    init(texts: [Text]) {
        paragraphs = texts
    }

    var body: some View {
        Button { shown = true } label: {
            #if os(tvOS)
            Label("Informazioni", systemImage: "info.circle")
            #else
            Image(systemName: "info.circle")
                .imageScale(.medium)
            #endif
        }
        #if os(tvOS)
        .alert(Text("Informazioni"), isPresented: $shown) {
            Button("OK", role: .cancel) {}
        } message: {
            joined
        }
        #else
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("Informazioni"))
        .popover(isPresented: $shown) {
            // Niente ScrollView: dentro un popover le dà un'altezza minima e il
            // testo veniva tagliato (provato su iPhone 18 Pro, iOS 27.2). Il
            // popover prende l'altezza ideale del testo a larghezza fissa.
            VStack(alignment: .leading, spacing: 10) {
                ForEach(paragraphs.indices, id: \.self) { i in
                    paragraphs[i]
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
            // Dentro un'intestazione di sezione il testo erediterebbe il grigio
            // dell'intestazione (e il maiuscolo): nel popover resta normale.
            .foregroundStyle(.primary)
            .textCase(nil)
            .multilineTextAlignment(.leading)
            .padding()
            .frame(width: 340, alignment: .leading)
            #if os(iOS) || os(visionOS)
            .presentationCompactAdaptation(.popover)
            #endif
        }
        #endif
    }

    /// tvOS: i paragrafi in un solo testo per il messaggio dell'avviso.
    private var joined: Text {
        paragraphs.dropFirst().reduce(paragraphs.first ?? Text("")) { $0 + Text("\n\n") + $1 }
    }
}

/// Intestazione di sezione con il titolo (facoltativo) e il pulsante (i)
/// a destra, al posto della vecchia nota sotto la sezione (footer).
struct InfoHeader: View {
    private let title: LocalizedStringKey?
    private let info: InfoButton

    init(_ title: LocalizedStringKey? = nil, info: InfoButton) {
        self.title = title
        self.info = info
    }

    var body: some View {
        HStack {
            if let title { Text(title) }
            Spacer(minLength: 8)
            #if !os(tvOS)
            // Su tvOS le intestazioni di sezione non ricevono il fuoco del
            // telecomando: lì la spiegazione va in una riga della sezione
            // (`InfoRow`), qui resta solo il titolo.
            info.textCase(nil)
            #endif
        }
    }
}

/// Riga «Informazioni» per tvOS, da mettere dentro la sezione che su iPhone,
/// iPad, Mac e Vision Pro ha la (i) nell'intestazione (`InfoHeader`).
/// Sulle altre piattaforme non mostra nulla.
struct InfoRow: View {
    private let info: InfoButton
    init(_ info: InfoButton) { self.info = info }
    var body: some View {
        #if os(tvOS)
        info
        #else
        EmptyView()
        #endif
    }
}
