import 'dart:async';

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

  /// Zeilen von [t] mit `synced_at` ab [since] (alle, wenn `null`), nach `synced_at`
  /// aufsteigend, höchstens [limit].
  Future<List<Map<String, Object?>>> pullSince(TableSpec t, String? since, int limit);

  /// Alle Zeilen von [t], deren [column] einen der Werte [ids] hat.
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
  Future<List<Map<String, Object?>>> pullSince(TableSpec t, String? since, int limit) async {
    var q = _db.from(t.name).select();
    if (since != null) q = q.gte('synced_at', since);
    return (await q.order('synced_at', ascending: true).limit(limit)).cast<Map<String, Object?>>();
  }

  @override
  Future<List<Map<String, Object?>>> rowsWhereIn(TableSpec t, String column, List<String> ids) async =>
      (await _db.from(t.name).select().inFilter(column, ids)).cast<Map<String, Object?>>();

  @override
  Future<Map<String, Object?>?> fetchSettings() => _db.from('settings').select().maybeSingle();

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
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) onPoll();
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
