import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, FileSystemException, Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../util/dates.dart' as dates;
import '../util/task_logic.dart' show Section;
import 'field_merge.dart' show nextStamp;
import 'models.dart';
import 'sql/sql_config.dart';

/// Wo die Daten liegen: noch nicht gewählt, nur lokal, in der eigenen Supabase-DB oder in
/// einer eigenen SQL-Datenbank (PostgreSQL, MySQL/MariaDB, SQL Server).
enum SyncMode { none, local, cloud, sql }

/// Darstellung: hell, dunkel oder wie das System.
enum AppMode { light, dark, system }

/// Supabase-Zugang, der in der Einrichtung eingegeben wurde: Project URL und Publishable Key.
class CloudConfig {
  const CloudConfig(this.url, this.key);
  final String url;
  final String key;

  /// Leer, wenn [url] keine lesbare Adresse ist (z. B. beschädigte Einstellungen).
  String get host => Uri.tryParse(url)?.host ?? '';
}

/// Einstellungen am Gerät (shared_preferences). Die Benutzer-Einstellungen
/// (Theme, Darstellung, Sprache, Raster, Tag beginnt/endet, Erinnerungen) werden
/// zusätzlich über die Tabelle `settings` synchronisiert.
class SettingsStore extends ChangeNotifier {
  SettingsStore(this._prefs) {
    _load();
  }

  final SharedPreferences _prefs;

  /// Erlaubte Werte – dieselben Grenzen prüft die Datenbank (`supabase/schema.sql`, Tabelle `settings`).
  static const rasterChoices = [5, 15, 30];
  static const dayStartMin = 4, dayStartMax = 10;
  static const dayEndMin = 16, dayEndMax = 24;

  /// Zwischen „Tag beginnt“ und „Tag endet“ liegen mindestens so viele Stunden.
  static const minDayHours = 6;

  /// Sprachen der App – dieselben erlaubt die Datenbank (`supabase/schema.sql`, Tabelle `settings`).
  static const languages = ['de', 'en', 'es', 'fr', 'it'];

  /// Sprache des Geräts, wenn die App sie kann – sonst Englisch.
  /// [code] = Sprache des Geräts (Standard: wie das System meldet).
  static String deviceLang([String? code]) =>
      _supported(code ?? PlatformDispatcher.instance.locale.languageCode) ?? 'en';

  static String? _supported(String? code) => languages.contains(code) ? code : null;

  /// Windows: Der Installer legt die dort gewählte Sprache neben das Programm
  /// (`tool/release/installer.iss`). Sie gilt beim ersten Start, bis etwas gespeichert ist.
  static String? installerLang() {
    if (kIsWeb || !Platform.isWindows) return null;
    return langFromFile(
      File('${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}install-language.txt'),
    );
  }

  /// Sprache aus der Datei des Installers – `null`, wenn sie fehlt, unlesbar ist oder eine
  /// Sprache nennt, die die App nicht kann.
  @visibleForTesting
  static String? langFromFile(File f) {
    try {
      return f.existsSync() ? _supported(f.readAsStringSync().trim()) : null;
    } on FileSystemException {
      return null;
    }
  }

  static const _kSettings = 'settings.v1';
  static const _kSync = 'sync.v1';
  static const _kDevice = 'device.v1';

  String lang = 'de';
  String theme = 'himmel';

  /// Längste angenommene Theme-ID (die eigenen sind höchstens 8 Zeichen lang).
  static const themeIdMax = 40;

  AppMode mode = AppMode.light;
  int raster = 15;
  int dayStart = 6;
  int dayEnd = 22;
  bool remind = true;

  /// Zeitpunkt der letzten Änderung (für den Sync der Einstellungen).
  DateTime updatedAt = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  bool dirty = false;

  /// Die Einstellungen sind ohne Sprache hochgeladen (älteres `schema.sql` kannte sie nicht).
  /// Bleibt über einen Neustart: Der volle Stand braucht dann einen neuen Zeitstempel.
  bool langUnsent = false;

  SyncMode syncMode = SyncMode.none;
  CloudConfig? cloud;

  /// Eigene SQL-Datenbank samt Passwort – wie der Supabase-Key unverschlüsselt am Gerät.
  SqlConfig? sql;

