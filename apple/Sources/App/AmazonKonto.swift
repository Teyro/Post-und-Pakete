import SwiftUI
import WebKit
import PaketKern

/// Amazon-Bestellungen selbst holen: einmal in der App bei amazon.de anmelden (die Anmeldung bleibt im Web-Speicher der App,
/// nichts geht an Home Assistant oder Dritte), dann liest eine unsichtbare Web-Ansicht „Meine Bestellungen“ und für offene
/// Lieferungen die Sendungsverfolgung. Amazon hat keine Schnittstelle dafür und deutsche Sendungsnummern (DE…) lassen sich
/// nirgends öffentlich abfragen – darum dieser Weg.
/// shortcut: liest die Seiten von amazon.de (Klassen + sichtbarer Text) – baut Amazon sie um, bleibt es still beim letzten Stand.
@MainActor
final class AmazonKonto: NSObject, WKNavigationDelegate {
    static let bestellungen = URL(string: "https://www.amazon.de/gp/css/order-history")!
    /// Desktop-Seite: auf dem iPhone liefert Amazon sonst eine andere (mobile) Bestellübersicht
    static let desktop = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    enum Ergebnis { case ok([Amazon.Lieferung]), abgemeldet, fehler }

    private var ansicht: WKWebView?
    private var geladen: CheckedContinuation<Bool, Never>?

