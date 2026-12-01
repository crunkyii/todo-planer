import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'cloud.dart';
import 'field_merge.dart';
import 'local_db.dart';
import 'models.dart';
import 'settings_store.dart';
import 'sql/sql_backend.dart';
import 'store.dart';
import 'sync_backend.dart';

/// Meldungen für die kurzen Toasts beim Offline-/Online-Wechsel.
sealed class SyncEvent {
  const SyncEvent();
}

class WentOffline extends SyncEvent {
  const WentOffline();
}

class BackOnline extends SyncEvent {
  const BackOnline(this.pending);
  final int pending;
}

class AllSynced extends SyncEvent {
  const AllSynced();
}

/// Der Server kennt eine Spalte nicht, die die App schickt: `supabase/schema.sql` ist älter als
/// die App und muss in Supabase noch einmal ausgeführt werden.
class SchemaOutdated extends SyncEvent {
  const SchemaOutdated();
}

/// Offline-First-Sync: Änderungen liegen zuerst lokal (Warteschlange = Zeilen mit `dirty = 1`)
/// und werden hochgeladen, sobald das Gerät online und angemeldet ist.
/// Danach werden neue Zeilen vom Server geholt (alles mit `synced_at` nach dem letzten Abruf).
class SyncService extends ChangeNotifier {
  SyncService({
    required this.store,
    required this.settings,
    required this.cloud,
    this.connectivity,
    SqlBackend? sql,
    this.requestTimeout = const Duration(seconds: 30),
  }) : _supabase = SupabaseBackend(cloud),
       sql = sql ?? SqlBackend(config: () => settings.sql, requestTimeout: requestTimeout);

  /// So lange darf eine Anfrage an den Server dauern – danach gilt der Abgleich als
  /// gescheitert und wird später wiederholt, statt bis zum Neustart stillzustehen.
  final Duration requestTimeout;

  final Store store;
  final SettingsStore settings;
  final Cloud cloud;
  final Connectivity? connectivity;
  final SupabaseBackend _supabase;

  /// Die eigene SQL-Datenbank (Modus [SyncMode.sql]).
  final SqlBackend sql;

  /// Wohin gerade abgeglichen wird – `null` = nirgendwohin (nur auf diesem Gerät).
  SyncBackend? get backend => switch (settings.syncMode) {
    SyncMode.cloud => _supabase,
    SyncMode.sql => sql,
    SyncMode.none || SyncMode.local => null,
  };

  // Ein Hinweis, den niemand hören konnte (noch keine Oberfläche), kommt beim ersten Zuhörer an.
  late final _events = StreamController<SyncEvent>.broadcast(onListen: _deliverSchemaHint);
  Stream<SyncEvent> get events => _events.stream;

  /// Hat das Gerät gerade Netz? (Ob der Server erreichbar ist, zeigt erst der Abgleich.)
  bool online = true;

  /// Läuft gerade ein Abgleich?
  bool syncing = false;

  /// Zwischen [attach] und [detach] (App-Bildschirm mit Konto): Nur dann werden Toasts gezeigt,
  /// beim Zurückkommen ins Netz abgeglichen und Änderungen am Server abonniert.
  bool active = false;

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _debounce;
  bool _again = false;

  /// Nach „Wieder online“ angekündigt: Die Meldung „Alles synchronisiert“ steht aus, bis ein
  /// Lauf ohne Fehler durch ist – auch wenn das ein Folge-Lauf oder eine Wiederholung ist.
  bool _announce = false;

  /// Nach [dispose]: kein neuer Lauf, keine Meldung mehr.
  bool _disposed = false;

  static const _overlap = Duration(seconds: 5);

  /// So viele Zeilen gehen in einem Paket hoch …
  static const _pushChunk = 200;

  /// … und so viele kommen je Seite herunter. Muss größer als [_pushChunk] sein: Ein Paket
  /// bekommt am Server einen gemeinsamen `synced_at`, und der Abruf blättert nach `synced_at`.
  static const _pullPage = 500;

