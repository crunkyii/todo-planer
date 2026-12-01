import 'dart:async';
import 'dart:convert';

import '../field_merge.dart';
import '../local_db.dart';
import '../sync_backend.dart';
import 'sql_config.dart';
import 'sql_dialect.dart';
import 'sql_drivers.dart';
import 'sql_merge.dart';

/// Eine offene Verbindung zur eigenen SQL-Datenbank. Werte gehen nur als Parameter mit – der
/// Reihe nach wie die Platzhalter des [SqlDialect].
abstract class SqlExecutor {
  /// Führt [sql] aus und gibt die Zeilen zurück (Spaltenname → Wert, wie der Treiber ihn liefert).
  Future<List<Map<String, Object?>>> query(String sql, [List<Object?> params = const []]);

  /// Alles in [fn] in einer Transaktion: Bei einem Fehler wird alles zurückgenommen.
  Future<T> transaction<T>(Future<T> Function(SqlExecutor tx) fn);

  Future<void> close();
}

/// Öffnet eine Verbindung (im Test ein Nachbau ohne Server).
typedef SqlOpener = Future<SqlExecutor> Function(SqlConfig c);

/// Die Verbindung kam nicht zustande (Server nicht erreichbar, Anmeldung abgelehnt, TLS …).
/// Kein Fall von „Zeile abgelehnt“: Der Abgleich bricht ab und versucht es später wieder.
class SqlConnectError implements Exception {
  const SqlConnectError(this.cause);
  final Object cause;

  @override
  String toString() => 'SqlConnectError(${cause.runtimeType})';
}

/// Abgleich mit einer eigenen SQL-Datenbank (PostgreSQL, MySQL/MariaDB, SQL Server).
///
/// Es gibt keinen Trigger wie `sync_guard`: Die App führt beim Hochladen selbst zusammen – je
/// Zeile in einer Transaktion die vorhandene Zeile sperrend lesen, mit [guardMerge]
/// zusammenführen und schreiben. `synced_at` setzt die Uhr des Servers. Realtime gibt es
/// nicht: [listen] sieht alle [pollEvery] nach.
class SqlBackend implements SyncBackend {
  SqlBackend({
    required this.config,
    SqlOpener? open,
    this.pollEvery = const Duration(seconds: 30),
    this.requestTimeout = const Duration(seconds: 30),
  }) : _open = open ?? openSqlConnection;

  /// So lange darf eine Anfrage (samt Verbinden) dauern. Danach wird die Verbindung verworfen –
  /// sonst hinge die Warteschlange [_queue] hinter ihr für immer.
  final Duration requestTimeout;

  /// Die eingerichtete Datenbank (aus den Einstellungen).
  final SqlConfig? Function() config;
  final SqlOpener _open;
  final Duration pollEvery;

  SqlExecutor? _conn;
  SqlConfig? _connFor;
  Timer? _poll;

  /// Alle Anfragen nacheinander: Eine Verbindung kann nur eine auf einmal.
  Future<void> _queue = Future.value();

  @override
  bool get ready => config()?.hasPassword ?? false;

