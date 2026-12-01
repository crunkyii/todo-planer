import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cloud.dart';
import 'local_db.dart';

/// Wohin der [SyncService] abgleicht: Supabase oder eine eigene SQL-Datenbank.
///
/// Die Zeilen haben die Form, in der Supabase sie liefert und erwartet: Wahrheitswerte als
/// `true`/`false`, `field_times` als Map, Zeitstempel als ISO-Text. Der Server führt beim
/// Hochladen zusammen (älterer Stand überschreibt nie neueren) und setzt `synced_at` mit
/// seiner eigenen Uhr.
abstract class SyncBackend {
  /// Kann gerade abgeglichen werden (eingerichtet und angemeldet)?
  bool get ready;

  /// Lädt [rows] in [t] hoch – als ein Paket: Alle oder keine.
  Future<void> upsert(TableSpec t, List<Map<String, Object?>> rows);

  /// Zeilen von [t] mit `synced_at` ab [since] (alle, wenn `null`), nach `synced_at` und dann
  /// nach den Schlüsseln aufsteigend, höchstens [limit].
  ///
  /// Mit [after] (die Schlüssel der letzten Zeile der vorigen Seite, die `synced_at` = [since]
  /// hatte) nur die Zeilen danach: `synced_at` > [since] oder gleich und Schlüssel > [after].
  /// So geht es auch weiter, wenn mehr als eine Seite denselben `synced_at` hat (eine
  /// Sammel-Änderung im SQL-Editor bekommt ein einziges `now()`).
  Future<List<Map<String, Object?>>> pullSince(TableSpec t, String? since, int limit, {List<Object?>? after});

  /// Alle Zeilen von [t], deren [column] einen der Werte [ids] hat – vollständig, auch wenn
  /// der Server je Anfrage nur eine begrenzte Zahl Zeilen liefert.
  Future<List<Map<String, Object?>>> rowsWhereIn(TableSpec t, String column, List<String> ids);

  /// Die Einstellungen am Server – oder `null`, wenn es noch keine gibt.
  Future<Map<String, Object?>?> fetchSettings();

  /// Lädt die Einstellungen hoch.
  Future<void> upsertSettings(Map<String, Object?> row);

  /// Meldet Änderungen am Server: [onChange] je geänderte Zeile (Realtime), [onPoll] wenn
  /// ohne Einzelheiten nachgesehen werden soll (nach dem (Neu-)Verbinden bzw. regelmäßig).
  Future<void> listen({
    required void Function(String table, Map<String, Object?> row) onChange,
    required void Function() onPoll,
  });

  /// Hört auf zu melden.
  Future<void> stopListening();

  /// Hat der Server die Zeile(n) abgelehnt? (Sonst – z. B. Netzfehler – bricht der Abgleich ab.)
  bool isRejection(Object error);

  /// Liegt die Ablehnung an einzelnen Zeilen (ungültiger Wert, verletzte Regel – SQLSTATE-Klassen
  /// 22 und 23)? Nur dann lohnt es sich, Zeile für Zeile neu zu senden.
  bool isRowError(Object error);

  /// Der Fehlercode des Servers (SQLSTATE bzw. Nummer), wenn es einen gibt.
  String? errorCode(Object error);
}

/// SQLSTATE-Klasse 22 (ungültiger Wert) oder 23 (verletzte Regel, z. B. CHECK, doppelter Schlüssel).
bool isRowSqlState(String? code) => code != null && (code.startsWith('22') || code.startsWith('23'));

/// Das bisherige Verhalten: Supabase (PostgREST), Zusammenführen im Trigger `sync_guard`.
class SupabaseBackend implements SyncBackend {
  SupabaseBackend(this.cloud);

  final Cloud cloud;
  RealtimeChannel? _channel;

  SupabaseClient get _db => cloud.client;

  @override
  bool get ready => cloud.ready && cloud.user != null;

  @override
  Future<void> upsert(TableSpec t, List<Map<String, Object?>> rows) =>
      _db.from(t.name).upsert(rows.length == 1 ? rows.single : rows, onConflict: t.keys.join(','));

