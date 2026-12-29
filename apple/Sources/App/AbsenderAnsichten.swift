import SwiftUI
import PaketKern

/// Kategorie und – solange der Absender nur vermutet ist – Vertrauen („Bank · 62 % sicher“)
struct KategorieZeile: View {
    let kern: Kern
    let brief: Brief
    let kategorie: BriefKategorie
    var body: some View {
        let e = kern.erkennungen[brief.id]
        HStack(spacing: 4) {
            Image(systemName: kategorie.symbol)
            Text(kategorie.name)
            if let e, brief.absender.isEmpty, !e.name.isEmpty {
                Text("· " + T("%1 % sicher", "\(e.prozent)")).foregroundStyle(Color.secondary)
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
        let gezeigt = brief.absender.isEmpty ? e?.name ?? "" : brief.absender
        if gezeigt.count >= 3, e?.quelle != "hand", e?.quelle != "regel" {
            Button { Task { await kern.regelSichern(.nieAbsender(gezeigt)) } } label: { Label(T("„%1“ nie als Absender", gezeigt), systemImage: "nosign") }
        }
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

/// Einstellungen → Erkennung verbessern: Absender mit Stichwörtern anlegen, ändern, löschen; Texte, die nie Absender sind
struct RegelnAnsicht: View {
    let kern: Kern
    @State private var nie = ""

    var body: some View {
        Form {
            Section {
                ForEach(kern.aktiveRegeln) { r in
                    NavigationLink { RegelAnsicht(kern: kern, regel: r) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(r.name, systemImage: (BriefKategorie(rawValue: r.kategorie) ?? .sonstiges).symbol).font(.body.weight(.medium))
                            Text((r.woerter + r.plz + r.postfach.map { T("Postfach %1", $0) }).joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .modifier(RegelLoeschen(kern: kern, regel: r))
                }
                NavigationLink { RegelAnsicht(kern: kern, regel: AbsenderRegel(name: "", kategorie: BriefKategorie.sonstiges.rawValue)) } label: {
                    Label(T("Absender hinzufügen"), systemImage: "plus")
                }
            } header: {
                Text(T("Gelernte Absender"))
            } footer: {
                Text(T("Stehen diese Merkmale auf dem Umschlag, erkennt die App den Absender. Beim Zuordnen eines Briefs lernt sie selbst dazu."))
            }

            Section {
                ForEach(kern.nieRegeln) { r in
                    Text(r.name).modifier(RegelLoeschen(kern: kern, regel: r))
                }
                HStack {
                    TextField(T("Text auf dem Umschlag"), text: $nie).autocorrectionDisabled().onSubmit(nieHinzufuegen)
                    Button(T("Hinzufügen"), action: nieHinzufuegen).disabled(!nieGueltig)
                }
            } header: {
                Text(T("Nie als Absender"))
            } footer: {
                Text(T("Für Codes, Werbesprüche und anderes, was fälschlich als Absender erscheint. Zeilen mit diesem Text zählen nicht mehr (mindestens 3 Zeichen)."))
            }
        }
        .formStyle(.grouped)
        .navigationTitle(T("Erkennung verbessern"))
    }

    private var nieGueltig: Bool { nie.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 }
    private func nieHinzufuegen() {
        guard nieGueltig else { return }
        let r = AbsenderRegel.nieAbsender(nie)
        nie = ""
        Task { await kern.regelSichern(r) }
    }
}

private struct RegelLoeschen: ViewModifier {
    let kern: Kern
    let regel: AbsenderRegel
    func body(content: Content) -> some View {
        content
            .contextMenu { knopf }
            .swipeActions { knopf }
    }
    private var knopf: some View {
        Button(role: .destructive) { kern.regelLoeschen(regel) } label: { Label(T("Löschen"), systemImage: "trash") }
    }
}

/// Einen Absender von Hand anlegen oder ändern
struct RegelAnsicht: View {
    let kern: Kern
    let regel: AbsenderRegel
    @State private var name: String
    @State private var kategorie: BriefKategorie
    @State private var woerter: String
    @State private var plz: String
    @State private var postfach: String
    @Environment(\.dismiss) private var schliessen

    init(kern: Kern, regel: AbsenderRegel) {
        self.kern = kern
        self.regel = regel
        _name = State(initialValue: regel.name)
        _kategorie = State(initialValue: BriefKategorie(rawValue: regel.kategorie) ?? .sonstiges)
        _woerter = State(initialValue: regel.woerter.joined(separator: ", "))
        _plz = State(initialValue: regel.plz.joined(separator: ", "))
        _postfach = State(initialValue: regel.postfach.joined(separator: ", "))
    }

    var body: some View {
        Form {
            Section {
                TextField(T("Absender, z. B. Hausverwaltung Nord"), text: $name)
                Picker(T("Kategorie"), selection: $kategorie) {
                    ForEach(BriefKategorie.allCases) { k in Label(k.name, systemImage: k.symbol).tag(k) }
                }
            }
            Section {
                TextField(T("Stichwörter, mit Komma getrennt"), text: $woerter).autocorrectionDisabled()
                TextField(T("Postleitzahl des Absenders"), text: $plz)
                TextField(T("Postfach-Nummer"), text: $postfach)
            } header: {
                Text(T("Merkmale auf dem Umschlag"))
            } footer: {
                Text(T("Am besten ein bis drei Wörter, die immer zusammen auf dem Umschlag stehen. Ohne Stichwörter nimmt die App die Wörter aus dem Namen."))
            }
        }
        .formStyle(.grouped)
        .navigationTitle(regel.name.isEmpty ? T("Absender hinzufügen") : regel.name)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(T("Sichern"), action: sichern).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func sichern() {
        var r = regel
        r.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        r.kategorie = kategorie.rawValue
        let w = AbsenderErkennung.woerter(woerter)
        r.woerter = Array((w.isEmpty ? AbsenderErkennung.woerter(r.name) : w).prefix(8))
        r.plz = Array(Self.nummern(plz).filter { $0.count == 5 }.prefix(4))
        r.postfach = Array(Self.nummern(postfach).prefix(4))
        Task { await kern.regelSichern(r) }
        schliessen()
    }

    /// „12 34 56, 7890“ → ["123456", "7890"]
    private static func nummern(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.filter(\.isNumber) }.filter { !$0.isEmpty }
    }
}
