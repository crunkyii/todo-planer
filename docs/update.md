# Installer und Auto-Update (Windows und Android)

## Windows-Installer

`todo-planer-<Version>-setup.exe` installiert die App nur für den angemeldeten Benutzer nach `%LOCALAPPDATA%\Programs\ToDo Planer` – ohne Admin-Rechte und ohne UAC-Abfrage (wer schon eine ältere Version installiert hat, behält deren Ordner). Er legt einen Eintrag im Startmenü an (auf Wunsch auch am Desktop) und lässt sich über „Apps“ in den Windows-Einstellungen wieder entfernen. Die Aufgaben liegen nicht im Programmordner; ein Update löscht sie nicht, eine Deinstallation nur, wenn du die Frage danach mit Ja beantwortest.

## So läuft ein Update ab

1. Beim Start (und beim Antippen von **Optionen → Updates**) lädt die App die Datei [`latest.json`](https://github.com/crunkyii/todo-planer/releases/latest/download/latest.json) vom neuesten Release.
2. Steht dort eine höhere Version, meldet die App das und zeigt den Knopf **Installieren**.
3. Nach dem Antippen lädt sie die Datei für das eigene Gerät und **prüft ihre Signatur**. Erst danach geht es weiter:
   - **Windows:** Der Installer startet. Es erscheint nur ein Fortschrittsfenster; danach startet die neue Version von selbst.
   - **Android:** Die App öffnet den Installer von Android. Dort einmal auf **Aktualisieren** tippen – ganz ohne Nachfrage lässt Android keine App eine andere installieren.

### Android: die Erlaubnis beim ersten Update

Android lässt eine App nur dann den Installer öffnen, wenn man ihr das erlaubt hat. Beim ersten Update öffnet die App deshalb einmal die Seite **Unbekannte Apps installieren** – dort den Schalter für *ToDo Planer* einschalten und zurückgehen, das Update läuft dann weiter. (Manche Android-Versionen starten die App beim Einschalten neu – dann in den Optionen noch einmal auf **Installieren** tippen.) Wer das nicht möchte, geht einfach zurück: Die App läuft normal weiter, das Update bleibt in den Optionen stehen. Dasselbe gilt, wenn man im Installer auf **Abbrechen** tippt. Nach dem Aktualisieren die App über **Öffnen** oder ihr Symbol wieder starten.

Die geladene APK liegt nur im eigenen Cache der App. Der Installer bekommt Lesezugriff auf genau diese eine Datei; alte Downloads räumt die App beim nächsten Start weg.

### Wer sich selbst aktualisiert

- **Windows:** nur die mit dem Installer installierte App.
- **Android:** nur die veröffentlichte App von der Release-Seite.

Die Test-Version (`….debug`) und selbst gebaute Apps bekommen keine Updates eingespielt: Sie sind mit einem anderen Schlüssel signiert, Android würde die APK des Releases dort ohnehin ablehnen.

## Warum das sicher ist

- Jede Update-Datei ist mit **Ed25519** unterschrieben. Der öffentliche Schlüssel steckt in der App ([`lib/services/update_manifest.dart`](../lib/services/update_manifest.dart)), der private liegt nur am Rechner, an dem Releases gebaut werden – nie im Repository.
- Unterschrieben wird die **Versionsnummer zusammen mit der Prüfsumme** (SHA-256) der Datei. Eine veränderte Datei fällt genauso durch wie eine alte, echte Datei, die als „neue Version“ ausgegeben wird. Die Signatur der APK trägt außerdem einen eigenen Vermerk – die des Windows-Installers gilt nie für Android und umgekehrt.
- Jeder Download beginnt bei der Release-Seite dieses Projekts (`https`); GitHub leitet von dort auf seinen Datei-Server weiter, die Echtheit der Datei sichert die Signatur. Die App nimmt keine niedrigere Version an und bricht bei zu großen Dateien oder zu langem Warten ab.
- Passt etwas nicht, wird **nichts gestartet** und kein Installer geöffnet; die geladene Datei wird gelöscht und die App läuft einfach weiter.
- Unter Android kommt die Prüfung des Systems dazu: Es installiert ein Update nur, wenn die APK mit demselben Schlüssel signiert ist wie die installierte App.
- Bewusst **ohne Windows-Codesignatur** (kein Zertifikat): Installer und `todo_planer.exe` sind nicht mit `signtool` signiert, Windows zeigt bei der ersten Installation von Hand eine SmartScreen-Warnung. Geschützt ist der Update-Weg über die Ed25519-Signatur oben. Für die erste Installation steht die SHA-256-Prüfsumme des Installers im Release-Text (`Get-FileHash <Datei>`), damit sich die Herkunft prüfen lässt.

Der Code dazu: [`lib/services/updater.dart`](../lib/services/updater.dart) (Prüfen, Laden, Signatur – für beide Systeme gleich), [`lib/services/update_platform.dart`](../lib/services/update_platform.dart) (der letzte Schritt je System) und [`AppUpdate.kt`](../android/app/src/main/kotlin/at/todoliste/todo_liste/update/AppUpdate.kt) (Erlaubnis und Installer unter Android). Tests in [`test/updater_test.dart`](../test/updater_test.dart).

## Aufbau von `latest.json`

```json
{
  "version": "1.3.0",
  "url": "https://github.com/crunkyii/todo-planer/releases/download/v1.3.0/todo-planer-1.3.0-setup.exe",
  "signature": "…",
  "android": {
    "url": "https://github.com/crunkyii/todo-planer/releases/download/v1.3.0/todo-planer-1.3.0.apk",
    "signature": "…"
  }
}
```

`version`, `url` und `signature` oben gehören zum Windows-Installer – so lesen es auch ältere Windows-Apps, die `android` noch nicht kennen und das Feld überspringen. Fehlt `android`, finden Android-Apps in diesem Release kein Update.

## Ein Release bauen

Einmalig das Schlüsselpaar anlegen. Der private Schlüssel landet in `~/.todo-planer/update-signing.key` (anderer Ort: Umgebungsvariable `TODO_PLANER_SIGNING_KEY` mit einem absoluten Pfad außerhalb des Repos – nie in den Projektordner, dort könnte er mit einem Commit ins Repository kommen), der öffentliche wird ausgegeben und gehört als `updatePublicKey` in `lib/services/update_manifest.dart`:

```bash
dart run tool/release/sign.dart keygen
```

Für die APK braucht es außerdem den eigenen Release-Schlüssel in `android/key.properties` ([bauen.md](bauen.md)). Der SHA-256-Fingerabdruck seines Zertifikats gehört als `releaseCertSha256` in `lib/services/update_manifest.dart` – daran erkennt die App, dass sie die veröffentlichte ist. Anzeigen lässt er sich mit `apksigner verify --print-certs <app.apk>`.

Für jede neue Version die Nummer in `pubspec.yaml` erhöhen (auch die Zahl hinter dem `+`, sonst nimmt Android das Update nicht an), dann:

```bash
pwsh tool/release/build-release.ps1
```

Zuerst prüft das Skript, dass der Arbeitsordner keine offenen Änderungen hat, ein schon gesetzter Tag `v<Version>` auf den aktuellen Commit zeigt, geänderte Startbildschirm-Widgets am Handy getestet sind und `flutter analyze`, Android-Lint sowie `flutter test` durchlaufen (`-SkipChecks` lässt das aus – nur zum Ausprobieren; dann warnt es am Ende, dass die Dateien nicht veröffentlicht werden dürfen). Danach baut es den Windows-Installer und die APK, prüft, dass die APK mit dem Release-Schlüssel signiert ist, signiert beide Dateien und schreibt `latest.json`. Am Ende prüft es die Signaturen mit demselben Code wie die App. Der Ordner, in dem gebaut wird, steht in den fertigen Dateien – deshalb aus einem neutralen Ordner bauen (z. B. `C:\src\todo-planer`), nicht aus dem eigenen Benutzerordner; das Skript bricht sonst ab.

Haben sich die Startbildschirm-Widgets seit dem vorigen Release-Tag geändert, bricht das Skript gleich am Anfang ab und nennt die Dateien. Nach dem [Test am Handy](tests.md#widgets-vor-einem-release-am-handy-prüfen) noch einmal starten:

```bash
pwsh tool/release/build-release.ps1 -WidgetGetestet
```

Es fragt nicht nach, weil es auch unbeaufsichtigt läuft. Fehlt ein früherer Tag, gelten alle Widget-Dateien als geändert – bei einem frischen Klon ohne Tags hilft `git fetch --tags`.

Die drei Dateien aus `build/dist/` – `todo-planer-<Version>-setup.exe`, `todo-planer-<Version>.apk` und `latest.json` – an das GitHub-Release mit dem Tag `v<Version>` hängen. In den Release-Text die SHA-256-Prüfsumme des Installers schreiben (`Get-FileHash build/dist/todo-planer-<Version>-setup.exe`). Ab dann finden installierte Apps die neue Version.

Geht der private Schlüssel verloren, können installierte Apps keine Updates mehr prüfen; dann braucht es einen neuen Schlüssel (`sign.dart keygen --neu`) und eine von Hand installierte Version. Auf einem neuen Build-Rechner deshalb die vorhandene Schlüsseldatei kopieren, nicht neu erzeugen – `keygen` verweigert das, solange `updatePublicKey` gesetzt ist.

---

[← Zurück zum README](../README.md)
