import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo_liste/app_services.dart';
import 'package:todo_liste/data/cloud.dart';
import 'package:todo_liste/data/settings_store.dart';
import 'package:todo_liste/data/sql/sql_backend.dart';
import 'package:todo_liste/data/sql/sql_config.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/data/sync_service.dart';
import 'package:todo_liste/services/home_widgets.dart';
import 'package:todo_liste/services/reminders.dart';
import 'package:todo_liste/util/dates.dart';

import 'fake_sql.dart';
import 'fake_supabase.dart';
import 'harness.dart';

/// Wechsel zu einem anderen Konto bzw. einer anderen Datenbank: Nicht hochgeladene Änderungen
/// werden nur nach Rückfrage gelöscht (Befund AUTH-1) – für Supabase und die eigene SQL-Datenbank.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUpAll(initializeDateFormatting);

  const other = 'alt.supabase.co|anderes-konto';

  SqlConfig sqlConfig(FakeSqlServer server) => SqlConfig(
    kind: server.kind,
    host: 'db.example.com',
    port: server.kind.defaultPort,
    database: 'todo',
    user: 'max',
    password: 'geheim',
  );

  /// Lokale Daten eines anderen Kontos; mit [withTask] ist davon noch etwas nicht hochgeladen.
  Future<AppServices> servicesOfOther(
    SyncService Function(Store store, SettingsStore settings, Cloud cloud) sync, {
    Cloud? cloud,
    bool withTask = true,
  }) async {
    final app = await makeServices(sync: sync, cloud: cloud);
    await app.settings.adoptOwner(other);
    if (withTask) {
      app.store.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
      app.store.addTask(
        title: 'Noch nicht hochgeladen',
        categoryId: app.store.categories.first.id,
        dueDate: today(),
        dueTime: null,
        subs: const [],
      );
      await app.store.refreshPending();
    }
    return app;
  }

  /// Wartet den Abgleich nach dem Verbinden ab (läuft ohne `await` an) und räumt auf.
  Future<void> close(AppServices app) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await app.sync.idle();
    await app.sync.detach();
    app.sync.dispose();
    app.dispose();
  }

  group('Eigene SQL-Datenbank', () {
    late FakeSqlServer server;
    SyncService sqlSync(Store store, SettingsStore settings, Cloud c) => SyncService(
      store: store,
      settings: settings,
      cloud: c,
      sql: SqlBackend(config: () => settings.sql, open: server.connect),
    );

    setUp(() => server = FakeSqlServer(SqlKind.mysql));

    test('Abgelehnt: nichts wird gelöscht, die Einrichtung bleibt die alte', () async {
      final app = await servicesOfOther(sqlSync);
      int? asked;
      app.confirmDiscard = (n) async {
        asked = n;
        return false;
      };
      expect(await app.connectSql(sqlConfig(server)), isFalse);
      expect(asked, greaterThan(0));
      expect(app.store.tasks, hasLength(1));
      expect(app.settings.owner, other);
      expect(app.settings.syncMode, SyncMode.local);
      await close(app);
    });

    test('Bestätigt: die fremden Daten werden gelöscht, die neue Datenbank übernommen', () async {
      final app = await servicesOfOther(sqlSync);
      app.confirmDiscard = (_) async => true;
      final c = sqlConfig(server);
      await app.testSql(c);
      expect(await app.connectSql(c), isTrue);
      expect(app.store.tasks, isEmpty);
      expect(app.settings.owner, c.owner);
      await close(app);
    });

    test('Ohne Bildschirm, der nachfragen kann, wird nichts gelöscht', () async {
      final app = await servicesOfOther(sqlSync);
      expect(await app.connectSql(sqlConfig(server)), isFalse);
      expect(app.store.tasks, hasLength(1));
      await close(app);
    });

    test('Alles hochgeladen: keine Rückfrage', () async {
      final app = await servicesOfOther(sqlSync, withTask: false);
      app.confirmDiscard = (_) async => fail('Es gibt nichts zu verlieren – keine Rückfrage');
      await app.testSql(sqlConfig(server));
      expect(await app.connectSql(sqlConfig(server)), isTrue);
      await close(app);
    });
  });

  group('Supabase', () {
    late FakeSupabase server;
    setUp(() async => server = await FakeSupabase.start());
    tearDown(() => server.stop());

    test('Anmeldung mit anderem Konto abgelehnt: wieder abgemeldet, nichts gelöscht', () async {
      final cloud = FakeCloud(server.url);
      final app = await servicesOfOther(
        (st, se, c) => SyncService(store: st, settings: se, cloud: c),
        cloud: cloud,
      );
      app.confirmDiscard = (_) async => false;
      await app.connectCloud(CloudConfig(server.url, 'sb_publishable_test_key_123'));
      expect(cloud.signedIn, isFalse);
      expect(app.store.tasks, hasLength(1));
      expect(app.settings.owner, other);
      await close(app);
    });

    test('Anmeldung mit anderem Konto bestätigt: die fremden Daten werden gelöscht', () async {
      final cloud = FakeCloud(server.url);
      final app = await servicesOfOther(
        (st, se, c) => SyncService(store: st, settings: se, cloud: c),
        cloud: cloud,
      );
      app.confirmDiscard = (_) async => true;
      final c = CloudConfig(server.url, 'sb_publishable_test_key_123');
      await app.connectCloud(c);
      expect(cloud.signedIn, isTrue);
      expect(app.store.tasks, isEmpty);
      expect(app.settings.owner, '${c.host}|user-1');
      await close(app);
    });
    test('Scheitert das Übernehmen des Kontos, bleibt kein halber Zustand (ERR-8)', () async {
      final cloud = FakeCloud(server.url);
      final app = await servicesOfOther(
        (st, se, c) => SyncService(store: st, settings: se, cloud: c),
        cloud: cloud,
      );
      var fail = true;
      app.confirmDiscard = (_) async => fail ? throw StateError('Rückfrage kaputt') : true;
      final c = CloudConfig(server.url, 'sb_publishable_test_key_123');
      await app.connectCloud(c); // wirft nicht
      expect(app.settings.owner, other, reason: 'nichts übernommen');
      // Ein neuer Versuch klappt.
      fail = false;
      await app.connectCloud(c);
      expect(app.settings.owner, '${c.host}|user-1');
      await close(app);
    });
  });

  group('Supabase: Anmelden und Abmelden (AUTH-3)', () {
    late FakeSupabase server;
    HttpOverrides? before;
    setUp(() async {
      server = await FakeSupabase.start();
      // Echte HTTP-Anfragen an den nachgebauten Server zulassen (die Test-Bindung sperrt sie sonst).
      before = HttpOverrides.current;
      HttpOverrides.global = null;
    });
    tearDown(() async {
      HttpOverrides.global = before;
      await server.stop();
    });

    SyncService supa(Store st, SettingsStore se, Cloud c) => SyncService(store: st, settings: se, cloud: c);
    CloudConfig config() => CloudConfig(server.url, 'sb_publishable_test_key_123');

    /// Lokale Daten von [owner] (`null` = „Nur auf diesem Gerät“) mit einer nicht hochgeladenen Aufgabe.
    Future<(AppServices, FakeCloud)> device(String? owner) async {
      final cloud = FakeCloud(server.url);
      final app = owner == null
          ? await makeServices(sync: supa, cloud: cloud)
          : await servicesOfOther(supa, cloud: cloud);
      if (owner == null) {
        app.store.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
        app.store.addTask(
          title: 'Noch nicht hochgeladen',
          categoryId: app.store.categories.first.id,
          dueDate: today(),
          dueTime: null,
          subs: const [],
        );
      } else {
        await app.settings.adoptOwner(owner);
      }
      app.confirmDiscard = (_) async => fail('keine Rückfrage erwartet');
      return (app, cloud);
    }

    test('Nur auf diesem Gerät, dann angemeldet: die Daten bleiben und gehen hoch', () async {
      final (app, cloud) = await device(null);
      final c = config();
      await app.connectCloud(c);
      expect(cloud.signedIn, isTrue);
      expect(app.settings.owner, '${c.host}|user-1');
      expect(app.store.tasks, hasLength(1));
      // Der Abgleich nach dem Anmelden läuft ohne `await` an.
      for (var i = 0; i < 100 && server.tables['tasks'] == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(server.tables['tasks']?.map((r) => r['title']), ['Noch nicht hochgeladen']);
      await close(app);
    });

    test('Dasselbe Konto wieder angemeldet: keine Rückfrage, nichts gelöscht', () async {
      final (app, cloud) = await device('${config().host}|user-1');
      await app.connectCloud(config());
      expect(cloud.signedIn, isTrue);
      expect(app.store.tasks, hasLength(1));
      await close(app);
    });

    test('Gleiche Benutzer-ID auf einem anderen Server: gilt als anderes Konto', () async {
      final (app, cloud) = await device('anders.supabase.co|user-1');
      int? asked;
      app.confirmDiscard = (n) async {
        asked = n;
        return false;
      };
      await app.connectCloud(config());
      expect(asked, greaterThan(0));
      expect(cloud.signedIn, isFalse);
      expect(app.store.tasks, hasLength(1));
      expect(app.settings.owner, 'anders.supabase.co|user-1');
      await close(app);
    });

    test('Abmelden: Daten und Besitzer bleiben; wieder angemeldet fragt nicht nach', () async {
      final (app, cloud) = await device(null);
      final c = config();
      await app.connectCloud(c);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await app.signOut();
      expect(cloud.signedIn, isFalse);
      expect(app.signedIn, isFalse);
      expect(app.store.tasks, hasLength(1));
      expect(app.settings.owner, '${c.host}|user-1');

      cloud.signedIn = true;
      await app.connectCloud(c);
      expect(app.signedIn, isTrue);
      expect(app.store.tasks, hasLength(1));
      await close(app);
    });

    // AUTH-5: Abgemeldet zeigen Widgets und Erinnerungen nichts mehr aus den Daten am Gerät.
    test('Abmelden leert Widgets und Erinnerungen, nach dem Anmelden sind sie wieder da', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android; // Widgets gibt es nur unter Android
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final reminders = _RecordingReminders();
      final cloud = FakeCloud(server.url);
      final app = await makeServices(sync: supa, cloud: cloud, reminders: reminders);
      app.store.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
      app.store.addTask(
        title: 'Zahnarzt',
        categoryId: app.store.categories.first.id,
        dueDate: today().add(const Duration(days: 1)),
        dueTime: 600,
        remind: 0,
        subs: const [],
      );
      app.enterApp(l10n('de'));
      final prefs = await SharedPreferences.getInstance();
      // Widgets und Erinnerungen werden gebündelt nach einer kurzen Pause neu geschrieben.
      Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 3000));

      await app.connectCloud(config());
      await settle();
      expect(reminders.last, hasLength(1));
      expect(prefs.getString(HomeWidgets.prefsKey), contains('Zahnarzt'));

      await app.signOut();
      await settle();
      expect(app.signedIn, isFalse);
      expect(reminders.last, isEmpty);
      expect(prefs.getString(HomeWidgets.prefsKey), isNull);
      expect(app.store.tasks, hasLength(1), reason: 'die Daten bleiben am Gerät');

      cloud.signedIn = true;
      await app.connectCloud(config());
      await settle();
      expect(reminders.last, hasLength(1));
      expect(prefs.getString(HomeWidgets.prefsKey), contains('Zahnarzt'));
      await close(app);
    });
  });

  testWidgets('Die Rückfrage erscheint als Dialog; „Abbrechen“ behält die Daten', (tester) async {
    final l = l10n('de');
    final server = FakeSqlServer(SqlKind.mysql);
    final app = await tester.runAsync(
      () => servicesOfOther(
        (st, se, c) => SyncService(
          store: st,
          settings: se,
          cloud: c,
          sql: SqlBackend(config: () => se.sql, open: server.connect),
        ),
      ),
    );
    await pumpApp(tester, app!);
    late Future<bool> result;
    await tester.runAsync(() async {
      result = app.connectSql(sqlConfig(server));
      // Bis der Dialog offen ist (Warteschlange zählen braucht die echte Datenbank).
      for (var i = 0; i < 50 && find.text(l.discardTitle).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.text(l.discardTitle), findsOneWidget);
    expect(find.text(l.discardBody(app.store.pending)), findsOneWidget);
    await tester.tap(find.text(l.cancel));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => result), isFalse);
    expect(find.text(l.discardTitle), findsNothing);
    expect(app.store.tasks, hasLength(1));
    await finishApp(tester, app);
  });
}

/// Merkt sich, was zuletzt geplant werden sollte (ohne echtes Benachrichtigungs-Plugin).
class _RecordingReminders extends Reminders {
  List<Reminder>? last;

  @override
  Future<bool> reschedule(List<Reminder> items, {required bool enabled, bool exact = false}) async {
    last = items;
    return true;
  }
}