  /// Nur abgleichen, wenn die lokalen Daten dem angemeldeten Konto bzw. der eingerichteten
  /// Datenbank gehören – sonst landeten Zeilen eines Kontos im anderen (z. B. während des
  /// Kontowechsels, bevor die alten Daten verworfen sind).
  bool get _canSync => (backend?.ready ?? false) && settings.owner != null && settings.owner == backendOwner;

  /// Wem die Daten am Ziel gehören, in der Form von [SettingsStore.owner].
  String? get backendOwner => switch (settings.syncMode) {
    SyncMode.cloud => cloud.user == null ? null : '${settings.cloud?.host}|${cloud.user!.id}',
    SyncMode.sql => settings.sql?.owner,
    SyncMode.none || SyncMode.local => null,
  };

  /// Wie lange [start] auf die erste Auskunft über das Netz wartet. Sie läuft vor dem ersten
  /// Bild – antwortet die Plattform nicht, gilt (wie bei einem Fehler) „online“.
  static const connectivityTimeout = Duration(seconds: 2);

  Future<void> start() async {
    final c = connectivity ?? Connectivity();
    try {
      online = _isOnline(await c.checkConnectivity().timeout(connectivityTimeout));
    } on Object catch (e) {
      debugPrint('Netzstatus unbekannt: ${e.runtimeType}');
      online = true; // im Zweifel online
    }
    _connSub ??= c.onConnectivityChanged.listen(
      (r) => _setOnline(_isOnline(r)),
      onError: (Object e) {
        debugPrint('Netzstatus unbekannt: ${e.runtimeType}');
        _setOnline(true); // im Zweifel online, sonst bliebe der Abgleich gesperrt
      },
    );
  }

  static bool _isOnline(List<ConnectivityResult> r) => r.any((x) => x != ConnectivityResult.none);

  void _setOnline(bool now) {
    if (now == online) return;
    online = now;
    notifyListeners();
    if (!active || backend == null) return;
    if (!now) {
      _events.add(const WentOffline());
      return;
    }
    unawaited(_backOnline());
  }

  /// Zählt die Warteschlange neu, bevor „Wieder online – n Änderungen“ gemeldet wird: Der
  /// gemerkte Wert kann von einem abgebrochenen Lauf stammen.
  Future<void> _backOnline() async {
    await store.refreshPending();
    if (_disposed || !online) return;
    final n = store.pending + (_settingsToSend ? 1 : 0);
    _events.add(BackOnline(n));
    await sync(announce: n > 0);
  }

  /// Gehen die Einstellungen beim nächsten Upload mit? Nicht, wenn derselbe Stand schon ohne
  /// Sprache oben ist ([_sentWithoutLang]).
  bool get _settingsToSend => settings.dirty && settings.updatedAt != _sentWithoutLang;

  /// Das Ziel, an dem gerade Änderungen gemeldet werden (siehe [attach]).
  SyncBackend? _listening;

  /// Nach dem Anmelden: Änderungen am Server abonnieren und alles abgleichen.
  Future<void> attach() async {
    active = true;
    final b = backend;
    if (b == null || !b.ready) return;
    await _stopListening();
    // In der Lücke abgemeldet: nichts mehr abonnieren.
    if (!active) return;
    _listening = b;
    await b.listen(onChange: _onRemoteChange, onPoll: () => schedule(remote: true));
    // Abgemeldet, während das Abo aufgebaut wurde: [detach] kam dafür zu früh, also hier beenden.
    if (!active) return b.stopListening();
    // Neu angehängt, während das Abo aufgebaut wurde: das spätere gilt.
    if (_listening != b) return;
    await sync();
  }

  /// Realtime meldet jede Änderung – auch den eigenen Upload. Abgeglichen wird nur, wenn die
  /// Zeile hier fehlt oder älter ist; sonst liefe nach jeder eigenen Änderung ein zweiter
  /// voller Durchgang. Im Zweifel (unbekannte Tabelle, unlesbare Zeile) wird abgeglichen.
  void _onRemoteChange(String table, Map<String, Object?> row) {
    if (!bringsNews(table, row)) return;
    schedule(remote: true);
  }

