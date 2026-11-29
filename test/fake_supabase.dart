import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:todo_liste/data/cloud.dart';
import 'package:todo_liste/data/field_merge.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/settings_store.dart';

/// Kleiner nachgebauter Supabase-Server (nur PostgREST-Teile, die der Sync braucht).
/// Läuft im Test auf localhost – es wird nie eine echte Datenbank benutzt.
///
/// Nachgebaut sind: Upsert über `on_conflict`, der `sync_guard`-Trigger aus
/// `supabase/schema.sql` (je Feld gewinnt der neuere Wert, `synced_at` setzt der Server) und
/// der Abruf mit `synced_at=gte.…`, `order` und `limit` sowie die Filter `eq` und `in`.
class FakeSupabase {
  FakeSupabase._(this._server);

  final HttpServer _server;
  final Map<String, List<Map<String, Object?>>> tables = {};

  /// Liefert `true` für Zeilen, die der Server ablehnen soll (wie ein CHECK-Fehler).
  bool Function(String table, Map<String, Object?> row)? reject;

  /// Fehlercode der Ablehnung: `23514` (CHECK, trifft einzelne Zeilen) oder z. B. `42501`
  /// (keine Rechte, trifft alle Zeilen).
  String rejectCode = '23514';

  /// Antwortet erst nach dieser Zeit (Server hängt).
  Duration? stall;

  /// Wie „Max Rows“ in Supabase: höchstens so viele Zeilen je Abruf, egal welches `limit`.
  int? maxRows;

  /// `false` = Server mit älterem `schema.sql`: Er kennt die Spalte `field_times` nicht.
  bool knowsFieldTimes = true;

  /// Weitere Spalten, die dieser Server noch nicht kennt (älteres `schema.sql`).
  final Set<String> unknownColumns = {};

  /// `true` = die Datenbank selbst meldet die fehlende Spalte (`42703`), nicht PostgREST
  /// (`PGRST204`) – etwa bei veraltetem Schema-Cache.
  bool columnErrorFromPostgres = false;

  /// Tabellen, die dieser Server noch nicht kennt (älteres `schema.sql`).
  final Set<String> unknownTables = {};

  /// `true` = Abrufe scheitern (Server nicht erreichbar).
  bool failReads = false;

  /// Abrufe nur dieser Tabellen scheitern (z. B. nur `settings`).
  final Set<String> failReadsOf = {};

  /// Schreiben in eine Tabelle scheitert (503, Server überlastet), sobald dort schon so viele
  /// Anfragen angekommen sind – z. B. `{'tasks': 1}`: das erste Paket geht durch, der Rest nicht.
  final Map<String, int> failWritesAfter = {};

  /// Anzahl der Anfragen je „METHODE tabelle“ (z. B. `GET tasks`).
  final Map<String, int> calls = {};

  /// Läuft bei jedem Abruf, nachdem die Antwort feststeht und bevor sie rausgeht – so kann ein
  /// Test zwischen Lesen und Ankommen etwas am Server oder an einem Gerät ändern.
  Future<void> Function(Uri uri)? onRead;

  var _clock = DateTime.utc(2026, 11, 18, 12);

  String get url => 'http://localhost:${_server.port}';

  static Future<FakeSupabase> start() async {
    final s = FakeSupabase._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    s._server.listen(s._handle);
    return s;
  }

  Future<void> stop() => _server.close(force: true);

  List<Map<String, Object?>> rows(String table) => tables[table] ??= [];

  /// Legt Zeilen direkt am Server ab – als hätte sie ein anderes Gerät hochgeladen.
  /// [oneStamp] = alle mit demselben `synced_at` (eine Sammel-Änderung im SQL-Editor).
  void seed(String table, List<Map<String, Object?>> list, {bool oneStamp = false}) {
    var at = '';
    for (final (i, row) in list.indexed) {
      // Wie echte Uploads in Paketen: höchstens 200 Zeilen teilen sich ein `synced_at`.
      if (i == 0 || (!oneStamp && i % 200 == 0)) at = _now();
      rows(table).add({...row, 'synced_at': at});
    }
  }

