import '../field_merge.dart';
import '../local_db.dart';

/// Was der Trigger `sync_guard` in `supabase/schema.sql` beim Hochladen tut – für die eigene
/// SQL-Datenbank in der App: [old] ist die gesperrte Zeile am Server, [incoming] die
/// hochgeladene. Gibt die Zeile zurück, die geschrieben werden soll, oder `null`, wenn die Zeile
/// bleibt, wie sie ist (dann ändert sich auch `synced_at` nicht).
///
/// Dieselbe Regel wie dort und in `field_merge.dart`: Ein älterer Stand überschreibt nie einen
/// neueren; mit brauchbaren Zeitstempeln je Feld-Gruppe gewinnt je Gruppe der neuere Wert.
Map<String, Object?>? guardMerge(TableSpec t, Map<String, Object?> old, Map<String, Object?> incoming) {
  // Spalten, die nicht mitgeschickt werden, behalten ihren Wert (wie ON CONFLICT DO UPDATE).
  final neu = {...old, ...incoming};
  final groups = t.groups;
  final oldAt = DateTime.parse(old['updated_at'] as String), newAt = DateTime.parse(neu['updated_at'] as String);
  final newTimes = groups.isEmpty ? null : validFieldTimes(neu);
  final oldTimes = groups.isEmpty ? null : validFieldTimes(old);
  if (newTimes == null || oldTimes == null) {
    // Wie früher: Ein älterer Stand darf einen neueren nicht überschreiben.
    if (newAt.isBefore(oldAt)) return null;
    // Derselbe Stand noch einmal, aber ohne Zeitstempel je Feld: nichts ändern, sonst gingen
    // die vorhandenen Zeitstempel verloren.
    if (groups.isNotEmpty && newTimes == null && newAt.isAtSameMomentAs(oldAt)) return null;
    // Die neue Zeile gilt als Ganzes; passen ihre Zeitstempel nicht zu ihr, verfallen sie.
    if (groups.isNotEmpty && newTimes == null) neu[fieldTimesColumn] = null;
    return neu;
  }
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
  if (!won) return null;
  neu[fieldTimesColumn] = encodeFieldTimes(times);
  neu['updated_at'] = (newAt.isAfter(oldAt) ? newAt : oldAt).toIso8601String();
  return neu;
}