  /// Wird gerade abgeglichen (Supabase oder eigene SQL-Datenbank)?
  bool get syncs => syncMode == SyncMode.cloud || syncMode == SyncMode.sql;

  /// Zu wem die lokalen Daten gehören („host|userId“). `null` = lokale Daten ohne Konto,
  /// [unknownOwner] = unbekannt (die gespeicherten Angaben waren unlesbar).
  String? owner;

  /// Besitzer der lokalen Daten, wenn `sync.v1` unlesbar war: Sie gelten dann wie die eines
  /// anderen Kontos – beim Anmelden wird nichts davon ungefragt in das Konto hochgeladen.
  static const unknownOwner = '?';

  /// Zeitstempel des letzten Downloads je Tabelle (Server-Zeit `synced_at`).
  Map<String, String> pullCursor = {};

  /// Spalten (`tabelle.spalte`), die dieser Server noch nicht kannte: Ihre Werte sind erst am Gerät.
  Set<String> unsent = {};

  // ---- Nur an diesem Gerät (nicht synchronisiert): [updateDevice] ----

  /// Mit welchem Wochentag die Woche beginnt (0 = Montag … 6 = Sonntag).
  int weekFirstDay = 0;

  /// Aufgaben am PC: wie viele Listen höchstens nebeneinander stehen.
  static const boardVisibleMin = 2, boardVisibleMax = 4;
  int boardVisible = 3;

  /// Aufgaben am PC: ausgeblendete Listen (`Section.name` bzw. `BoardColumn.listId`).
  Set<String> boardHidden = {};

  /// Aufgaben am PC: Kategorien (IDs), die zusätzlich eine eigene Liste bekommen.
  List<String> boardCats = [];

  /// Aufgaben am PC: Reihenfolge der Listen, wie man sie sich zurechtgezogen hat
  /// (`Section.name`, `k-<Kategorie-ID>` bzw. `c-<ID der eigenen Spalte>`). Leer = Zeiträume der
  /// Reihe nach, dann Kategorien, dann eigene Spalten.
  List<String> boardOrder = [];

  /// Welche eigenen Spalten es gibt (`BoardColumn.listId`) – sie liegen im Store.
  List<String> Function() customColumns = () => const [];

  /// Windows: die heutigen Aufgaben für den Launcher Flick bereitstellen (`lib/services/flick_export.dart`).
  bool flick = false;

  /// Installierte Erweiterungen aus dem Marktplatz (`lib/services/marketplace.dart`): ID → eingeschaltet.
  /// Bei Themes ist höchstens eines eingeschaltet – es ersetzt dann das gewählte Theme.
  Map<String, bool> extensions = {};

  /// `false` = Stand von vor dem Marktplatz (noch nie gespeichert): Dann wird einmal geprüft,
  /// ob Flick schon benutzt wurde (`AppServices`), damit das Plugin installiert bleibt.
  bool extensionsKnown = false;

  bool isInstalled(String id) => extensions.containsKey(id);
  bool isOn(String id) => extensions[id] == true;

  /// Android: Benachrichtigungen pünktlich auf die Minute, sofern das System es erlaubt (nur dieses Gerät).
  bool exactRemind = true;

  /// Der Hinweis „… Aufgaben ausgeblendet – einstellbar bei der Kategorie“ kam schon einmal.
  bool hiddenHintSeen = false;

  /// Aufgaben: zuletzt gewählte Sortierung (`SortMode.name`) – bleibt über einen Neustart.
  String taskSort = 'date';

  /// Aufgaben: Erledigte ausgeblendet – bleibt über einen Neustart.
  bool hideDone = false;

  /// Nur für diesen App-Start (nicht gespeichert): Beim ersten Mal bleibt der Hinweis stehen,
  /// bis man ihn schließt oder die App beendet – danach kommt er nicht wieder.
  bool hiddenHintNow = false;

  /// Merkt sich, dass der Hinweis jetzt zum ersten Mal dasteht.
  void markHiddenHintSeen() {
    if (hiddenHintSeen) return;
    hiddenHintNow = true;
    updateDevice((s) => s.hiddenHintSeen = true);
  }

