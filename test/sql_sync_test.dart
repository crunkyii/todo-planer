import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysql_client_plus/exception.dart' show MySQLServerException;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo_liste/data/cloud.dart';
import 'package:todo_liste/data/field_merge.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/data/settings_store.dart';
import 'package:todo_liste/data/sql/sql_backend.dart';
import 'package:todo_liste/data/sql/sql_config.dart';
import 'package:todo_liste/data/sql/sql_dialect.dart' show syncedAtColumn;
import 'package:todo_liste/data/sql/sql_merge.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/data/sync_service.dart';
import 'package:todo_liste/util/dates.dart';

import 'fake_sql.dart';

/// Abgleich mit einer eigenen SQL-Datenbank – gegen [FakeSqlServer], nie gegen einen echten.
/// Dieselben Fälle wie in `sync_test.dart` (dort gegen den nachgebauten `sync_guard`).

SqlConfig _config(SqlKind kind, {String password = 'geheim'}) => SqlConfig(
  kind: kind,
  host: 'db.example.com',
  port: kind.defaultPort,
  database: 'todo',
  user: 'max',
  password: password,
);

class SqlDevice {
  SqlDevice(this.store, this.settings, this.sync);
  final Store store;
  final SettingsStore settings;
  final SyncService sync;

  static Future<SqlDevice> create(FakeSqlServer server, {String password = 'geheim', Duration? poll}) async {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({
      'sync.v1': jsonEncode({
        'mode': 'sql',
        'sql': _config(server.kind, password: password).toJson(),
        'owner': _config(server.kind).owner,
      }),
    });
    final settings = SettingsStore(await SharedPreferences.getInstance());
    final store = Store(LocalDb(NativeDatabase.memory()));
    await store.load();
    final sql = SqlBackend(
      config: () => settings.sql,
      open: server.connect,
      pollEvery: poll ?? const Duration(seconds: 30),
    );
    final sync = SyncService(store: store, settings: settings, cloud: Cloud(), sql: sql);
    store.onLocalChange = () {};
    return SqlDevice(store, settings, sync);
  }

