import 'dart:convert';

import 'local_db.dart';

/// Feldweises Zusammenführen: Zwei Geräte haben dieselbe Zeile geändert.
///
/// Jede Zeile merkt sich in der Spalte `field_times` je Feld-Gruppe (siehe [TableSpec.groups]),
/// wann sie zuletzt geändert wurde. Beim Abgleich gewinnt je Gruppe der neuere Wert – so
/// bleiben der neue Titel vom Handy und das neue Datum vom PC beide erhalten.
///
/// Dieselbe Regel steht im Trigger `sync_guard` in `supabase/schema.sql` – beide Stellen
/// gemeinsam ändern (`test/fake_supabase.dart` bildet den Trigger für die Tests nach).

/// Name der Spalte mit den Zeitstempeln je Feld-Gruppe.
const fieldTimesColumn = 'field_times';

/// Zeitstempel einer lokalen Änderung: [now] – oder knapp nach dem bisherigen Stand [before],
/// wenn die Uhr des Geräts nachgeht (oder ein anderes Gerät mit vorgehender Uhr zuletzt
/// geändert hat). Sonst verwürfe der Server die Änderung als älter, und sie verlöre gegen den
/// Wert, den sie gerade ersetzt. Gilt auch für Tabellen ohne Feld-Gruppen und die Einstellungen.
DateTime nextStamp(DateTime now, DateTime before) =>
    now.isAfter(before) ? now : before.toUtc().add(const Duration(microseconds: 1));

DateTime _time(Object? v) => DateTime.parse(v as String).toUtc();

/// Wie [_time], aber `null` statt eines Wurfs, wenn der Wert kein Text ist.
DateTime? _timeOrNull(Object? v) => v is String ? _time(v) : null;

/// Ein Zeitstempel je Gruppe, wie die App und der Server ihn schreiben: ISO 8601 mit Zeitzone.
/// Dieselbe Regel steht in `sync_field_times` (`supabase/schema.sql`); eine Zeit ohne Zone
/// läse das Gerät als Ortszeit, der Server als UTC. `null`, wenn der Wert nicht so aussieht.
final _stampFormat = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}(:?\d{2})?)$');

DateTime? _stampOrNull(Object? v) => v is String && _stampFormat.hasMatch(v) ? _time(v) : null;

/// Die Zeitstempel je Gruppe einer Zeile – oder `null`, wenn sie keine brauchbaren hat. Dann
/// gilt für diese Zeile wie früher: Die ganze Zeile mit dem neueren `updated_at` gewinnt.
///
/// Brauchbar heißt: Der jüngste Zeitstempel ist genau `updated_at`. Eine alte App-Version
/// kennt die Spalte nicht und ändert nur `updated_at` – daran erkennt man, dass die
/// Zeitstempel nicht mehr zu den Werten passen. (In der lokalen Datenbank steht die Spalte
/// als JSON-Text, vom Server kommt sie als Map.)
Map<String, DateTime>? validFieldTimes(Map<String, Object?> row) {
  try {
    final raw = decodeFieldTimes(row[fieldTimesColumn]);
    if (raw is! Map || raw.isEmpty) return null;
    final times = <String, DateTime>{};
    for (final e in raw.entries) {
      final (key, time) = (e.key, _stampOrNull(e.value));
      if (key is! String || time == null) return null;
      times[key] = time;
    }
    final updated = _timeOrNull(row['updated_at']);
    if (updated == null) return null;
    final latest = times.values.reduce((a, b) => a.isAfter(b) ? a : b);
    return latest.isAtSameMomentAs(updated) ? times : null;
  } on FormatException {
    return null; // unlesbar: wie eine Zeile ohne Zeitstempel behandeln
  }
}

/// Der Inhalt der Spalte als JSON-Wert: lokal steht er als Text, vom Server kommt er fertig.
Object? decodeFieldTimes(Object? value) => value is String ? jsonDecode(value) : value;

/// Zeitstempel in der Form, in der sie gespeichert und hochgeladen werden.
Map<String, String> encodeFieldTimes(Map<String, DateTime> times) => {
  for (final e in times.entries) e.key: e.value.toUtc().toIso8601String(),
};

/// Zeitstempel von Gruppen, die diese App-Version nicht kennt (eine neuere hat sie angelegt):
/// je Schlüssel der neuere aus [a] und [b]. Sie bleiben beim Zusammenführen und Stempeln
/// erhalten – sonst ginge der Stempel verloren, und der jüngste Zeitstempel wäre nicht mehr
/// `updated_at` (die Zeile gälte dann als „ohne brauchbare Zeitstempel“).
Map<String, DateTime> unknownGroupTimes(
  Map<String, List<String>> groups,
  Map<String, DateTime>? a, [
  Map<String, DateTime>? b,
]) {
  final out = <String, DateTime>{};
  for (final m in [?a, ?b]) {
    for (final MapEntry(:key, :value) in m.entries) {
      if (groups.containsKey(key)) continue;
      final o = out[key];
      if (o == null || value.isAfter(o)) out[key] = value;
    }
  }
  return out;
}