  Future<void> _stopListening() async {
    final b = _listening;
    _listening = null;
    await b?.stopListening();
  }

  /// Bringt eine Realtime-Meldung etwas Neues? Das eigene Echo nicht – sonst stieße jeder
  /// Upload gleich den nächsten Abgleich an. Im Zweifel (unbekannte Tabelle, unlesbare Zeile) ja.
  @visibleForTesting
  bool bringsNews(String table, Map<String, Object?> row) {
    if (row.isEmpty) return true;
    try {
      if (table == 'settings') return DateTime.parse(row['updated_at'] as String).isAfter(settings.updatedAt);
      final spec = syncTables.where((t) => t.name == table).firstOrNull;
      return spec == null || store.isNews(spec, row);
    } on Object {
      return true; // Zeile ohne lesbaren Zeitstempel: lieber einmal zu oft abgleichen.
    }
  }

  /// Nach dem Abmelden bzw. vor dem Wechsel der Datenbank: Was diese Sitzung über den Server
  /// gelernt hat (fehlende Spalten, Hinweise, Fehler), gilt für den nächsten nicht mehr.
  Future<void> detach() async {
    active = false;
    _debounce?.cancel();
    _retry?.cancel();
    _failures = 0;
    _again = false;
    _announce = false;
    _missing.clear();
    _schemaHintShown = false;
    _schemaHintWaiting = false;
    _sentWithoutLang = null;
    rejected = 0;
    rejectedCode = null;
    lastError = null;
    await _stopListening();
  }

  /// Plant einen Abgleich: kurz warten, damit mehrere Änderungen in einen Durchgang fallen.
  /// [remote] = der Anstoß kam vom Server oder vom Zurückkommen in die App (etwas länger warten,
  /// weil solche Meldungen oft im Bündel eintreffen). Abgeglichen wird immer in beide Richtungen.
  void schedule({bool remote = false}) {
    if (_disposed) return;
    _debounce?.cancel();
    _debounce = Timer(Duration(milliseconds: remote ? 600 : 400), sync);
  }

  /// Wird nach jedem erfolgreichen Abruf vom Server aufgerufen.
  void Function()? onPulled;

  /// Zeilen, die der Server beim letzten Hochladen abgelehnt hat (bleiben in der Warteschlange).
  int rejected = 0;

  /// Fehlercode des Servers zur zuletzt abgelehnten Zeile (z. B. `23514`), wenn er einen nennt.
  String? rejectedCode;

  /// Warum der letzte Abgleich gescheitert ist – `null` nach einem gelungenen. Die Optionen
  /// zeigen ihn über `friendlyErrorMessage`.
  Object? lastError;

  /// Nach einem gescheiterten Abgleich: der geplante nächste Versuch, mit wachsendem Abstand.
  Timer? _retry;
  int _failures = 0;
  static const _retryFirst = Duration(seconds: 15), _retryMax = Duration(minutes: 5);

  /// Abstand bis zum nächsten Versuch nach [failures] gescheiterten Abgleichen in Folge.
  @visibleForTesting
  static Duration retryDelay(int failures) {
    final d = _retryFirst * (1 << (failures - 1).clamp(0, 10));
    return d > _retryMax ? _retryMax : d;
  }

  bool _schemaHintShown = false;

  /// Stand der Einstellungen, der schon ohne Sprache oben ist (älteres schema.sql kennt sie
  /// nicht). Er wird nicht bei jedem Abgleich neu gesendet – erst nach der nächsten Änderung
  /// oder dem nächsten Start wird die Sprache wieder versucht.
  DateTime? _sentWithoutLang;

  Future<void>? _running;

  /// Zählt die Abgleiche – daran merkt das Nachladen, ob währenddessen einer gelaufen ist.
  int _syncRuns = 0;

