import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/settings_store.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/data/sync_service.dart';
import 'package:todo_liste/util/dates.dart';

import 'fake_supabase.dart';
import 'harness.dart';

/// Netzstatus, der nie antwortet oder im Strom einen Fehler meldet.
class _OddConnectivity implements Connectivity {
  final _c = StreamController<List<ConnectivityResult>>.broadcast();

  @override
  Future<List<ConnectivityResult>> checkConnectivity() => Completer<List<ConnectivityResult>>().future;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => _c.stream;

  Future<void> close() => _c.close();
}

/// Netz beim Start und Wechsel online/offline: was `SyncService.start` und `_setOnline` melden
/// und wann sie abgleichen. Der Netzstatus darf den Start nicht aufhalten und den Abgleich nicht
/// dauerhaft sperren.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Die Test-Bindung sperrt HTTP – der Test-Server läuft aber wirklich auf localhost.
  HttpOverrides.global = null;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeSupabase server;
  final cleanup = <Future<void> Function()>[];

  setUp(() async => server = await FakeSupabase.start());
  tearDown(() async {
    for (final f in cleanup.reversed) {
      await f();
    }
    cleanup.clear();
    await server.stop();
  });

  Future<({Store store, SyncService sync, List<SyncEvent> events})> device(
    FakeConnectivity conn, {
    String mode = 'cloud',
  }) async {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({
      'sync.v1': jsonEncode({'mode': mode, 'url': server.url, 'key': 'k', 'owner': 'localhost|user-1'}),
    });
    final settings = SettingsStore(await SharedPreferences.getInstance());
    final store = Store(LocalDb(NativeDatabase.memory()));
    await store.load();
    store.onLocalChange = () {};
    final sync = SyncService(store: store, settings: settings, cloud: FakeCloud(server.url), connectivity: conn);
    final events = <SyncEvent>[];
    final sub = sync.events.listen(events.add);
    cleanup.add(() async {
      await sub.cancel();
      await sync.idle();
      await store.refreshPending();
      sync.dispose();
      await store.db.close();
    });
    return (store: store, sync: sync, events: events);
  }

  /// Lässt Stream-Ereignisse und den angestoßenen Abgleich durchlaufen.
  Future<void> settle(SyncService sync) async {
    await Future<void>.delayed(Duration.zero);
    await sync.idle();
  }

  test('Start ohne Netz: offline, nach dem Einschalten BackOnline mit Zahl und Abgleich', () async {
    final conn = FakeConnectivity(online: false);
    final d = await device(conn);
    await d.sync.start();
    expect(d.sync.online, isFalse);
    d.sync.active = true;

    d.store.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
    final t = d.store.addTask(
      title: 'offline',
      categoryId: d.store.categories.first.id,
      dueDate: today(),
      dueTime: null,
      subs: const [],
    );
    await d.store.refreshPending();
    final n = d.store.pending + (d.sync.settings.dirty ? 1 : 0);
    expect(n, greaterThan(0));

    conn.set(true);
    await settle(d.sync);
    expect(d.sync.online, isTrue);
    expect(d.events.whereType<BackOnline>().single.pending, n);
    await d.store.refreshPending();
    expect(d.store.pending, 0);
    expect(server.rows('tasks').map((r) => r['id']), contains(t.id));
  });

  test('Plugin wirft beim Start: gilt als online, spätere Wechsel kommen trotzdem an', () async {
    final conn = FakeConnectivity(throws: true);
    final d = await device(conn);
    await d.sync.start();
    expect(d.sync.online, isTrue);
    conn.set(false);
    await settle(d.sync);
    expect(d.sync.online, isFalse);
  });

  test('Ohne aktive Oberfläche und im lokalen Modus: keine Meldungen', () async {
    final conn = FakeConnectivity();
    final d = await device(conn);
    await d.sync.start();
    conn.set(false);
    conn.set(true);
    await settle(d.sync);
    expect(d.events, isEmpty, reason: 'active == false');

    final conn2 = FakeConnectivity();
    final local = await device(conn2, mode: 'local');
    await local.sync.start();
    local.sync.active = true;
    conn2.set(false);
    conn2.set(true);
    await settle(local.sync);
    expect(local.events, isEmpty, reason: 'lokaler Modus');
  });

  test('Zweimal derselbe Zustand meldet nur einmal; ohne Änderungen BackOnline(0)', () async {
    final conn = FakeConnectivity();
    final d = await device(conn);
    await d.sync.start();
    d.sync.active = true;
    conn.set(false);
    conn.set(false);
    await settle(d.sync);
    expect(d.events.whereType<WentOffline>(), hasLength(1));

    conn.set(true);
    conn.set(true);
    await settle(d.sync);
    final back = d.events.whereType<BackOnline>().toList();
    expect(back, hasLength(1));
    expect(back.single.pending, 0);
  });

  test('Netzstatus antwortet nicht oder meldet einen Fehler: im Zweifel online', () async {
    final conn = _OddConnectivity();
    final app = await makeServices(
      sync: (store, settings, c) => SyncService(store: store, settings: settings, cloud: c, connectivity: conn),
    );
    final watch = Stopwatch()..start();
    await app.sync.start();
    expect(watch.elapsed, lessThan(SyncService.connectivityTimeout * 2));
    expect(app.sync.online, isTrue);

    conn._c.add([ConnectivityResult.none]);
    await Future<void>.delayed(Duration.zero);
    expect(app.sync.online, isFalse);

    conn._c.addError(StateError('Plattform'));
    await Future<void>.delayed(Duration.zero);
    expect(app.sync.online, isTrue);
    app.sync.dispose();
    await conn.close();
  });
}