  /// Schließt den Hinweis (er kam schon und kommt nicht wieder).
  void closeHiddenHint() {
    hiddenHintNow = false;
    if (hiddenHintSeen) {
      notifyListeners();
    } else {
      updateDevice((s) => s.hiddenHintSeen = true);
    }
  }

  /// Alle möglichen Listen in der eingestellten Reihenfolge; neue stehen hinten.
  List<String> boardColumnOrder() {
    final all = [for (final s in Section.values) s.name, for (final id in boardCats) 'k-$id', ...customColumns()];
    return [...boardOrder.where(all.contains), ...all.where((id) => !boardOrder.contains(id))];
  }

  /// Die eingeblendeten Kategorie-Listen auf die Kategorie umstellen, die [follow] für sie nennt
  /// (Nachfolgerin einer gelöschten oder zusammengeführten) – samt Platz in [boardOrder] und
  /// [boardHidden]. Steht die Nachfolgerin schon da, fällt die alte weg.
  void remapBoardCats(String Function(String id) follow) {
    final cats = [
      ...{for (final id in boardCats) follow(id)},
    ];
    if (listEquals(cats, boardCats)) return;
    String list(String id) => id.startsWith('k-') ? 'k-${follow(id.substring(2))}' : id;
    updateDevice(
      (s) => s
        ..boardCats = cats
        ..boardOrder = [
          ...{for (final id in boardOrder) list(id)},
        ]
        // Ausgeblendet bleibt nur, was es noch gibt – die Nachfolgerin erbt das nicht.
        ..boardHidden = {
          for (final id in boardHidden)
            if (list(id) == id) id,
        },
    );
  }

  /// Übernimmt die Reihenfolge der gerade sichtbaren Listen [visible]. Ausgeblendete behalten
  /// ihren Platz zwischen ihnen. Wurde genau eine Liste gezogen (der Normalfall), gilt dasselbe
  /// wie bei [moveBoardColumn] – die gezogene rückt vor oder hinter ihr neues Gegenüber, die
  /// ausgeblendeten dazwischen bleiben bei ihren Nachbarn. Sonst gehen leere Zeiträume, die
  /// morgen wieder zu sehen sind, je nach Bedienweg an andere Plätze.
  void reorderBoard(List<String> visible) {
    final order = boardColumnOrder();
    final before = order.where(visible.contains).toList();
    if (_singleMove(before, visible) case (final id, final target)?) {
      moveBoardColumn(id, target);
      return;
    }
    final slots = [
      for (var i = 0; i < order.length; i++)
        if (visible.contains(order[i])) i,
    ];
    final ids = visible.where(order.contains).toList();
    if (ids.length != slots.length) return;
    for (var k = 0; k < slots.length; k++) {
      order[slots[k]] = ids[k];
    }
    if (listEquals(order, boardColumnOrder())) return;
    updateDevice((s) => s.boardOrder = order);
  }

  /// Ist [after] dieselbe Liste wie [before], nur mit einem Eintrag an anderem Platz: dieser
  /// Eintrag und der, an dessen Platz er jetzt steht. Sonst `null`.
  static (String, String)? _singleMove(List<String> before, List<String> after) {
    if (before.length != after.length) return null;
    var i = 0, j = before.length - 1;
    while (i <= j && before[i] == after[i]) {
      i++;
    }
    while (j >= i && before[j] == after[j]) {
      j--;
    }
    if (i >= j) return null;
    // Nach vorn gezogen: after = before mit before[j] an Platz i.
    if (after[i] == before[j] && listEquals(after.sublist(i + 1, j + 1), before.sublist(i, j))) {
      return (before[j], before[i]);
    }
    // Nach hinten gezogen: after = before mit before[i] an Platz j.
    if (after[j] == before[i] && listEquals(after.sublist(i, j), before.sublist(i + 1, j + 1))) {
      return (before[i], before[j]);
    }
    return null;
  }

  /// Zieht die Liste [id] an den Platz von [target]; die dazwischen rücken auf.
  void moveBoardColumn(String id, String target) {
    final order = boardColumnOrder();
    final from = order.indexOf(id), to = order.indexOf(target);
    if (from < 0 || to < 0 || from == to) return;
    order
      ..removeAt(from)
      ..insert(to, id);
    updateDevice((s) => s.boardOrder = order);
  }