  /// Wartet, bis ein gerade laufender Abgleich fertig ist (z. B. vor dem Abmelden).
  Future<void> idle() async {
    while (_running != null) {
      await _running;
    }
  }

  /// Lädt die Warteschlange hoch und holt Neues vom Server.
  /// Läuft schon einer, folgt gleich danach ein weiterer; `await sync()` wartet auch auf ihn.
  Future<void> sync({bool announce = false}) async {
    if (_disposed || !_canSync || !online) return;
    if (announce) _announce = true;
    if (syncing) {
      _again = true;
      return idle();
    }
    syncing = true;
    _syncRuns++;
    notifyListeners();
    final done = Completer<void>();
    _running = done.future;
    try {
      final db = backend!;
      await store.flush();
      await _push(db);
      // Wolken-Symbol und Zähler gleich nach dem Hochladen – auch wenn der Abruf danach scheitert.
      await store.refreshPending();
      await _pull(db);
      // Vor dem Auslagern: Was danach (z. B. Kategorien zusammenführen) umgehängt wird, bleibt
      // so am Gerät, bis es hochgeladen ist – sonst behielte es online die alte Kategorie.
      onPulled?.call();
      // Erst jetzt ist alles oben: ältere erledigte Aufgaben liegen ab hier nur noch online.
      await store.archiveOldDone();
      store.markSynced();
      // Steht ein Folge-Lauf an, meldet erst der „Alles synchronisiert“.
      if (!_again) {
        if (_announce && rejected == 0 && !_disposed) _events.add(const AllSynced());
        _announce = false;
      }
      lastError = null;
      _failures = 0;
      _retry?.cancel();
    } on Object catch (e) {
      debugPrint('Sync fehlgeschlagen: ${_logLine(e)}');
      lastError = e;
      _failures++;
      _retry?.cancel();
      _retry = Timer(retryDelay(_failures), () => unawaited(sync()));
    } finally {
      syncing = false;
      _running = null;
      done.complete();
      if (!_disposed) notifyListeners();
    }
    if (_again && !_disposed) {
      _again = false;
      unawaited(sync());
    }
  }

  /// Die Zeile, wie Supabase sie erwartet: Wahrheitswerte als `true`/`false`, die Zeitstempel
  /// je Feld als JSON-Objekt (lokal stehen sie als Text). Spalten, die der Server noch nicht
  /// kennt ([_missing]), bleiben weg – ohne `field_times` gilt dort wie früher die ganze Zeile.
  Map<String, Object?> _remote(TableSpec t, Map<String, Object?> row) => {
    for (final k in t.columns.keys)
      if (!_missing.contains('${t.name}.$k'))
        k: k == fieldTimesColumn
            ? _fieldTimesOut(row[k])
            : t.bools.contains(k)
            ? row[k] == 1 || row[k] == true
            : row[k],
  };

  /// Unlesbare Zeitstempel je Feld gehen wie fehlende hoch (`null`: der Server nimmt die ganze
  /// Zeile nach `updated_at`) – eine einzige solche Zeile hielte sonst den ganzen Abgleich an.
  static Object? _fieldTimesOut(Object? value) {
    try {
      final v = decodeFieldTimes(value);
      return v is Map ? v : null;
    } on FormatException {
      return null;
    }
  }

  /// Spalten, die spätere Versionen von `schema.sql` dazubringen. Fehlen sie am Server (das neue
  /// `schema.sql` ist noch nicht ausgeführt), geht der Abgleich ohne sie weiter.
  static const _optionalColumns = {fieldTimesColumn, 'task_id', 'remind_min', 'recurrence'};

  /// Ist [c] in [t] wirklich nachträglich dazugekommen? Pflichtspalten (lokal `NOT NULL`, etwa
  /// `subtasks.task_id`) dürfen nie wegfallen – sonst kämen Zeilen ohne sie an.
  static bool _optionalIn(TableSpec t, String c) =>
      _optionalColumns.contains(c) && !(t.columns[c]?.contains('NOT NULL') ?? true);

