import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show AssetBundle;

import '../theme/color_math.dart';
import '../theme/tokens.dart';
import 'update_manifest.dart' show isNewer, parseVersion;

/// Marktplatz für Themes und Plugins (Optionen → Erweiterungen).
///
/// Der Katalog liegt **in der App** (`assets/marketplace/`) und ist rein deklarativ: Ein Eintrag
/// beschreibt nur, was er ist und darf – es wird nie fremder Code geladen. Neue Einträge kommen per
/// Pull Request in diesen Ordner (`docs/marktplatz.md`). Was installiert ist, gilt nur an diesem
/// Gerät (`SettingsStore.extensions`).

/// Art eines Eintrags.
enum ExtKind { theme, plugin }

/// Was ein Plugin darf – eine feste Liste, die beim Installieren in Klartext erscheint.
enum PluginRight {
  /// Aufgaben lesen.
  tasksRead('tasks.read'),

  /// Aufgaben anlegen und abhaken (wird mit den anderen Geräten abgeglichen).
  tasksWrite('tasks.write'),

  /// Dateien in einem eigenen Ordner anlegen und wieder löschen.
  filesOwn('files.own');

  const PluginRight(this.key);

  /// So steht das Recht in der JSON-Datei.
  final String key;

  static PluginRight? of(Object? key) => values.where((r) => r.key == key).firstOrNull;
}

/// Ein Link auf der Seite des Eintrags (nur `https`).
typedef ExtLink = ({Map<String, String> label, Uri url});

/// Ein geprüfter Eintrag des Katalogs.
@immutable
class MarketEntry {
  const MarketEntry({
    required this.id,
    required this.kind,
    required this.name,
    required this.description,
    required this.author,
    required this.version,
    required this.minApp,
    this.platforms = const [],
    this.rights = const [],
    this.links = const [],
    this.colors,
  });

  final String id;
  final ExtKind kind;

  /// Texte je Sprache (`de`, `en`); andere Sprachen nehmen Englisch.
  final Map<String, String> name, description;
  final String author, version;

  /// Mindestens nötige Version der App.
  final String minApp;

  /// Nur auf diesen Systemen (`windows`, `android`, `linux`); leer = überall.
  final List<String> platforms;

  /// Nur bei Plugins: was es darf.
  final List<PluginRight> rights;
  final List<ExtLink> links;

  /// Nur bei Themes: die Farben.
  final ThemeColors? colors;

  String nameIn(String lang) => textIn(name, lang);
  String descriptionIn(String lang) => textIn(description, lang);

  /// Liest einen Eintrag; `null`, wenn etwas fehlt oder nicht passt.
  static MarketEntry? tryParse(Object? json) {
    try {
      return _parse(json);
    } on FormatException catch (e) {
      debugPrint('Marktplatz: Eintrag abgelehnt (${e.message})');
      return null;
    }
  }

  static MarketEntry _parse(Object? json) {
    if (json is! Map) throw const FormatException('kein Objekt');
    final id = json['id'];
    if (id is! String || !_idPattern.hasMatch(id)) throw const FormatException('id');
    final kind = ExtKind.values.asNameMap()[json['kind']] ?? (throw const FormatException('kind'));
    final minApp = _text(json['minApp'], 'minApp');
    final version = _text(json['version'], 'version');
    if (parseVersion(minApp) == null || parseVersion(version) == null) throw const FormatException('Version');
    final rawRights = json['rights'] ?? const [];
    if (rawRights is! List) throw const FormatException('rights');
    final rights = [for (final r in rawRights) PluginRight.of(r) ?? (throw FormatException('Recht $r'))];
    if (kind == ExtKind.theme && rights.isNotEmpty) throw const FormatException('Theme mit Rechten');
    final platforms = json['platforms'] ?? const [];
    if (platforms is! List || platforms.any((p) => !_platforms.contains(p))) throw const FormatException('platforms');
    final links = json['links'] ?? const [];
    if (links is! List) throw const FormatException('links');
    return MarketEntry(
      id: id,
      kind: kind,
      name: _texts(json['name'], 'name'),
      description: _texts(json['description'], 'description'),
      author: _text(json['author'], 'author'),
      version: version,
      minApp: minApp,
      platforms: [...platforms.cast<String>()],
      rights: rights,
      links: [for (final l in links) _link(l)],
      colors: kind == ExtKind.theme ? _colors(json['colors']) : null,
    );
  }

  static final _idPattern = RegExp(r'^[a-z0-9][a-z0-9-]{1,39}$');
  static const _platforms = {'windows', 'android', 'linux'};

  /// Höchstlänge eines Textes (Name, Beschreibung, Autor).
  static const maxText = 300;

  static String _text(Object? v, String what) {
    if (v is! String || v.trim().isEmpty || v.length > maxText) throw FormatException(what);
    return v.trim();
  }

