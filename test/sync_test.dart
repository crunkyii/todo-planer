import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/data/settings_store.dart';
import 'package:todo_liste/data/sql/sql_config.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/data/sync_service.dart';
import 'package:todo_liste/util/dates.dart';

import 'fake_supabase.dart';

/// Lokale Datenbank, bei der das Speichern vom Server in [failOnce] einmal scheitert.
class FlakyDb extends LocalDb {
  FlakyDb() : super(NativeDatabase.memory());
  String? failOnce;

  @override
  Future<void> putAll(TableSpec t, Iterable<Map<String, Object?>> rows, {required bool dirty}) {
    if (t.name != failOnce) return super.putAll(t, rows, dirty: dirty);
    failOnce = null;
    return Future.error(StateError('Datenbank gesperrt'));
  }
}

/// Ein „Gerät“: eigene lokale Datenbank, eigene Einstellungen, eigener Sync.
class Device {
  Device(this.store, this.settings, this.sync);
  final Store store;
  final SettingsStore settings;
  final SyncService sync;

  static Future<Device> create(
    FakeSupabase server, {
    LocalDb? db,
    String mode = 'cloud',
    Duration requestTimeout = const Duration(seconds: 30),
    String? owner = testOwner,
    Connectivity? connectivity,
  }) async {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({
      'sync.v1': jsonEncode({'mode': mode, 'url': server.url, 'key': 'k', 'owner': owner}),
    });
    final settings = SettingsStore(await SharedPreferences.getInstance());
    final store = Store(db ?? LocalDb(NativeDatabase.memory()));
    await store.load();
    final sync = SyncService(
      store: store,
      settings: settings,
      cloud: FakeCloud(server.url),
      requestTimeout: requestTimeout,
      connectivity: connectivity,
    );
    store.onLocalChange = () {};
    return Device(store, settings, sync);
  }

  Future<int> pending() async {
    await store.refreshPending();
    return store.pending;
  }

  /// Besitzer der lokalen Daten: das Konto von [FakeCloud] am nachgebauten Server.
  static const testOwner = 'localhost|user-1';
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeSupabase server;
  final devices = <Device>[];

  Future<Device> device({
    LocalDb? db,
    String mode = 'cloud',
    Duration requestTimeout = const Duration(seconds: 30),
    String? owner = Device.testOwner,
    Connectivity? connectivity,
  }) async {
    final d = await Device.create(
      server,
      db: db,
      mode: mode,
      requestTimeout: requestTimeout,
      owner: owner,
      connectivity: connectivity,
    );
    devices.add(d);
    return d;
  }

  setUp(() async => server = await FakeSupabase.start());