  /// Die davon, die der Server abgelehnt hat (`tabelle.spalte`) – bis zum nächsten App-Start
  /// oder bis ein Abruf die Spalte bringt.
  final Set<String> _missing = {};

  /// Der Server kennt eine Spalte nicht: einmal je App-Start melden. Ist es eine der
  /// [_optionalColumns], geht es ohne sie weiter, statt die Warteschlange zu blockieren.
  /// Gibt zurück, ob es sich lohnt, das Hochladen gleich noch einmal zu versuchen.
  bool _unknownColumn(TableSpec t, Object e) {
    // „Spalte nicht gefunden“ – von PostgREST (`'spalte'`) oder von der Datenbank selbst
    // (`"spalte"`, etwa bei veraltetem Schema-Cache).
    if (e is! PostgrestException || (e.code != 'PGRST204' && e.code != '42703')) return false;
    _schemaHint();
    final col = _optionalColumns
        .where((c) =>
            _optionalIn(t, c) &&
            !_missing.contains('${t.name}.$c') &&
            (e.message.contains("'$c'") || e.message.contains('"$c"')))
        .firstOrNull;
    if (col == null) return false;
    _missing.add('${t.name}.$col');
    if (col != fieldTimesColumn) {
      unawaited(
        settings
            .addUnsent('${t.name}.$col')
            .catchError((Object e) => debugPrint('Vermerk nicht gespeichert: ${e.runtimeType}')),
      );
    }
    return true;
  }

  /// Bringt der Abruf eine Spalte, die bisher gefehlt hat (das neue `schema.sql` ist
  /// ausgeführt), gehen ihre Werte von diesem Gerät nachträglich hoch. Der Server hat die
  /// Zeilen schon, aber ohne den Wert – sonst gälte dort (und bald auch hier) der Standardwert.
  /// Vor [Store.applyRemote] aufrufen. Gibt die Vermerke (`tabelle.spalte`) zurück, die nach
  /// dem nächsten gelungenen Hochladen wegfallen dürfen – vorher nicht: Endet die App
  /// dazwischen, gingen die Werte sonst nie hoch.
  List<String> _sendLater(TableSpec t, List<Map<String, Object?>> rows) {
    if (rows.isEmpty) return const [];
    final done = <String>[];
    for (final c in _optionalColumns) {
      final key = '${t.name}.$c';
      if (!rows.first.containsKey(c)) continue;
      _missing.remove(key);
      if (!settings.unsent.contains(key)) continue;
      store.resend(t, c);
      done.add(key);
    }
    return done;
  }

  /// Kennt der Server die ganze Tabelle [t] noch nicht (älteres `schema.sql`)? Nur bei Tabellen,
  /// die später dazugekommen sind – dann geht der Abgleich ohne sie weiter, ihre Zeilen bleiben
  /// in der Warteschlange.
  bool _unknownTable(TableSpec t, Object e) {
    if (t != boardColumnsTable || e is! PostgrestException || (e.code != 'PGRST205' && e.code != '42P01')) {
      return false;
    }
    _schemaHint();
    return true;
  }

  /// Einmal je Sitzung: „Bitte schema.sql neu ausführen“.
  void _schemaHint() {
    if (_schemaHintShown) return;
    _schemaHintShown = true;
    _schemaHintWaiting = !_events.hasListener;
    if (!_schemaHintWaiting) _events.add(const SchemaOutdated());
  }

  /// Der Hinweis kam, als niemand zuhörte (siehe [_events]).
  bool _schemaHintWaiting = false;

  void _deliverSchemaHint() {
    if (!_schemaHintWaiting) return;
    _schemaHintWaiting = false;
    _events.add(const SchemaOutdated());
  }

  /// Fürs Log nur Art und Code, nie die Meldung (sie kann Werte aus den Zeilen enthalten).
  static String _logLine(Object e) =>
      e is PostgrestException ? 'PostgrestException code=${e.code}' : '${e.runtimeType}';