  void _load() {
    final s = _decode(_kSettings);
    lang = (s == null ? installerLang() : null) ?? deviceLang();
    if (s != null) _apply(s);
    final sync = _decode(_kSync);
    if (sync != null) {
      syncMode = SyncMode.values.asNameMap()[sync['mode']] ?? SyncMode.none;
      final url = _as<String>(sync['url']), key = _as<String>(sync['key']);
      // Unlesbare Adresse (beschädigt): wie nicht eingerichtet, statt später beim Anzeigen zu werfen.
      if (url != null && key != null && (Uri.tryParse(url)?.host.isNotEmpty ?? false)) cloud = CloudConfig(url, key);
      sql = SqlConfig.fromJson(sync['sql']);
      final o = sync['owner'];
      owner = o == null || o is String ? o as String? : unknownOwner;
      pullCursor = {
        for (final e in (_as<Map>(sync['cursor']) ?? const {}).entries)
          if (e.key is String && e.value is String) e.key as String: e.value as String,
      };
      unsent = {...?_as<List>(sync['unsent'])?.whereType<String>()};
    } else if (_prefs.containsKey(_kSync)) {
      owner = unknownOwner;
    }
    final d = _decode(_kDevice);
    if (d != null) {
      weekFirstDay = (_as<num>(d['week_first'])?.toInt() ?? 0).clamp(0, 6);
      boardVisible = (_as<num>(d['board_visible'])?.toInt() ?? 3).clamp(boardVisibleMin, boardVisibleMax);
      boardHidden = {...?_as<List>(d['board_hidden'])?.whereType<String>()};
      // Ohne Doppelte: eine Kategorie hat höchstens eine eigene Spalte.
      boardCats = [...{...?_as<List>(d['board_cats'])?.whereType<String>()}];
      boardOrder = [...{...?_as<List>(d['board_order'])?.whereType<String>()}];
      flick = d['flick'] == true;
      if (d['ext'] case final Map ext) {
        extensionsKnown = true;
        extensions = {
          for (final e in ext.entries)
            if (e.key is String && e.value is bool) e.key as String: e.value as bool,
        };
      }
      exactRemind = d['exactRemind'] != false;
      hiddenHintSeen = d['hidden_hint_seen'] == true;
      taskSort = _as<String>(d['task_sort']) ?? taskSort;
      hideDone = d['hide_done'] == true;
    }
    dates.weekFirstDay = weekFirstDay;
  }

  static T? _as<T>(Object? v) => v is T ? v : null;

  /// Der gespeicherte Wert als JSON-Objekt – `null`, wenn nichts oder etwas Unlesbares
  /// gespeichert ist (kein JSON, kein Objekt, falscher Typ). Ein beschädigter Wert darf den
  /// Start nicht verhindern: Es gelten dann die Standardwerte.
  Map<String, Object?>? _decode(String key) {
    try {
      final raw = _prefs.getString(key);
      if (raw == null) return null;
      final v = jsonDecode(raw);
      if (v is Map) return {for (final e in v.entries) '${e.key}': e.value};
    } on Object catch (e) {
      debugPrint('Einstellung $key unlesbar: ${e.runtimeType}');
    }
    return null;
  }

  void _apply(Map<String, Object?> s) {
    if (_supported(_as<String>(s['lang'])) case final v?) lang = v;
    // Unbekannte IDs bleiben (eine neuere App-Version kann mehr Themes kennen, [themeOf] fällt
    // zurück), aber nichts Leeres oder Überlanges, das bei jeder Änderung wieder hochginge.
    if (_as<String>(s['theme']) case final v? when v.isNotEmpty && v.length <= themeIdMax) theme = v;
    mode = AppMode.values.asNameMap()[s['mode']] ?? mode;
    raster = _clampRaster(_as<num>(s['raster'])?.toInt() ?? raster);
    dayStart = (_as<num>(s['day_start'])?.toInt() ?? dayStart).clamp(dayStartMin, dayStartMax);
    dayEnd = (_as<num>(s['day_end'])?.toInt() ?? dayEnd).clamp(dayEndMin, dayEndMax);
    remind = switch (s['remind']) {
      final bool b => b,
      1 => true,
      0 => false,
      _ => remind,
    };
    if (_time(s['updated_at']) case final u?) updatedAt = u;
    if (s['dirty'] is bool) dirty = s['dirty'] as bool;
    if (s['lang_unsent'] is bool) langUnsent = s['lang_unsent'] as bool;
  }