  /// Führt [fn] mit offener Verbindung aus (nacheinander, siehe [_queue]).
  Future<T> _run<T>(Future<T> Function(SqlExecutor db, SqlDialect d) fn) {
    final c = config();
    if (c == null || !c.hasPassword) return Future.error(StateError('Keine Datenbank eingerichtet'));
    final result = _queue.then((_) async {
      final db = await _connection(c)
          .timeout(requestTimeout, onTimeout: () => throw SqlConnectError(TimeoutException(null)));
      try {
        return await fn(db, SqlDialect.of(c.kind)).timeout(requestTimeout);
      } on Object catch (e) {
        // Abgelehnte Zeilen lassen die Verbindung heil; sonst lieber neu verbinden.
        if (!isRejection(e)) await _drop();
        rethrow;
      }
    });
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<SqlExecutor> _connection(SqlConfig c) async {
    if (_conn != null && _sameTarget(_connFor, c)) return _conn!;
    await _drop();
    try {
      _conn = await _open(c);
    } on Object catch (e) {
      throw SqlConnectError(e);
    }
    _connFor = c;
    return _conn!;
  }

  static bool _sameTarget(SqlConfig? a, SqlConfig b) =>
      a != null &&
      a.kind == b.kind &&
      a.host == b.host &&
      a.port == b.port &&
      a.database == b.database &&
      a.user == b.user &&
      a.password == b.password &&
      a.tls == b.tls;

  Future<void> _drop() async {
    final c = _conn;
    _conn = null;
    _connFor = null;
    try {
      await c?.close();
    } on Object {
      // Verbindung war schon weg.
    }
  }

  /// Schließt die Verbindung (Abmelden, andere Datenbank).
  Future<void> close() async {
    await stopListening();
    await _queue;
    await _drop();
  }

  /// „Verbindung testen“: verbindet mit [c] und legt die Tabellen an (beliebig oft ausführbar).
  /// Wirft den Fehler des Treibers (bzw. [SqlConnectError]), wenn es nicht klappt.
  Future<void> check(SqlConfig c) async {
    final SqlExecutor db;
    try {
      db = await _open(c);
    } on Object catch (e) {
      throw SqlConnectError(e);
    }
    try {
      for (final s in SqlDialect.of(c.kind).setupStatements()) {
        await db.query(s);
      }
    } finally {
      await db.close();
    }
  }

  // ---------- Werte umwandeln ----------

  /// Zeile in der Form des [SyncBackend] → Parameter für die Datenbank.
  static Object? _toDb(TableSpec t, String column, Object? v) {
    if (v == null) return null;
    if (t.bools.contains(column)) return v == true || v == 1 ? 1 : 0;
    if (column == fieldTimesColumn) return v is String ? v : jsonEncode(v);
    return v;
  }

  /// Zeile aus der Datenbank → Form des [SyncBackend] (wie aus Supabase).
  static Map<String, Object?> fromDb(TableSpec t, Map<String, Object?> row) {
    Object? cell(String c) => row.containsKey(c) ? row[c] : row[c.toLowerCase()];
    return {
      for (final c in t.columns.keys) c: _fromDbValue(t, c, cell(c)),
      if (row.containsKey(syncedAtColumn)) syncedAtColumn: syncedAtToIso(row[syncedAtColumn]),
    };
  }

  /// Wirft nie: Einen unbrauchbaren Wert lässt sie stehen – die Zeile überspringt dann der Store
  /// beim Übernehmen, statt dass die ganze Seite des Abrufs scheitert.
  static Object? _fromDbValue(TableSpec t, String column, Object? v) {
    if (v == null) return null;
    if (t.bools.contains(column)) return v == true || v == 1 || v == '1' || (v is BigInt && v == BigInt.one);
    if (column == fieldTimesColumn) {
      if (v is! String) return v;
      if (v.isEmpty) return null;
      try {
        return jsonDecode(v);
      } on FormatException {
        return null; // unlesbar: wie eine Zeile ohne Zeitstempel je Feld
      }
    }
    if (t.columns[column]!.startsWith('INTEGER')) {
      return switch (v) {
        final int i => i,
        final BigInt b => b.toInt(),
        final num n => n.toInt(),
        _ => int.tryParse('$v') ?? v,
      };
    }
    return v is String ? v : '$v';
  }

  // ---------- SyncBackend ----------

  @override
  Future<void> upsert(TableSpec t, List<Map<String, Object?>> rows) => _run(
    (db, d) => db.transaction((tx) async {
      for (final r in rows) {
        await _upsertRow(tx, d, t, r);
      }
    }),
  );

  static Future<void> _upsertRow(SqlExecutor tx, SqlDialect d, TableSpec t, Map<String, Object?> row) async {
    final found = await tx.query(d.selectForUpdate(t), [for (final k in t.keys) _toDb(t, k, row[k])]);
    if (found.isEmpty) {
      await tx.query(d.insert(t), [for (final c in t.columns.keys) _toDb(t, c, row[c])]);
      return;
    }
    final merged = guardMerge(t, fromDb(t, found.first), row);
    if (merged == null) return;
    await tx.query(d.update(t), [
      for (final c in t.columns.keys.where((c) => !t.keys.contains(c))) _toDb(t, c, merged[c]),
      for (final k in t.keys) _toDb(t, k, row[k]),
    ]);
  }

  @override
  Future<List<Map<String, Object?>>> pullSince(TableSpec t, String? since, int limit, {List<Object?>? after}) =>
      _run((db, d) async {
        final withAfter = since != null && after != null;
        final rows = await db.query(
          d.selectSince(t, since: since != null, after: withAfter, limit: limit),
          // Schlüssel sind Text: Sie gehen unverändert als Parameter mit.
          withAfter ? d.sinceParams(t, since, after) : [if (since != null) d.tsValue(since)],
        );
        return [for (final r in rows) fromDb(t, r)];
      });

  @override
  Future<List<Map<String, Object?>>> rowsWhereIn(TableSpec t, String column, List<String> ids) async {
    if (ids.isEmpty) return const [];
    return _run((db, d) async {
      final rows = await db.query(d.selectIn(t, column, ids.length), ids);
      return [for (final r in rows) fromDb(t, r)];
    });
  }

  @override
  Future<Map<String, Object?>?> fetchSettings() => _run((db, d) async {
    final rows = await db.query(d.selectIn(sqlSettingsTable, 'id', 1), [sqlSettingsId]);
    if (rows.isEmpty) return null;
    return fromDb(sqlSettingsTable, rows.first)
      ..remove('id')
      ..remove(syncedAtColumn);
  });

  @override
  Future<void> upsertSettings(Map<String, Object?> row) => upsert(sqlSettingsTable, [
    {...row, 'id': sqlSettingsId},
  ]);

  @override
  Future<void> listen({
    required void Function(String table, Map<String, Object?> row) onChange,
    required void Function() onPoll,
  }) async {
    _poll?.cancel();
    _poll = Timer.periodic(pollEvery, (_) => onPoll());
  }

  @override
  Future<void> stopListening() async {
    _poll?.cancel();
    _poll = null;
  }

  /// Sieht gerade regelmäßig nach (für Tests).
  bool get polling => _poll?.isActive ?? false;

  /// Abgelehnt hat der Server (Rechte, Datentyp, Schlüssel …) – nicht das Netz oder die Anmeldung.
  @override
  bool isRejection(Object error) => error is! SqlConnectError && isSqlServerError(error);

  @override
  bool isRowError(Object error) => error is! SqlConnectError && isSqlRowError(error);

  @override
  String? errorCode(Object error) => error is SqlConnectError ? null : sqlErrorCode(error);
}