/// Führt die Server-Zeile [remote] in die lokale Zeile [local] ein.
///
/// [remote] muss dieselbe Schreibweise der Werte haben wie [local] (über das Modell gelesen).
/// Gibt `null` zurück, wenn [remote] nichts Neues bringt. Sonst die zusammengeführte Zeile
/// und ob sie etwas enthält, das der Server noch nicht hat ([ahead]) – dann muss sie (wieder)
/// hochgeladen werden.
({Map<String, Object?> row, bool ahead})? mergeRemote(
  TableSpec t,
  Map<String, Object?> local,
  Map<String, Object?> remote,
) {
  final localAt = _time(local['updated_at']), remoteAt = _time(remote['updated_at']);
  final localTimes = validFieldTimes(local), remoteTimes = validFieldTimes(remote);
  if (t.groups.isEmpty || localTimes == null || remoteTimes == null) {
    // Wie früher: ganze Zeile, der neuere Stand gewinnt.
    if (!remoteAt.isAfter(localAt)) return null;
    final row = {for (final k in t.columns.keys) k: remote[k]};
    if (t.groups.isNotEmpty) row[fieldTimesColumn] = remoteTimes == null ? null : encodeFieldTimes(remoteTimes);
    return (row: row, ahead: false);
  }
  final row = {for (final k in t.columns.keys) k: local[k]};
  final times = unknownGroupTimes(t.groups, localTimes, remoteTimes);
  var won = false, ahead = false;
  for (final MapEntry(key: group, value: columns) in t.groups.entries) {
    final l = localTimes[group] ?? localAt, r = remoteTimes[group];
    if (r == null) {
      // Der Server kennt für die Gruppe keinen Zeitstempel (Zeile einer älteren App-Version):
      // nicht geändert. Weicht der Wert hier ab, geht er (wieder) hoch.
      times[group] = l;
      if (columns.any((c) => local[c] != remote[c])) ahead = true;
      continue;
    }
    // Bei exakt gleichem Zeitstempel und verschiedenem Wert gilt der Stand am Server (der
    // zuerst dort war) – sonst behielte jedes Gerät für immer seinen eigenen Wert.
    final tie = l.isAtSameMomentAs(r) && columns.any((c) => local[c] != remote[c]);
    if (r.isAfter(l) || tie) {
      won = true;
      for (final c in columns) {
        row[c] = remote[c];
      }
    } else if (l.isAfter(r)) {
      ahead = true;
    }
    times[group] = r.isAfter(l) ? r : l;
  }
  if (!won) return null;
  row['updated_at'] = (remoteAt.isAfter(localAt) ? remoteAt : localAt).toIso8601String();
  row[fieldTimesColumn] = encodeFieldTimes(times);
  return (row: row, ahead: ahead);
}

/// Stempelt eine lokal geänderte Zeile: Gruppen, deren Werte sich gegenüber [previous]
/// geändert haben, bekommen [now]; die übrigen behalten ihren Zeitstempel. Hat sich gar
/// nichts geändert, bleibt auch `updated_at`, wie es war – es ist immer der jüngste
/// Zeitstempel. Gibt das (neue) `updated_at` zurück.
///
/// Geht die Uhr des Geräts nach, bekommt die Änderung trotzdem einen Zeitstempel knapp nach
/// dem bisherigen Stand der Zeile – sonst verlöre sie gegen den Wert, den sie gerade ersetzt.
///
/// Voraussetzungen: Bei einer neuen Zeile ([previous] `null`) setzt die Funktion nur
/// `field_times` – `row['updated_at']` muss der Aufrufer schon auf [now] gesetzt haben.
/// [row] wird verändert (`updated_at`, `field_times`).
DateTime stampLocalChange(TableSpec t, Map<String, Object?> row, Map<String, Object?>? previous, DateTime now) {
  if (t.groups.isEmpty) return now;
  if (previous == null) {
    row[fieldTimesColumn] = encodeFieldTimes({for (final g in t.groups.keys) g: now});
    return now;
  }
  final before = _time(previous['updated_at']);
  final stamp = nextStamp(now, before);
  final old = validFieldTimes(previous);
  final times = unknownGroupTimes(t.groups, old);
  var changed = false;
  for (final MapEntry(key: group, value: columns) in t.groups.entries) {
    final differs = columns.any((c) => previous[c] != row[c]);
    changed = changed || differs;
    times[group] = differs ? stamp : (old?[group] ?? before);
  }
  final at = changed ? stamp : before;
  row['updated_at'] = at.toIso8601String();
  row[fieldTimesColumn] = encodeFieldTimes(times);
  return at;
}