  /// Lässt die Uhr des Servers vorgehen (z. B. damit ein früherer Abruf außerhalb der
  /// Überlappung des nächsten liegt).
  void advance(Duration d) => _clock = _clock.add(d);

  /// Ein Zeitstempel je Anfrage – wie `now()` in einer Transaktion.
  String _now() {
    _clock = _clock.add(const Duration(milliseconds: 10));
    return _clock.toIso8601String();
  }

  Future<void> _handle(HttpRequest req) async {
    // Realtime (Websocket) gibt es hier nicht – nach dem Anmelden (`attach`) versucht es die App.
    if (req.uri.pathSegments.contains('realtime')) {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    final table = req.uri.pathSegments.last;
    calls['${req.method} $table'] = (calls['${req.method} $table'] ?? 0) + 1;
    final body = await utf8.decoder.bind(req).join();
    if (stall case final d?) await Future<void>.delayed(d);
    Object? out;
    var status = 200;
    if (unknownTables.contains(table)) {
      status = 404;
      out = {
        'code': 'PGRST205',
        'message': "Could not find the table 'public.$table' in the schema cache",
        'details': null,
        'hint': null,
      };
    } else if (req.method == 'POST' && calls['POST $table']! > (failWritesAfter[table] ?? 1 << 30)) {
      status = 503;
      out = {'code': null, 'message': 'Service Unavailable', 'details': null, 'hint': null};
    } else if (req.method == 'POST') {
      final data = jsonDecode(body);
      final list = (data is List ? data : [data]).cast<Map>().map((m) => m.cast<String, Object?>()).toList();
      if (reject != null && list.any((r) => reject!(table, r))) {
        status = rejectCode == '42501' ? 403 : 400;
        out = {'code': rejectCode, 'message': 'rejected', 'details': null, 'hint': null};
      } else if ({
            ...unknownColumns,
            if (!knowsFieldTimes) fieldTimesColumn,
          }.where((c) => list.any((r) => r.containsKey(c))).firstOrNull
          case final col?) {
        status = 400;
        out = {
          'code': columnErrorFromPostgres ? '42703' : 'PGRST204',
          'message': columnErrorFromPostgres
              ? 'column "$col" of relation "$table" does not exist'
              : "Could not find the '$col' column of '$table' in the schema cache",
          'details': null,
          'hint': null,
        };
      } else {
        final keys = (req.uri.queryParameters['on_conflict'] ?? 'id').split(',');
        final at = _now();
        for (final r in list) {
          _upsert(table, keys, r, at);
        }
        status = 201;
      }
    } else {
      if (failReads || failReadsOf.contains(table)) {
        req.response.statusCode = 500;
        await req.response.close();
        return;
      }
      var result = List.of(rows(table));
      for (final MapEntry(key: column, value: filters) in req.uri.queryParametersAll.entries) {
        if (const {'select', 'order', 'limit'}.contains(column)) continue;
        // `user_id` füllt am echten Server der Standardwert `auth.uid()`; hier gehört jede Zeile
        // ohne die Spalte dem angemeldeten Konto (wie mit RLS).
        if (column == 'user_id') {
          result = result
              .where((r) => !r.containsKey('user_id') || filters.every((f) => f == 'eq.${r['user_id']}'))
              .toList();
          continue;
        }
        for (final filter in filters) {
          if (column == 'or') {
            result = result.where((r) => _logic('or', filter.substring(1, filter.length - 1), r)).toList();
            continue;
          }
          final op = filter.substring(0, filter.indexOf('.'));
          final value = filter.substring(op.length + 1);
          result = result.where((r) => _matches(r[column], op, value)).toList();
        }
      }
      // Sortiert wie angefragt (`order=synced_at.asc,id.asc`), sonst nach `synced_at`.
      final order = [
        for (final o in (req.uri.queryParameters['order'] ?? 'synced_at.asc').split(','))
          o.substring(0, o.indexOf('.')),
      ];
      result.sort((a, b) {
        for (final c in order) {
          final x = '${a[c]}'.compareTo('${b[c]}');
          if (x != 0) return x;
        }
        return 0;
      });
      final limit = [
        ?int.tryParse(req.uri.queryParameters['limit'] ?? ''),
        ?maxRows,
      ].fold<int?>(null, (m, v) => m == null || v < m ? v : m);
      if (limit != null && result.length > limit) result = result.sublist(0, limit);
      if ((req.headers.value('accept') ?? '').contains('vnd.pgrst.object')) {
        if (result.length == 1) {
          out = result.single;
        } else {
          status = 406;
          out = {'code': 'PGRST116', 'message': 'no rows', 'details': '0 rows', 'hint': null};
        }
      } else {
        out = result;
      }
    }
    final text = out == null ? '' : jsonEncode(out);
    if (req.method == 'GET' && onRead != null) await onRead!(req.uri);
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(text);
    await req.response.close();
  }

  /// Eine Bedingung `a.op.wert,and(…),or(…)` aus einem Filter `or=(…)`.
  static bool _logic(String op, String body, Map<String, Object?> row) {
    final parts = <String>[];
    var depth = 0, quoted = false, start = 0;
    for (var i = 0; i < body.length; i++) {
      final ch = body[i];
      if (ch == '"' && (i == 0 || body[i - 1] != r'')) quoted = !quoted;
      if (quoted) continue;
      if (ch == '(') depth++;
      if (ch == ')') depth--;
      if (ch == ',' && depth == 0) {
        parts.add(body.substring(start, i));
        start = i + 1;
      }
    }
    parts.add(body.substring(start));
    bool eval(String p) {
      for (final l in const ['and', 'or']) {
        if (p.startsWith('$l(')) return _logic(l, p.substring(l.length + 1, p.length - 1), row);
      }
      final column = p.substring(0, p.indexOf('.'));
      final rest = p.substring(column.length + 1);
      final o = rest.substring(0, rest.indexOf('.'));
      var value = rest.substring(o.length + 1);
      if (value.startsWith('"')) value = value.substring(1, value.length - 1).replaceAll(r'\"', '"');
      return _matches(row[column], o, value);
    }

    return op == 'and' ? parts.every(eval) : parts.any(eval);
  }

  /// Vergleicht Zeitstempel als Zeitpunkt, alles andere als Text (wie die Sortierung oben).
  static int _compare(Object? cell, String value) {
    final a = cell is String && cell.contains('T') ? DateTime.tryParse(cell) : null;
    final b = a == null ? null : DateTime.tryParse(value);
    return a != null && b != null ? a.compareTo(b) : '$cell'.compareTo(value);
  }

  /// Die Filter, die die App benutzt: `gte`/`gt`, `eq`, `in.(a,b)` und `or=(…)` (siehe [_logic]).
  static bool _matches(Object? cell, String op, String value) {
    switch (op) {
      case 'gte' || 'gt':
        final c = _compare(cell, value);
        return op == 'gte' ? c >= 0 : c > 0;
      case 'eq':
        return _compare(cell, value) == 0;
      case 'in':
        final list = value.substring(1, value.length - 1).split(',').map((v) => v.replaceAll('"', ''));
        return list.contains('$cell');
      default:
        throw UnsupportedError('Filter $op');
    }
  }

  /// Lädt eine Zeile hoch wie eine ältere App-Version: nur die genannten Spalten, also ohne
  /// `field_times` – die übrigen behalten am Server ihren Wert.
  void put(String table, Map<String, Object?> row) => _upsert(table, ['id'], row, _now());

  static final _groups = {for (final t in syncTables) t.name: t.groups};

  /// Der Trigger `sync_guard` aus `supabase/schema.sql`, Zeile für Zeile nachgebaut.
  void _upsert(String table, List<String> keys, Map<String, Object?> row, String at) {
    final list = rows(table);
    final i = list.indexWhere((r) => keys.every((k) => r[k] == row[k]));
    final groups = _groups[table] ?? const <String, List<String>>{};
    if (i < 0) {
      // Neue Zeile: Unbrauchbare Zeitstempel verfallen wie beim Ändern.
      final add = {...row, 'synced_at': at};
      if (groups.isNotEmpty && knowsFieldTimes && add[fieldTimesColumn] != null && validFieldTimes(add) == null) {
        add[fieldTimesColumn] = null;
      }
      list.add(add);
      return;
    }
    // Spalten, die nicht mitgeschickt werden, behalten ihren Wert (ON CONFLICT DO UPDATE).
    final old = list[i], neu = {...old, ...row};
    final oldAt = DateTime.parse(old['updated_at'] as String), newAt = DateTime.parse(neu['updated_at'] as String);
    final newTimes = groups.isEmpty ? null : validFieldTimes(neu);
    final oldTimes = groups.isEmpty ? null : validFieldTimes(old);
    if (newTimes == null || oldTimes == null) {
      // Wie früher: Ein älterer Stand darf einen neueren nicht überschreiben
      if (newAt.isBefore(oldAt)) return;
      if (groups.isNotEmpty && newTimes == null && newAt.isAtSameMomentAs(oldAt)) return;
      if (groups.isNotEmpty && newTimes == null && knowsFieldTimes) neu[fieldTimesColumn] = null;
    } else {
      // Je Gruppe gewinnt der neuere Wert; Stempel unbekannter Gruppen bleiben (je Schlüssel der neuere).
      final times = unknownGroupTimes(groups, oldTimes, newTimes);
      var won = false;
      for (final MapEntry(key: group, value: columns) in groups.entries) {
        // Fehlt die Gruppe beim Absender (ältere App-Version kennt sie nicht): nicht geändert.
        final n = newTimes[group], o = oldTimes[group] ?? oldAt;
        if (n != null && n.isAfter(o)) {
          won = true;
          times[group] = n;
        } else {
          times[group] = o;
          for (final c in columns) {
            neu[c] = old[c];
          }
        }
      }
      if (!won) return;
      neu[fieldTimesColumn] = encodeFieldTimes(times);
      neu['updated_at'] = (newAt.isAfter(oldAt) ? newAt : oldAt).toIso8601String();
    }
    list[i] = {...neu, 'synced_at': at};
  }
}

/// [Cloud] ohne echtes Supabase: angemeldeter Test-User, Anfragen gehen an [FakeSupabase].
class FakeCloud extends Cloud {
  FakeCloud(String url)
    : _client = SupabaseClient(
        url,
        'sb_publishable_test_key_123',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );

  final SupabaseClient _client;
  bool signedIn = true;

  @override
  bool get ready => true;

  /// Ergebnis des Verbindungstests in der Einrichtung.
  bool reachable = true;

  @override
  Future<Object?> connectionProblem(String url, String key) async => reachable ? null : StateError('nicht erreichbar');

  @override
  SupabaseClient get client => _client;

  /// Kein `Supabase.initialize` – der Client oben zeigt schon auf den nachgebauten Server.
  @override
  Future<void> init(CloudConfig c) async {}

  @override
  Stream<AuthState> get authChanges => const Stream.empty();

  @override
  Future<void> signOut() async => signedIn = false;

  @override
  User? get user => signedIn
      ? const User(id: 'user-1', appMetadata: {}, userMetadata: {}, aud: 'authenticated', createdAt: '2026-01-01')
      : null;
}

/// Verbindung, die der Test ein- und ausschalten kann.
/// [online] ist der Stand beim Start; mit [throws] wirft die Startabfrage (Plugin-Fehler).
class FakeConnectivity implements Connectivity {
  FakeConnectivity({this.online = true, this.throws = false});

  final bool online;
  final bool throws;
  final _c = StreamController<List<ConnectivityResult>>.broadcast();
  void set(bool online) => _c.add([online ? ConnectivityResult.wifi : ConnectivityResult.none]);

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async {
    if (throws) throw Exception('connectivity');
    return [online ? ConnectivityResult.wifi : ConnectivityResult.none];
  }

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => _c.stream;
}
