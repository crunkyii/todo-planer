import 'dart:io';

import 'package:mysql_client_plus/exception.dart' show MySQLServerException;
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/sql/sql_backend.dart';
import 'package:todo_liste/data/sql/sql_config.dart';
import 'package:todo_liste/data/sql/sql_dialect.dart';

/// Kleine nachgebaute SQL-Datenbank im Speicher – es wird nie ein echter Server benutzt.
///
/// Sie versteht genau die Anweisungen, die der [SqlDialect] erzeugt (der SQL-Text muss Zeichen
/// für Zeichen passen), nimmt die Werte nur als Parameter und speichert sie, wie eine Datenbank
/// es täte: Wahrheitswerte als 0/1, `field_times` als Text, `synced_at` nach der eigenen Uhr.
/// Mit MySQL kommen – wie im Textprotokoll – alle Werte als Text zurück.
class FakeSqlServer {
  FakeSqlServer(this.kind);

  final SqlKind kind;
  SqlDialect get dialect => SqlDialect.of(kind);

  /// Tabellen erst nach `CREATE TABLE` (beim Einrichten oder „Verbindung testen“).
  final Map<String, List<Map<String, Object?>>> tables = {};

  /// Liefert `true` für Zeilen, die der Server ablehnen soll (wie ein CHECK-Fehler).
  bool Function(String table, Map<String, Object?> row)? reject;

  /// Ist der Server erreichbar? Sonst scheitert schon das Verbinden.
  bool reachable = true;

  /// Anzahl der Anweisungen je Art und Tabelle (z. B. `select tasks`).
  final Map<String, int> calls = {};

  /// Wie viele Verbindungen gerade offen sind.
  int open = 0;

  /// Mit diesem Zugang wurde zuletzt verbunden.
  SqlConfig? lastConfig;

  var _clock = DateTime.utc(2026, 11, 18, 12);

  /// Für [SqlBackend]: öffnet eine Verbindung zu diesem Server.
  Future<SqlExecutor> connect(SqlConfig c) async {
    if (!reachable) throw const SocketException('Connection refused');
    if (c.kind != kind) throw StateError('falsche Datenbank');
    lastConfig = c;
    open++;
    return _FakeExecutor(this);
  }

  /// Die Tabellen anlegen wie beim Einrichten.
  void setup() {
    for (final t in sqlTables) {
      tables[t.name] ??= [];
    }
  }

  /// Zeilen von [table] in der Form, in der die App sie liest.
  List<Map<String, Object?>> rows(String table) {
    final t = sqlTables.firstWhere((x) => x.name == table);
    return [for (final r in tables[table] ?? const <Map<String, Object?>>[]) SqlBackend.fromDb(t, _out(r))];
  }

  Map<String, Object?> row(String table, String id) => rows(table).firstWhere((r) => r['id'] == id);

  DateTime _tick() => _clock = _clock.add(const Duration(milliseconds: 10));

  /// So gibt der Treiber die gespeicherte Zeile zurück.
  Map<String, Object?> _out(Map<String, Object?> r) => {
    for (final e in r.entries)
      e.key: e.key == syncedAtColumn
          ? isoToSqlText((e.value as DateTime).toIso8601String())
          : (kind == SqlKind.mysql && e.value != null ? '${e.value}' : e.value),
  };

  List<Map<String, Object?>> _table(String name) {
    final t = tables[name];
    // Wie der Server: Fehlt die Tabelle, ist das ein Fehler der Anweisung.
    if (t == null) throw MySQLServerException("Table '$name' doesn't exist", 1146);
    return t;
  }

  bool _keyMatch(TableSpec t, Map<String, Object?> r, List<Object?> keys) {
    for (final (i, k) in t.keys.indexed) {
      if (r[k] != keys[i]) return false;
    }
    return true;
  }

