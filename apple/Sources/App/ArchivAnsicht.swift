import SwiftUI
import PaketKern

/// Archiv: weggelegte und automatisch archivierte Sendungen, nach Monat, mit Suche
struct ArchivAnsicht: View {
    let kern: Kern
    @State private var suche = ""
    @State private var gewaehlt: Sendung?
    @Environment(\.dismiss) private var schliessen

    var body: some View {
        let liste = kern.archiv.suchen(suche)
        List {
            if kern.archiv.sendungen.isEmpty {
                ContentUnavailableView(T("Archiv ist leer"), systemImage: "archivebox",
                                       description: Text(T("Zugestellte Pakete wandern nach %1 Tagen von selbst hierher. Von Hand: lange auf ein Paket drücken → „Ins Archiv“.", "\(kern.einstellungen.tageZugestellt)")))
            } else if liste.isEmpty {
                ContentUnavailableView.search(text: suche)
            }
            ForEach(kern.archiv.nachMonat(liste), id: \.titel) { monat in
                Section(monat.titel) {
                    ForEach(monat.sendungen) { s in
                        SendungsZeile(sendung: s)
                            .contentShape(Rectangle())
                            .onTapGesture { gewaehlt = s }
                            .contextMenu {
                                Button { kern.ausArchiv(s) } label: { Label(T("Zurück in die Liste"), systemImage: "arrow.uturn.backward") }
                                if !s.nummer.isEmpty { Button { Zwischenablage.kopieren(s.nummer) } label: { Label(T("Nummer kopieren"), systemImage: "doc.on.doc") } }
                                Button(role: .destructive) { kern.archivLoeschen(s) } label: { Label(T("Löschen"), systemImage: "trash") }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { kern.archivLoeschen(s) } label: { Label(T("Löschen"), systemImage: "trash") }
                                Button { kern.ausArchiv(s) } label: { Label(T("Zurück"), systemImage: "arrow.uturn.backward") }.tint(.blue)
                            }
                    }
                }
            }
        }
        .searchable(text: $suche, prompt: T("Name, Absender, Nummer"))
        .navigationTitle(T("Archiv"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button(T("Fertig")) { schliessen() } }
        }
        .sheet(item: $gewaehlt) { s in
            NavigationStack {
                DetailAnsicht(kern: kern, sendung: s)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button(T("Fertig")) { gewaehlt = nil } } }
            }
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 600)
            #endif
        }
    }
}
