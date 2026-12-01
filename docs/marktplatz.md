# Marktplatz: Themes und Plugins

*Optionen → Erweiterungen* zeigt die Themes und Plugins aus dem Katalog der App. Was installiert und
eingeschaltet ist, gilt nur an diesem Gerät (nicht abgeglichen, nicht in Supabase).

**Kein fremder Code:** Ein Eintrag ist nur eine JSON-Datei, die beschreibt, was er ist. Ein Theme bringt Farben
mit, ein Plugin schaltet eine Anbindung frei, die schon in der App steckt (heute: Flick). Flutter kann nichts
nachladen – neue Einträge kommen mit einem App-Update.

## Aufbau

```
assets/marketplace/
  index.json            Liste der Einträge (Pfade relativ zu diesem Ordner)
  themes/<id>.json
  plugins/<id>.json
```

`index.json`:

```json
{ "format": 1, "entries": ["themes/nordlicht.json", "plugins/flick.json"] }
```

Ein neuer Unterordner muss zusätzlich in `pubspec.yaml` unter `assets` stehen (Flutter nimmt Unterordner nicht
von selbst mit).

## Ein Eintrag

| Feld | Pflicht | Inhalt |
|---|---|---|
| `id` | ja | Kleinbuchstaben, Ziffern, `-`; 2–40 Zeichen; eindeutig |
| `kind` | ja | `theme` oder `plugin` |
| `name`, `description` | ja | `{"de": "…", "en": "…"}` – beide Sprachen; Spanisch, Französisch und Italienisch nehmen Englisch |
| `author` | ja | Name, z. B. `Max Mustermann` |
| `version` | ja | Version des Eintrags, z. B. `1.0.0` |
| `minApp` | ja | Mindestens nötige App-Version; ältere Apps bieten den Eintrag nicht an |
| `platforms` | nein | z. B. `["windows"]` (`windows`, `android`, `linux`); fehlt = überall |
| `rights` | nur Plugins | Was das Plugin darf (Liste unten); Themes haben keine Rechte |
| `links` | nein | `[{"label": {"de": "…", "en": "…"}, "url": "https://…"}]` – nur `https` |
| `colors` | nur Themes | siehe unten |

### Rechte (feste Liste)

| Schlüssel | So steht es beim Installieren |
|---|---|
| `tasks.read` | Aufgaben lesen |
| `tasks.write` | Datenbank verändern: Aufgaben anlegen und abhaken (wird mit den anderen Geräten abgeglichen) |
| `files.own` | Dateien in einem eigenen Ordner anlegen und löschen |

Ein neues Recht braucht eine Änderung an der App (`PluginRight` in `lib/services/marketplace.dart` und Texte in
allen ARB-Dateien) – ein unbekanntes Recht lässt den Eintrag durchfallen.

### Theme-Farben

```json
"colors": {
  "light": { "primary": "#138A8A", "bg": "#EEF6F6" },
  "dark":  { "primary": "#3CC8B4", "bg": "#0E1A1F", "card": "#162A31" }
}
```

`primary` ist je Variante Pflicht; daraus berechnet die App alle Farben wie bei den eingebauten Themes
(`AppTokens.build` in `lib/theme/tokens.dart`). Dazu kann man einzelne Farben überschreiben: `bg`, `surf`,
`surf2`, `card`, `line`, `lineSoft`, `text`, `sub`. Farben nur als `#RRGGBB`. Radien und Schriften sind (noch)
nicht einstellbar.

## Wann ein Eintrag nicht angeboten wird

Beim Lesen des Katalogs wird ein Eintrag still verworfen, wenn: die Datei fehlt oder kein gültiges JSON ist,
ein Pflichtfeld fehlt oder leer ist, die ID nicht passt oder doppelt ist, eine Farbe kein `#RRGGBB` ist oder einen
unbekannten Schlüssel hat, Text zu wenig Kontrast hat (Text mindestens 4,5 : 1, Nebentext 3 : 1 zu Hintergrund,
Fläche und Karte – hell und dunkel), ein Recht oder System unbekannt ist, ein Link kein `https` ist, die App zu alt
ist oder das System nicht passt. War ein solches Theme eingeschaltet, gilt wieder das gewählte Theme der App.

## Einen Eintrag beitragen (Pull Request)

1. Datei unter `assets/marketplace/themes/` bzw. `plugins/` anlegen und in `index.json` eintragen.
2. `flutter test test/marketplace_test.dart` – der Test „der mitgelieferte Katalog …“ liest die echten Dateien.
   Für ein neues Theme die Erwartung dort ergänzen.
3. Pull Request mit einem Bildschirmfoto der Vorschau (hell und dunkel, nur Beispieldaten).

**Prüfung vor dem Aufnehmen** (durch die Betreuer des Repos):

- Datei von Hand lesen: nur die Felder oben, Texte sachlich, keine Werbung, keine fremden Marken ohne Erlaubnis.
- Links: nur `https`, Ziel ansehen (Repo oder Projektseite des Autors).
- Plugins: Die Anbindung selbst ist Code in der App und geht durch den normalen Review. Die angegebenen Rechte
  müssen genau zu dem passen, was dieser Code tut – nicht mehr und nicht weniger.
- Themes: in der App hell und dunkel ansehen (Vorschau und ein paar Seiten), Lesbarkeit prüfen.
- `flutter analyze` und `flutter test` grün.
