# Tests und Prüfung

```bash
flutter analyze
```

```bash
flutter test
```

`flutter test` braucht kein Gerät und keine Datenbank: Die lokale Datenbank läuft im Speicher, Supabase wird durch [`test/fake_supabase.dart`](../test/fake_supabase.dart) ersetzt.

| Datei | Was sie prüft |
|---|---|
| `test/logic_test.dart`, `test/yearly_holidays_test.dart` | Reine Logik: Datum, Sortierung, Abschnitte, Serien, Feiertage, jährliche Aufgaben |
| `test/recurrence_test.dart` | Wiederholungen: nächster Termin (Monatsende, Schaltjahr), Abhaken, Umstieg von Version 10, Auswahl und Stichwort-Vorschlag im Formular |
| `test/remind_test.dart` | Benachrichtigungen: Planung mit Vorlauf, Blöcke, Speichern, Umstieg von Version 7, Formulare |
| `test/store_test.dart`, `test/sync_test.dart` | Store, Warteschlange und Abgleich (gegen das Supabase-Double): feldweises Zusammenführen, ältere erledigte Aufgaben nur online |
| `test/sql_dialect_test.dart` | Eigene SQL-Datenbank: erzeugter SQL-Text und Platzhalter je Dialekt (PostgreSQL, MySQL/MariaDB, SQL Server), Datentypen, Tabellen-/Spaltennamen nur aus der festen Liste, `sql/*.sql` passt zum App-Text, Prüfung der Eingaben |
| `test/sql_sync_test.dart` | Abgleich mit der eigenen SQL-Datenbank gegen ein Double ohne Server (`test/fake_sql.dart`), je Dialekt: dieselben Fälle wie `sync_test.dart` (Konflikte, feldweises Zusammenführen, abgelehnte Zeile, viele Seiten, Einstellungen), `guardMerge` wie `sync_guard`, Nachsehen alle 30 s und Stopp beim Abmelden, Tabellen anlegen |
| `test/sql_setup_test.dart` | Einrichtung „Eigene Datenbank“: Felder und Standard-Ports, Prüfung, TLS-Warnung, Verbindung testen, Verbinden, Abmelden; verständliche Fehlermeldungen ohne Passwort |
| `test/cloud_test.dart` | Start von Supabase mit dem echten Paket: ein Link mit `access_token`, der die App öffnet, meldet nicht an |
| `test/behaviour_test.dart`, `test/widget_test.dart` | Die ganze App wird bedient: Formulare, Menüs, Tastatur, Schriftgrößen, Barrierefreiheit |
| `test/screens_test.dart` | Bildvergleich jedes Tabs (Goldens in `test/goldens/`) |
| `test/export_test.dart`, `test/home_widgets_test.dart`, `test/widget_config_test.dart` | Export, Daten für die Startbildschirm-Widgets und deren Einstellungen |
| `test/flick_test.dart` | Anbindung an Flick: `todoplaner://`-Links, Ordnerliste der heutigen Aufgaben, kopierte Shortcuts (passt zu `tool/flick/todo-planer.toml`), Tab-Wechsel und Formular in der App; Flick als Plugin (ohne Plugin unsichtbar und kein Export, Entfernen löscht die Dateien, Übernahme für Bestandsnutzer) |
| `test/marketplace_test.dart` | Marktplatz: mitgelieferter Katalog, abgelehnte Einträge (kaputt, unbekannte Farben/Rechte, zu wenig Kontrast, neuere App, anderes System), Theme auf die Tokens abgebildet und Rückfall aufs Standard-Theme, Installieren/Ein-Aus/Entfernen gespeichert, Seite mit Suche, Rechte-Dialog und Theme-Vorschau |
| `test/updater_test.dart` | Auto-Update für Windows und Android: Versionsvergleich, `latest.json` mit und ohne `android`, Signaturprüfung (veränderte Datei, fremder Schlüssel, alte Datei unter neuer Nummer); Android: fehlende Erlaubnis, Abbruch im Installer, offline, Test-Kopie ohne Updates. Android selbst wird dabei durch ein Double ersetzt – der echte Installer lässt sich nur am Handy ausprobieren. |

Hat sich das Aussehen absichtlich geändert, die Vergleichsbilder neu erzeugen:

```bash
flutter test --update-goldens --tags golden
```

Ein Durchlauf der echten App am PC (Fenster geht auf, die App wird durchgeklickt):

```bash
flutter test integration_test -d windows
```

Darin prüft `integration_test/launch_test.dart` die Links in der echten Windows-App: Die Test-App startet sich ein zweites Mal mit `todoplaner://…`, der zweite Start reicht den Link ans offene Fenster weiter und beendet sich. Den Weg über Windows (`start todoplaner://…`, so öffnet Flick Links) prüft er nur, wenn das Schema in der Registry auf das Test-Programm zeigt – zum Beispiel so (danach wieder löschen):

