import SwiftUI
import PaketKern

/// Archiv: Pakete und Briefe, nach Monat, mit Suche und Filter (Absender, Paketdienst/Briefe, Zeitraum), Wiederherstellen
struct ArchivAnsicht: View {
    let kern: Kern
    @State private var filter = ArchivFilter()
    @State private var zeitraum = 0
    @State private var gewaehlt: Abgelegt?
    @Environment(\.dismiss) private var schliessen

    /// Zeitraum in Tagen (0 = alles)
    private static let zeitraeume = [0, 30, 90, 365]

    var body: some View {
        var f = filter
        f.seit = zeitraum > 0 ? Calendar.current.date(byAdding: .day, value: -zeitraum, to: Date()) : nil
        let liste = kern.archiv.eintraege(f)
        let leer = kern.archiv.sendungen.isEmpty && kern.archiv.briefe.isEmpty
        return List {
            if leer {
                ContentUnavailableView(T("Archiv ist leer"), systemImage: "archivebox",
                                       description: Text(kern.einstellungen.autoArchiv
                                                         ? T("Zugestellte Pakete und Briefe wandern nach %1 Tagen von selbst hierher. Von Hand: wischen oder lange drücken → „Ins Archiv“.", "\(kern.einstellungen.tageZugestellt)")
                                                         : T("Von Hand: wischen oder lange drücken → „Ins Archiv“.")))
            } else if liste.isEmpty {
                ContentUnavailableView.search(text: filter.text)
            }
            ForEach(kern.archiv.nachMonat(liste), id: \.titel) { monat in
                Section(monat.titel) {
                    ForEach(monat.eintraege) { e in zeile(e) }
                }
            }
        }
        .searchable(text: $filter.text, prompt: T("Name, Absender, Nummer"))
        .navigationTitle(T("Archiv"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button(T("Fertig")) { schliessen() } }
            ToolbarItem {
                Menu {
                    Picker(T("Art"), selection: $filter.dienst) {
                        Text(T("Alles")).tag("")
                        Text(T("Briefe")).tag("brief")
                        ForEach(Array(Set(kern.archiv.sendungen.map(\.dienst))).sorted(), id: \.self) { d in Text(Dienst.name(d)).tag(d) }
                    }
                    Picker(T("Zeitraum"), selection: $zeitraum) {
                        Text(T("Immer")).tag(0)
                        Text(T("Letzte 30 Tage")).tag(30)
                        Text(T("Letzte 3 Monate")).tag(90)
                        Text(T("Letztes Jahr")).tag(365)
                    }
                    Picker(T("Absender"), selection: $filter.absender) {
                        Text(T("Alle Absender")).tag("")
                        ForEach(kern.archiv.absenderListe.prefix(30), id: \.self) { Text($0).tag($0) }
                    }
                    if filter.aktiv || zeitraum > 0 {
                        Divider()
                        Button { filter = ArchivFilter(text: filter.text); zeitraum = 0 } label: { Label(T("Filter zurücksetzen"), systemImage: "xmark.circle") }
                    }
                } label: {
                    Label(T("Filter"), systemImage: filter.aktiv || zeitraum > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
        }
        .sheet(item: $gewaehlt) { e in
            NavigationStack {
                Group {
                    switch e {
                    case .sendung(let s): DetailAnsicht(kern: kern, sendung: s)
                    case .brief(let b): BriefDetail(kern: kern, brief: b)
                    }
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(T("Fertig")) { gewaehlt = nil } } }
            }
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 600)
            #endif
        }
    }

    @ViewBuilder
    private func zeile(_ e: Abgelegt) -> some View {
        Group {
            switch e {
            case .sendung(let s): SendungsZeile(sendung: s)
            case .brief(let b): BriefZeile(kern: kern, brief: b)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { gewaehlt = e }
        .contextMenu {
            Button { kern.ausArchiv(e) } label: { Label(T("Wiederherstellen"), systemImage: "arrow.uturn.backward") }
            if case .sendung(let s) = e, !s.nummer.isEmpty {
                Button { Zwischenablage.kopieren(s.nummer) } label: { Label(T("Nummer kopieren"), systemImage: "doc.on.doc") }
            }
            Button(role: .destructive) { kern.archivLoeschen(e) } label: { Label(T("Löschen"), systemImage: "trash") }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { kern.archivLoeschen(e) } label: { Label(T("Löschen"), systemImage: "trash") }
            Button { kern.ausArchiv(e) } label: { Label(T("Wiederherstellen"), systemImage: "arrow.uturn.backward") }.tint(.accentColor)
        }
    }
}