  static DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;

  static int _clampRaster(int r) => rasterChoices.contains(r) ? r : 15;

  /// Einstellungen als Zeile der Tabelle `settings`.
  Map<String, Object?> toRow() => {
    'lang': lang,
    'theme': theme,
    'mode': mode.name,
    'raster': raster,
    'day_start': dayStart,
    'day_end': dayEnd,
    'remind': remind,
    'updated_at': updatedAt.toIso8601String(),
  };

  /// Schreibt [value] unter [key]; wirft, wenn das Plugin das Speichern ablehnt (`false`).
  Future<void> _write(String key, String value) async {
    if (!await _prefs.setString(key, value)) throw StateError('Einstellung $key nicht gespeichert');
  }

  /// Speichern, ohne darauf zu warten: Ein Fehler landet im Log statt unbehandelt in der Zone.
  static void _saveLater(Future<void> save) =>
      unawaited(save.catchError((Object e) => debugPrint('Einstellungen nicht gespeichert: ${e.runtimeType}')));

  Future<void> _saveSettings() =>
      _write(_kSettings, jsonEncode({...toRow(), 'dirty': dirty, 'lang_unsent': langUnsent}));

  Future<void> _saveSync() => _write(
    _kSync,
    jsonEncode({
      'mode': syncMode.name,
      'url': cloud?.url,
      'key': cloud?.key,
      'sql': sql?.toJson(),
      'owner': owner,
      'cursor': pullCursor,
      'unsent': [...unsent],
    }),
  );

  /// Ändert Benutzer-Einstellungen und merkt sie für den Upload vor.
  /// Ohne echte Änderung (z. B. das schon gewählte Theme) bleibt alles, wie es ist.
  void update(void Function(SettingsStore s) change) {
    final before = toRow();
    final oldLang = lang;
    change(this);
    // Dieselben Grenzen wie beim Lesen ([_apply]) – ein ungültiger Wert lehnte sonst der CHECK am
    // Server bei jedem Abgleich ab.
    lang = _supported(lang) ?? oldLang;
    raster = _clampRaster(raster);
    dayStart = dayStart.clamp(dayStartMin, dayStartMax);
    dayEnd = dayEnd.clamp(dayEndMin, dayEndMax);
    if (dayEnd - dayStart < minDayHours) dayEnd = (dayStart + minDayHours).clamp(dayEndMin, dayEndMax);
    if (mapEquals(before, toRow())) return;
    updatedAt = nextStamp(nowUtc(), updatedAt);
    dirty = true;
    _saveLater(_saveSettings());
    notifyListeners();
  }

  /// Vor dem vollen Upload nach einem ohne Sprache ([langUnsent]): neuer Zeitstempel, sonst
  /// übernähmen andere Geräte den vollen Stand nicht (gleiches `updated_at`).
  void restampForResend() {
    updatedAt = nextStamp(nowUtc(), updatedAt);
    _saveLater(_saveSettings());
  }

  /// Die Einstellungen sind ohne Sprache oben (siehe [langUnsent]).
  void markLangUnsent() {
    if (langUnsent) return;
    langUnsent = true;
    _saveLater(_saveSettings());
  }

  /// Übernimmt Einstellungen von Supabase, wenn sie neuer sind.
  bool mergeRemote(Map<String, Object?> row) {
    final remoteAt = _time(row['updated_at']);
    if (remoteAt == null || !remoteAt.isAfter(updatedAt)) return false;
    // Ging die hier gewählte Sprache nicht mit (älteres schema.sql, [langUnsent]), bleibt sie
    // und weiter vorgemerkt – sonst setzte die Zeile eines anderen Geräts sie still zurück.
    final keepLang = dirty && langUnsent ? lang : null;
    _apply(row);
    if (keepLang != null) {
      lang = keepLang;
    } else {
      dirty = false;
    }
    _saveLater(_saveSettings());
    notifyListeners();
    return true;
  }

  void markSettingsClean(DateTime pushedAt) {
    if (updatedAt == pushedAt) {
      dirty = false;
      langUnsent = false;
      _saveLater(_saveSettings());
    }
  }

