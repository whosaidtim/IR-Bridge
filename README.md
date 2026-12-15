# IR Bridge

![IR Bridge – PC-Oberfläche](assets/preview.png)

**IR-Fernbedienungen lernen, ohne umständlich Tasten auf dem Flipper zu speichern.**
Du hältst den Flipper vor die Fernbedienung, drückst eine Taste – das Signal landet per USB direkt in der PC-App. Dort gibst du ihm einen Namen, baust daraus deine Fernbedienungen zusammen und kannst es jederzeit wieder senden oder als `.ir`-Datei exportieren. Ganz ohne SD-Karten-Zwischenspeicher für die Signale.

## Features

- **Direkt lernen per USB** – Signal wird in Echtzeit an den PC geschickt, keine Zwischenspeicherung auf dem Flipper nötig
- **Automatische Erkennung** – Protokoll, Adresse und Kommando werden erkannt (z. B. NEC, RCA, RC5 …); unbekannte Signale werden als Roh-Timings übernommen
- **Benennen & organisieren** – Signal benennen (z. B. „Power“, „Vol+“) und Fernbedienungen zusammenbauen („TV“, „Soundbar“ …)
- **Senden zum Testen** – Signal per Knopfdruck über den Flipper als Infrarot senden (genau einmal, kein Dauerfeuer)
- **Fernbedienungen verwalten** – umbenennen, duplizieren, löschen; Signale einzeln bearbeiten, umbenennen, senden oder löschen
- **Export als `.ir`** – Standard-Flipper-Dateien, die auf der SD-Karte im Infrared-Menü laufen
- **Automatische Verbindung** – PC-App findet den Flipper über USB, verbindet sich bei Neustarts selbstständig wieder neu
- **Doppel-Erkennung vermeiden** – mehrfaches Erkennen derselben Taste beim Halten wird herausgefiltert
- **Oberfläche** – Flutter-App für Linux und Windows im Material-You-Stil, Dark Mode, alles großzügig abgerundet

## So funktioniert's

1. Flipper per USB am PC anschließen und die App **IR Bridge** starten (`Apps → Infrared → IR Bridge`, Anzeige: „USB: PC-Link aktiv“)
2. PC-App starten – sie verbindet sich automatisch mit dem Flipper (Status „Verbunden“)
3. Fernbedienung vor den Flipper halten und eine Taste drücken – das Signal erscheint sofort in der Tabelle
4. Name eintragen, Fernbedienung wählen (oder neu eintippen), **„Signal übernehmen“**
5. Für weitere Tasten wiederholen – mit „Signal senden (Test)“ kannst du jede Taste gleich ausprobieren

## Projekt

- `flipper/` – Flipper-Zero-App (Firmware-Seite, IR-Empfang/-Senden, USB-Brücke)
- `flutter_app/` – PC-Oberfläche für Linux und Windows
- `pc_app/` – früher Python-Prototyp (nur Referenz)

## Dokumentation

Details zu Build, Installation, Protokoll und Hintergrund: [docs/](docs/)

- [Build & Installation](docs/BUILD.md)
- [Projekt & Technik](docs/PROJECT.md)