  List<Map<String, Object?>> run(String sql, List<Object?> p, DateTime now) {
    final d = dialect;
    if (d.setupStatements().contains(sql)) {
      final t = sqlTables.firstWhere((t) => d.createTable(t).contains(sql));
      tables[t.name] ??= [];
      return const [];
    }
    for (final t in sqlTables) {
      String count(String what) {
        calls['$what ${t.name}'] = (calls['$what ${t.name}'] ?? 0) + 1;
        return what;
      }

      if (sql == d.selectForUpdate(t)) {
        count('lock');
        return [
          for (final r in _table(t.name))
            if (_keyMatch(t, r, p)) _out({for (final c in t.columns.keys) c: r[c]}),
        ];
      }
      if (sql == d.insert(t)) {
        count('insert');
        final row = {for (final (i, c) in t.columns.keys.indexed) c: p[i]};
        if (reject?.call(t.name, row) ?? false) throw const MySQLServerException('Check constraint violated', 3819);
        final list = _table(t.name);
        if (list.any((r) => _keyMatch(t, r, [for (final k in t.keys) row[k]]))) {
          throw const MySQLServerException('Duplicate entry', 1062);
        }
        list.add({...row, syncedAtColumn: now});
        return const [];
      }
      if (sql == d.update(t)) {
        count('update');
        final cols = t.columns.keys.where((c) => !t.keys.contains(c)).toList();
        final keys = p.sublist(cols.length);
        final list = _table(t.name);
        final i = list.indexWhere((r) => _keyMatch(t, r, keys));
        final row = {...list[i], for (final (j, c) in cols.indexed) c: p[j]};
        if (reject?.call(t.name, row) ?? false) throw const MySQLServerException('Check constraint violated', 3819);
        list[i] = {...row, syncedAtColumn: now};
        return const [];
      }
      final limit = int.tryParse(RegExp(r'LIMIT (\d+)$|TOP \((\d+)\)').firstMatch(sql)?.let((m) => m[1] ?? m[2]) ?? '');
      final after = limit != null && sql == d.selectSince(t, since: true, after: true, limit: limit);
      if (limit != null && (after || sql == d.selectSince(t, since: p.isNotEmpty, limit: limit))) {
        count('select');
        final since = p.isEmpty ? null : DateTime.parse(syncedAtToIso(p.first));
        // Mit `after`: Platzhalter 2, 4 … sind die Schlüssel der letzten Zeile (siehe sinceParams).
        final last = after ? [for (var k = 0; k < t.keys.length; k++) '${p[2 + 2 * k]}'] : null;
        int keyOrder(Map<String, Object?> r, List<String> to) {
          for (final (k, c) in t.keys.indexed) {
            final x = '${r[c]}'.compareTo(to[k]);
            if (x != 0) return x;
          }
          return 0;
        }

        bool wanted(Map<String, Object?> r) {
          if (since == null) return true;
          final c = (r[syncedAtColumn] as DateTime).compareTo(since);
          return last == null ? c >= 0 : c > 0 || (c == 0 && keyOrder(r, last) > 0);
        }

        final list =
            [
              for (final r in _table(t.name))
                if (wanted(r)) r,
            ]..sort((a, b) {
              final c = (a[syncedAtColumn] as DateTime).compareTo(b[syncedAtColumn] as DateTime);
              return c != 0 ? c : keyOrder(a, [for (final k in t.keys) '${b[k]}']);
            });
        return [for (final r in list.take(limit)) _out(r)];
      }
      for (final c in t.columns.keys) {
        if (sql == d.selectIn(t, c, p.length)) {
          count('in');
          return [
            for (final r in _table(t.name))
              if (p.contains(r[c])) _out(r),
          ];
        }
      }
    }
    throw UnsupportedError('Unbekannte Anweisung: $sql');
  }
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

class _FakeExecutor implements SqlExecutor {
  _FakeExecutor(this.server);
  final FakeSqlServer server;
  bool closed = false;

  /// Innerhalb einer Transaktion: ein Zeitstempel für alles (wie `now()` in PostgreSQL).
  DateTime? _txNow;

  @override
  Future<List<Map<String, Object?>>> query(String sql, [List<Object?> params = const []]) async {
    if (closed) throw StateError('Verbindung geschlossen');
    for (final v in params) {
      // Nur einfache Werte gehen als Parameter – wie bei den echten Treibern.
      if (v != null && v is! String && v is! int && v is! DateTime) throw ArgumentError('Parameter $v');
    }
    return server.run(sql, params, _txNow ?? server._tick());
  }

  @override
  Future<T> transaction<T>(Future<T> Function(SqlExecutor tx) fn) async {
    final snapshot = {
      for (final e in server.tables.entries)
        e.key: [
          for (final r in e.value) {...r},
        ],
    };
    _txNow = server._tick();
    try {
      return await fn(this);
    } on Object {
      server.tables
        ..clear()
        ..addAll(snapshot);
      rethrow;
    } finally {
      _txNow = null;
    }
  }

  @override
  Future<void> close() async {
    if (!closed) server.open--;
    closed = true;
  }
}