  Future<void> setLocalMode() async {
    syncMode = SyncMode.local;
    await _saveSync();
    notifyListeners();
  }

  /// Die Vermerke [unsent] gehören zum Server: Beim erneuten Verbinden mit demselben bleiben sie
  /// (sonst gingen die Werte nie hoch), bei einem anderen fallen sie weg.
  Future<void> setCloud(CloudConfig c) => _switchTarget(() {
    if (syncMode != SyncMode.cloud || cloud?.host != c.host) unsent = {};
    syncMode = SyncMode.cloud;
    cloud = c;
    pullCursor = {};
  });

  Future<void> setSql(SqlConfig c) => _switchTarget(() {
    if (syncMode != SyncMode.sql || sql?.owner != c.owner) unsent = {};
    syncMode = SyncMode.sql;
    sql = c;
    pullCursor = {};
  });

  /// Wechselt das Ziel des Abgleichs. Scheitert das Speichern, gilt wieder das alte Ziel –
  /// sonst wichen Speicher, Gerät und Oberfläche bis zum nächsten Start voneinander ab.
  Future<void> _switchTarget(void Function() change) async {
    final (mode0, cloud0, sql0, cursor0, unsent0) = (syncMode, cloud, sql, pullCursor, unsent);
    change();
    try {
      await _saveSync();
    } on Object {
      syncMode = mode0;
      cloud = cloud0;
      sql = sql0;
      pullCursor = cursor0;
      unsent = unsent0;
      rethrow;
    }
    notifyListeners();
  }

  /// Abmelden von der eigenen SQL-Datenbank: Das Passwort ist weg, der Rest bleibt für die
  /// nächste Anmeldung stehen.
  Future<void> forgetSqlPassword() async {
    sql = sql?.withoutPassword();
    await _saveSync();
    notifyListeners();
  }

  /// Die lokalen Daten gehören ab jetzt dem Konto [o] („host|userId“).
  ///
  /// Die Einstellungen gelten danach als älter als jede Zeile des Kontos: Was vor dem Anmelden
  /// (z. B. die Sprache auf dem Willkommen-Bildschirm) oder unter einem anderen Konto geändert
  /// wurde, darf die Einstellungen des Kontos nicht überschreiben. Hat das Konto noch keine,
  /// werden die lokalen hochgeladen – außer sie stammen von einem anderen Konto.
  Future<void> adoptOwner(String o) async {
    if (owner == o) return;
    if (owner != null) dirty = false;
    owner = o;
    pullCursor = {};
    updatedAt = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    await _saveSettings();
    await _saveSync();
  }

  Future<void> setCursor(String table, String value) async {
    // Der Abgleich lädt die letzte Zeile jedes Mal wieder (`gte`) – dann nichts neu schreiben.
    if (pullCursor[table] == value) return;
    pullCursor[table] = value;
    await _saveSync();
  }

  Future<void> addUnsent(String column) async {
    if (unsent.add(column)) await _saveSync();
  }

  Future<void> removeUnsent(String column) async {
    if (unsent.remove(column)) await _saveSync();
  }

  Future<void> resetCursors() async {
    pullCursor = {};
    await _saveSync();
  }

  /// Ändert Einstellungen, die nur an diesem Gerät gelten (kein Upload).
  void updateDevice(void Function(SettingsStore s) change) {
    change(this);
    weekFirstDay = weekFirstDay.clamp(0, 6);
    dates.weekFirstDay = weekFirstDay;
    boardVisible = boardVisible.clamp(boardVisibleMin, boardVisibleMax);
    boardCats = [...{...boardCats}];
    boardOrder = [...{...boardOrder}];
    _saveLater(_saveDevice());
    notifyListeners();
  }

  Future<void> _saveDevice() => _write(
    _kDevice,
    jsonEncode({
      'week_first': weekFirstDay,
      'board_visible': boardVisible,
      'board_hidden': boardHidden.toList(),
      'board_cats': boardCats,
      'board_order': boardOrder,
      'flick': flick,
      if (extensionsKnown) 'ext': extensions,
      'exactRemind': exactRemind,
      'hidden_hint_seen': hiddenHintSeen,
      'task_sort': taskSort,
      'hide_done': hideDone,
    }),
  );
}