  /// `{"de": …, "en": …}` – beide Pflicht.
  static Map<String, String> _texts(Object? v, String what) {
    if (v is! Map) throw FormatException(what);
    final out = {for (final e in v.entries) '${e.key}': _text(e.value, what)};
    if (!out.containsKey('de') || !out.containsKey('en')) throw FormatException('$what: de und en');
    return out;
  }

  static ExtLink _link(Object? v) {
    if (v is! Map) throw const FormatException('link');
    final url = Uri.tryParse(_text(v['url'], 'url'));
    if (url == null || url.scheme != 'https' || url.host.isEmpty) throw const FormatException('url');
    return (label: _texts(v['label'], 'label'), url: url);
  }

  static ThemeColors _colors(Object? v) {
    if (v is! Map) throw const FormatException('colors');
    Map<String, Color> variant(Object? m) {
      if (m is! Map) throw const FormatException('colors: light/dark');
      final out = <String, Color>{};
      for (final e in m.entries) {
        if (!ThemeColors.keys.contains(e.key)) throw FormatException('Farbe ${e.key}');
        final hex = e.value;
        if (hex is! String || !_hexPattern.hasMatch(hex)) throw FormatException('Farbe ${e.key}: $hex');
        out[e.key as String] = parseHex(hex);
      }
      if (!out.containsKey('primary')) throw const FormatException('primary');
      return out;
    }

    final colors = ThemeColors(light: variant(v['light']), dark: variant(v['dark']));
    if (!colors.readable) throw const FormatException('zu wenig Kontrast');
    return colors;
  }

  static final _hexPattern = RegExp(r'^#[0-9A-Fa-f]{6}$');
}

/// Text in [lang], sonst Englisch, sonst Deutsch.
String textIn(Map<String, String> texts, String lang) => texts[lang] ?? texts['en'] ?? texts['de'] ?? '';

/// Die Einträge, die diese App anbietet.
@immutable
class Catalog {
  const Catalog(this.entries);

  static const empty = Catalog([]);

  /// Ordner im App-Paket; `index.json` zählt die Dateien der Einträge auf.
  static const dir = 'assets/marketplace';

  final List<MarketEntry> entries;

  MarketEntry? byId(String id) => entries.where((e) => e.id == id).firstOrNull;

  List<MarketEntry> of(ExtKind kind) => [
    for (final e in entries)
      if (e.kind == kind) e,
  ];

  /// Liest `index.json` ([index]) und die Einträge ([file] liefert den Inhalt einer Datei, `null` =
  /// fehlt). Abgelehnt werden kaputte oder unvollständige Einträge, doppelte IDs, Einträge für ein
  /// anderes System ([platform]) und solche, die eine neuere App als [appVersion] brauchen.
  static Catalog parse(
    String index,
    String? Function(String path) file, {
    required String appVersion,
    required String platform,
  }) {
    final List<Object?> paths;
    try {
      final j = jsonDecode(index);
      paths = (j is Map && j['entries'] is List) ? j['entries'] as List : const [];
    } on FormatException {
      return empty;
    }
    final out = <MarketEntry>[];
    for (final p in paths) {
      if (p is! String || !_pathPattern.hasMatch(p)) continue;
      final raw = file(p);
      if (raw == null) continue;
      Object? json;
      try {
        json = jsonDecode(raw);
      } on FormatException {
        continue;
      }
      final e = MarketEntry.tryParse(json);
      if (e == null || out.any((o) => o.id == e.id)) continue;
      if (isNewer(e.minApp, appVersion)) continue;
      if (e.platforms.isNotEmpty && !e.platforms.contains(platform)) continue;
      out.add(e);
    }
    return Catalog(List.unmodifiable(out));
  }

  /// Nur Dateien in Unterordnern von [dir], keine Pfade nach oben.
  static final _pathPattern = RegExp(r'^[a-z0-9_-]+/[a-z0-9_-]+\.json$');

  /// Lädt den Katalog aus dem App-Paket.
  static Future<Catalog> load(AssetBundle bundle, {required String appVersion, required String platform}) async {
    try {
      final index = await bundle.loadString('$dir/index.json');
      final paths = <String>[];
      final j = jsonDecode(index);
      if (j is Map && j['entries'] is List) paths.addAll((j['entries'] as List).whereType<String>());
      final files = <String, String>{};
      for (final p in paths.where(_pathPattern.hasMatch)) {
        try {
          files[p] = await bundle.loadString('$dir/$p');
        } on Object {
          // fehlt im Paket: wird unten abgelehnt
        }
      }
      return parse(index, (p) => files[p], appVersion: appVersion, platform: platform);
    } on Object catch (e) {
      debugPrint('Marktplatz nicht gelesen: ${e.runtimeType}');
      return empty;
    }
  }
}

/// Die ID des Flick-Plugins (`assets/marketplace/plugins/flick.json`).
const flickPluginId = 'flick';