    func holen() async -> Ergebnis {
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 900), configuration: WKWebViewConfiguration())
        w.customUserAgent = Self.desktop
        w.navigationDelegate = self
        ansicht = w
        defer { ansicht = nil }
        guard await laden(w, Self.bestellungen) else { return .fehler }
        // Amazon leitet manchmal erst per Skript zur Anmeldung weiter – kurz warten, dann prüfen
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        if Self.istAnmeldung(w.url) { return .abgemeldet }
        let angemeldet = (try? await w.evaluateJavaScript(Self.angemeldetSkript)) as? Bool
        if angemeldet != true { return .abgemeldet }
        guard let text = try? await w.callAsyncJavaScript(Self.listeSkript, arguments: [:], contentWorld: .defaultClient) as? String,
              var liste = try? JSONDecoder().decode([Amazon.Lieferung].self, from: Data(text.utf8)) else { return .fehler }
        // „code“ bringt erst den Text der Lieferung mit – daraus den Zustellcode lesen
        for i in liste.indices { liste[i].code = Amazon.code(liste[i].code) }
        // Sendungsverfolgung nur für offene Lieferungen (höchstens 6 – jede Seite dauert ein paar Sekunden)
        var offen = 0
        for i in liste.indices where offen < 6 && !liste[i].verfolgen.isEmpty && (Amazon.stufe(liste[i].status)?.stufe ?? 4) < 4 {
            offen += 1
            guard let u = URL(string: liste[i].verfolgen), u.host?.hasSuffix("amazon.de") == true, await laden(w, u),
                  let t = try? await w.callAsyncJavaScript(Self.verfolgenSkript, arguments: [:], contentWorld: .defaultClient) as? String,
                  let j = try? JSONDecoder().decode([String: String].self, from: Data(t.utf8)) else { continue }
            liste[i].genauer = j["genauer"] ?? ""
            liste[i].nummer = j["nummer"] ?? ""
            liste[i].dienst = j["dienst"] ?? ""
            if liste[i].code.isEmpty { liste[i].code = Amazon.code(j["seite"] ?? "") }
        }
        return .ok(liste)
    }

    private func laden(_ w: WKWebView, _ u: URL) async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            geladen = c
            w.load(URLRequest(url: u, timeoutInterval: 25))
        }
    }

    /// Anmeldeseiten: alt /ap/signin, neu /ax/claim/…
    static func istAnmeldung(_ u: URL?) -> Bool { let p = u?.path ?? ""; return p.contains("/ap/") || p.contains("/ax/") }

    /// Steht die Seite wirklich als angemeldete Bestellübersicht da (Bestellungen oder „Abmelden“ und kein Anmeldefeld)?
    static let angemeldetSkript = """
    (() => {
      if (document.querySelector('input[type=password], #ap_email, input[name=email]')) return false;
      return !!document.querySelector('.order-card, .js-order-card, .a-box-group.order, #ordersContainer, .your-orders-content-container, #nav-item-signout, a[href*="signout"]');
    })()
    """

    /// Bestellkarten → [{bestellung, artikel, status, verfolgen}] (eine je Lieferung)
    static let listeSkript = """
    const muster = /Zugestellt|Geliefert|Ankunft|Versand|Versend|Unterwegs|Zustellung|Lieferung|Storniert|Erstattet|Abhol|Rücksendung/i;
    const karten = [...document.querySelectorAll('.order-card, .js-order-card, .a-box-group.order')];
    const aus = [];
    for (const k of karten) {
      const m = (k.innerText || '').match(/\\d{3}-\\d{7}-\\d{7}/);
      if (!m) continue;
      const boxen = [...k.querySelectorAll('.delivery-box, .shipment')];
      for (const b of (boxen.length ? boxen : [k])) {
        const kopf = b.querySelector('.delivery-box__primary-text, .yohtmlc-shipment-status-primaryText, .shipment-top-row .a-text-bold');
        let status = kopf ? kopf.innerText.trim() : '';
        if (!status) status = ((b.innerText || '').split('\\n').map(z => z.trim()).find(z => z.length < 80 && muster.test(z))) || '';
        const titel = [...b.querySelectorAll('.yohtmlc-product-title, a[href*="/dp/"], a[href*="/gp/product/"]')]
          .map(a => (a.innerText || '').trim()).filter(x => x.length > 3);
        const v = [...b.querySelectorAll('a')].find(a => /progress-tracker|ship-track/.test(a.href) || /Lieferung verfolgen|Sendung verfolgen/i.test(a.innerText));
        aus.push({ bestellung: m[0], artikel: (titel[0] || '').slice(0, 60), status: status.replace(/\\s+/g, ' '), verfolgen: v ? v.href : '', genauer: '', nummer: '', dienst: '', code: (b.innerText || '').slice(0, 3000) });
      }
    }
    return JSON.stringify(aus);
    """

    /// Sendungsverfolgung → {genauer, nummer, dienst}
    static let verfolgenSkript = """
    const t = document.body.innerText || '';
    const f = (s) => { const e = document.querySelector(s); return e ? e.innerText.trim().replace(/\\s+/g, ' ') : ''; };
    const nummer = (t.match(/(?:Trackingnummer|Sendungsnummer|Tracking-ID)[:\\s]+([A-Z0-9]{8,34})/i) || [])[1] || '';
    let dienst = ((t.match(/(?:Versendet mit|Versand durch|Zustellung durch|Lieferung durch)\\s+([^\\n]{2,30})/i) || [])[1] || '').trim();
    const genauer = f('#secondaryStatus') || f('.pt-status-secondary-status') || f('#primaryStatus');
    return JSON.stringify({ genauer: genauer.slice(0, 120), nummer, dienst, seite: t.slice(0, 20000) });
    """

    /// Amazon-Anmeldung vergessen (nur die Daten von amazon.*, DHL & Co. bleiben)
    static func abmelden() async {
        let s = WKWebsiteDataStore.default()
        let typen = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await s.dataRecords(ofTypes: typen)
        await s.removeData(ofTypes: typen, for: records.filter { $0.displayName.contains("amazon") })
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { geladen?.resume(returning: true); geladen = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { geladen?.resume(returning: false); geladen = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { geladen?.resume(returning: false); geladen = nil }
}

/// Sichtbare Anmeldung bei amazon.de (mit Zwei-Faktor, „Angemeldet bleiben“) – schließt sich, sobald die Bestellübersicht da ist
struct AmazonAnmeldung: View {
    var fertig: () -> Void
    @Environment(\.dismiss) private var schliessen

    var body: some View {
        // erst zurück, dann melden – nicht mitten im Rückruf der Web-Ansicht die Ansicht abbauen
        AmazonWeb(fertig: { DispatchQueue.main.async { schliessen(); fertig() } })
            .onAppear { Kern.shared.amazonAnmeldungOffen = true }
            .onDisappear { Kern.shared.amazonAnmeldungOffen = false }
            .navigationTitle(T("Bei Amazon anmelden"))
            // falls die Erkennung nicht anspringt: von Hand fertig melden (der nächste Abruf zeigt, ob es geklappt hat)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(T("Fertig")) { schliessen(); fertig() } } }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 600)
            #endif
    }
}

#if os(iOS)
private struct AmazonWeb: UIViewRepresentable {
    var fertig: () -> Void
    func makeCoordinator() -> Beobachter { Beobachter(fertig: fertig) }
    func makeUIView(context: Context) -> WKWebView { context.coordinator.ansicht() }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
#else
private struct AmazonWeb: NSViewRepresentable {
    var fertig: () -> Void
    func makeCoordinator() -> Beobachter { Beobachter(fertig: fertig) }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.ansicht() }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
#endif

@MainActor
private final class Beobachter: NSObject, WKNavigationDelegate {
    let fertig: () -> Void
    private var gemeldet = false
    init(fertig: @escaping () -> Void) { self.fertig = fertig }

    func ansicht() -> WKWebView {
        let w = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        // derselbe Browser wie beim Abfragen – sonst hält Amazon die Anmeldung für ein anderes Gerät
        w.customUserAgent = AmazonKonto.desktop
        w.navigationDelegate = self
        w.load(URLRequest(url: AmazonKonto.bestellungen))
        return w
    }

    // angemeldet = die Bestellübersicht ist da – nicht schon an der Adresse erkennen: Amazon zeigt sie kurz und leitet dann zur Anmeldung
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !gemeldet, let u = webView.url, !AmazonKonto.istAnmeldung(u) else { return }
        Task { @MainActor [weak self, weak webView] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, let webView, !self.gemeldet, webView.url == u, !webView.isLoading,
                  (try? await webView.evaluateJavaScript(AmazonKonto.angemeldetSkript)) as? Bool == true else { return }
            self.gemeldet = true
            self.fertig()
        }
    }
}
