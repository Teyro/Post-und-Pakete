import SwiftUI
import PaketKern

/// Kategorie und – bei erkannten Absendern – Vertrauen („Bank · 92 %“)
struct KategorieZeile: View {
    let kern: Kern
    let brief: Brief
    let kategorie: BriefKategorie
    var body: some View {
        let e = kern.erkennungen[brief.id]
        HStack(spacing: 4) {
            Image(systemName: kategorie.symbol)
            Text(kategorie.name)
            if let e, !e.name.isEmpty, e.quelle != "hand" {
                Text("· " + T("%1 % sicher", "\(e.prozent)")).foregroundStyle(e.sicher ? Color.secondary : Color.orange)
            }
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// Schnelles Zuordnen: Vorschlag bestätigen, andere Vorschläge, bekannte Absender, neuer Absender – daraus wird eine Regel
struct AbsenderZuordnenInhalt: View {
    let kern: Kern
    let brief: Brief
    var body: some View {
        let e = kern.erkennungen[brief.id]
        let kategorie = e?.kategorie ?? .sonstiges
        if let e, !e.name.isEmpty, e.quelle != "hand" {
            Button { zuordnen(e.name, kategorie) } label: { Label(T("Ja, %1", e.name), systemImage: "checkmark") }
        }
        let weitere = (e?.vorschlaege ?? []).filter { $0 != e?.name }
        if !weitere.isEmpty {
            Section(T("Vorschläge vom Umschlag")) {
                ForEach(weitere, id: \.self) { n in Button(n) { zuordnen(n, BriefKategorie.aus(n) ?? kategorie) } }
            }
        }
        let bekannt = kern.bekannteAbsender.filter { $0 != e?.name && !weitere.contains($0) }
        if !bekannt.isEmpty {
            Section(T("Bekannte Absender")) {
                ForEach(bekannt, id: \.self) { n in
                    Button(n) { zuordnen(n, kern.aktiveRegeln.first { $0.name == n }.flatMap { BriefKategorie(rawValue: $0.kategorie) } ?? BriefKategorie.aus(n) ?? .sonstiges) }
                }
            }
        }
        Button { kern.absenderNeu = brief } label: { Label(T("Neuer Absender …"), systemImage: "plus") }
    }

    private func zuordnen(_ name: String, _ k: BriefKategorie) {
        Task { await kern.absenderZuordnen(brief, name: name, kategorie: k) }
    }
}

struct AbsenderZuordnenMenue: View {
    let kern: Kern
    let brief: Brief
    var body: some View {
        Menu { AbsenderZuordnenInhalt(kern: kern, brief: brief) } label: {
            Label(brief.absender.isEmpty ? T("Absender zuordnen") : T("Absender ändern"), systemImage: "person.text.rectangle")
        }
    }
}

/// Neuer Absender: Name und Kategorie (vorbelegt mit dem Vorschlag der Erkennung)
struct AbsenderNeuAnsicht: View {
    let kern: Kern
    let brief: Brief
    @State private var name = ""
    @State private var kategorie = BriefKategorie.sonstiges
    @Environment(\.dismiss) private var schliessen

    var body: some View {
        Form {
            Section {
                TextField(T("Absender, z. B. Hausverwaltung Nord"), text: $name)
                Picker(T("Kategorie"), selection: $kategorie) {
                    ForEach(BriefKategorie.allCases) { k in Label(k.name, systemImage: k.symbol).tag(k) }
                }
            } footer: {
                Text(T("Die App merkt sich Stichwörter, Postleitzahl und Postfach dieses Briefs und erkennt künftige Briefe dieses Absenders selbst. Alles bleibt auf deinen Geräten bzw. in deinem Home Assistant."))
            }
        }
        .formStyle(.grouped)
        .navigationTitle(T("Absender zuordnen"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(T("Abbrechen")) { schliessen() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(T("Sichern")) {
                    let n = name, k = kategorie
                    Task { await kern.absenderZuordnen(brief, name: n, kategorie: k) }
                    schliessen()
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear {
            let e = kern.erkennungen[brief.id]
            name = brief.absender.isEmpty ? (e?.name ?? "") : brief.absender
            kategorie = e?.kategorie ?? BriefKategorie.aus(name) ?? .sonstiges
        }
        .onChange(of: name) { _, n in if let k = BriefKategorie.aus(n), kategorie == .sonstiges { kategorie = k } }
    }
}

/// Mehrere gewählt (Mac: ⌘/⇧-Klick): gemeinsam archivieren
struct MehrfachAnsicht: View {
    let kern: Kern
    var body: some View {
        ContentUnavailableView {
            Label(T("%1 ausgewählt", "\(kern.mehrfach.count)"), systemImage: "checklist")
        } description: {
            Text(T("Alle zusammen ins Archiv legen – auch mit ⌃⌘A."))
        } actions: {
            Button { kern.insArchiv(kern.mehrfach) } label: { Label(T("Ins Archiv"), systemImage: "archivebox") }
                .buttonStyle(.borderedProminent)
        }
    }
}

/// Einstellungen: gelernte Absender ansehen und löschen
struct RegelnAnsicht: View {
    let kern: Kern
    var body: some View {
        List {
            if kern.aktiveRegeln.isEmpty {
                ContentUnavailableView(T("Noch nichts gelernt"), systemImage: "brain",
                                       description: Text(T("Tippe bei einem Brief auf „Absender unbekannt“ und ordne ihn zu – daraus wird eine Regel.")))
            }
            ForEach(kern.aktiveRegeln) { r in
                VStack(alignment: .leading, spacing: 3) {
                    Label(r.name, systemImage: (BriefKategorie(rawValue: r.kategorie) ?? .sonstiges).symbol).font(.body.weight(.medium))
                    Text((r.woerter + r.plz + r.postfach.map { T("Postfach %1", $0) }).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .contextMenu { Button(role: .destructive) { kern.regelLoeschen(r) } label: { Label(T("Löschen"), systemImage: "trash") } }
                .swipeActions { Button(role: .destructive) { kern.regelLoeschen(r) } label: { Label(T("Löschen"), systemImage: "trash") } }
            }
        }
        .navigationTitle(T("Gelernte Absender"))
    }
}
