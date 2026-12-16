# IR Bridge

![Signale](assets/screenshot-1-signale.png)

Mit IR Bridge lernst du Fernbedienungen über den Flipper und verwaltest sie am PC.
Flipper vor die Fernbedienung halten, Taste drücken, Signal bekommt einen Namen und landet in der passenden Fernbedienung. Gespeichert wird nur am PC – auf dem Flipper landet nichts.

## Was die App kann

- Signale per USB direkt am PC entgegennehmen – ohne Umweg über den Flipper-Speicher
- Protokoll, Adresse und Kommando werden erkannt (NEC, RCA, RC5 usw.); Unbekanntes wird als Rohdaten-Timing gespeichert
- Signale benennen, in Fernbedienungen ablegen und dort hoch- oder runterschieben
- Testsignal an den Flipper schicken und ausprobieren; ein PING lässt ihn vibrieren
- Fernbedienungen anklicken und umbenennen, duplizieren, exportieren oder löschen (auch per Entf-Taste)
- `.ir`-Dateien im Flipper-Format importieren und exportieren
- Die PC-App findet den Flipper selbstständig und verbindet sich nach einem Neustart wieder
- Dark Mode, für Linux und Windows gebaut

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