  /// Eine Anfrage an den Server mit Zeitgrenze ([requestTimeout]).
  Future<T> _limit<T>(Future<T> request) => request.timeout(requestTimeout);

  Future<void> _push(SyncBackend db) async {
    var bad = 0;
    String? code;
    for (final t in syncTables) {
      Future<void> send(List<Map<String, Object?>> rows) => _limit(db.upsert(t, rows));
      final rows = await store.dirtyRows(t);
      for (var i = 0; i < rows.length; i += _pushChunk) {
        final chunk = rows.sublist(i, i + _pushChunk > rows.length ? rows.length : i + _pushChunk);
        var ok = chunk;
        try {
          // Fehlt am Server eine Spalte, gleich noch einmal ohne sie (es können mehrere fehlen).
          while (true) {
            try {
              await send([for (final r in chunk) _remote(t, r)]);
              break;
            } on Object catch (e) {
              if (!db.isRejection(e) || !_unknownColumn(t, e)) rethrow;
            }
          }
        } on Object catch (e) {
          if (!db.isRejection(e)) rethrow;
          if (_unknownTable(t, e)) {
            bad += rows.length;
            break;
          }
          // Trifft der Fehler alle Zeilen (Sitzung abgelaufen, keine Rechte, Überlast), bringt
          // Zeile für Zeile nichts: abbrechen, der Fehler steht dann in den Optionen.
          if (!db.isRowError(e)) rethrow;
          // Lehnt der Server einzelne Zeilen ab (ungültiger Wert, verletzte Regel), Zeile für
          // Zeile versuchen: Eine fehlerhafte Zeile darf nicht die ganze Warteschlange
          // blockieren. Sie bleibt `dirty` und wird gezählt.
          ok = [];
          for (final r in chunk) {
            try {
              await send([_remote(t, r)]);
              ok.add(r);
            } on Object catch (e) {
              if (!db.isRowError(e)) rethrow;
              bad++;
              code = db.errorCode(e) ?? code;
              debugPrint('Zeile in ${t.name} abgelehnt: ${_logLine(e)}');
            }
          }
        }
        await store.markClean(t, ok);
      }
    }
    rejected = bad;
    rejectedCode = code;
    if (_settingsToSend) {
      // Ging die Sprache zuletzt nicht mit, bekommt der volle Stand einen neuen Zeitstempel –
      // mit dem alten hielten andere Geräte ihn für schon bekannt.
      if (settings.langUnsent) settings.restampForResend();
      final at = settings.updatedAt;
      Future<void> send(Map<String, Object?> row) => _limit(db.upsertSettings(row));
      try {
        await send(settings.toRow());
        settings.markSettingsClean(at);
      } on PostgrestException catch (e) {
        // Älteres schema.sql kennt neue Sprachen noch nicht (CHECK auf `lang`): Den Rest trotzdem
        // hochladen und weiter abgleichen. Die Einstellungen bleiben vorgemerkt, damit die Sprache
        // nachkommt, sobald die Datenbank aktualisiert ist.
        if (e.code != '23514') rethrow;
        _schemaHint();
        await send(settings.toRow()..remove('lang'));
        _sentWithoutLang = at;
        settings.markLangUnsent();
      }
    }
  }

  Future<void> _pull(SyncBackend db) async {
    final resent = <String>[];
    for (final t in syncTables) {
      try {
        resent.addAll(await _pullTable(db, t));
      } on Object catch (e) {
        if (!_unknownTable(t, e)) rethrow;
      }
    }
    final s = await _limit(db.fetchSettings());
    if (s != null) settings.mergeRemote(s);
    if (resent.isNotEmpty) {
      await store.flush();
      await _push(db);
      for (final key in resent) {
        await settings.removeUnsent(key);
      }
    }
  }

