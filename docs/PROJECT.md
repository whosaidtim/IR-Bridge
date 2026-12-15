# Projekt & Technik

## Idee

Bisher muss man jede Taste einer Fernbedienung einzeln im Flipper-Menü als eigene Fernbedienung speichern – mühsam und unübersichtlich. IR Bridge dreht das um: Der Flipper dient nur als IR-Sensor und -Sender, alles Weitere (Benennen, Gruppieren, Exportieren) passiert bequem am PC. Die Signale werden dabei **nicht** auf dem Flipper gespeichert, sondern sofort per USB an den PC geschickt.

## Architektur

```
IR-Fernbedienung ──Signal──► Flipper (IR-Empfänger)
                                  │  USB (CDC, Textzeilen)
                                  ▼
                         PC-App (Flutter, Linux/Windows)
                         benennen · gruppieren · senden · exportieren
```

- **Flipper-App** (C, ufbt): nutzt den InfraredWorker für Empfang und einmaliges Senden. Sie läuft auf CDC-Interface 1, damit die Firmware-CLI auf Interface 0 frei bleibt (Uploads/Logs sind so jederzeit möglich, während die App läuft).
- **PC-App** (Flutter/Dart): Material-3-Oberfläche, Auto-Erkennung und Wiederverbindung über alle USB-Ports, Projektdatei (`remotes.json`) für Fernbedienungen und Signale.
- **Protokoll** (eine Textzeile je Nachricht):
  - Flipper → PC: `HELLO IRLEARN1`, `PONG IRLEARN1`, `LEARNED proto=… addr=0x… cmd=0x… repeat=0`, `LEARNEDRAW freq=38000 duty=0.33 timings=…`
  - PC → Flipper: `PING`, `SEND <Protokoll> <AdresseHex> <KommandoHex>`, `SENDRAW <Timings>`

## Wichtige Details aus der Entwicklung

- **Kein USB-Moduswechsel pro Start:** Der Dual-Modus wird nur einmal aktiviert und bleibt danach bestehen (wiederholtes Umschalten führte zu Abstürzen).
- **Callbacks sauber abmelden:** Beim Beenden werden die CDC-Callbacks mit `NULL` abgemeldet und die Callback-Struktur liegt statisch (nicht auf dem Stack) – sonst zeigt die Firmware auf ungültigen Speicher und der Zweitstart stürzt ab (MemManage).
- **Genau ein Sendepuls:** Gesendet wird über den Worker-TX-Pfad und erst nach dem Sent-Callback gestoppt, damit eine Taste nicht mehrfach ausgeführt wird.
- **Doppelerkennung:** Gleiche Signale innerhalb einer Sekunde werden in Firmware und PC-App verworfen (gehaltene Tasten liefern sonst mehrere Zeilen).

## Bekannte Grenzen

- Unbekannte IR-Protokolle werden als Roh-Timings gespeichert und roh wieder gesendet (funktioniert, ist aber nicht editierbar wie dekodierte Signale).
- Die `.fap` selbst muss auf dem Flipper liegen (für externe Apps üblicherweise SD-Karte unter `/ext/apps/`); der Signalweg selbst nutzt keine SD-Ablage.
