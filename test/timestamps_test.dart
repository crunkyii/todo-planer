import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo_liste/data/field_merge.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/data/settings_store.dart';
import 'package:todo_liste/data/sql/sql_merge.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/util/dates.dart';

/// Zeitstempel beim Zusammenführen: fehlende Gruppen und Uhren, die nachgehen.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final t0 = DateTime.utc(2026, 11, 18, 10), t1 = t0.add(const Duration(minutes: 1));
  final t2 = t0.add(const Duration(minutes: 2));
  String iso(DateTime d) => d.toIso8601String();

  /// Eine Aufgabe mit Zeitstempeln je Gruppe; [times] überschreibt einzelne, [drop] lässt Gruppen weg.
  Map<String, Object?> task({
    String title = 'Mathe',
    int remind = 0,
    Map<String, DateTime> times = const {},
    Set<String> drop = const {},
  }) {
    final all = {for (final g in tasksTable.groups.keys) g: t0, ...times};
    all.removeWhere((g, _) => drop.contains(g));
    final at = all.values.reduce((a, b) => a.isAfter(b) ? a : b);
    return {
      'id': 'a',
      'title': title,
      'notes': '',
      'category_id': 'k',
      'due_date': '2026-11-18',
      'due_time': null,
      'remind_min': remind,
      'recurrence': null,
      'done': false,
      'done_at': null,
      'created_at': iso(t0),
      'updated_at': iso(at),
      'deleted': false,
      fieldTimesColumn: encodeFieldTimes(all),
    };
  }

  group('Gruppe fehlt beim Absender (ältere App-Version)', () {
    // Handy (neu) stellt die Erinnerung um (t1), der PC (kennt „remind“ nicht) ändert danach
    // den Titel (t2) und schickt ohne Zeitstempel für „remind“ – mit dem alten Wert 0.
    final server = task(remind: 30, times: {'remind': t1});
    final fromOldPc = task(title: 'Physik', remind: 0, times: {'title': t2}, drop: {'remind'});

    test('Server (sync_guard, nachgebaut für die eigene SQL-Datenbank): Erinnerung bleibt', () {
      final merged = guardMerge(tasksTable, server, fromOldPc)!;
      expect(merged['title'], 'Physik');
      expect(merged['remind_min'], 30);
      expect(validFieldTimes(merged)!['remind'], t1);
    });

    test('Gerät (field_merge): Erinnerung bleibt, der neue Titel kommt an', () {
      final r = mergeRemote(tasksTable, server, fromOldPc)!;
      expect(r.row['title'], 'Physik');
      expect(r.row['remind_min'], 30);
      expect(r.ahead, isTrue, reason: 'der Server soll die Erinnerung (wieder) bekommen');
    });
  });

  group('Gruppe, die diese App-Version nicht kennt (DAT05-1, DAT07-1, TSW05-2)', () {
    // Eine neuere App-Version hat die Gruppe „zukunft“ zuletzt geändert (t2), den Titel davor (t1).
    final local = task();
    final remote = task(title: 'Physik', times: {'title': t1, 'zukunft': t2});

    test('Gerät (mergeRemote): Stempel bleibt, Zeitstempel bleiben brauchbar', () {
      final r = mergeRemote(tasksTable, local, remote)!;
      expect(r.row['title'], 'Physik');
      final times = validFieldTimes(r.row);
      expect(times, isNotNull, reason: 'jüngster Stempel muss updated_at bleiben');
      expect(times!['zukunft'], t2);
    });

    test('Gerät (stampLocalChange): Stempel der unbekannten Gruppe bleibt', () {
      final previous = mergeRemote(tasksTable, local, remote)!.row;
      final row = {...previous, 'notes': 'neu'};
      final t3 = t2.add(const Duration(minutes: 1));
      stampLocalChange(tasksTable, row, previous, t3);
      final times = validFieldTimes(row)!;
      expect(times['zukunft'], t2);
      expect(times['notes'], t3);
      expect(times['title'], t1, reason: 'unverändert, behält den echten älteren Stempel');
    });

    test('Server (sync_guard, nachgebaut für die eigene SQL-Datenbank): Stempel bleibt', () {
      final merged = guardMerge(tasksTable, local, remote)!;
      expect(validFieldTimes(merged)!['zukunft'], t2);
    });
  });

  test('validFieldTimes: nur Zeitpunkte mit Zeitzone, wie sync_field_times am Server (TSW04-1)', () {
    Map<String, Object?> row(Object? title) => {
      'updated_at': iso(t1),
      fieldTimesColumn: {'title': title, 'due': iso(t1)},
    };
    expect(validFieldTimes(row(iso(t0))), isNotNull);
    expect(validFieldTimes(row('2026-11-18T10:00:00+00:00')), isNotNull, reason: 'so schreibt der Trigger');
    for (final bad in [null, 20261118, 'now', 'infinity', '2026-11-18T10:00:00', '2026-11-18 10:00:00Z']) {
      expect(validFieldTimes(row(bad)), isNull, reason: '$bad');
    }
  });

  test('nextStamp: jetzt – oder knapp nach dem bisherigen Stand, wenn die Uhr nachgeht', () {
    expect(nextStamp(t1, t0), t1);
    expect(nextStamp(t0, t1), t1.add(const Duration(microseconds: 1)));
    expect(nextStamp(t1, t1), t1.add(const Duration(microseconds: 1)));
  });

  group('Gerät mit falscher Uhr', () {
    late Store store;
    setUp(() async {
      store = Store(LocalDb(NativeDatabase.memory()));
      await store.load();
    });
    tearDown(() async {
      clock = DateTime.now;
      await store.refreshPending();
      await store.db.close();
    });

    test('Gewohnheits-Haken: Stempel nach dem bisherigen Stand, auch wenn die Uhr nachgeht', () async {
      final future = nowUtc().add(const Duration(days: 1));
      await store.applyRemote(habitLogsTable, [
        {'habit_id': 'h', 'day': '2026-11-18', 'done': true, 'updated_at': iso(future)},
      ]);
      expect(store.habitDone('h', '2026-11-18'), isTrue);
      store.toggleHabitDay('h', '2026-11-18');
      final row = (await store.dirtyRows(habitLogsTable)).single;
      expect(DateTime.parse(row['updated_at'] as String).isAfter(future), isTrue);
    });

    test('resend: die nachgesendete Spalte bekommt den Stand + 1 µs, nicht „jetzt“', () async {
      store.ensureDefaultCategories([(name: 'A', color: '#000000', offset: 0)]);
      final t = store.addTask(
        title: 'x',
        categoryId: store.categories.first.id,
        dueDate: today(),
        dueTime: null,
        remind: 15,
        subs: const [],
      );
      final before = t.updatedAt;
      clock = () => DateTime.now().add(const Duration(hours: 1));
      expect(store.resend(tasksTable, 'remind_min'), isTrue);
      await store.flush();
      final row = (await store.dirtyRows(tasksTable)).firstWhere((r) => r['id'] == t.id);
      final times = validFieldTimes(row)!;
      expect(times['remind'], before.add(const Duration(microseconds: 1)));
      expect(DateTime.parse(row['updated_at'] as String), before.add(const Duration(microseconds: 1)));
    });

    test('Einstellungen: Änderung mit nachgehender Uhr ist trotzdem neuer', () async {
      SharedPreferences.resetStatic();
      final later = nowUtc().add(const Duration(days: 1));
      SharedPreferences.setMockInitialValues({'settings.v1': '{"updated_at":"${iso(later)}"}'});
      final s = SettingsStore(await SharedPreferences.getInstance());
      s.update((x) => x.raster = 30);
      expect(s.updatedAt.isAfter(later), isTrue);
    });
  });

  test('validFieldTimes: falsche Typen und kaputte Texte gelten als ohne Zeitstempel', () {
    final at = iso(t0);
    expect(
      validFieldTimes({
        'updated_at': at,
        fieldTimesColumn: {'title': 5},
      }),
      isNull,
    );
    expect(
      validFieldTimes({
        'updated_at': at,
        fieldTimesColumn: {'title': 'kaputt'},
      }),
      isNull,
    );
    expect(validFieldTimes({'updated_at': at, fieldTimesColumn: '{nicht json'}), isNull);
    expect(
      validFieldTimes({
        'updated_at': null,
        fieldTimesColumn: {'title': at},
      }),
      isNull,
    );
    expect(
      validFieldTimes({
        'updated_at': at,
        fieldTimesColumn: {'title': at},
      }),
      {'title': t0},
    );
  });
}