  Future<int> pending() async {
    await store.refreshPending();
    return store.pending;
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 3));

  for (final kind in SqlKind.values) {
    group('${kind.label}:', () {
      late FakeSqlServer server;
      final devices = <SqlDevice>[];

      Future<SqlDevice> device({String password = 'geheim', Duration? poll}) async {
        final d = await SqlDevice.create(server, password: password, poll: poll);
        devices.add(d);
        return d;
      }

      setUp(() {
        server = FakeSqlServer(kind)..setup();
      });

      tearDown(() async {
        for (final d in devices) {
          await d.store.refreshPending();
          await d.sync.sql.close();
          d.sync.dispose();
          await d.store.db.close();
        }
        devices.clear();
      });

      String cat(SqlDevice d) {
        if (d.store.categories.isEmpty) {
          d.store.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
        }
        return d.store.categories.first.id;
      }

      Task add(SqlDevice d, String title) =>
          d.store.addTask(title: title, categoryId: cat(d), dueDate: today(), dueTime: null, subs: const []);

      void edit(SqlDevice d, Task t, {String? title, DateTime? dueDate, int? dueTime, String? notes}) =>
          d.store.updateTask(
            t,
            title: title ?? t.title,
            categoryId: t.categoryId,
            dueDate: dueDate ?? t.dueDate,
            dueTime: dueTime ?? t.dueTime,
            subs: [for (final s in t.subs) (id: s.id, title: s.title)],
            notes: notes,
          );

      Future<(SqlDevice, SqlDevice, Task, Task)> pair() async {
        final a = await device();
        final t = add(a, 'Start');
        await a.sync.sync();
        final b = await device();
        await b.sync.sync();
        await tick();
        return (a, b, t, b.store.taskById(t.id)!);
      }

      Future<void> settle(SqlDevice first, SqlDevice second) async {
        await first.sync.sync();
        await second.sync.sync();
        await first.sync.sync();
      }

      test('Offline anlegen, ändern und löschen – online wird alles hochgeladen', () async {
        final a = await device();
        a.sync.online = false;
        final c = cat(a);
        final keep = a.store.addTask(title: 'bleibt', categoryId: c, dueDate: today(), dueTime: 480, subs: const []);
        final gone = a.store.addTask(title: 'weg', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
        a.store.updateTask(keep, title: 'bleibt (neu)', categoryId: c, dueDate: today(), dueTime: 540, subs: const []);
        a.store.deleteTask(gone);

        await a.sync.sync();
        expect(server.rows('tasks'), isEmpty, reason: 'offline darf nichts hochgeladen werden');

        a.sync.online = true;
        await a.sync.sync();
        expect(await a.pending(), 0);
        expect(server.row('tasks', keep.id)['title'], 'bleibt (neu)');
        expect(server.row('tasks', keep.id)['deleted'], false);
        expect(server.row('tasks', gone.id)['deleted'], true, reason: 'Gelöschtes bleibt als Grabstein');
        expect(server.row('tasks', keep.id)['field_times'], isA<Map<String, Object?>>());
        // In der Datenbank stehen Wahrheitswerte als 0/1 und die Zeitstempel als Text.
        expect(server.tables['tasks']!.first['field_times'], isA<String>());
        expect(server.rows('categories'), hasLength(1));
      });

      test('Zweites Gerät sieht die Änderungen, wiederholter Abgleich erzeugt keine Duplikate', () async {
        final a = await device();
        final t = a.store.addTask(
          title: 'Mathe <S. 12> & "Ü" 🎉 \'; DROP TABLE tasks; --',
          categoryId: cat(a),
          dueDate: today(),
          dueTime: null,
          subs: [(title: 'Teil 1', done: true)],
        );
        a.store.addHabit(name: 'Wasser', color: '#3D9BE9');
        a.store.toggleHabitDay(a.store.habits.single.id, isoDate(today()));
        await a.sync.sync();

        final b = await device();
        await b.sync.sync();
        await b.sync.sync();
        final got = b.store.taskById(t.id)!;
        expect(got.title, 'Mathe <S. 12> & "Ü" 🎉 \'; DROP TABLE tasks; --');
        expect(got.subs.single.done, isTrue);
        expect(b.store.tasks, hasLength(1));
        expect(b.store.categories, hasLength(1));
        expect(b.store.habitDone(b.store.habits.single.id, isoDate(today())), isTrue);
        expect(await b.pending(), 0);
        expect(server.rows('tasks'), hasLength(1));
      });

      test('Konflikt: die neueste Änderung gewinnt auf beiden Geräten', () async {
        final (a, b, t, tb) = await pair();
        edit(a, t, title: 'von A');
        await tick();
        edit(b, tb, title: 'von B');
        await b.sync.sync();
        await a.sync.sync();
        await b.sync.sync();
        expect(server.rows('tasks').single['title'], 'von B');
        expect(a.store.taskById(t.id)!.title, 'von B');
        expect(b.store.taskById(t.id)!.title, 'von B');
        expect(await a.pending(), 0);
      });

      test('Löschen auf einem Gerät kommt auf dem anderen an', () async {
        final (a, b, t, _) = await pair();
        a.store.deleteTask(t);
        await a.sync.sync();
        await b.sync.sync();
        expect(b.store.tasks, isEmpty);
      });

      test('Eine abgelehnte Zeile blockiert die Warteschlange nicht', () async {
        final a = await device();
        final c = cat(a);
        for (final title in ['eins', 'kaputt', 'drei']) {
          a.store.addTask(title: title, categoryId: c, dueDate: today(), dueTime: null, subs: const []);
        }
        server.reject = (table, row) => row['title'] == 'kaputt';
        await a.sync.sync();
        expect(server.rows('tasks').map((r) => r['title']), unorderedEquals(['eins', 'drei']));
        expect(a.sync.rejected, 1);
        expect(await a.pending(), 1);

        server.reject = null;
        await a.sync.sync();
        expect(server.rows('tasks'), hasLength(3));
        expect(a.sync.rejected, 0);
        expect(await a.pending(), 0);
      });

      test('Sehr viele Aufgaben: Abruf über mehrere Seiten verliert nichts', () async {
        final a = await device();
        final c = cat(a);
        for (var i = 0; i < 620; i++) {
          a.store.addTask(title: 'Aufgabe $i', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
        }
        await a.sync.sync();
        expect(server.rows('tasks'), hasLength(620));

        final b = await device();
        await b.sync.sync();
        expect(b.store.tasks, hasLength(620));
        expect(server.calls['select tasks'], greaterThan(2), reason: 'mehr als eine Seite');
      });

      test('Mehr als eine Seite mit demselben synced_at: alles kommt an, der Abruf endet', () async {
        final a = await device();
        final c = cat(a);
        for (var i = 0; i < 1100; i++) {
          a.store.addTask(title: 'Aufgabe $i', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
        }
        await a.sync.sync();
        // Wie eine Sammel-Änderung im SQL-Editor: ein einziges now() für alle Zeilen.
        final at = server.tables['tasks']!.first[syncedAtColumn];
        for (final r in server.tables['tasks']!) {
          r[syncedAtColumn] = at;
        }
        final b = await device();
        await b.sync.sync().timeout(const Duration(seconds: 30));
        expect(b.sync.lastError, isNull);
        expect(b.store.tasks, hasLength(1100));
      });

      test('Einstellungen werden abgeglichen – eine Zeile ohne user_id', () async {
        final a = await device();
        a.settings.update((s) {
          s.theme = 'ozean';
          s.raster = 30;
          s.remind = false;
        });
        await a.sync.sync();
        expect(a.settings.dirty, isFalse);
        expect(server.rows('settings').single, containsPair('id', 1));
        expect(server.rows('settings').single['remind'], false);

        final b = await device();
        await b.sync.sync();
        expect((b.settings.theme, b.settings.raster, b.settings.remind), ('ozean', 30, false));

        // Ein älterer Stand überschreibt die Einstellungen am Server nicht.
        await a.sync.sql.upsertSettings({
          ...a.settings.toRow(),
          'theme': 'alt',
          'updated_at': '2020-01-01T00:00:00.000Z',
        });
        expect(server.rows('settings').single['theme'], 'ozean');
      });

      for (final aFirst in [true, false]) {
        final order = aFirst ? 'A lädt zuerst hoch' : 'B lädt zuerst hoch';

        test('Titel am einen, Datum am anderen Gerät: beide Änderungen bleiben ($order)', () async {
          final (a, b, ta, tb) = await pair();
          final due = addDays(today(), 3);
          edit(a, ta, title: 'Neuer Titel');
          await tick();
          edit(b, tb, dueDate: due, dueTime: 600);
          await settle(aFirst ? a : b, aFirst ? b : a);

          final row = server.row('tasks', ta.id);
          expect((row['title'], row['due_date'], row['due_time']), ('Neuer Titel', isoDate(due), '10:00'));
          for (final d in [a, b]) {
            final t = d.store.taskById(ta.id)!;
            expect((t.title, t.dueDate, t.dueTime), ('Neuer Titel', due, 600));
            expect(await d.pending(), 0);
          }
        });

        test('Dasselbe Feld auf beiden Geräten: der neuere Wert gewinnt ($order)', () async {
          final (a, b, ta, tb) = await pair();
          edit(a, ta, title: 'von A (älter)', notes: 'Notiz von A');
          await tick();
          edit(b, tb, title: 'von B (neuer)');
          await settle(aFirst ? a : b, aFirst ? b : a);

          expect(server.row('tasks', ta.id)['title'], 'von B (neuer)');
          expect(server.row('tasks', ta.id)['notes'], 'Notiz von A');
          for (final d in [a, b]) {
            expect(d.store.taskById(ta.id)!.title, 'von B (neuer)');
            expect(d.store.taskById(ta.id)!.notes, 'Notiz von A');
          }
        });

        test('Löschen gegen Bearbeiten: gelöscht bleibt gelöscht ($order)', () async {
          final (a, b, ta, tb) = await pair();
          a.store.deleteTask(ta);
          await tick();
          edit(b, tb, title: 'noch schnell geändert');
          await settle(aFirst ? a : b, aFirst ? b : a);
          expect(server.row('tasks', ta.id)['deleted'], true);
          expect(server.row('tasks', ta.id)['title'], 'noch schnell geändert');
          expect(a.store.tasks, isEmpty);
          expect(b.store.tasks, isEmpty);
        });
      }

      test('Die Uhr eines Geräts geht nach: seine Änderung gilt trotzdem', () async {
        final a = await device();
        final t = add(a, 'Start');
        clock = () => DateTime.now().subtract(const Duration(hours: 1));
        addTearDown(() => clock = DateTime.now);
        edit(a, t, title: 'mit falscher Uhr');
        await a.sync.sync();
        expect(server.row('tasks', t.id)['title'], 'mit falscher Uhr');
        expect(await a.pending(), 0);
      });

      test('Exakt gleicher Zeitpunkt im selben Feld: Es gilt der Stand, der zuerst am Server war', () async {
        final (a, b, ta, tb) = await pair();
        clock = () => DateTime.now().subtract(const Duration(hours: 1));
        addTearDown(() => clock = DateTime.now);
        edit(a, ta, title: 'von A');
        edit(b, tb, title: 'von B', notes: 'Notiz von B');
        expect(tb.updatedAt, ta.updatedAt);
        await settle(a, b);
        await b.sync.sync();
        expect(server.row('tasks', ta.id)['title'], 'von A');
        for (final d in [a, b]) {
          expect(d.store.taskById(ta.id)!.title, 'von A');
          expect(d.store.taskById(ta.id)!.notes, 'Notiz von B');
          expect(await d.pending(), 0);
        }
      });

      test('Unveränderte Zeile noch einmal hochgeladen: synced_at bleibt', () async {
        final a = await device();
        final t = add(a, 'Start');
        await a.sync.sync();
        final before = server.row('tasks', t.id)['synced_at'];
        final row = server.row('tasks', t.id);
        await a.sync.sql.upsert(tasksTable, [row]);
        expect(server.row('tasks', t.id)['synced_at'], before);
        expect(server.calls['update tasks'], isNull);
      });

      test('Ältere erledigte Aufgaben einzeln nachladen (IN-Abfrage)', () async {
        final a = await device();
        final ids = [add(a, 'eins').id, add(a, 'zwei').id, add(a, 'drei').id];
        await a.sync.sync();
        final got = await a.sync.sql.rowsWhereIn(tasksTable, 'id', ids.sublist(0, 2));
        expect(got.map((r) => r['title']), unorderedEquals(['eins', 'zwei']));
        expect(got.first['done'], isA<bool>());
        expect(await a.sync.sql.rowsWhereIn(tasksTable, 'id', const []), isEmpty);
      });

      test('Ohne Passwort (abgemeldet) wird nichts übertragen', () async {
        final a = await device(password: '');
        add(a, 'x');
        await a.sync.sync();
        expect(server.open, 0);
        expect(server.rows('tasks'), isEmpty);
        expect(await a.pending(), greaterThan(0));
      });

      test('Server nicht erreichbar: die Warteschlange bleibt, später geht alles hoch', () async {
        final a = await device();
        add(a, 'x');
        server.reachable = false;
        await a.sync.sync();
        expect(a.sync.rejected, 0, reason: 'nicht abgelehnt, nur nicht erreicht');
        expect(await a.pending(), greaterThan(0));
        server.reachable = true;
        await a.sync.sync();
        expect(server.rows('tasks'), hasLength(1));
        expect(await a.pending(), 0);
      });

      test('Kein Realtime: alle paar Sekunden nachsehen, nach dem Abmelden nicht mehr', () async {
        // Im Test alle 700 ms statt alle 30 s (die Entprellung wartet 600 ms).
        final a = await device(poll: const Duration(milliseconds: 700));
        final b = await device();
        add(b, 'vom anderen Gerät');
        await b.sync.sync();

        await a.sync.attach();
        expect(a.sync.sql.polling, isTrue);
        expect(a.store.tasks.map((t) => t.title), ['vom anderen Gerät']);
        await a.sync.attach(); // erneutes Anmelden: nur ein Zeitgeber
        add(b, 'noch eine');
        await b.sync.sync();
        // Zeitgeber + Entprellung + Abgleich.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        await a.sync.idle();
        expect(a.store.tasks.map((t) => t.title), containsAll(['vom anderen Gerät', 'noch eine']));

        await a.sync.detach();
        expect(a.sync.sql.polling, isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 700)); // ein schon geplanter Abgleich
        await a.sync.idle();
        final selects = server.calls['select tasks'];
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        expect(server.calls['select tasks'], selects, reason: 'nach dem Abmelden kein Abgleich mehr');
      });

      test('Abmelden, während das Anmelden noch läuft: kein Zeitgeber bleibt übrig', () async {
        final a = await device(poll: const Duration(milliseconds: 700));
        final attaching = a.sync.attach();
        await a.sync.detach();
        await attaching;
        expect(a.sync.active, isFalse);
        expect(a.sync.sql.polling, isFalse);
      });

      test('Verbindung testen legt die Tabellen an – beliebig oft', () async {
        final empty = FakeSqlServer(kind);
        final backend = SqlBackend(config: () => null, open: empty.connect);
        await backend.check(_config(kind));
        await backend.check(_config(kind));
        expect(empty.tables.keys, unorderedEquals([...syncTables.map((t) => t.name), 'settings']));
        expect(empty.open, 0, reason: 'die Test-Verbindung wird wieder geschlossen');

        empty.reachable = false;
        await expectLater(backend.check(_config(kind)), throwsA(isA<SqlConnectError>()));
      });
    });
  }

  group('guardMerge: dieselbe Regel wie sync_guard', () {
    const t0 = '2026-11-18T12:00:00.000Z', t1 = '2026-11-18T12:00:01.000Z', t2 = '2026-11-18T12:00:02.000Z';
    Map<String, Object?> task(String title, String at, {Map<String, String>? times, String due = '2026-11-20'}) => {
      'id': 'a',
      'title': title,
      'due_date': due,
      'updated_at': at,
      fieldTimesColumn: times,
    };
    Map<String, String> all(String at) => {for (final g in tasksTable.groups.keys) g: at};

    test('Ohne Feld-Zeitstempel: ein älterer Stand überschreibt nie einen neueren', () {
      expect(guardMerge(tasksTable, task('neu', t1), task('alt', t0)), isNull);
      final won = guardMerge(tasksTable, task('alt', t0, times: all(t0)), task('neu', t1))!;
      expect(won['title'], 'neu');
      expect(won[fieldTimesColumn], isNull, reason: 'die alten Zeitstempel passen nicht mehr zur Zeile');
    });

    test('Derselbe Stand noch einmal ohne Zeitstempel: nichts ändern', () {
      expect(guardMerge(tasksTable, task('x', t1, times: all(t1)), task('x', t1)), isNull);
    });

    test('Je Gruppe gewinnt der neuere Wert, updated_at ist der neueste', () {
      final old = task('Titel alt', t1, times: {...all(t0), 'title': t1}, due: '2026-11-20');
      final neu = task('Titel ganz alt', t2, times: {...all(t0), 'due': t2}, due: '2026-12-24');
      final m = guardMerge(tasksTable, old, neu)!;
      expect((m['title'], m['due_date'], m['updated_at']), ('Titel alt', '2026-12-24', t2));
      expect((m[fieldTimesColumn] as Map)['title'], t1);
      expect((m[fieldTimesColumn] as Map)['due'], t2);
    });

    test('Nichts Neueres dabei (auch bei gleichem Zeitpunkt): die Zeile bleibt', () {
      final old = task('A', t1, times: all(t1));
      expect(guardMerge(tasksTable, old, task('B', t1, times: all(t1))), isNull);
      expect(guardMerge(tasksTable, old, task('B', t0, times: all(t0))), isNull);
    });

    test('Nicht mitgeschickte Spalten behalten ihren Wert', () {
      final m = guardMerge(tasksTable, {...task('A', t0), 'notes': 'bleibt'}, task('B', t1))!;
      expect(m['notes'], 'bleibt');
    });

    test('Tabellen ohne Gruppen (habit_logs, settings): die ganze Zeile nach updated_at', () {
      Map<String, Object?> log(bool done, String at) => {
        'habit_id': 'h',
        'day': '2026-11-18',
        'done': done,
        'updated_at': at,
      };
      expect(guardMerge(habitLogsTable, log(true, t1), log(false, t0)), isNull);
      expect(guardMerge(habitLogsTable, log(true, t1), log(false, t1))!['done'], false);
      expect(guardMerge(habitLogsTable, log(true, t0), log(false, t1))!['done'], false);
    });
  });

  group('Fehler der eigenen SQL-Datenbank', () {
    test('Nur Zeilenfehler (ungültiger Wert, verletzte Regel) gelten als Fehler einzelner Zeilen', () {
      final b = SqlBackend(config: () => _config(SqlKind.mysql));
      expect(b.isRowError(const MySQLServerException('Check constraint violated', 3819)), isTrue);
      expect(b.isRowError(const MySQLServerException('Duplicate entry', 1062)), isTrue);
      expect(b.isRowError(const MySQLServerException('command denied', 1142)), isFalse);
      expect(b.isRejection(const MySQLServerException('command denied', 1142)), isTrue);
      expect(b.errorCode(const MySQLServerException('x', 3819)), '3819');
    });

    test('Hängt die Verbindung, scheitert die Anfrage nach der Zeitgrenze, die nächste geht wieder', () async {
      var hang = true;
      final server = FakeSqlServer(SqlKind.postgres);
      final b = SqlBackend(
        config: () => _config(SqlKind.postgres),
        open: (c) => hang ? Completer<SqlExecutor>().future : server.connect(c),
        requestTimeout: const Duration(milliseconds: 100),
      );
      await expectLater(b.pullSince(tasksTable, null, 10), throwsA(isA<SqlConnectError>()));
      hang = false;
      server.setup();
      expect(await b.pullSince(tasksTable, null, 10), isEmpty);
      await b.close();
    });
  });
}
