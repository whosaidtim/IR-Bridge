# IR Bridge

![Signale](assets/screenshot-1-signale.png)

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
- 🌙 **Oberfläche** – Flutter-App für Linux und Windows im Material-You-Stil (Dark Mode)

## Eindrücke

<div>
  <img src="assets/screenshot-2-fernbedienungen.png" alt="Fernbedienungen verwalten" width="100%">
  <img src="assets/screenshot-3-geraet.png" alt="Gerät und Verbindung" width="100%">
  <img src="assets/screenshot-4-hilfe.png" alt="Hilfe" width="100%">
</div>

## So geht's

1. Flipper per USB anschließen und die App **IR Bridge** starten (`Apps → Infrared → IR Bridge`)
2. PC-App starten – sie meldet sich mit „Verbunden“, sobald der Flipper gefunden ist
3. Taste auf der Fernbedienung drücken – sie taucht gleich in der Tabelle auf
4. Namen eintragen, Fernbedienung auswählen (oder einen neuen Namen eintippen), auf **„Signal übernehmen“** klicken
5. Mit **„Testsignal senden“** kannst du die Taste direkt ausprobieren
6. Wenn du fertig bist: Die Fernbedienung bleibt in der PC-App gespeichert oder du exportierst sie als `.ir`

## Projekt

- `flipper/` – Teil für den Flipper (IR empfangen und senden, USB-Verbindung zum PC)
- `flutter_app/` – PC-App für Linux und Windows
- `pc_app/` – ein älterer Python-Prototyp, liegt nur noch als Referenz im Repo

## Doku

- [Build und Installation](docs/BUILD.md)
- [Hintergrund und Technik](docs/PROJECT.md)