  /// Holt das Neue aus [t]. Gibt die nachgesendeten Spalten zurück ([_sendLater]).
  Future<List<String>> _pullTable(SyncBackend db, TableSpec t) async {
    final resent = <String>[];
    final saved = settings.pullCursor[t.name];
    // Auf der ersten Seite jedes Abgleichs etwas Überlappung, damit gleichzeitig gespeicherte Zeilen
    // nicht fehlen (doppelt geladene Zeilen schaden nicht: der neueste Stand gewinnt). `synced_at`
    // ist der Beginn der Transaktion am Server: Uploads, die länger als [_overlap] dauern, deckt
    // das nicht ab.
    String? since = saved == null ? null : DateTime.parse(saved).subtract(_overlap).toUtc().toIso8601String();
    // Die Schlüssel der letzten Zeile: Ab der zweiten Seite geht es genau nach ihr weiter, auch
    // wenn viele Zeilen denselben `synced_at` haben (siehe [SyncBackend.pullSince]).
    List<Object?>? after;
    while (true) {
      final rows = await _limit(db.pullSince(t, since, _pullPage, after: after));
      // Kommt eine ausgelagerte Aufgabe verändert zurück, zuerst ihre Unteraufgaben holen und
      // übernehmen, dann die Aufgabe – scheitert etwas dazwischen, liegt sie beim nächsten
      // Abruf derselben Seite noch nur online, und die Unteraufgaben werden wieder geholt.
      final back = t.name == 'tasks' ? store.returningFromArchive(rows) : const <String>[];
      final subs = await _rowsFor(db, subtasksTable, 'task_id', back);
      resent.addAll(_sendLater(t, rows));
      await store.applyRemote(subtasksTable, subs, returning: back.toSet());
      await store.applyRemote(t, rows);
      if (rows.isEmpty) break;
      final last = rows.last;
      since = last['synced_at'] as String;
      after = [for (final k in t.keys) last[k]];
      await settings.setCursor(t.name, since);
      if (rows.length < _pullPage) break;
    }
    return resent;
  }

  // ---------- Ältere erledigte Aufgaben nachladen ----------

  /// So viele ältere erledigte Aufgaben kommen je Tipp auf „laden“ – und so viele IDs passen
  /// gut in eine Anfrage.
  static const olderPage = 50;

  /// Ob ältere erledigte Aufgaben gerade nachgeladen werden können (online und angemeldet).
  bool get canLoadOlder => _canSync && online;

  /// Läuft gerade ein Nachladen?
  bool loadingOlder = false;

  /// Aufgaben und Unteraufgaben zu den [ids], beides gleichzeitig abgerufen.
  ///
  /// Möglichst nicht neben einem Abgleich: Brächte der inzwischen eine Änderung an einer dieser
  /// Aufgaben, wäre das hier Geholte schon veraltet. Dann wird noch einmal geholt – höchstens
  /// dreimal; danach zählt der letzte Stand, auch wenn wieder ein Abgleich läuft. Erkannt wird nur
  /// ein Abgleich, der während des Abrufs begonnen hat.
  /// Die IDs bestimmt [pick] bei jedem Versuch neu, erst nach dem Warten: Ein Abgleich kann
  /// weitere Merkzettel angelegt haben.
  Future<(List<String>, List<Map<String, Object?>>, List<Map<String, Object?>>)> _olderRows(
    List<String> Function() pick,
  ) async {
    final owner = backendOwner;
    // Endet die Anmeldung unterwegs, liefert der Server ohne Fehler eine leere Liste (RLS) – das
    // hieße „gibt es nicht mehr“. Darum vor und nach dem Holen prüfen, ob es noch dasselbe Ziel ist.
    void check() {
      if (!canLoadOlder || backendOwner != owner) throw StateError('Abmeldung während des Nachladens');
    }

    for (var attempt = 0; ; attempt++) {
      await idle();
      check();
      final run = _syncRuns;
      final ids = pick();
      if (ids.isEmpty) return (ids, const <Map<String, Object?>>[], const <Map<String, Object?>>[]);
      final db = backend!;
      final (List<Map<String, Object?>>, List<Map<String, Object?>>) rows;
      try {
        rows = await (_rowsFor(db, tasksTable, 'id', ids), _rowsFor(db, subtasksTable, 'task_id', ids)).wait;
      } on ParallelWaitError<Object?, (AsyncError?, AsyncError?)> catch (e) {
        // Den eigentlichen Fehler weitergeben, nicht die Hülle – sonst fehlt im Log der Code.
        final first = e.errors.$1 ?? e.errors.$2!;
        Error.throwWithStackTrace(first.error, first.stackTrace);
      }
      check();
      if (run == _syncRuns || attempt == 2) return (ids, rows.$1, rows.$2);
    }
  }

