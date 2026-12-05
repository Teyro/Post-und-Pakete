/*
 * Eine Sendung: Stand, Verlauf, Aktionen (beim Dienst verfolgen, angekommen, umbenennen, entfernen)
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
import QtQuick
import QtQml
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import "../gemeinsam"
import "../gemeinsam/logik.js" as Logik
import "../gemeinsam/sprache.js" as S

Kirigami.ScrollablePage {
    id: seite
    required property var ha
    property var sendung
    property double jetzt: Date.now()

    title: sendung ? Logik.titel(sendung) : ""
    onSendungChanged: if (sendung && (sendung.quelle === "direkt" || !sendung.ereignisse.length)) ha.einmalAbfragen(sendung)

    actions: [
        Kirigami.Action {
            text: S.t("Beim Dienst")
            icon.name: "internet-web-browser"
            visible: !!seite.sendung && Logik.verfolgenAdresse(seite.sendung) !== ""
            onTriggered: Qt.openUrlExternally(Logik.verfolgenAdresse(seite.sendung))
        },
        Kirigami.Action {
            text: seite.sendung && seite.sendung.erledigt ? S.t("Doch nicht angekommen") : S.t("Angekommen")
            icon.name: seite.sendung && seite.sendung.erledigt ? "edit-undo" : "dialog-ok-apply"
            visible: !!seite.sendung && (seite.sendung.erledigt || !Logik.fertig(seite.sendung))
            onTriggered: seite.ha.erledigt(seite.sendung.id, !seite.sendung.erledigt)
        },
        Kirigami.Action {
            text: S.t("Zustellung umleiten (Nachbar, Ablageort) …")
            icon.name: "go-jump"
            displayHint: Kirigami.DisplayHint.AlwaysHide
            visible: !!seite.sendung && !Logik.fertig(seite.sendung) && Logik.paketsteuerung(seite.sendung) !== ""
            onTriggered: Qt.openUrlExternally(Logik.paketsteuerung(seite.sendung))
        },
        Kirigami.Action {
            text: S.t("Umbenennen")
            icon.name: "edit-rename"
            displayHint: Kirigami.DisplayHint.AlwaysHide
            onTriggered: { neuerName.text = seite.sendung.name; umbenennen.open(); }
        },
        Kirigami.Action {
            text: S.t("Nummer kopieren")
            icon.name: "edit-copy"
            displayHint: Kirigami.DisplayHint.AlwaysHide
            visible: !!seite.sendung && !!seite.sendung.nummer
            onTriggered: { kopie.text = seite.sendung.nummer; kopie.selectAll(); kopie.copy(); applicationWindow().showPassiveNotification(S.t("Nummer kopiert")); }
        },
        Kirigami.Action {
            id: fuerWen
            text: S.t("Für wen?")
            icon.name: "user-identity"
            displayHint: Kirigami.DisplayHint.AlwaysHide
            visible: !!seite.sendung && Logik.paketTrackerNummer(seite.sendung.id) !== "" && seite.ha.personen.length > 0
        },
        Kirigami.Action {
            text: seite.sendung && seite.sendung.geschenk ? S.t("Kein Geschenk") : S.t("Als Geschenk markieren")
            icon.name: "package-x-generic"
            displayHint: Kirigami.DisplayHint.AlwaysHide
            visible: !!seite.sendung && Logik.paketTrackerNummer(seite.sendung.id) !== ""
            onTriggered: seite.ha.geschenkSetzen(seite.sendung.id, !seite.sendung.geschenk)
        },
        Kirigami.Action {
            text: S.t("Sendungsnummer eintragen …")
            icon.name: "document-edit"
            displayHint: Kirigami.DisplayHint.AlwaysHide
            visible: !!seite.sendung && Logik.paketTrackerNummer(seite.sendung.id) !== ""
            onTriggered: { neueNummer.text = ""; nummerDialog.open(); }
        },
        Kirigami.Action {
            text: S.t("Entfernen")
            icon.name: "edit-delete"
            displayHint: Kirigami.DisplayHint.AlwaysHide
            visible: !!seite.sendung && seite.sendung.manuell
            onTriggered: { seite.ha.entfernen(seite.sendung.id); applicationWindow().pageStack.pop(); }
        }
    ]

    QQC2.TextField { id: kopie; visible: false }

    DetailInhalt {
        visible: !!seite.sendung
        sendung: seite.sendung || { ereignisse: [], dienst: "dhl" }
        jetzt: seite.jetzt
        mitKonto: seite.ha.mehrereKonten
        anbieterFehler: seite.ha.anbieterFehler
    }

    // Personen als Unterpunkte von „Für wen?“
    Instantiator {
        model: [{ id: "all", name: S.t("Für alle") }].concat(seite.ha.personen)
        delegate: Kirigami.Action {
            text: modelData.name
            checkable: true
            checked: !!seite.sendung && seite.sendung.besitzer === modelData.id
            onTriggered: seite.ha.besitzerSetzen(seite.sendung.id, modelData.id)
        }
        onObjectAdded: (i, o) => fuerWen.children.push(o)
        onObjectRemoved: (i, o) => { var l = []; for (var k = 0; k < fuerWen.children.length; ++k) if (fuerWen.children[k] !== o) l.push(fuerWen.children[k]); fuerWen.children = l; }
    }

    Kirigami.PromptDialog {
        id: nummerDialog
        title: S.t("Sendungsnummer eintragen")
        subtitle: S.t("Für Bestellungen aus Mails ohne Nummer: die Nummer von DHL, DPD … – Paket Tracker fragt sie ab jetzt ab.")
        standardButtons: Kirigami.Dialog.Save | Kirigami.Dialog.Cancel
        QQC2.TextField { id: neueNummer; placeholderText: S.t("Sendungsnummer") }
        onAccepted: if (neueNummer.text.trim()) seite.ha.sendungsnummerSetzen(seite.sendung.id, neueNummer.text)
    }

    Kirigami.PromptDialog {
        id: umbenennen
        title: S.t("Umbenennen")
        subtitle: S.t("Leer lassen, um wieder den Absender zu zeigen.")
        standardButtons: Kirigami.Dialog.Save | Kirigami.Dialog.Cancel
        QQC2.TextField {
            id: neuerName
            placeholderText: S.t("Name")
            onAccepted: umbenennen.accept()
        }
        onAccepted: seite.ha.umbenennen(seite.sendung.id, neuerName.text.trim())
    }
}