  tearDown(() async {
    final dbs = <LocalDb>{};
    for (final d in devices) {
      await d.store.refreshPending();
      d.sync.dispose();
      dbs.add(d.store.db);
    }
    for (final db in dbs) {
      await db.close();
    }
    devices.clear();
    await server.stop();
  });

  Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 3));

  String cat(Device d) {
    if (d.store.categories.isEmpty) {
      d.store.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
    }
    return d.store.categories.first.id;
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
    expect(await a.pending(), greaterThan(0));

    a.sync.online = true;
    await a.sync.sync();
    expect(await a.pending(), 0);
    final tasks = {for (final r in server.rows('tasks')) r['id']: r};
    expect(tasks[keep.id]!['title'], 'bleibt (neu)');
    expect(tasks[keep.id]!['deleted'], false);
    expect(tasks[gone.id]!['deleted'], true, reason: 'Gelöschtes bleibt als Grabstein');
    expect(server.rows('categories'), hasLength(1));
  });

  test('Zweites Gerät sieht die Änderungen, wiederholter Abgleich erzeugt keine Duplikate', () async {
    final a = await device();
    final t = a.store.addTask(
      title: 'Mathe <S. 12> & "Ü" 🎉',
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
    expect(got.title, 'Mathe <S. 12> & "Ü" 🎉');
    expect(got.subs.single.done, isTrue);
    expect(b.store.tasks, hasLength(1));
    expect(b.store.categories, hasLength(1));
    expect(b.store.habitDone(b.store.habits.single.id, isoDate(today())), isTrue);
    expect(await b.pending(), 0, reason: 'heruntergeladene Zeilen sind nicht „offen“');
    expect(server.rows('tasks'), hasLength(1));
  });

  test('Konflikt: die neueste Änderung gewinnt auf beiden Geräten', () async {
    final a = await device();
    final t = a.store.addTask(title: 'Start', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
    await a.sync.sync();
    final b = await device();
    await b.sync.sync();
    final tb = b.store.taskById(t.id)!;

    // A ändert zuerst (offline), B ändert danach – B ist neuer.
    a.store.updateTask(t, title: 'von A', categoryId: t.categoryId, dueDate: t.dueDate, dueTime: null, subs: const []);
    await tick();
    b.store.updateTask(tb, title: 'von B', categoryId: t.categoryId, dueDate: t.dueDate, dueTime: null, subs: const []);

    // B lädt zuerst hoch, dann kommt A mit dem älteren Stand.
    await b.sync.sync();
    await a.sync.sync();
    await b.sync.sync();
    expect(server.rows('tasks').single['title'], 'von B');
    expect(a.store.taskById(t.id)!.title, 'von B');
    expect(b.store.taskById(t.id)!.title, 'von B');
    expect(await a.pending(), 0);
  });

  test('Löschen auf einem Gerät kommt auf dem anderen an', () async {
    final a = await device();
    final t = a.store.addTask(title: 'x', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
    await a.sync.sync();
    final b = await device();
    await b.sync.sync();
    expect(b.store.tasks, hasLength(1));

    await tick();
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
    expect(a.sync.rejectedCode, '23514');
    expect(a.sync.lastError, isNull, reason: 'einzelne abgelehnte Zeilen sind kein gescheiterter Abgleich');
    expect(await a.pending(), 1);

    // Sobald der Server die Zeile annimmt, geht auch sie durch.
    server.reject = null;
    await a.sync.sync();
    expect(server.rows('tasks'), hasLength(3));
    expect(a.sync.rejected, 0);
    expect(await a.pending(), 0);
  });

  test('Fehler, der alle Zeilen trifft (keine Rechte): kein Einzelversand, der Fehler wird gemerkt', () async {
    final a = await device();
    final c = cat(a);
    for (final title in ['eins', 'zwei', 'drei']) {
      a.store.addTask(title: title, categoryId: c, dueDate: today(), dueTime: null, subs: const []);
    }
    server
      ..rejectCode = '42501'
      ..reject = (table, row) => true;
    await a.sync.sync();
    expect(server.calls['POST categories'], 1, reason: 'nicht Zeile für Zeile neu senden');
    expect(server.calls['POST tasks'], isNull, reason: 'der Abgleich bricht ab');
    expect(a.sync.lastError, isA<Object>());
    expect(a.sync.rejected, 0);

    server.reject = null;
    await a.sync.sync();
    expect(a.sync.lastError, isNull);
    expect(server.rows('tasks'), hasLength(3));
  });

  group('Schreibfehler in späteren Paketen', () {
    List<Task> many(Device d, int n) => [
      for (var i = 0; i < n; i++)
        d.store.addTask(title: 'T$i', categoryId: cat(d), dueDate: today(), dueTime: null, subs: const []),
    ];

    test('Abbruch nach dem ersten von drei Paketen: der Rest bleibt vorgemerkt, nichts doppelt', () async {
      final a = await device();
      many(a, 450);
      server.failWritesAfter['tasks'] = 1;
      await a.sync.sync();
      expect(a.sync.lastError, isNotNull);
      expect(server.rows('tasks'), hasLength(200));
      expect(await a.pending(), 250);
      expect(a.sync.rejected, 0, reason: 'kein Zeilenfehler');

      server.failWritesAfter.clear();
      await a.sync.sync();
      expect(a.sync.lastError, isNull);
      expect(server.rows('tasks').map((r) => r['id']).toSet(), hasLength(450));
      expect(await a.pending(), 0);
    });

    test('Abgelehnte Zeile im zweiten Paket: nur sie bleibt liegen', () async {
      final a = await device();
      many(a, 450);
      server.reject = (table, row) => row['title'] == 'T300';
      await a.sync.sync();
      expect(server.rows('tasks'), hasLength(449));
      expect((a.sync.rejected, a.sync.lastError), (1, null));
      expect(await a.pending(), 1);
    });

    test('Einstellungen mit einem anderen Fehler als CHECK: kein zweiter Versuch ohne Sprache, Fehler gemerkt', () async {
      final a = await device();
      a.settings.update((s) => s.theme = 'ozean');
      server
        ..rejectCode = '42501'
        ..reject = (table, row) => table == 'settings';
      await a.sync.sync();
      expect(a.sync.lastError, isNotNull);
      expect(server.calls['POST settings'], 1);
      expect(a.settings.dirty, isTrue);

      server.reject = null;
      await a.sync.sync();
      expect(a.settings.dirty, isFalse);
      expect(server.rows('settings').single['theme'], 'ozean');
    });

    test('Einstellungen: scheitert auch das Senden ohne Sprache, bleibt alles vorgemerkt', () async {
      final a = await device();
      a.settings.update((s) => s.theme = 'ozean');
      server.reject = (table, row) => table == 'settings';
      await a.sync.sync();
      expect(a.sync.lastError, isNotNull);
      expect(server.calls['POST settings'], 2);
      expect(a.settings.dirty, isTrue);
    });
  });

  group('Zusammenspiel gleichzeitiger Abgleiche', () {
    test('Abgleich während eines laufenden: genau ein Folge-Abgleich, idle wartet auch auf ihn', () async {
      final a = await device();
      final c = cat(a);
      await a.sync.sync();
      server
        ..calls.clear()
        ..stall = const Duration(milliseconds: 10);
      final first = a.sync.sync();
      // Während des Abgleichs ändert sich etwas und es wird zweimal nachgefragt.
      final t = a.store.addTask(title: 'währenddessen', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
      // Diese beiden warten auch auf den Folge-Abgleich, darum erst nach `first` abwarten.
      final again = [a.sync.sync(), a.sync.sync()];
      await first;
      expect(a.sync.syncing, isTrue, reason: 'der Folge-Abgleich läuft schon');
      await Future.wait(again);
      await a.sync.idle();
      server.stall = null;
      expect(a.sync.syncing, isFalse);
      expect(server.calls['GET settings'], 2, reason: 'erster Abgleich und genau ein Folge-Abgleich');
      expect(server.rows('tasks').firstWhere((r) => r['id'] == t.id)['title'], 'währenddessen');
      expect(await a.pending(), 0);
    });

    test('Wieder online mit wartenden Änderungen: erst BackOnline, nach dem Abgleich AllSynced', () async {
      final conn = FakeConnectivity();
      final a = await device(connectivity: conn);
      await a.sync.start();
      a.sync.active = true;
      final c = cat(a);
      await a.sync.sync();
      final events = <SyncEvent>[];
      final sub = a.sync.events.listen(events.add);
      conn.set(false);
      await tick();
      a.store.addTask(title: 'offline', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
      await a.store.refreshPending();
      conn.set(true);
      await tick();
      await a.sync.idle();
      await tick();
      expect(events.map((e) => e.runtimeType), [WentOffline, BackOnline, AllSynced]);
      expect(events.whereType<BackOnline>().single.pending, 1);
      expect(server.rows('tasks').single['title'], 'offline');
      await sub.cancel();
    });
  });

  test('Server antwortet nicht: Zeitgrenze, der Fehler wird gemerkt, später geht alles hoch', () async {
    final a = await device(requestTimeout: const Duration(seconds: 2));
    a.store.addTask(title: 'x', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
    server.stall = const Duration(seconds: 8);
    // Kürzer als der Server hängt: Nur die Zeitgrenze kann den Abgleich beendet haben.
    await a.sync.sync().timeout(const Duration(seconds: 6));
    expect(a.sync.syncing, isFalse);
    expect(a.sync.lastError, isA<TimeoutException>());
    server.stall = null;
    await a.sync.sync();
    expect(a.sync.lastError, isNull);
    expect(server.rows('tasks').map((r) => r['title']), ['x']);
  });

  test('Nach einem Fehler: nächster Versuch mit wachsendem Abstand', () {
    expect([for (var i = 1; i <= 7; i++) SyncService.retryDelay(i).inSeconds], [15, 30, 60, 120, 240, 300, 300]);
  });

  test('Lokale Daten eines anderen Kontos werden nicht abgeglichen', () async {
    for (final owner in ['localhost|anderes-konto', null, SettingsStore.unknownOwner]) {
      final a = await device(owner: owner);
      a.store.addTask(title: 'fremd', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
      await a.sync.sync();
      expect(server.rows('tasks'), isEmpty, reason: 'Besitzer $owner');
      expect(a.sync.canLoadOlder, isFalse);
    }
    final b = await device();
    b.store.addTask(title: 'eigen', categoryId: cat(b), dueDate: today(), dueTime: null, subs: const []);
    await b.sync.sync();
    expect(server.rows('tasks').map((r) => r['title']), ['eigen']);
  });

  test('detach: was die Sitzung über den Server gelernt hat, gilt für die nächste nicht', () async {
    server.unknownColumns.add('remind_min');
    final a = await device();
    final events = <SyncEvent>[];
    final sub = a.sync.events.listen(events.add);
    final c = a.store.categoryById(cat(a))!;
    a.store.updateCategory(c, name: c.name, color: c.color, offset: c.offset, remind: 45);
    await a.sync.sync();
    server
      ..rejectCode = '42501'
      ..reject = (table, row) => true;
    a.store.updateCategory(c, name: 'neu', color: c.color, offset: c.offset);
    await a.sync.sync();
    await tick();
    expect(events.whereType<SchemaOutdated>(), hasLength(1));
    expect(a.sync.lastError, isNotNull);

    await a.sync.detach();
    expect(a.sync.lastError, isNull);
    expect(a.sync.rejected, 0);
    server.reject = null;
    final posts = server.calls['POST categories']!;
    await a.sync.sync();
    await tick();
    await sub.cancel();
    expect(
      server.calls['POST categories']! - posts,
      greaterThanOrEqualTo(2),
      reason: 'erst wieder mit remind_min versucht',
    );
    expect(events.whereType<SchemaOutdated>(), hasLength(2), reason: 'Hinweis gilt wieder für die neue Sitzung');
  });

  test('Schema-Hinweis, bevor jemand zuhört: kommt beim ersten Zuhörer an', () async {
    server.unknownColumns.add('remind_min');
    final a = await device();
    final c = a.store.categoryById(cat(a))!;
    a.store.updateCategory(c, name: c.name, color: c.color, offset: c.offset, remind: 45);
    await a.sync.sync();
    final events = <SyncEvent>[];
    final sub = a.sync.events.listen(events.add);
    await tick();
    expect(events.whereType<SchemaOutdated>(), hasLength(1));
    await a.sync.sync();
    await tick();
    await sub.cancel();
    expect(events.whereType<SchemaOutdated>(), hasLength(1), reason: 'nur einmal je Sitzung');
  });

  test('Neu verbinden mit demselben Server behält die Vermerke fehlender Spalten, ein anderer nicht', () async {
    final a = await device();
    await a.settings.addUnsent('tasks.remind_min');
    await a.settings.setCloud(CloudConfig(server.url, 'k'));
    expect(a.settings.unsent, {'tasks.remind_min'});
    await a.settings.setCloud(const CloudConfig('https://anders.supabase.co', 'k'));
    expect(a.settings.unsent, isEmpty);

    // Eigene SQL-Datenbank: dasselbe je Datenbank und Benutzer.
    const db = SqlConfig(kind: SqlKind.postgres, host: 'h', port: 5432, database: 'd', user: 'max', password: 'p');
    await a.settings.setSql(db);
    await a.settings.addUnsent('tasks.remind_min');
    await a.settings.setSql(db);
    expect(a.settings.unsent, {'tasks.remind_min'});
    await a.settings.setSql(
      const SqlConfig(kind: SqlKind.postgres, host: 'h', port: 5432, database: 'd', user: 'eva', password: 'p'),
    );
    expect(a.settings.unsent, isEmpty);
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
    expect(server.calls['GET tasks'], greaterThan(1), reason: 'mehr als eine Seite');
  });

  test('Mehr als eine Seite mit demselben synced_at (Sammel-Änderung): alles kommt an, der Abruf endet', () async {
    final now = nowUtc();
    final c = newId();
    server.seed('tasks', [
      for (var i = 0; i < 1200; i++)
        Task(
          id: newId(),
          title: 'Aufgabe $i',
          categoryId: c,
          dueDate: today(),
          dueTime: null,
          done: false,
          doneAt: null,
          createdAt: now,
          updatedAt: now,
        ).toJson(),
    ], oneStamp: true);
    server.seed('habit_logs', [
      for (var i = 0; i < 700; i++)
        {
          'habit_id': 'h${i % 3}',
          'day': isoDate(addDays(today(), -i)),
          'done': true,
          'updated_at': now.toIso8601String(),
        },
    ], oneStamp: true);
    final b = await device();
    await b.sync.sync().timeout(const Duration(seconds: 30));
    expect(b.sync.lastError, isNull);
    expect(b.store.tasks, hasLength(1200));
    expect(server.calls['GET tasks'], 3);
    for (var i = 0; i < 3; i++) {
      expect(b.store.habitDoneDays('h$i'), hasLength(i == 0 ? 234 : 233));
    }
  });

  test('Einstellungen werden abgeglichen', () async {
    final a = await device();
    a.settings.update((s) {
      s.theme = 'ozean';
      s.raster = 30;
    });
    await a.sync.sync();
    expect(a.settings.dirty, isFalse);

    final b = await device();
    await b.sync.sync();
    expect(b.settings.theme, 'ozean');
    expect(b.settings.raster, 30);
  });

  test('Gleiche Einstellung noch einmal wählen ist keine Änderung (DAT36-1)', () async {
    final a = await device();
    a.settings.update((s) => s.theme = 'ozean');
    await a.sync.sync();
    expect(a.settings.dirty, isFalse);
    final at = a.settings.updatedAt;
    a.settings.update((s) => s.theme = 'ozean');
    expect(a.settings.dirty, isFalse);
    expect(a.settings.updatedAt, at);
  });

  test('Lesefehler im Abgleich: hochgeladen ist hochgeladen, der Zeiger bleibt, der nächste Abgleich holt alles', () async {
    final a = await device();
    final b = await device();
    final c = cat(a);
    a.store.addTask(title: 'eins', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
    await a.sync.sync();
    await b.sync.sync();
    final cursor = Map.of(b.settings.pullCursor);
    final events = <SyncEvent>[];
    final sub = b.sync.events.listen(events.add);

    a.store.addTask(title: 'zwei', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
    a.settings.update((s) => s.theme = 'ozean');
    await a.sync.sync();
    b.store.addTask(title: 'von B', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
    server.failReadsOf.add('subtasks');
    await b.sync.sync(announce: true);
    await tick();
    expect(b.sync.lastError, isNotNull);
    expect(events.whereType<AllSynced>(), isEmpty);
    expect(server.rows('tasks').map((r) => r['title']), contains('von B'), reason: 'Warteschlange ging vorher hoch');
    expect(await b.pending(), 0);
    expect(b.settings.pullCursor['subtasks'], cursor['subtasks']);

    // Nur die Einstellungen scheitern: der Rest kommt, die Einstellungen beim nächsten Mal.
    server.failReadsOf
      ..clear()
      ..add('settings');
    await b.sync.sync();
    expect(b.sync.lastError, isNotNull);
    expect(b.store.tasks.map((t) => t.title), contains('zwei'));
    expect(b.settings.theme, isNot('ozean'));

    server.failReadsOf.clear();
    await b.sync.sync();
    expect(b.sync.lastError, isNull);
    expect(b.settings.theme, 'ozean');
    await sub.cancel();
  });

  test('Einstellungen auf zwei Geräten nacheinander geändert: der neuere Stand bleibt überall', () async {
    final a = await device();
    final b = await device();
    a.settings.update((s) => s.theme = 'ozean');
    await a.sync.sync();
    await b.sync.sync();
    expect(b.settings.theme, 'ozean');
    await tick();
    b.settings.update((s) => s.theme = 'wald');
    await b.sync.sync();
    expect((b.settings.theme, b.settings.dirty), ('wald', false), reason: 'eigener, neuerer Stand bleibt');
    await a.sync.sync();
    expect((a.settings.theme, a.settings.dirty), ('wald', false));
    await b.sync.sync();
    expect(b.settings.theme, 'wald');
  });

  group('Einstellungen beim Anmelden (DAT26-1, AUTH-6)', () {
    const owner = 'localhost|user-1';

    Future<void> accountHasSettings() async {
      final a = await device();
      a.settings.update((s) {
        s.theme = 'ozean';
        s.raster = 30;
        s.remind = false;
      });
      await a.sync.sync();
    }

    test('Sprache vor dem Anmelden gewählt: die Einstellungen des Kontos bleiben', () async {
      await accountHasSettings();
      final b = await device(owner: null);
      b.settings.update((s) => s.lang = 'en'); // Sprach-Knopf auf dem Willkommen-Bildschirm
      await b.settings.adoptOwner(owner);
      await b.sync.sync();

      final row = server.rows('settings').single;
      expect(row['theme'], 'ozean');
      expect(row['raster'], 30);
      expect(row['remind'], false);
      expect(b.settings.theme, 'ozean');
      expect(b.settings.raster, 30);
      expect(b.settings.remind, isFalse);
      expect(b.settings.dirty, isFalse);
    });

    test('Kontowechsel: Einstellungen des alten Kontos gehen nicht ins neue', () async {
      await accountHasSettings();
      final b = await device(owner: null);
      await b.settings.adoptOwner('localhost|alt');
      b.settings.update((s) => s.raster = 5); // noch nicht hochgeladen (offline abgemeldet)
      await b.settings.adoptOwner(owner);
      expect(b.settings.dirty, isFalse);
      await b.sync.sync();

      expect(server.rows('settings').single['raster'], 30);
      expect(b.settings.raster, 30);
      expect(b.settings.theme, 'ozean');
    });

    test('Konto ohne Einstellungen: die am Gerät gewählten werden hochgeladen', () async {
      final b = await device(owner: null);
      b.settings.update((s) {
        s.lang = 'en';
        s.theme = 'ozean';
      });
      await b.settings.adoptOwner(owner);
      await b.sync.sync();

      final row = server.rows('settings').single;
      expect(row['lang'], 'en');
      expect(row['theme'], 'ozean');
      expect(b.settings.dirty, isFalse);
    });
  });

  test('Server mit älterem schema.sql lehnt die neue Sprache ab: der Rest geht trotzdem durch', () async {
    // Wie der CHECK in schema.sql vor 1.7.0: nur Deutsch und Englisch.
    server.reject = (table, row) => table == 'settings' && !const {null, 'de', 'en'}.contains(row['lang']);
    final a = await device();
    final events = <SyncEvent>[];
    final sub = a.sync.events.listen(events.add);
    final c = cat(a);
    a.store.addTask(title: 'Hausübung', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
    a.settings.update((s) {
      s.lang = 'it';
      s.theme = 'ozean';
    });
    await a.sync.sync();
    expect(server.calls['POST settings'], 2, reason: 'einmal abgelehnt, einmal ohne Sprache');
    await a.sync.sync();
    await a.sync.sync();
    await tick();
    await sub.cancel();
    // Kein erneutes Senden bei jedem Abgleich: Jeder Upload käme per Realtime als Änderung zurück.
    expect(server.calls['POST settings'], 2);

    expect(server.rows('tasks').map((r) => r['title']), ['Hausübung'], reason: 'Aufgaben gehen weiter hoch');
    expect(server.rows('settings').single['theme'], 'ozean');
    expect(server.rows('settings').single.containsKey('lang'), isFalse);
    expect(a.settings.lang, 'it');
    expect(a.settings.dirty, isTrue, reason: 'Sprache kommt nach, sobald die Datenbank sie kennt');
    expect(events.whereType<SchemaOutdated>(), hasLength(1));

    // Nach dem neuen schema.sql geht die Sprache mit der nächsten Änderung (oder dem nächsten
    // Start) hoch.
    server.reject = null;
    a.settings.update((s) => s.raster = 30);
    await a.sync.sync();
    expect(server.rows('settings').single['lang'], 'it');
    expect(server.rows('settings').single['raster'], 30);
    expect(a.settings.dirty, isFalse);
  });

  test('Sprache ging nicht mit: Einstellungen eines anderen Geräts setzen sie nicht zurück', () async {
    server.reject = (table, row) => table == 'settings' && !const {null, 'de', 'en'}.contains(row['lang']);
    final a = await device();
    a.settings.update((s) => s.lang = 'it');
    await a.sync.sync();
    expect(a.settings.langUnsent, isTrue);

    final b = await device();
    await b.sync.sync();
    b.settings.update((s) => s.theme = 'ozean');
    await b.sync.sync();

    await a.sync.sync();
    expect(a.settings.theme, 'ozean', reason: 'der Rest kommt vom anderen Gerät');
    expect(a.settings.lang, 'it');
    expect(a.settings.dirty, isTrue, reason: 'Sprache bleibt vorgemerkt');

    server.reject = null;
    await a.sync.sync();
    expect(server.rows('settings').single['lang'], 'it');
    expect(server.rows('settings').single['theme'], 'ozean');
    expect(a.settings.dirty, isFalse);
  });

  test('Sprache nachgereicht nach einem Neustart: der volle Stand ist neuer, andere Geräte übernehmen ihn', () async {
    server.reject = (table, row) => table == 'settings' && !const {null, 'de', 'en'}.contains(row['lang']);
    final a = await device();
    a.settings.update((s) => s.lang = 'it');
    await a.sync.sync();
    final withoutLang = server.rows('settings').single['updated_at'];
    expect(a.settings.langUnsent, isTrue);

    final b = await device();
    await b.sync.sync();
    expect(b.settings.updatedAt, DateTime.parse(withoutLang as String));

    // schema.sql ist neu ausgeführt; die App startet neu (neuer SyncService, gleiche Einstellungen).
    server.reject = null;
    final restarted = SyncService(store: a.store, settings: a.settings, cloud: FakeCloud(server.url));
    addTearDown(restarted.dispose);
    await restarted.sync();
    final full = server.rows('settings').single;
    expect(full['lang'], 'it');
    expect(DateTime.parse(full['updated_at'] as String).isAfter(DateTime.parse(withoutLang)), isTrue);
    expect(a.settings.langUnsent, isFalse);
    expect(a.settings.dirty, isFalse);

    await b.sync.sync();
    expect(b.settings.lang, 'it');
  });

  group('Upload-Stand und Meldungen (DAT40-5, DAT79-2, DAT74-2, DAT76-1, DAT74-3)', () {
    test('Wolken-Symbol folgt der Datenbank: abgelehnte bleiben, hochgeladene gehen auch ohne Abruf', () async {
      final a = await device();
      final c = cat(a);
      final ok = a.store.addTask(title: 'eins', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
      final bad = a.store.addTask(title: 'kaputt', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
      expect(a.store.pendingTaskIds, {ok.id, bad.id});
      expect(() => a.store.pendingTaskIds.add('x'), throwsUnsupportedError, reason: 'nach außen nur lesbar');

      server.reject = (table, row) => row['title'] == 'kaputt';
      await a.sync.sync();
      await a.store.refreshPending();
      expect(a.store.pendingTaskIds, {bad.id}, reason: 'die abgelehnte Zeile wartet weiter');

      server.reject = null;
      server.failReads = true;
      a.store.addTask(title: 'drei', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
      await a.sync.sync();
      expect(a.sync.lastError, isNotNull, reason: 'der Abruf scheitert');
      expect(server.rows('tasks').map((r) => r['title']), containsAll(['kaputt', 'drei']));
      expect(a.store.pendingTaskIds, isEmpty, reason: 'alles ist oben, obwohl der Abruf scheiterte');
      expect(a.store.pending, 0);
      server.failReads = false;
    });

    test('Ankündigung während eines Abgleichs: Meldung und await gelten bis zum Folge-Lauf', () async {
      final a = await device();
      final events = <SyncEvent>[];
      final sub = a.sync.events.listen(events.add);
      a.store.addTask(title: 'x', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
      final first = a.sync.sync();
      expect(a.sync.syncing, isTrue);
      await a.sync.sync(announce: true);
      expect(a.sync.syncing, isFalse, reason: 'await sync() wartet auch auf den Folge-Lauf');
      await first;
      await tick();
      await sub.cancel();
      expect(events.whereType<AllSynced>(), hasLength(1));
    });

    test('Wieder online: die Zahl kommt frisch aus der Warteschlange', () async {
      final conn = FakeConnectivity();
      final a = await device();
      final sync = SyncService(store: a.store, settings: a.settings, cloud: FakeCloud(server.url), connectivity: conn);
      addTearDown(sync.dispose);
      await sync.start();
      sync.active = true;
      a.store.addTask(title: 'x', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
      await a.store.refreshPending();
      expect(a.store.pending, greaterThan(0));
      // Hochladen klappt, der Abruf nicht: Der Lauf bricht ab.
      server.failReads = true;
      await sync.sync();
      server.failReads = false;

      final events = <SyncEvent>[];
      final sub = sync.events.listen(events.add);
      conn.set(false);
      await tick();
      conn.set(true);
      await tick();
      await sync.idle();
      await sub.cancel();
      expect(events.whereType<BackOnline>().single.pending, 0);
    });

    test('Nach dispose: kein neuer Lauf, ein laufender endet ohne Fehler', () async {
      final a = await device();
      final sync = SyncService(store: a.store, settings: a.settings, cloud: FakeCloud(server.url));
      a.store.addTask(title: 'x', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
      final running = sync.sync();
      sync.schedule();
      sync.dispose();
      await running;
      sync.schedule();
      await sync.sync();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(sync.syncing, isFalse);
    });
  });

  test('Realtime: das eigene Echo stößt keinen neuen Abgleich an', () async {
    final a = await device();
    a.settings.update((s) => s.theme = 'ozean');
    await a.sync.sync();
    final own = server.rows('settings').single;
    expect(a.sync.bringsNews('settings', own), isFalse, reason: 'eigener Upload');
    final newer = a.settings.updatedAt.add(const Duration(seconds: 1)).toIso8601String();
    expect(a.sync.bringsNews('settings', {...own, 'updated_at': newer}), isTrue, reason: 'anderes Gerät');
    expect(a.sync.bringsNews('settings', {'updated_at': 'kaputt'}), isTrue, reason: 'im Zweifel abgleichen');
    expect(a.sync.bringsNews('settings', const {}), isTrue);

    final t = a.store.addTask(title: 'Referat', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
    await a.sync.sync();
    final row = server.rows('tasks').singleWhere((r) => r['id'] == t.id);
    expect(a.sync.bringsNews('tasks', row), isFalse);
    expect(a.sync.bringsNews('unbekannt', row), isTrue);
  });

  test('Realtime: Haken und Zeilen ohne lesbaren Zeitstempel', () async {
    final a = await device();
    a.store.addHabit(name: 'Wasser', color: '#3D9BE9');
    a.store.toggleHabitDay(a.store.habits.single.id, isoDate(today()));
    await a.sync.sync();
    final log = server.rows('habit_logs').single;
    expect(a.sync.bringsNews('habit_logs', log), isFalse, reason: 'eigener Haken');
    final later = DateTime.parse(log['updated_at']! as String).add(const Duration(seconds: 1)).toIso8601String();
    expect(a.sync.bringsNews('habit_logs', {...log, 'updated_at': later}), isTrue, reason: 'anderes Gerät');

    final t = a.store.addTask(title: 'Referat', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
    await a.sync.sync();
    expect(a.sync.bringsNews('tasks', {'id': t.id, 'updated_at': 'kaputt'}), isTrue, reason: 'im Zweifel abgleichen');
  });

  test('Server ohne eine Pflicht-Spalte (sehr altes schema.sql): Hinweis einmal, die Aufgabe wartet', () async {
    server.unknownColumns.add('notes');
    final a = await device();
    final events = <SyncEvent>[];
    final sub = a.sync.events.listen(events.add);
    final c = cat(a);
    a.store.addTask(title: 'Referat', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
    await a.sync.sync();
    await a.sync.sync();
    await tick();
    expect(events.whereType<SchemaOutdated>(), hasLength(1));
    expect(server.rows('tasks'), isEmpty);
    expect(server.rows('categories').map((r) => r['id']), contains(c), reason: 'andere Tabellen gehen durch');
    expect(await a.pending(), 1);
    expect(server.calls['POST tasks'], lessThanOrEqualTo(4), reason: 'kein endloses Wiederholen');

    server.unknownColumns.clear();
    await a.sync.sync();
    expect(server.rows('tasks'), hasLength(1));
    expect(await a.pending(), 0);
    await sub.cancel();
  });

  test('Neustart: die Warteschlange überlebt und wird später hochgeladen', () async {
    final db = LocalDb(NativeDatabase.memory());
    final a = await device(db: db);
    a.sync.online = false;
    a.store.addTask(title: 'offline', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
    await a.store.flush();

    final again = await device(db: db); // „App neu gestartet“
    expect(again.store.tasks.single.title, 'offline');
    expect(await again.pending(), greaterThan(0));
    await again.sync.sync();
    expect(server.rows('tasks').single['title'], 'offline');
    expect(await again.pending(), 0);
  });

  test('Wolken-Symbol (pendingTaskIds): nach Änderung, nach Neustart und bis zum Upload', () async {
    final db = LocalDb(NativeDatabase.memory());
    final a = await device(db: db);
    a.sync.online = false;
    final t = a.store.addTask(
      title: 'offline',
      categoryId: cat(a),
      dueDate: today(),
      dueTime: null,
      subs: const [(title: 'Teil', done: false)],
    );
    expect(a.store.pendingTaskIds, {t.id});
    await a.store.flush();

    final again = await device(db: db); // „App neu gestartet“
    expect(again.store.pendingTaskIds, {t.id}, reason: 'aus der Warteschlange der lokalen Datenbank');
    await again.sync.sync();
    expect(again.store.pendingTaskIds, isEmpty);

    // Nur eine Unteraufgabe geändert: die Aufgabe bekommt das Symbol.
    again.sync.online = false;
    again.store.toggleSub(again.store.taskById(t.id)!.subs.single);
    expect(again.store.pendingTaskIds, {t.id});
  });

  test('Kategorie einer Aufgabe ohne jede Kategorie am Gerät: Platzhalter statt Absturz', () async {
    final a = await device();
    expect(a.store.categories, isEmpty);
    final c = a.store.catOf('gibt-es-nicht');
    expect((c.id, c.name, c.offset), ('gibt-es-nicht', '', 0));
  });

  test('Ohne Anmeldung wird nichts übertragen', () async {
    final a = await device();
    (a.sync.cloud as FakeCloud).signedIn = false;
    a.store.addTask(title: 'x', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
    await a.sync.sync();
    expect(server.calls, isEmpty);
  });

  group('Ältere erledigte Aufgaben nur online', () {
    /// Legt eine Aufgabe an, die vor [daysAgo] Tagen abgehakt wurde.
    Task oldDone(Device d, String title, {int daysAgo = 10, List<({String title, bool done})> subs = const []}) {
      final real = clock;
      clock = () => real().subtract(Duration(days: daysAgo));
      try {
        final t = d.store.addTask(title: title, categoryId: cat(d), dueDate: today(), dueTime: null, subs: subs);
        d.store.toggleTask(t);
        return t;
      } finally {
        clock = real;
      }
    }

    Future<List<Object?>> localIds(Device d, TableSpec t) async => [for (final r in await d.store.db.all(t)) r['id']];

    List<String> stats(Store s) => [for (final e in s.doneEntries()) '${e.day}|${e.cat}']..sort();

    test('Erst hochgeladen, dann vom Gerät genommen – in Supabase bleibt die Zeile unverändert', () async {
      final a = await device();
      a.sync.online = false;
      final old = oldDone(a, 'alt', subs: [(title: 'Teil', done: true)]);
      final fresh = oldDone(a, 'neu', daysAgo: 2);
      await a.sync.sync();
      expect(await a.store.archiveOldDone(), 0, reason: 'steht noch in der Warteschlange');
      expect(await localIds(a, tasksTable), contains(old.id));

      a.sync.online = true;
      await a.sync.sync();
      expect(await localIds(a, tasksTable), [fresh.id], reason: 'nur die frisch erledigte bleibt');
      expect(await localIds(a, subtasksTable), isEmpty);
      expect(await a.pending(), 0, reason: 'das Auslagern ist kein Löschen und lädt nichts hoch');
      final row = server.rows('tasks').firstWhere((r) => r['id'] == old.id);
      expect(row['deleted'], false);
      expect(row['done'], true);
      expect(server.rows('subtasks').single['deleted'], false);
      final syncedAt = row['synced_at'];

      await a.sync.sync();
      expect(server.rows('tasks').firstWhere((r) => r['id'] == old.id)['synced_at'], syncedAt);
    });

    test('Änderung während des Auslagerns: diesmal nichts, beim nächsten Mal schon', () async {
      final db = _HookDb();
      final a = await device(db: db);
      final old = oldDone(a, 'alt', daysAgo: 6);
      await a.sync.sync();
      expect(await localIds(a, tasksTable), contains(old.id), reason: 'noch nicht alt genug');
      final real = clock;
      clock = () => real().add(const Duration(days: 2));
      try {
        // Genau während der Abfrage der Warteschlange kommt eine Änderung dazu.
        db.onDirtyTaskIds = () {
          db.onDirtyTaskIds = null;
          a.store.addTask(title: 'zwischendurch', categoryId: cat(a), dueDate: today(), dueTime: null, subs: const []);
        };
        expect(await a.store.archiveOldDone(), 0);
        expect(await localIds(a, tasksTable), contains(old.id));
        await a.sync.sync();
        expect(await localIds(a, tasksTable), isNot(contains(old.id)));
      } finally {
        clock = real;
      }
    });

    test('Gelöschte alte Aufgabe: nur der Zähler bleibt, nichts zum Nachladen', () async {
      final a = await device();
      final old = oldDone(a, 'alt');
      a.sync.online = false;
      a.store.deleteTask(a.store.taskById(old.id)!);
      a.sync.online = true;
      final before = stats(a.store);
      await a.sync.sync();
      expect(await localIds(a, tasksTable), isEmpty);
      expect(a.store.taskById(old.id), isNull, reason: 'gelöscht bleibt gelöscht, nicht unter den älteren');
      expect(a.store.olderWaiting(), 0);
      expect(stats(a.store), before);
      expect(server.rows('tasks').single['deleted'], true);
    });

    test('Ausgelagerte Aufgabe bearbeitet: nur das geänderte Feld setzt sich am Server durch', () async {
      final a = await device();
      final t = oldDone(a, 'alt');
      await a.sync.sync();
      expect(a.store.taskById(t.id), isNotNull, reason: 'bleibt in der Sitzung zu sehen');
      expect(await localIds(a, tasksTable), isEmpty);

      final b = await device();
      await b.sync.sync();
      expect(await b.sync.loadOlderDone(), isTrue);
      final onB = b.store.taskById(t.id)!;
      await tick();
      b.store.updateTask(onB, title: 'Titel von B', categoryId: t.categoryId, dueDate: t.dueDate, dueTime: null, subs: const []);
      await b.sync.sync();

      await tick();
      final onA = a.store.taskById(t.id)!;
      a.store.updateTask(
        onA,
        title: onA.title,
        categoryId: t.categoryId,
        dueDate: t.dueDate,
        dueTime: null,
        subs: const [],
        notes: 'Notiz von A',
      );
      await a.sync.sync();
      final row = server.rows('tasks').single;
      expect((row['title'], row['notes']), ('Titel von B', 'Notiz von A'));
      expect(a.store.taskById(t.id)!.title, 'Titel von B');
    });

    test('Eine Unteraufgabe in der Warteschlange hält die ganze Aufgabe am Gerät', () async {
      final a = await device();
      final old = oldDone(a, 'alt', subs: [(title: 'Teil', done: false)]);
      await a.sync.sync();
      // Nach dem Abgleich liegt sie nur noch im Speicher; ein Haken holt sie zurück.
      a.store.toggleSub(a.store.taskById(old.id)!.subs.single);
      await a.store.flush();
      expect(await a.store.archiveOldDone(), 0);
      expect(await localIds(a, tasksTable), [old.id]);
      expect(await localIds(a, subtasksTable), hasLength(1));

      await a.sync.sync();
      expect(await localIds(a, tasksTable), isEmpty);
      expect(server.rows('subtasks').single['done'], true);
    });

    test('Nur auf diesem Gerät: nichts wird entfernt', () async {
      final a = await device(mode: 'local');
      final old = oldDone(a, 'alt');
      await a.sync.sync();
      expect(server.calls, isEmpty);
      expect(await localIds(a, tasksTable), [old.id]);
      expect(a.store.tasks.single.id, old.id);
      expect(a.store.olderWaiting(), 0);
    });

    test('Statistik ist vor und nach dem Auslagern gleich – auch nach einem Neustart', () async {
      final db = LocalDb(NativeDatabase.memory());
      final a = await device(db: db);
      oldDone(a, 'a', daysAgo: 30);
      oldDone(a, 'b', daysAgo: 9);
      oldDone(a, 'c', daysAgo: 9);
      oldDone(a, 'd', daysAgo: 1);
      a.store.deleteTask(oldDone(a, 'gelöscht', daysAgo: 12)); // zählt weiter mit
      final before = stats(a.store);
      expect(before, hasLength(5));

      await a.sync.sync();
      expect(await localIds(a, tasksTable), hasLength(1));
      expect(stats(a.store), before);

      final again = await device(db: db); // „App neu gestartet“
      expect(again.store.tasks.map((t) => t.title), ['d']);
      expect(stats(again.store), before);
      expect(again.store.olderWaiting(), 3, reason: 'die gelöschte zählt nur für die Statistik');
    });

    test('Der Abruf bringt ausgelagerte Zeilen nicht zurück', () async {
      final a = await device();
      final old = oldDone(a, 'alt', subs: [(title: 'Teil', done: true)]);
      await a.sync.sync();
      final before = stats(a.store);

      await a.settings.resetCursors(); // alles noch einmal vom Server
      await a.sync.sync();
      expect(await localIds(a, tasksTable), isEmpty);
      expect(await localIds(a, subtasksTable), isEmpty);
      expect(stats(a.store), before);

      final again = Store(a.store.db);
      await again.load();
      expect(again.taskById(old.id), isNull);
      expect(again.olderWaiting(), 1);
    });

    test('Erstes Anmelden mit vielen alten Erledigten: nur der Zähler kommt aufs Gerät', () async {
      final a = await device();
      final c = cat(a);
      a.store.addTask(title: 'offen', categoryId: c, dueDate: today(), dueTime: null, subs: const []);
      await a.sync.sync();
      // 620 alte erledigte Aufgaben liegen schon am Server (drei davon mit Unteraufgabe).
      final olds = [
        for (var i = 0; i < 620; i++)
          () {
            final at = nowUtc().subtract(Duration(days: 8 + i % 40));
            return Task(
              id: newId(),
              title: 'Alt $i',
              categoryId: c,
              dueDate: today(),
              dueTime: null,
              done: true,
              doneAt: at,
              createdAt: at,
              updatedAt: at,
            );
          }(),
      ];
      server.seed('tasks', [for (final t in olds) t.toJson()]);
      server.seed('subtasks', [
        for (final t in olds.take(3))
          Subtask(id: newId(), taskId: t.id, title: 'Teil', done: true, position: 0, updatedAt: t.updatedAt).toJson(),
      ]);
      final expected = [for (final t in olds) '${isoDate(t.doneAt!.toLocal())}|$c']..sort();

      final b = await device();
      await b.sync.sync();
      expect(server.calls['GET tasks'], greaterThan(2), reason: 'mehr als eine Seite');
      expect(await localIds(b, tasksTable), hasLength(1));
      expect(await localIds(b, subtasksTable), isEmpty);
      expect(b.store.tasks.single.title, 'offen');
      expect(stats(b.store), expected);
      expect(b.store.olderWaiting(), 620);

      // Nachladen geht seitenweise und nur in den Speicher.
      expect(await b.sync.loadOlderDone(), isTrue);
      expect(b.store.tasksWithOlder, hasLength(1 + SyncService.olderPage));
      expect(b.store.olderWaiting(), 620 - SyncService.olderPage);
      expect(await localIds(b, tasksTable), hasLength(1));
      // Für den Export: alle übrigen, ohne sie in die Liste zu laden.
      final older = (await b.sync.fetchOlderDone())!;
      final rest = older.tasks;
      expect(rest, hasLength(620 - SyncService.olderPage));
      expect(older.missing, 0);
      expect(b.store.tasksWithOlder, hasLength(1 + SyncService.olderPage));
      expect([...b.store.tasksWithOlder, ...rest].where((t) => t.subs.isNotEmpty), hasLength(3));
      expect(b.store.olderWaiting(), 620 - SyncService.olderPage);
      expect(stats(b.store), expected);
    });

    test('Nachladen nach Kategorie und nach Abgabetag', () async {
      final a = await device();
      final first = cat(a);
      a.store.addCategory(name: 'Zweite', color: '#F07A5F', offset: 0);
      final second = a.store.categories.last.id;
      oldDone(a, 'eins');
      final real = clock;
      clock = () => real().subtract(const Duration(days: 20));
      final two = a.store.addTask(title: 'zwei', categoryId: second, dueDate: today(), dueTime: null, subs: const []);
      a.store.toggleTask(two);
      clock = real;
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();

      expect(b.store.olderWaiting(categoryId: first), 1);
      expect(b.store.olderWaiting(dueDay: isoDate(two.dueDate)), 1);
      expect(await b.sync.loadOlderDone(dueDay: isoDate(two.dueDate)), isTrue);
      expect(b.store.tasksWithOlder.map((t) => t.title), ['zwei']);
      expect(b.store.olderWaiting(), 1);
    });

    test('Unteraufgabe einer ausgelagerten Aufgabe abhaken, nachdem der Abruf sie noch einmal brachte', () async {
      final a = await device();
      final t = oldDone(a, 'alt', subs: [(title: 'Teil', done: true)]);
      await a.sync.sync(); // ausgelagert, bleibt bis zum Ende der Sitzung zu sehen
      await a.sync.sync(); // der Abruf bringt die Zeile im Überlappungsfenster noch einmal
      final sub = a.store.tasksWithOlder.single.subs.single;
      await tick();
      a.store.toggleSub(sub);
      await a.sync.sync();

      expect(server.rows('subtasks').single['done'], false);
      expect(a.store.taskById(t.id)!.subs.single.done, false);
      expect(await a.pending(), 0);
      final b = await device();
      await b.sync.sync();
      expect(await b.sync.loadOlderDone(), isTrue);
      expect(b.store.taskById(t.id)!.subs.single.done, false);
    });

    test('Kategorie gelöscht: ihre älteren erledigten Aufgaben zählen zur Ersatz-Kategorie', () async {
      final a = await device();
      final first = cat(a);
      a.store.addCategory(name: 'Zweite', color: '#F07A5F', offset: 0);
      oldDone(a, 'alt');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      final other = b.store.categories.firstWhere((c) => c.id != first);
      b.store.deleteCategory(b.store.categories.firstWhere((c) => c.id == first));
      expect(b.store.olderWaiting(categoryId: other.id), 1);
    });

    test('Nachladen während eines Abgleichs: wartet und zeigt den Stand danach', () async {
      final a = await device();
      final t = oldDone(a, 'alt');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      await tick();
      // A ändert die Notiz – die Aufgabe bleibt alt erledigt. B gleicht ab und lädt zugleich nach.
      a.store.updateTask(
        a.store.taskById(t.id)!,
        title: 'alt',
        categoryId: t.categoryId,
        dueDate: t.dueDate,
        dueTime: null,
        subs: const [],
        notes: 'neu',
      );
      await a.sync.sync();
      final running = b.sync.sync();
      expect(await b.sync.loadOlderDone(), isTrue);
      await running;
      expect(b.store.taskById(t.id)!.notes, 'neu');
      expect(await localIds(b, tasksTable), isEmpty);
    });

    test('Offline oder Server nicht erreichbar: Nachladen meldet den Fehler, nichts geht verloren', () async {
      final a = await device();
      oldDone(a, 'alt');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();

      b.sync.online = false;
      expect(b.sync.canLoadOlder, isFalse);
      expect(await b.sync.loadOlderDone(), isFalse);
      final reads = server.calls['GET tasks'];
      expect(await b.sync.fetchOlderDone(), isNull, reason: 'offline mit wartenden Aufgaben');
      expect(server.calls['GET tasks'], reads, reason: 'offline keine Anfrage');
      b.sync.online = true;
      server.failReads = true;
      final log = <String>[];
      final original = debugPrint;
      debugPrint = (m, {wrapWidth}) => log.add(m ?? '');
      try {
        expect(await b.sync.loadOlderDone(), isFalse);
        expect(await b.sync.fetchOlderDone(), isNull);
      } finally {
        debugPrint = original;
      }
      // Mit Fehlercode, damit sich das Log auswerten lässt (Befund ERR-12).
      expect(log, everyElement(startsWith('Nachladen fehlgeschlagen: PostgrestException code=')));
      expect(log, hasLength(2));
      expect(log.where((l) => l.contains('ParallelWaitError')), isEmpty);
      expect(b.store.olderWaiting(), 1);
      server.failReads = false;
      expect(await b.sync.loadOlderDone(), isTrue);
      expect(b.store.olderWaiting(), 0);
      // Nichts mehr offen: leeres Ergebnis, auch offline.
      b.sync.online = false;
      final none = (await b.sync.fetchOlderDone())!;
      expect(none.tasks, isEmpty);
      expect(none.missing, 0);
    });

    test('Abmeldung während des Wartens: Nachladen meldet Fehler statt „gibt es nicht mehr“ (DATV03-1)', () async {
      final a = await device();
      oldDone(a, 'alt');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();

      final running = b.sync.sync();
      final fetch = b.sync.fetchOlderDone();
      final load = b.sync.loadOlderDone();
      (b.sync.cloud as FakeCloud).signedIn = false;
      await running;
      expect(await fetch, isNull);
      expect(await load, isFalse);
      expect(b.store.olderWaiting(), 1, reason: 'nichts als „fehlt am Server“ gemerkt');
    });

    test('Nachladen: zweiter Aufruf während des Ladens tut nichts, der Ladekreis-Merker stimmt', () async {
      final a = await device();
      oldDone(a, 'alt');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      server.calls.clear();
      var notified = 0;
      b.sync.addListener(() => notified++);
      server.stall = const Duration(milliseconds: 20);
      final first = b.sync.loadOlderDone();
      expect(b.sync.loadingOlder, isTrue);
      expect(await b.sync.loadOlderDone(), isFalse, reason: 'läuft schon');
      expect(await first, isTrue);
      expect(b.sync.loadingOlder, isFalse);
      expect(notified, 2);
      expect((server.calls['GET tasks'], server.calls['GET subtasks']), (1, 1));

      server.calls.clear();
      expect(await b.sync.loadOlderDone(), isTrue, reason: 'nichts mehr zu laden');
      expect(server.calls, isEmpty);
      server.stall = null;
    });

    test('Nachladen scheitert: der Ladekreis-Merker geht wieder aus', () async {
      final a = await device();
      oldDone(a, 'alt');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      server.failReads = true;
      expect(await b.sync.loadOlderDone(), isFalse);
      expect(b.sync.loadingOlder, isFalse);
      server.failReads = false;
    });

    test('Abgleich während des Nachladens: das Nachladen fragt noch einmal und zeigt den neuen Stand', () async {
      final a = await device();
      final t = oldDone(a, 'alt');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      await tick();
      var reads = 0;
      server.onRead = (uri) async {
        if (uri.pathSegments.last != 'tasks' || !(uri.queryParameters['id'] ?? '').startsWith('in.')) return;
        if (++reads > 1) return;
        // Die erste Antwort ist schon fertig (alter Stand). Jetzt ändert A, und B gleicht ab.
        a.store.updateTask(
          a.store.taskById(t.id) ?? t,
          title: 'alt',
          categoryId: t.categoryId,
          dueDate: t.dueDate,
          dueTime: null,
          subs: const [],
          notes: 'neu',
        );
        await a.sync.sync();
        unawaited(b.sync.sync());
      };
      expect(await b.sync.loadOlderDone(), isTrue);
      server.onRead = null;
      expect(reads, 2, reason: 'eine Wiederholung nach dem Abgleich');
      expect(b.store.taskById(t.id)!.notes, 'neu');
    });

    test('Abgleich bei jedem Lesen: das Nachladen kehrt nach drei Versuchen trotzdem zurück', () async {
      final a = await device();
      oldDone(a, 'alt');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      var reads = 0;
      server.onRead = (uri) async {
        if (uri.pathSegments.last != 'tasks' || !(uri.queryParameters['id'] ?? '').startsWith('in.')) return;
        reads++;
        unawaited(b.sync.sync());
      };
      expect(await b.sync.loadOlderDone(), isTrue);
      server.onRead = null;
      await b.sync.idle();
      expect(reads, 3);
    });

    test('Nur die Unteraufgaben scheitern: Nachladen meldet den Fehler, die Aufgabe bleibt zum Nachladen', () async {
      final a = await device();
      oldDone(a, 'alt', subs: const [(title: 'Teil', done: true)]);
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      server.unknownTables.add('subtasks');
      expect(await b.sync.loadOlderDone(), isFalse);
      server.unknownTables.clear();
      expect(b.store.olderWaiting(), 1);
      expect(await b.sync.loadOlderDone(), isTrue);
      expect(b.store.olderWaiting(), 0);
    });

    test('Wieder öffnen: die alte Aufgabe liegt wieder am Gerät und wird normal abgeglichen', () async {
      final a = await device();
      final old = oldDone(a, 'alt', subs: [(title: 'Teil', done: true)]);
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      expect(b.store.taskById(old.id), isNull);
      await b.sync.loadOlderDone();
      final loaded = b.store.taskById(old.id)!;
      expect(loaded.subs.single.title, 'Teil');
      expect(stats(b.store), hasLength(1));

      await tick();
      b.store.toggleTask(loaded);
      expect(b.store.tasks.single.done, isFalse);
      expect(stats(b.store), isEmpty, reason: 'wieder offen: zählt nicht mehr als erledigt');
      await b.store.flush();
      expect(await localIds(b, tasksTable), [old.id]);
      expect(await localIds(b, subtasksTable), hasLength(1));

      await b.sync.sync();
      expect(server.rows('tasks').single['done'], false);
      expect(await localIds(b, tasksTable), [old.id], reason: 'offen: bleibt am Gerät');

      // Gerät A hatte sie ausgelagert und bekommt sie samt Unteraufgabe zurück.
      await a.sync.sync();
      final back = a.store.tasks.single;
      expect(back.done, isFalse);
      expect(back.subs.single.title, 'Teil');
      expect(stats(a.store), isEmpty);
      expect(await localIds(a, subtasksTable), hasLength(1));
      final again = Store(a.store.db);
      await again.load();
      expect(again.olderWaiting(), 0);
      expect(again.tasks.single.subs, hasLength(1));
    });

    test('Zurückkehrende Aufgabe: scheitert das Speichern ihrer Unteraufgaben, kommen sie beim nächsten Mal', () async {
      final db = FlakyDb();
      final a = await device(db: db);
      final old = oldDone(a, 'alt', subs: [(title: 'Teil', done: true)]);
      await a.sync.sync();
      expect(await localIds(a, tasksTable), isEmpty);
      // Später ändert sich eine andere Unteraufgabe: Der Abruf der Unteraufgaben ist danach
      // weit über die alte hinaus und bringt sie nicht von selbst noch einmal.
      server.advance(const Duration(minutes: 1));
      a.store.addTask(
        title: 'neu',
        categoryId: cat(a),
        dueDate: today(),
        dueTime: null,
        subs: [(title: 'x', done: false)],
      );
      await a.sync.sync();
      server.advance(const Duration(minutes: 1));
      final b = await device();
      await b.sync.sync();
      await b.sync.loadOlderDone();
      await tick();
      b.store.toggleTask(b.store.taskById(old.id)!);
      await b.sync.sync();

      db.failOnce = 'subtasks';
      await a.sync.sync();
      expect(a.sync.lastError, isNotNull);
      await a.sync.sync();
      expect(a.sync.lastError, isNull);
      expect(a.store.taskById(old.id)!.subs.single.title, 'Teil');
      expect(await localIds(a, subtasksTable), hasLength(2));
    });

    test('Nachladen mit „Max Rows“ am Server: alle Unteraufgaben kommen', () async {
      final a = await device();
      final old = oldDone(a, 'alt', subs: [for (var i = 0; i < 25; i++) (title: 'Teil $i', done: true)]);
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      server.maxRows = 10;
      expect(await b.sync.loadOlderDone(), isTrue);
      expect(b.store.taskById(old.id)!.subs, hasLength(25));
    });

    test('Export: ältere Aufgaben, die der Server nicht mehr liefert, werden gezählt', () async {
      final a = await device();
      final one = oldDone(a, 'eins');
      oldDone(a, 'zwei');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      server.rows('tasks').removeWhere((r) => r['id'] == one.id);
      final older = (await b.sync.fetchOlderDone())!;
      expect(older.tasks.map((t) => t.title), ['zwei']);
      expect(older.missing, 1);
    });

    test('Export während „ältere laden“: keine Aufgabe doppelt (DAT88-3)', () async {
      final a = await device();
      oldDone(a, 'eins');
      oldDone(a, 'zwei');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      final loading = b.sync.loadOlderDone();
      final older = (await b.sync.fetchOlderDone())!;
      expect(await loading, isTrue);
      final ids = [...b.store.tasksWithOlder, ...older.tasks].map((t) => t.id).toList();
      expect(ids, hasLength(ids.toSet().length));
      expect(ids, hasLength(2));
      expect(older.missing, 0);
    });

    test('Export während eines Abgleichs: Merkzettel aus dem Abgleich fehlen nicht (DAT88-2)', () async {
      final a = await device();
      oldDone(a, 'eins');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      oldDone(a, 'zwei');
      await a.sync.sync();
      // Der Abgleich bringt den Merkzettel für „zwei“ erst, während der Export schon wartet.
      final syncing = b.sync.sync();
      final older = (await b.sync.fetchOlderDone())!;
      await syncing;
      expect(older.tasks.map((t) => t.title).toSet(), {'eins', 'zwei'});
      expect(older.missing, 0);
    });

    test('Bearbeiten und Löschen einer nachgeladenen Aufgabe kommen am Server an', () async {
      final a = await device();
      final one = oldDone(a, 'eins');
      final two = oldDone(a, 'zwei');
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      await b.sync.loadOlderDone();
      await tick();
      final t = b.store.taskById(one.id)!;
      b.store.updateTask(t, title: 'eins (neu)', categoryId: t.categoryId, dueDate: t.dueDate, dueTime: 600, subs: []);
      expect(b.store.clearDone()!.count, 2, reason: '„Erledigte löschen“ nimmt auch die nachgeladenen');
      final before = stats(b.store);
      expect(before, hasLength(2), reason: 'gelöschte erledigte zählen weiter');
      await b.sync.sync();

      final rows = {for (final r in server.rows('tasks')) r['id']: r};
      expect(rows[one.id]!['title'], 'eins (neu)');
      expect(rows[one.id]!['deleted'], true);
      expect(rows[two.id]!['deleted'], true);
      expect(await localIds(b, tasksTable), isEmpty, reason: 'hochgeladen und wieder ausgelagert');
      expect(stats(b.store), before);
      expect(b.store.tasksWithOlder, isEmpty);
      expect(b.store.olderWaiting(), 0);

      // Gerät A erfährt vom Löschen: nichts mehr zum Nachladen, Statistik bleibt.
      await a.sync.sync();
      expect(a.store.tasksWithOlder, isEmpty);
      expect(a.store.olderWaiting(), 0);
      expect(stats(a.store), hasLength(2));
    });

    test('Jährliche Aufgabe: alte wieder öffnen legt nichts an und löscht nichts', () async {
      final a = await device();
      final old = oldDone(a, 'Max Mustermanns Geburtstag', daysAgo: 20);
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      expect(b.store.tasks.single.done, isFalse, reason: 'die Aufgabe fürs nächste Jahr');
      await b.sync.loadOlderDone();
      b.store.toggleTask(b.store.taskById(old.id)!);
      expect(b.store.tasks, hasLength(2));
      expect(b.store.tasks.every((t) => !t.done), isTrue);
    });

    test('Kontowechsel: Merkzettel werden mit den übrigen Daten verworfen', () async {
      final a = await device();
      oldDone(a, 'alt');
      await a.sync.sync();
      expect(stats(a.store), hasLength(1));
      await a.store.wipe();
      expect(stats(a.store), isEmpty);
      final again = Store(a.store.db);
      await again.load();
      expect(again.doneEntries(), isEmpty);
      expect(again.olderWaiting(), 0);
    });
  });
  group('Feldweise zusammenführen', () {
    Task add(Device d, String title, {List<({String title, bool done})> subs = const []}) =>
        d.store.addTask(title: title, categoryId: cat(d), dueDate: today(), dueTime: null, subs: subs);

    /// Ändert nur die genannten Felder – wie das Bearbeiten-Formular, das alle Felder speichert.
    void edit(Device d, Task t, {String? title, DateTime? dueDate, int? dueTime, String? notes}) => d.store.updateTask(
      t,
      title: title ?? t.title,
      categoryId: t.categoryId,
      dueDate: dueDate ?? t.dueDate,
      dueTime: dueTime ?? t.dueTime,
      subs: [for (final s in t.subs) (id: s.id, title: s.title)],
      notes: notes,
    );

    /// Zwei Geräte mit derselben Aufgabe; danach ändern beide, ohne voneinander zu wissen.
    Future<(Device, Device, Task, Task)> pair({List<({String title, bool done})> subs = const []}) async {
      final a = await device();
      final t = add(a, 'Start', subs: subs);
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      await tick();
      return (a, b, t, b.store.taskById(t.id)!);
    }

    /// Gleicht in der gegebenen Reihenfolge ab, bis beide Geräte alles haben.
    Future<void> settle(Device first, Device second) async {
      await first.sync.sync();
      await second.sync.sync();
      await first.sync.sync();
    }

    Map<String, Object?> serverTask(String id) => server.rows('tasks').firstWhere((r) => r['id'] == id);

    for (final aFirst in [true, false]) {
      final order = aFirst ? 'A lädt zuerst hoch' : 'B lädt zuerst hoch';

      test('Titel am einen, Datum am anderen Gerät: beide Änderungen bleiben ($order)', () async {
        final (a, b, ta, tb) = await pair();
        final due = addDays(today(), 3);
        edit(a, ta, title: 'Neuer Titel');
        await tick();
        edit(b, tb, dueDate: due, dueTime: 600);
        await settle(aFirst ? a : b, aFirst ? b : a);

        final row = serverTask(ta.id);
        expect(row['title'], 'Neuer Titel');
        expect(row['due_date'], isoDate(due));
        expect(row['due_time'], '10:00');
        for (final d in [a, b]) {
          final t = d.store.taskById(ta.id)!;
          expect((t.title, t.dueDate, t.dueTime), ('Neuer Titel', due, 600));
          expect(await d.pending(), 0);
          // Auch nach einem Neustart.
          final again = Store(d.store.db);
          await again.load();
          expect(again.taskById(ta.id)!.title, 'Neuer Titel');
          expect(again.taskById(ta.id)!.dueDate, due);
        }
      });

      test('Dasselbe Feld auf beiden Geräten: der neuere Wert gewinnt ($order)', () async {
        final (a, b, ta, tb) = await pair();
        edit(a, ta, title: 'von A (älter)', notes: 'Notiz von A');
        await tick();
        edit(b, tb, title: 'von B (neuer)');
        await settle(aFirst ? a : b, aFirst ? b : a);

        expect(serverTask(ta.id)['title'], 'von B (neuer)');
        expect(serverTask(ta.id)['notes'], 'Notiz von A', reason: 'die Notiz hat nur A geändert');
        for (final d in [a, b]) {
          expect(d.store.taskById(ta.id)!.title, 'von B (neuer)');
          expect(d.store.taskById(ta.id)!.notes, 'Notiz von A');
          expect(await d.pending(), 0);
        }
      });

      test('Löschen gegen Bearbeiten: gelöscht bleibt gelöscht, die Änderung geht nicht verloren ($order)', () async {
        final (a, b, ta, tb) = await pair();
        a.store.deleteTask(ta);
        await tick();
        edit(b, tb, title: 'noch schnell geändert');
        await settle(aFirst ? a : b, aFirst ? b : a);

        expect(serverTask(ta.id)['deleted'], true);
        expect(serverTask(ta.id)['title'], 'noch schnell geändert');
        expect(a.store.tasks, isEmpty);
        expect(b.store.tasks, isEmpty);
      });

      test('Abhaken am einen, Kategorie am anderen Gerät: erledigt samt Zeitpunkt bleibt ($order)', () async {
        final (a, b, ta, tb) = await pair();
        b.store.addCategory(name: 'Zweite', color: '#F07A5F', offset: 0);
        final second = b.store.categories.last.id;
        a.store.toggleTask(ta);
        await tick();
        b.store.updateTask(tb, title: tb.title, categoryId: second, dueDate: tb.dueDate, dueTime: null, subs: const []);
        await settle(aFirst ? a : b, aFirst ? b : a);
        await a.sync.sync();

        final row = serverTask(ta.id);
        expect(row['done'], true);
        expect(DateTime.parse(row['done_at'] as String), ta.doneAt);
        expect(row['category_id'], second);
        for (final d in [a, b]) {
          final t = d.store.taskById(ta.id)!;
          expect((t.done, t.doneAt, t.categoryId), (true, ta.doneAt, second));
        }
      });
    }

    test('Unteraufgabe: Haken am einen, neuer Text am anderen Gerät', () async {
      final (a, b, ta, tb) = await pair(subs: [(title: 'Teil', done: false)]);
      a.store.toggleSub(ta.subs.single);
      await tick();
      b.store.updateTask(
        tb,
        title: tb.title,
        categoryId: tb.categoryId,
        dueDate: tb.dueDate,
        dueTime: null,
        subs: [(id: tb.subs.single.id, title: 'Teil (genauer)')],
      );
      await settle(b, a);
      for (final d in [a, b]) {
        final s = d.store.taskById(ta.id)!.subs.single;
        expect((s.title, s.done), ('Teil (genauer)', true));
      }
    });

    test('Kategorie und Wochenblock: Name am einen, Rest am anderen Gerät', () async {
      final a = await device();
      cat(a);
      a.store.addBlocks(
        name: 'Schule',
        color: '#3D9BE9',
        days: [0],
        start: 480,
        end: 780,
        repeat: true,
        weekStart: today(),
      );
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      await tick();
      final ca = a.store.categories.single, cb = b.store.categories.single;
      a.store.updateCategory(ca, name: 'Umbenannt', color: ca.color, offset: ca.offset);
      a.store.updateBlock(
        a.store.blocks.single,
        name: 'Uni',
        color: '#3D9BE9',
        day: 0,
        start: 480,
        end: 780,
        repeat: true,
        weekStart: today(),
      );
      await tick();
      b.store.updateCategory(cb, name: cb.name, color: cb.color, offset: 3, listFrom: ListFrom.week);
      b.store.updateBlock(
        b.store.blocks.single,
        name: 'Schule',
        color: '#3D9BE9',
        day: 2,
        start: 540,
        end: 840,
        repeat: true,
        weekStart: today(),
      );
      await settle(a, b);
      for (final d in [a, b]) {
        final c = d.store.categories.single;
        expect((c.name, c.offset, c.listFrom), ('Umbenannt', 3, ListFrom.week));
        final w = d.store.blocks.single;
        expect((w.name, w.day, w.start, w.end), ('Uni', 2, 540, 840));
      }
    });

    test('Zeile ohne Feld-Zeitstempel: die ganze Zeile mit dem neueren Stand gewinnt', () async {
      final a = await device();
      final t = add(a, 'Start');
      await a.sync.sync();
      // Wie von einer älteren App-Version hochgeladen: neuer, aber ohne field_times.
      final later = nowUtc().add(const Duration(minutes: 1)).toIso8601String();
      server.put('tasks', {'id': t.id, 'title': 'alte App', 'due_date': '2026-12-24', 'updated_at': later});
      expect(serverTask(t.id)['field_times'], isNull, reason: 'die Zeitstempel passen nicht mehr zur Zeile');

      // Lokal inzwischen etwas anderes geändert – aber früher: verliert als Ganzes.
      edit(a, t, notes: 'geht verloren');
      await a.sync.sync();
      expect(serverTask(t.id)['title'], 'alte App');
      expect(serverTask(t.id)['notes'], '');
      final got = a.store.taskById(t.id)!;
      expect((got.title, got.notes, isoDate(got.dueDate)), ('alte App', '', '2026-12-24'));
      expect(await a.pending(), 0);

      // Ein älterer Stand ohne Zeitstempel überschreibt nichts.
      server.put('tasks', {'id': t.id, 'title': 'uralt', 'updated_at': t.createdAt.toIso8601String()});
      expect(serverTask(t.id)['title'], 'alte App');

      // Die nächste Änderung der neuen App bekommt wieder Zeitstempel und gewinnt.
      a.sync.online = false;
      clock = () => DateTime.now().add(const Duration(minutes: 2));
      addTearDown(() => clock = DateTime.now);
      edit(a, a.store.taskById(t.id)!, title: 'neue App');
      a.sync.online = true;
      await a.sync.sync();
      expect(serverTask(t.id)['title'], 'neue App');
      expect(serverTask(t.id)['due_date'], '2026-12-24');
      expect(serverTask(t.id)['field_times'], isA<Map<String, Object?>>());
    });

    test('Zeilen von vor dem Update (ohne Zeitstempel am Gerät) werden normal weiter abgeglichen', () async {
      final db = LocalDb(NativeDatabase.memory());
      final a = await device(db: db);
      final t = add(a, 'Start');
      await a.sync.sync();
      // Stand wie vor dem Update: am Gerät und am Server ohne field_times.
      await a.store.flush();
      await db.customStatement('UPDATE tasks SET field_times = NULL');
      serverTask(t.id)['field_times'] = null;

      final again = await device(db: db);
      await tick();
      edit(again, again.store.taskById(t.id)!, title: 'nach dem Update');
      await again.sync.sync();
      expect(serverTask(t.id)['title'], 'nach dem Update');
      final times = serverTask(t.id)['field_times'] as Map;
      expect(times.keys, unorderedEquals(tasksTable.groups.keys));
      expect(times['title'], serverTask(t.id)['updated_at']);
      expect(times['due'], isNot(times['title']), reason: 'nur der Titel wurde geändert');
    });

    test('Unlesbare Zeitstempel am Gerät halten den Abgleich nicht an (DAT80-1)', () async {
      final db = LocalDb(NativeDatabase.memory());
      final a = await device(db: db);
      final t = add(a, 'Start');
      await a.store.flush();
      await db.customStatement("UPDATE tasks SET field_times = 'x', title = 'kaputt', dirty = 1");
      await a.sync.sync();
      expect(serverTask(t.id)['title'], 'kaputt');
      expect(await a.pending(), 0);
      expect(a.sync.rejected, 0);
    });

    test('Server mit älterem schema.sql: es geht ohne field_times weiter, einmal mit Hinweis', () async {
      server.knowsFieldTimes = false;
      final a = await device();
      final events = <SyncEvent>[];
      final sub = a.sync.events.listen(events.add);
      final t = add(a, 'Start');
      await a.sync.sync();
      await tick();
      edit(a, t, title: 'geändert');
      await a.sync.sync();
      await tick();
      await sub.cancel();

      expect(serverTask(t.id)['title'], 'geändert');
      expect(serverTask(t.id).containsKey('field_times'), isFalse);
      expect(await a.pending(), 0);
      expect(a.sync.rejected, 0);
      expect(events.whereType<SchemaOutdated>(), hasLength(1));
    });

    test('Server ohne week_blocks.task_id: Blöcke gehen ohne die Aufgabe hoch', () async {
      server.unknownColumns.add('task_id');
      final a = await device();
      final t = add(a, 'Referat');
      a.store.addBlocks(
        name: 'Referat',
        color: '#3D9BE9',
        days: [0],
        start: 480,
        end: 540,
        repeat: false,
        weekStart: today(),
        taskId: t.id,
      );
      await a.sync.sync();
      final row = server.tables['week_blocks']!.single;
      expect(row.containsKey('task_id'), isFalse);
      expect(await a.pending(), 0);
      expect(a.sync.rejected, 0);
      // Am Gerät bleibt die Verbindung zur Aufgabe.
      expect(a.store.blocks.single.taskId, t.id);
    });

    test('Fehlende Spalte von der Datenbank gemeldet (42703): Blöcke gehen ohne die Aufgabe hoch', () async {
      // Befund DAT81-2: bisher galt nur PGRST204 als „Spalte fehlt“.
      server.unknownColumns.add('task_id');
      server.columnErrorFromPostgres = true;
      final a = await device();
      final t = add(a, 'Referat');
      a.store.addBlocks(
        name: 'Referat',
        color: '#3D9BE9',
        days: [0],
        start: 480,
        end: 540,
        repeat: false,
        weekStart: today(),
        taskId: t.id,
      );
      await a.sync.sync();
      expect(server.tables['week_blocks']!.single.containsKey('task_id'), isFalse);
      expect(await a.pending(), 0);
      expect(a.sync.rejected, 0);
    });

    test('meldet der Server subtasks.task_id als unbekannt, geht keine Unteraufgabe ohne Aufgabe hoch', () async {
      server.unknownColumns.add('task_id');
      final a = await device();
      a.store.addTask(
        title: 'Referat',
        categoryId: cat(a),
        dueDate: today(),
        dueTime: null,
        subs: [(title: 'Teil 1', done: false)],
      );
      await a.sync.sync();
      expect(server.tables['subtasks'] ?? const [], isEmpty);
      expect(await a.pending(), greaterThan(0));
    });

    test('Benachrichtigung kommt an und verträgt sich mit einem neuen Titel vom anderen Gerät', () async {
      final (a, b, ta, tb) = await pair();
      a.store.updateTask(
        ta,
        title: ta.title,
        categoryId: ta.categoryId,
        dueDate: ta.dueDate,
        dueTime: null,
        subs: const [],
        remind: 30,
      );
      await tick();
      edit(b, tb, title: 'Neuer Titel');
      await a.sync.sync();
      await b.sync.sync();
      await a.sync.sync();
      for (final d in [a, b]) {
        final t = d.store.tasks.single;
        expect((t.title, t.remind), ('Neuer Titel', 30));
      }
      expect(serverTask(ta.id)['remind_min'], 30);
    });

    test('Server ohne remind_min: die Benachrichtigung bleibt am Gerät, der Rest geht hoch', () async {
      server.unknownColumns.add('remind_min');
      final a = await device();
      final t = a.store.addTask(
        title: 'Arzt',
        categoryId: cat(a),
        dueDate: today(),
        dueTime: 600,
        remind: 30,
        subs: const [],
      );
      await a.sync.sync();
      await a.sync.sync();
      expect(serverTask(t.id)['title'], 'Arzt');
      expect(await a.pending(), 0);
      expect(a.sync.rejected, 0);
      expect(a.store.taskById(t.id)!.remind, 30);
    });

    test('Kategorie: Voreinstellung der Benachrichtigung kommt an, auch wenn schema.sql erst später läuft', () async {
      server.unknownColumns.add('remind_min');
      final a = await device();
      final c = a.store.categoryById(cat(a))!;
      a.store.updateCategory(c, name: c.name, color: c.color, offset: c.offset, remind: 45);
      await a.sync.sync();
      expect(await a.pending(), 0);
      expect(a.sync.rejected, 0);

      // schema.sql: die Spalte kommt mit Standardwert dazu, der Wert geht nach.
      server.unknownColumns.clear();
      for (final r in server.rows('categories')) {
        r['remind_min'] = 0;
      }
      await a.sync.sync();
      await a.sync.sync();
      expect(server.rows('categories').singleWhere((r) => r['id'] == c.id)['remind_min'], 45);
      final b = await device();
      await b.sync.sync();
      expect(b.store.categoryById(c.id)!.remind, 45);
    });

    test('Vermerk „Spalte fehlt am Server“ fällt erst nach gelungenem Upload weg', () async {
      server.unknownColumns.add('remind_min');
      final a = await device();
      final c = a.store.categoryById(cat(a))!;
      a.store.updateCategory(c, name: c.name, color: c.color, offset: c.offset, remind: 45);
      await a.sync.sync();
      expect(a.settings.unsent, {'categories.remind_min'});

      server.unknownColumns.clear();
      for (final r in server.rows('categories')) {
        r['remind_min'] = 0;
      }
      // Der Abruf bringt die Spalte, das Nachsenden scheitert.
      server
        ..rejectCode = '42501'
        ..reject = (table, row) => true;
      await a.sync.sync();
      expect(a.sync.lastError, isNotNull);
      expect(a.settings.unsent, {'categories.remind_min'}, reason: 'sonst ginge der Wert nie hoch');

      server.reject = null;
      await a.sync.sync();
      await a.sync.sync();
      expect(server.rows('categories').singleWhere((r) => r['id'] == c.id)['remind_min'], 45);
      expect(a.settings.unsent, isEmpty);
    });

    test('Wiederholung kommt an, auch wenn schema.sql erst später läuft', () async {
      server.unknownColumns.add('recurrence');
      final a = await device();
      final t = a.store.addTask(
        title: 'Miete',
        categoryId: cat(a),
        dueDate: today(),
        dueTime: null,
        recurrence: Recurrence.monthly,
        subs: const [],
      );
      final birthday = add(a, 'Max Mustermanns Geburtstag');
      await a.sync.sync();
      await a.sync.sync();
      expect(await a.pending(), 0);
      expect(a.sync.rejected, 0);
      expect(serverTask(t.id).containsKey('recurrence'), isFalse);
      expect(a.store.taskById(t.id)!.recurrence, Recurrence.monthly, reason: 'bleibt am Gerät');

      // Ein Gerät am alten Server: Der Geburtstag wiederholt sich dort weiter nach dem Titel.
      final b = await device();
      await b.sync.sync();
      expect(b.store.taskById(birthday.id)!.recurrence, isNull);

      // schema.sql: die Spalte kommt leer dazu, der Wert geht nach.
      server.unknownColumns.clear();
      for (final r in server.rows('tasks')) {
        r['recurrence'] = null;
      }
      await a.sync.sync();
      await a.sync.sync();
      expect(serverTask(t.id)['recurrence'], 'monthly');
      expect(serverTask(birthday.id)['recurrence'], isNull);
      await b.sync.sync();
      expect(b.store.taskById(t.id)!.recurrence, Recurrence.monthly);
      expect(a.store.taskById(t.id)!.recurrence, Recurrence.monthly);
    });

    for (final restart in [false, true]) {
      test('schema.sql erst später ausgeführt (${restart ? 'App neu gestartet' : 'App offen'}): '
          'die Benachrichtigung geht nach', () async {
        server.unknownColumns.addAll({'remind_min', 'task_id'});
        var a = await device();
        final t = add(a, 'Arzt');
        a.store.updateTask(
          t,
          title: t.title,
          categoryId: t.categoryId,
          dueDate: t.dueDate,
          dueTime: 600,
          subs: const [],
          remind: 30,
        );
        a.store.addBlocks(
          name: 'Schule',
          color: '#3D9BE9',
          days: [0],
          start: 480,
          end: 540,
          repeat: true,
          weekStart: today(),
          taskId: t.id,
          remind: 10,
        );
        await a.sync.sync();
        expect(await a.pending(), 0);
        expect(a.sync.rejected, 0, reason: 'auch zwei fehlende Spalten auf einmal');

        // schema.sql: die Spalten kommen mit Standardwert dazu.
        server.unknownColumns.clear();
        for (final r in server.rows('tasks')) {
          r['remind_min'] = 0;
        }
        for (final r in server.rows('week_blocks')) {
          r['remind_min'] = remindNone;
          r['task_id'] = null;
        }
        for (final r in server.rows('categories')) {
          r['remind_min'] = 0;
        }
        if (restart) {
          final before = a.settings.unsent;
          a = await device(db: a.store.db);
          a.settings.unsent = {...before};
        }
        await tick();
        // Eine andere Änderung an derselben Zeile darf den Wert nicht zurücksetzen.
        edit(a, a.store.taskById(t.id)!, title: 'Zahnarzt', dueTime: 600);
        await a.sync.sync();
        await a.sync.sync();
        expect(a.store.taskById(t.id)!.remind, 30);
        expect((a.store.blocks.single.remind, a.store.blocks.single.taskId), (10, t.id));
        expect(serverTask(t.id)['remind_min'], 30);
        expect(serverTask(t.id)['title'], 'Zahnarzt');
        final block = server.rows('week_blocks').single;
        expect((block['remind_min'], block['task_id']), (10, t.id));
        expect(a.settings.unsent, isEmpty);
        expect(await a.pending(), 0);
      });
    }

    test('Block aus einer Aufgabe: die Verbindung kommt auf dem anderen Gerät an', () async {
      final a = await device();
      final t = add(a, 'Referat');
      a.store.addBlocks(
        name: 'Referat',
        color: '#3D9BE9',
        days: [0],
        start: 480,
        end: 540,
        repeat: true,
        weekStart: today(),
        taskId: t.id,
      );
      await a.sync.sync();
      final b = await device();
      await b.sync.sync();
      expect(b.store.blocks.single.taskId, t.id);
    });

    test('Speichern ohne Änderung lässt Zeitstempel und updated_at, wie sie sind', () async {
      final a = await device();
      final t = add(a, 'Start');
      final before = t.updatedAt;
      await tick();
      edit(a, t);
      expect(t.updatedAt, before);
      await tick();
      edit(a, t, title: 'neu');
      expect(t.updatedAt.isAfter(before), isTrue);
    });

    test('Die Uhr eines Geräts geht nach: seine Änderung gilt trotzdem', () async {
      final a = await device();
      final t = add(a, 'Start');
      clock = () => DateTime.now().subtract(const Duration(hours: 1));
      addTearDown(() => clock = DateTime.now);
      edit(a, t, title: 'mit falscher Uhr');
      await a.sync.sync();
      expect(serverTask(t.id)['title'], 'mit falscher Uhr');
      expect(await a.pending(), 0);
    });

    test('Exakt gleicher Zeitpunkt im selben Feld: Es gilt der Stand, der zuerst am Server war', () async {
      final (a, b, ta, tb) = await pair();
      // Beide Uhren gehen nach: Beide Änderungen bekommen denselben Zeitpunkt knapp nach dem Stand.
      clock = () => DateTime.now().subtract(const Duration(hours: 1));
      addTearDown(() => clock = DateTime.now);
      edit(a, ta, title: 'von A');
      edit(b, tb, title: 'von B', notes: 'Notiz von B');
      expect(tb.updatedAt, ta.updatedAt);
      await settle(a, b);
      await b.sync.sync();

      expect(serverTask(ta.id)['title'], 'von A');
      for (final d in [a, b]) {
        expect(d.store.taskById(ta.id)!.title, 'von A');
        expect(d.store.taskById(ta.id)!.notes, 'Notiz von B', reason: 'die Notiz hat nur B geändert');
        expect(await d.pending(), 0);
        final again = Store(d.store.db);
        await again.load();
        expect(again.taskById(ta.id)!.title, 'von A');
      }
    });

    test('Derselbe Stand noch einmal ohne Zeitstempel (ältere App): die Zeitstempel am Server bleiben', () async {
      final a = await device();
      final t = add(a, 'Start');
      await a.sync.sync();
      final row = serverTask(t.id);
      server.put('tasks', {'id': t.id, 'title': 'Start', 'updated_at': row['updated_at'], 'field_times': null});
      expect(serverTask(t.id)['field_times'], isA<Map<String, Object?>>());
    });

    test('Eigene Spalten: erst nach schema.sql am Server, der übrige Abgleich geht weiter', () async {
      server.unknownTables.add('board_columns');
      final a = await device();
      void save(BoardColumn? c, {String name = 'Schule', List<String> cats = const []}) => a.store.saveBoardColumn(
        c,
        name: name,
        color: '#3D9BE9',
        categories: cats,
        periods: const ['today', 'tomorrow'],
        status: ColumnStatus.open,
        query: 'mathe',
      );
      add(a, 'Arzt');
      save(null, cats: [cat(a)]);
      await a.sync.sync();
      expect(server.rows('tasks'), hasLength(1));
      expect(server.rows('board_columns'), isEmpty);
      expect(await a.pending(), 1);

      server.unknownTables.clear();
      await a.sync.sync();
      expect(await a.pending(), 0);
      final b = await device();
      await b.sync.sync();
      final c = b.store.boardColumns.single;
      expect((c.name, c.categories.single, c.status, c.query), ('Schule', cat(a), ColumnStatus.open, 'mathe'));
      expect(c.periods, ['today', 'tomorrow']);

      // Zwei Geräte ändern verschiedene Felder: beides gilt.
      await tick();
      save(a.store.boardColumns.single, name: 'HTL', cats: [cat(a)]);
      b.store.saveBoardColumn(
        c,
        name: c.name,
        color: '#34C38F',
        categories: c.categories,
        periods: c.periods,
        status: c.status,
        query: c.query,
      );
      await a.sync.sync();
      await b.sync.sync();
      await a.sync.sync();
      for (final d in [a, b]) {
        expect((d.store.boardColumns.single.name, d.store.boardColumns.single.color), ('HTL', '#34C38F'));
      }
      a.store.deleteBoardColumn(a.store.boardColumns.single);
      await a.sync.sync();
      await b.sync.sync();
      expect(b.store.boardColumns, isEmpty);
    });

    test('Die Feld-Gruppen in schema.sql sind dieselben wie in der App', () {
      final sql = File('supabase/schema.sql').readAsStringSync();
      final start = sql.indexOf("field_groups constant jsonb := '") + "field_groups constant jsonb := '".length;
      final inSql = jsonDecode(sql.substring(start, sql.indexOf("';", start))) as Map<String, Object?>;
      final inApp = {
        for (final t in syncTables)
          if (t.groups.isNotEmpty) t.name: t.groups,
      };
      expect(inSql, inApp);
    });

    test('schema.sql entzieht anon das Aufrufrecht der Sync-Funktionen (AUTH-10)', () {
      final sql = File('supabase/schema.sql').readAsStringSync();
      expect(sql, contains('revoke execute on function public.sync_field_times(jsonb, timestamptz) from public, anon;'));
      expect(sql, contains('revoke execute on function public.sync_guard() from public, anon;'));
    });

    // TSW03-1: Bricht das Skript zwischen „create table“ und dem RLS-Block ab, darf keine Tabelle
    // ohne RLS stehen bleiben.
    test('schema.sql schaltet RLS direkt nach jedem create table ein', () {
      final sql = File('supabase/schema.sql').readAsStringSync().replaceAll('\r\n', '\n');
      final created = RegExp(r'^create table if not exists public\.(\w+) \(\n[\s\S]*?^\);\n(.*)$', multiLine: true)
          .allMatches(sql)
          .toList();
      expect(created.map((m) => m[1]).toSet(), {for (final t in syncTables) t.name, 'settings'});
      for (final m in created) {
        expect(m[2], 'alter table public.${m[1]} enable row level security;', reason: m[1]);
      }
      expect(sql.trimRight().split('\n').last, "notify pgrst, 'reload schema';");
    });

    // TSW06-1, AUTH-8: anon braucht nur categories (Verbindungstest in cloud.dart); ältere Projekte
    // geben anon von selbst alle Rechte, die müssen weg.
    test('schema.sql gibt anon nur Lesen auf categories', () {
      final sql = File('supabase/schema.sql').readAsStringSync().replaceAll('\r\n', '\n');
      final anon = RegExp(r'^.*\banon\b.*$', multiLine: true)
          .allMatches(sql)
          .map((m) => m[0]!.trim())
          .where((l) => !l.startsWith('--'))
          .toList();
      expect(anon, [
        "execute format('revoke all on public.%I from anon', t);",
        "execute format('grant select on public.%I to anon', t);",
        // AUTH-10: entzieht nur Rechte
        'revoke execute on function public.sync_field_times(jsonb, timestamptz) from public, anon;',
        'revoke execute on function public.sync_guard() from public, anon;',
      ]);
      expect(sql, contains("if t = 'categories' then\n      execute format('grant select on public.%I to anon', t);\n    end if;"));
      expect(sql.indexOf('revoke all on public.%I from anon'), lessThan(sql.indexOf('grant select on public.%I to anon')));
    });

    test('Die erlaubten Werte in schema.sql sind dieselben wie in der App', () {
      final sql = File('supabase/schema.sql').readAsStringSync();
      // Jede Stelle (Tabelle anlegen und spätere `alter table`) muss dieselbe Liste haben.
      void choices(String col, List<Object> app) {
        final found = [
          for (final m in RegExp(r'\b' + col + r' in \(([^)]*)\)').allMatches(sql))
            [for (final v in m[1]!.split(',')) v.trim().replaceAll("'", '')],
        ];
        expect(found, isNotEmpty, reason: col);
        expect(found, everyElement([for (final v in app) v is Enum ? v.name : '$v']), reason: col);
      }

      void range(String col, (int, int) app) {
        final found = [
          for (final m in RegExp(r'\b' + col + r' between (-?\d+) and (\d+)').allMatches(sql))
            (int.parse(m[1]!), int.parse(m[2]!)),
        ];
        expect(found, isNotEmpty, reason: col);
        expect(found, everyElement(app), reason: col);
      }

      choices('lang', SettingsStore.languages);
      choices('mode', AppMode.values);
      choices('raster', SettingsStore.rasterChoices);
      range('day_start', (SettingsStore.dayStartMin, SettingsStore.dayStartMax));
      range('day_end', (SettingsStore.dayEndMin, SettingsStore.dayEndMax));
      choices('list_from', ListFrom.values);
      choices('status', ColumnStatus.values);
      choices('recurrence', Recurrence.values);
      range('remind_min', (remindNone, remindMax));
    });
  });
}

/// Lokale Datenbank, die während der Abfrage der Warteschlange etwas tun kann.
class _HookDb extends LocalDb {
  _HookDb() : super(NativeDatabase.memory());

  void Function()? onDirtyTaskIds;

  @override
  Future<Set<String>> dirtyTaskIds() async {
    final ids = await super.dirtyTaskIds();
    onDirtyTaskIds?.call();
    return ids;
  }
}