  /// Alle Zeilen von [t], deren [column] einen der Werte [ids] hat.
  Future<List<Map<String, Object?>>> _rowsFor(SyncBackend db, TableSpec t, String column, List<String> ids) async {
    final out = <Map<String, Object?>>[];
    for (var i = 0; i < ids.length; i += olderPage) {
      final chunk = ids.sublist(i, i + olderPage > ids.length ? ids.length : i + olderPage);
      out.addAll(await _limit(db.rowsWhereIn(t, column, chunk)));
    }
    return out;
  }

  /// Holt die nächsten älteren erledigten Aufgaben vom Server – nur in den Speicher, nicht in
  /// die lokale Datenbank. Auf Wunsch nur die einer Kategorie oder eines Abgabetags.
  /// `false`, wenn es nicht geklappt hat (offline, Server nicht erreichbar) oder schon ein
  /// Nachladen läuft. `true` heißt „kein Fehler“ – auch, wenn nichts mehr zu laden war.
  Future<bool> loadOlderDone({String? categoryId, String? dueDay}) async {
    if (!canLoadOlder || loadingOlder) return false;
    final ids = store.olderIdsToLoad(categoryId: categoryId, dueDay: dueDay, limit: olderPage);
    if (ids.isEmpty) return true;
    loadingOlder = true;
    notifyListeners();
    try {
      final (_, tasks, subs) = await _olderRows(() => ids);
      store.addOlder(ids, tasks, subs);
      return true;
    } on Object catch (e) {
      debugPrint('Nachladen fehlgeschlagen: ${_logLine(e)}');
      return false;
    } finally {
      loadingOlder = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Für den Export: alle älteren erledigten Aufgaben, die noch nicht nachgeladen sind – nur als
  /// Liste. Sie kommen nicht in die Aufgabenliste (sonst träfe „Erledigte löschen“ danach alle).
  /// [missing] = angefragte, zu denen der Server keine Zeile geliefert hat.
  /// `null`, wenn es nicht geklappt hat (offline, Server nicht erreichbar).
  Future<({List<Task> tasks, int missing})?> fetchOlderDone() async {
    List<String> pick() => store.olderIdsToLoad(limit: store.olderWaiting());
    // Auch ohne Merkzettel erst nach einem laufenden Abgleich nachsehen (siehe [_olderRows]).
    if (!canLoadOlder) return pick().isEmpty ? (tasks: const <Task>[], missing: 0) : null;
    try {
      final (ids, tasks, subs) = await _olderRows(pick);
      // Fehlt eine Zeile oder ist sie veraltet (ein Abgleich lief dazwischen), zählt sie als fehlend.
      // Was ein gleichzeitiges [loadOlderDone] schon geholt hat, steht im Store und fehlt nicht.
      final list = store.readOlder(tasks, subs);
      final loaded = ids.where(store.isOlderLoaded).length;
      return (tasks: list, missing: ids.length - list.length - loaded);
    } on Object catch (e) {
      debugPrint('Nachladen fehlgeschlagen: ${_logLine(e)}');
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _again = false;
    _debounce?.cancel();
    _retry?.cancel();
    unawaited(_connSub?.cancel());
    unawaited(_stopListening());
    unawaited(sql.stopListening());
    unawaited(_events.close());
    super.dispose();
  }
}
