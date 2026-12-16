# IR Bridge

![Signale lernen](assets/screenshot-1-signale.png)

**IR-Fernbedienungen lernen, ohne umständlich Tasten auf dem Flipper zu speichern.**
Du hältst den Flipper vor die Fernbedienung, drückst eine Taste – das Signal landet per USB direkt in der PC-App. Dort gibst du ihm einen Namen, baust daraus deine Fernbedienungen zusammen und kannst es jederzeit wieder senden oder als `.ir`-Datei exportieren. Ganz ohne SD-Karten-Zwischenspeicher für die Signale.

## Features

- 📡 **Direkt lernen per USB** – Signal wird in Echtzeit an den PC geschickt, keine Ablage auf dem Flipper nötig
- 🔍 **Automatische Erkennung** – Protokoll, Adresse und Kommando werden erkannt (z. B. NEC, RCA, RC5 …); unbekannte Signale werden als Roh-Timings übernommen
- ✏️ **Benennen & organisieren** – Signal benennen (z. B. „Power“, „Vol+“), zu Fernbedienungen zusammenbauen und Signale hoch-/runterschieben
- 📤 **Testsignal senden** – Signal per Knopfdruck über den Flipper abspielen (genau einmal) – ein PING lässt den Flipper sogar vibrieren
- 🗂️ **Fernbedienungen verwalten** – Auswahl per Klick, umbenennen, duplizieren, exportieren, löschen (auch per Entf-Taste)
- 💾 **Import & Export** – bestehende `.ir`-Dateien im offiziellen Flipper-Format importieren, eigene Fernbedienungen als `.ir` exportieren
- 🔄 **Automatische Verbindung** – die PC-App findet den Flipper über USB und verbindet sich nach Neustarts selbstständig wieder
- 🌙 **Oberfläche** – Flutter-App für Linux und Windows im Material-You-Stil (Dark Mode), alles großzügig abgerundet

## Eindrücke

<div>
  <img src="assets/screenshot-2-fernbedienungen.png" alt="Fernbedienungen verwalten" width="100%">
  <img src="assets/screenshot-3-geraet.png" alt="Gerät und Verbindung" width="100%">
  <img src="assets/screenshot-4-hilfe.png" alt="Hilfe" width="100%">
</div>

## So funktioniert's

1. Flipper per USB am PC anschließen und die App **IR Bridge** starten (`Apps → Infrared → IR Bridge`)
2. PC-App starten – sie verbindet sich automatisch mit dem Flipper (Status „Verbunden“)
3. Fernbedienung vor den Flipper halten und eine Taste drücken – das Signal erscheint sofort in der Tabelle
4. Namen eintragen, Fernbedienung wählen (oder neu eintippen), **„Signal übernehmen“**
5. Für weitere Tasten wiederholen; mit **„Testsignal senden“** kannst du jede Taste gleich ausprobieren
6. Fertig? Exportiere die Fernbedienung als `.ir` oder behalte sie in der PC-App gespeichert

## Download (Release 1.0)

Im [Release v1.0.0](https://github.com/whosaidtim/IR-Bridge/releases/tag/v1.0.0):

- **Linux:** `ir-bridge_1.0.0_amd64.deb` – installieren mit `sudo apt install ./ir-bridge_1.0.0_amd64.deb` (Startmenü-Entry „IR Bridge“ inklusive Delfin-Symbol; ggf. vorher `sudo usermod -aG dialout $USER` für den USB-Zugriff)
- **Windows:** `IR-Bridge-Windows.zip` herunterladen, entpacken und `IR Bridge.exe` starten
- **Flipper:** `ir_learn_bridge.fap` auf die SD-Karte nach `/ext/apps/Infrared/` kopieren und am Gerät starten

## Projekt

- `flipper/` – Flipper-App (Firmware-Seite: IR-Empfang/-Senden, USB-Brücke)
- `flutter_app/` – PC-Oberfläche für Linux und Windows
- `pc_app/` – früher Python-Prototyp (nur Referenz)

Details zu Build und Technik: [docs/BUILD.md](docs/BUILD.md) · [docs/PROJECT.md](docs/PROJECT.md)