  @override
  Future<List<Map<String, Object?>>> pullSince(TableSpec t, String? since, int limit, {List<Object?>? after}) async {
    var q = _db.from(t.name).select();
    if (since != null) {
      final s = _quote(since);
      q = after == null
          ? q.gte('synced_at', since)
          : q.or('synced_at.gt.$s,and(synced_at.eq.$s,${_keysAfter(t.keys, after)})');
    }
    var o = q.order('synced_at', ascending: true);
    for (final k in t.keys) {
      o = o.order(k, ascending: true);
    }
    return (await o.limit(limit)).cast<Map<String, Object?>>();
  }

  /// Bedingung „Schlüssel nach [values]“ für einen Filter von PostgREST (auch bei zwei Spalten).
  static String _keysAfter(List<String> keys, List<Object?> values, [int i = 0]) {
    final k = keys[i], v = _quote(values[i]);
    if (i == keys.length - 1) return '$k.gt.$v';
    return 'or($k.gt.$v,and($k.eq.$v,${_keysAfter(keys, values, i + 1)}))';
  }

  /// Wert in einem Filter von PostgREST: in Anführungszeichen (Punkt, Doppelpunkt, Komma).
  static String _quote(Object? v) => '"${'$v'.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  /// So viele Zeilen je Anfrage beim Nachladen – wie die Voreinstellung „Max Rows“ von Supabase.
  /// Mehr liefert der Server ohnehin nicht; darüber wird nach `id` weitergeblättert.
  static const _rowsPage = 1000;

  @override
  Future<List<Map<String, Object?>>> rowsWhereIn(TableSpec t, String column, List<String> ids) async {
    final out = <Map<String, Object?>>[];
    String? after;
    while (true) {
      var q = _db.from(t.name).select().inFilter(column, ids);
      if (after != null) q = q.gt('id', after);
      final page = (await q.order('id', ascending: true).limit(_rowsPage)).cast<Map<String, Object?>>();
      out.addAll(page);
      // Je ID höchstens eine Zeile: Die erste Seite ist schon alles. Sonst weiter bis zu einer
      // leeren Seite – „Max Rows“ kann auch kleiner eingestellt sein als [_rowsPage].
      if (page.isEmpty || column == 'id') return out;
      after = page.last['id'] as String;
    }
  }

  /// Eigens nach `user_id` gefiltert: sonst sicherte allein die RLS-Regel, dass höchstens eine
  /// Zeile kommt, und `maybeSingle` ließe bei falsch eingerichteter Datenbank jeden Abgleich scheitern.
  @override
  Future<Map<String, Object?>?> fetchSettings() =>
      _db.from('settings').select().eq('user_id', cloud.user!.id).maybeSingle();

  @override
  Future<void> upsertSettings(Map<String, Object?> row) => _db.from('settings').upsert(row, onConflict: 'user_id');

  @override
  Future<void> listen({
    required void Function(String table, Map<String, Object?> row) onChange,
    required void Function() onPoll,
  }) async {
    await _channel?.unsubscribe();
    _channel = _db
        .channel('todo-sync')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          callback: (c) => onChange(c.table, c.newRecord),
        )
        // Nach jedem (Neu-)Verbinden des Kanals nachholen, was in der Zwischenzeit passiert ist.
        .subscribe((status, error) {
          if (status == RealtimeSubscribeStatus.subscribed) onPoll();
          // Ohne Abo kommen Änderungen anderer Geräte erst beim nächsten Abgleich – wenigstens ins Log.
          if (status == RealtimeSubscribeStatus.channelError || status == RealtimeSubscribeStatus.timedOut) {
            debugPrint('Realtime: ${status.name} ${error.runtimeType}');
          }
        });
  }

  @override
  Future<void> stopListening() async {
    final ch = _channel;
    _channel = null;
    if (ch != null && cloud.ready) await _db.removeChannel(ch);
  }

  @override
  bool isRejection(Object error) => error is PostgrestException;

  @override
  bool isRowError(Object error) => error is PostgrestException && isRowSqlState(error.code);

  @override
  String? errorCode(Object error) => error is PostgrestException ? error.code : null;
}