```powershell
$exe = (Resolve-Path build\windows\x64\runner\Debug).Path + "\todo_planer.exe"
reg add HKCU\Software\Classes\todoplaner /v "URL Protocol" /d "" /f
reg add HKCU\Software\Classes\todoplaner\shell\open\command /ve /d "`"$exe`" `"%1`"" /f
$env:TODO_IT_SCHEME = "1"; flutter test integration_test/launch_test.dart -d windows
reg delete HKCU\Software\Classes\todoplaner /f
```

Ist die echte App installiert, zeigt das Schema auf sie – der Eintrag oben überschreibt das, bis man die App neu installiert.

## Android-Lint

Prüft Manifest, Kotlin-Code und Ressourcen. Der erste Befehl legt an, was Gradle braucht (`gradlew`, `local.properties`); die Debug-Variante kommt ohne Release-Schlüssel aus:

```bash
flutter build apk --debug --config-only
```

```powershell
android\gradlew.bat -p android :app:lintDebug
```

Fehler brechen ab, Warnungen nicht; der Bericht liegt in `build/app/reports/`. Abgeschaltet ist nur `PropertyEscape`: Die Prüfung meldet die von Flutter erzeugte `android/local.properties`. `tool/release/build-release.ps1` führt Lint vor jedem Release aus.

## Widgets vor einem Release am Handy prüfen

Kein Test am PC zeigt, ob ColorOS ein schon platziertes Widget wirklich aktualisiert. Sind seit dem vorigen Release der Widget-Code (`…/widgets/`), Ressourcen namens `widget_*`, `MainActivity.kt`, `AndroidManifest.xml`, `home_widgets.dart`, `widget_config.dart` oder `widget_config_screen.dart` geändert, baut `build-release.ps1` deshalb nur mit `-WidgetGetestet`. Vorher am Oppo (ColorOS) mit der Test-Version (`….debug`) an einem **schon platzierten** Widget:

1. eine Einstellung des Widgets ändern, zum Startbildschirm gehen – die Änderung ist zu sehen;
2. eine Aufgabe anlegen, zum Startbildschirm gehen – die Aufgabe ist zu sehen.

Eine Neuinstallation zählt nicht: Sie baut das Widget frisch auf und verdeckt Fehler beim Aktualisieren.

## Android-Update am Handy ausprobieren

Den Installer von Android kann kein Test am PC ersetzen. Dafür gibt es eine Probe-App ([`tool/probe/`](../tool/probe/update_probe.dart)): Sie benutzt den echten Update-Code, aber statt GitHub antwortet der PC, und geprüft wird mit einem Wegwerf-Schlüssel. Sie wird als Debug-Version gebaut – also mit der App-ID der Test-Version, nie über die echte App. Ist die Test-Version schon am Handy, sie vorher deinstallieren (ihre Testdaten gehen dabei verloren).

```bash
dart run tool/probe/serve.dart keygen
```

Den ausgegebenen Schlüssel bei beiden Builds einsetzen – einmal als „alte“ und einmal als „neue“ Version (die APK nach jedem Build wegkopieren). Ein vorhandener Wegwerf-Schlüssel bleibt erhalten (`keygen --neu` ersetzt ihn); `serve` zeigt beim Start, mit welchem Schlüssel es signiert, die Probe-App seinen Anfang:

```bash
flutter build apk --debug -t tool/probe/update_probe.dart --build-name 1.0.0 --build-number 1 --dart-define=PROBE_KEY=<Schlüssel>
```

```bash
flutter build apk --debug -t tool/probe/update_probe.dart --build-name 9.9.9 --build-number 999 --dart-define=PROBE_KEY=<Schlüssel>
```

Die alte Version aufs Handy, den PC als `127.0.0.1` am Handy erreichbar machen und die neue Version anbieten:

```bash
adb install probe-1.0.0.apk
```

```bash
adb reverse tcp:8765 tcp:8765
```

```bash
dart run tool/probe/serve.dart serve probe-9.9.9.apk 9.9.9
```

In der Probe-App **Prüfen** und **Installieren** antippen: Beim ersten Mal öffnet sich „Unbekannte Apps installieren“, danach der Installer; nach **Aktualisieren** und **Öffnen** zeigt die App Version 9.9.9. Mit `kaputt` am Ende des letzten Befehls kommt eine veränderte APK – dann darf sich der Installer nicht öffnen. Zum Schluss aufräumen:

```bash
adb uninstall at.todoliste.todo_liste.debug
```

## App-Symbol

Das App-Symbol in allen Größen wird aus `tool/icon/source.webp` erzeugt:

```bash
flutter test tool/icon/make_icons_test.dart
```

---

[← Zurück zum README](../README.md)
