# Build & Installation

## Voraussetzungen

- Flipper Zero mit USB-Verbindung zum PC
- Linux: Benutzer muss in der Gruppe `dialout` sein (`sudo usermod -aG dialout $USER`, dann neu anmelden – oder vorübergehend per `sg dialout` arbeiten)
- Windows: Standard-CDC-Treiber des Flippers genügen

## Flipper-App (.fap)

Die App wird gegen das passende Firmware-SDK gebaut (auf dem Referenzgerät: Momentum-SDK, API 87.1):

```bash
# SDK einmalig bereitstellen (Momentum)
ufbt update --index-url https://up.momentum-fw.dev/firmware/directory.json

# Bauen
cd flipper/infrared_bridge
UFBT_HOME=$HOME/.ufbt-momentum ufbt
# Ergebnis: dist/ir_learn_bridge.fap
```

Die `.fap` auf die SD-Karte nach `/ext/apps/Infrared/` kopieren (z. B. per qFlipper oder RPC-Upload, MD5 danach prüfen) und am Flipper über `Apps → Infrared → IR Bridge` starten. Der Upload per CLI (`storage write_chunk`) ist für Binärdateien ungeeignet, weil Steuerzeichen im Strom verändert werden – immer RPC verwenden.

## PC-App (Flutter, Linux & Windows)

```bash
cd flutter_app/ir_learn_bridge
flutter pub get
flutter build linux --release    # Linux
flutter build windows --release  # Windows (auf Windows bauen)
```

Serielle Kommunikation läuft über `flutter_libserialport` (FFI-Bindings, Linux + Windows). Die App sucht beim Start automatisch alle seriellen USB-Ports ab und erkennt den Flipper per `PING`-Probe an der laufenden Brücken-App.

## Linux-Desktop-Integration (Symbol im Startmenü)

```bash
bash tools/install-linux-integration.sh
```

Installiert Desktop-Entry und Delfin-Symbol (inkl. notwendiger `index.theme`) unter `~/.local/share/applications` bzw. `~/.local/share/icons/hicolor`. App-ID: `de.whosaidtim.irbridge`.
