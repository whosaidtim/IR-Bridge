# AGENTS.md — IR Bridge

Flipper Zero (Momentum-Firmware) ⇄ PC per USB: IR-Fernbedienungen lernen, ohne Signale auf dem Flipper zu speichern.

## Repo-Struktur

- `flipper/infrared_bridge/` — Flipper-EXTERNAL-App (.fap, ufbt, Momentum-SDK API 87.1)
  - `application.fam` (Display-Name „IR Bridge“, `fap_icon="icon.png"` 10×10 1-Bit)
  - `ir_learn_bridge.c` — IR RX/TX via InfraredWorker, USB-CDC **Interface 1** (CLI bleibt auf IF0 frei!)
  - **Wichtig:** CDC-Callbacks beim Beenden abmelden (sonst dangling callbacks → MemManage beim Zweitstart)
  - USB nur einmal auf `usb_cdc_dual` schalten (wenn nicht schon dual), beim Beenden **nicht** zurückschalten
  - TX: RX stoppen → `infrared_worker_set_*_signal` + Steady-Callback → auf Sent-Callback warten (genau 1 Frame) → TX stoppen → RX-Callback neu registrieren → RX starten
  - RX-Dedup in Firmware: gleiches dekodiertes Signal <1000 ms verwerfen
  - Bauen: `cd flipper/infrared_bridge && UFBT_HOME=$HOME/.ufbt-momentum ufbt` (Momentum-SDK: `ufbt update --index-url https://up.momentum-fw.dev/firmware/directory.json`)
- `flutter_app/ir_learn_bridge/` — PC-App (Flutter, Linux + Windows, Material 3 / Material You)
  - Serial: `flutter_libserialport` (FFI), Auto-Scan aller COM-/ACM-Ports, Probe per `PING` → erwartet `IRLEARN1`
  - Dark Mode fest (kein Toggle), alle Komponenten ≥9px gerundet, Mindestfenster = max(½ Monitor, 1150×700)
  - App-ID Linux: `de.whosaidtim.irbridge` (CMake `APPLICATION_ID` + Desktop-Entry in `~/.local/share/applications/` + Icon in `~/.local/share/icons/hicolor/*/apps/`)
  - Bauen: `flutter build linux --release` (Windows: `flutter build windows --release`)
- `pc_app/` — älterer Python-Prototyp (GTK/termios), nur noch Referenz/Headless-Tests, nicht weiterentwickeln

## Protokoll (Zeilen, CRLF)

- Flipper→PC: `HELLO IRLEARN1`, `PONG IRLEARN1`, `LEARNED proto=NEC addr=0x… cmd=0x… repeat=0`, `LEARNEDRAW freq=38000 duty=0.33 timings=…`
- PC→Flipper: `PING`, `SEND <proto> <addrHex> <cmdHex>`, `SENDRAW <timings>`

## Deployment Flipper (.fap)

Upload per RPC (FlipperZero-Protobuf-Bibliothek, `rpc_write`) auf die **CLI-Schnittstelle** (im Dual-Modus der erste ACM-Port) nach `/ext/apps/Infrared/ir_learn_bridge.fap`, MD5 verifizieren. CLI-Upload (`storage write_chunk`) korrumpiert Binärdaten — nicht verwenden.

## Hinweise

- Commit-Nachrichten: einfach und menschlich schreiben (Deutsch, gern mit Umlauten), keine aufgeblasenen KI-Formulierungen.

- Linux: Benutzer muss in Gruppe `dialout` sein (bzw. `sg dialout` ohne Re-Login).
- Momentum-API ist 87.1 — immer gegen das Momentum-SDK bauen, nicht gegen offizielles 88.x.
- Der Flipper zeigt beim Start „USB: PC-Link aktiv“; die App wird am Gerät über `Apps → Infrared → IR Bridge` gestartet und mit Back beendet.
