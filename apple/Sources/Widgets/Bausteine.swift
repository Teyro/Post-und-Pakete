import SwiftUI
import PaketKern
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// Bausteine, die App und Widgets gemeinsam nutzen: Logo des Dienstes, Fortschritt, Farben.

extension Color {
    init(_ rgb: (Double, Double, Double)) { self.init(red: rgb.0, green: rgb.1, blue: rgb.2) }
}

/// Logo des Paketdienstes: Name auf seiner Farbe, als abgerundetes Quadrat
struct DienstLogo: View {
    let dienst: String
    var groesse: CGFloat = 40

    var body: some View {
        let f = Dienst.farben(dienst)
        RoundedRectangle(cornerRadius: groesse * 0.26, style: .continuous)
            .fill(Color(f.hintergrund).gradient)
            .frame(width: groesse, height: groesse)
            .overlay {
                VStack(spacing: groesse * 0.02) {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: groesse * 0.34, weight: .semibold))
                    Text(Dienst.name(dienst))
                        .font(.system(size: groesse * (Dienst.name(dienst).count > 4 ? 0.2 : 0.24), weight: .heavy))
                        .italic(dienst == "dhl")
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                .foregroundStyle(Color(f.schrift))
                .padding(groesse * 0.06)
            }
            .accessibilityLabel(Dienst.name(dienst))
    }
}

/// Fortschritt in vier Schritten: angekündigt · unterwegs · in Zustellung · zugestellt
struct Fortschritt: View {
    let sendung: Sendung
    var hoehe: CGFloat = 5

    var body: some View {
        let farbe: Color = sendung.problem ? .orange : sendung.stufe == 4 ? .green : Dienst.farbe(sendung.dienst)
        HStack(spacing: 3) {
            ForEach(1...4, id: \.self) { i in
                Capsule()
                    .fill(i <= sendung.stufe ? AnyShapeStyle(farbe) : AnyShapeStyle(Color.primary.opacity(0.15)))
                    .frame(height: hoehe)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Texte.stand(sendung))
    }
}

/// Kleines farbiges Etikett, z. B. „Heute“
struct Etikett: View {
    let text: String
    var farbe: Color = .accentColor
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(farbe)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(farbe.opacity(0.16), in: Capsule())
            .fixedSize()
    }
}

/// Farbe der Standzeile: heute blau, abholbereit orange, Problem rot
func standFarbe(_ s: Sendung) -> Color {
    if s.problem { return .red }
    if s.stand == "abholbereit" { return .orange }
    if s.kommtHeute() { return .accentColor }
    return .secondary
}

// MARK: Liquid Glass und Etappen je Dienst (2.7)

extension Dienst {
    /// Farbe des Dienstes für Balken, Tönung und Etiketten: die passende iOS-Systemfarbe (passt sich hell/dunkel an
    /// wie in den Apple-Apps); das Logo selbst bleibt in der Hausfarbe
    static func farbe(_ d: String) -> Color {
        switch d {
        case "dhl": .yellow
        case "hermes", "hes": .cyan
        case "dpd": .red
        case "gls": .indigo
        case "ups": .brown
        case "amazon": .orange
        default: .accentColor
        }
    }
}

extension View {
    /// Karte in Liquid Glass (iOS/macOS 26), leicht in der Farbe des Dienstes getönt; ältere Systeme: Material
    @ViewBuilder func glasKarte(_ tint: Color? = nil, radius: CGFloat = 20) -> some View {
        if #available(iOS 26, macOS 26, watchOS 26, *) {
            self.glassEffect(.regular.tint((tint ?? .clear).opacity(0.18)), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).fill((tint ?? .clear).opacity(0.08)).allowsHitTesting(false))
        }
    }
}

/// Kompakt für die Liste: Balken in der Farbe des Dienstes, darunter die Etappe in seinen Worten („Im Paketzentrum · 2/4“)
struct EtappenLeiste: View {
    let sendung: Sendung
    var body: some View {
        let f = sendung.problem ? Color.orange : sendung.stufe == 4 ? Color.green : Dienst.farbe(sendung.dienst)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                ForEach(1...4, id: \.self) { i in
                    Capsule().fill(i <= sendung.stufe ? AnyShapeStyle(f.gradient) : AnyShapeStyle(Color.primary.opacity(0.12))).frame(height: 4)
                }
            }
            Text(Etappen.kurz(sendung)).font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement()
        .accessibilityLabel(Etappen.aktuell(sendung))
    }
}

/// Im Detail: die vier Etappen des Dienstes untereinander – erledigt mit Haken, die aktuelle hervorgehoben (mit letzter Meldung)
struct EtappenAnsicht: View {
    let sendung: Sendung
    var body: some View {
        let namen = Etappen.namen(sendung.dienst, abholen: sendung.stand == "abholbereit")
        let f = sendung.stufe == 4 ? Color.green : Dienst.farbe(sendung.dienst)
        let stockt = Hinweise.stocktSeit(sendung)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(namen.enumerated()), id: \.offset) { i, name in
                let stufe = i + 1, erledigt = stufe < sendung.stufe, jetzt = stufe == sendung.stufe
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 0) {
                        ZStack {
                            Circle().fill(erledigt || jetzt ? AnyShapeStyle(f.gradient) : AnyShapeStyle(Color.primary.opacity(0.12))).frame(width: 18, height: 18)
                            if erledigt { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white) }
                            else if jetzt { Circle().fill(.white).frame(width: 6, height: 6) }
                        }
                        if stufe < 4 {
                            Rectangle().fill(erledigt ? AnyShapeStyle(f) : AnyShapeStyle(Color.primary.opacity(0.12))).frame(width: 2).frame(minHeight: 14)
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(jetzt ? .subheadline.weight(.semibold) : .subheadline).foregroundStyle(jetzt || erledigt ? .primary : .secondary)
                        if jetzt, let m = Etappen.letzteMeldung(sendung) {
                            Text(m).font(.caption).foregroundStyle(stockt != nil ? .red : .secondary)
                        }
                        if jetzt, stockt != nil {
                            Text(T("Der Dienst meldet gerade nichts Neues – das ist oft normal (Wochenende, Umschlag). Nach ein paar Tagen hilft eine Nachforschung."))
                                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.bottom, stufe < 4 ? 8 : 0)
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Sendungsnummer zum Antippen (kopiert), gruppiert wie beim Dienst
struct NummerChip: View {
    let sendung: Sendung
    var kopiert: () -> Void = {}
    var body: some View {
        Button {
            #if os(iOS)
            UIPasteboard.general.string = sendung.nummer
            #elseif os(macOS)
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(sendung.nummer, forType: .string)
            #endif
            kopiert()
        } label: {
            HStack(spacing: 6) {
                Text(Etappen.nummer(sendung.dienst, sendung.nummer)).font(.system(.footnote, design: .monospaced).weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: "doc.on.doc").font(.caption2)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .glasKarte(Dienst.farbe(sendung.dienst), radius: 12)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(T("Sendungsnummer %1 kopieren", sendung.nummer))
    }
}
