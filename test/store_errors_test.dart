import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/data/settings_store.dart';
import 'package:todo_liste/data/sql/sql_backend.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/screens/ui_state.dart';
import 'package:todo_liste/util/dates.dart';

/// Lokale Datenbank, deren Schreibvorgänge der Test scheitern lassen kann (Datenbank gesperrt,
/// Speicher voll).
class FailingDb extends LocalDb {
  FailingDb() : super(NativeDatabase.memory());

  bool failPut = false, failPutAll = false, failArchive = false;

  /// Nur Schreibvorgänge in diese Tabelle scheitern.
  String? failPutTable;

  static Future<void> _error() => Future.error(StateError('Datenbank gesperrt'));

  @override
  Future<void> put(TableSpec t, Map<String, Object?> row, {required bool dirty}) =>
      failPut || t.name == failPutTable ? _error() : super.put(t, row, dirty: dirty);

  @override
  Future<void> putAll(TableSpec t, Iterable<Map<String, Object?>> rows, {required bool dirty}) =>
      failPutAll ? _error() : super.putAll(t, rows, dirty: dirty);

  @override
  Future<void> moveToArchive(Iterable<ArchivedDone> entries) => failArchive ? _error() : super.moveToArchive(entries);
}

/// Einstellungs-Speicher, bei dem das Schreiben scheitern kann (`setString` liefert `false`).
class FailingPrefs implements SharedPreferences {
  FailingPrefs(this._inner);
  final SharedPreferences _inner;
  bool failWrites = false;

  @override
  String? getString(String key) => _inner.getString(key);

  @override
  bool containsKey(String key) => _inner.containsKey(key);

  @override
  Future<bool> setString(String key, String value) async => !failWrites && await _inner.setString(key, value);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FailingDb db;
  late Store store;

  setUp(() async {
    db = FailingDb();
    store = Store(db);
    await store.load();
    store.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
    await store.flush();
  });

  tearDown(() async {
    await store.refreshPending();
    await db.close();
  });

  String cat() => store.categories.first.id;

  group('Schreibfehler der lokalen Datenbank', () {
    test('Scheitert das Speichern, wird es gemeldet und der Speicher zeigt den gespeicherten Stand', () async {
      final keep = store.addTask(
        title: 'gespeichert',
        categoryId: cat(),
        dueDate: today(),
        dueTime: null,
        subs: const [],
      );
      await store.flush();
      final failures = <void>[];
      final sub = store.writeFailures.listen(failures.add);
      db.failPut = true;
      store.addTask(title: 'verloren', categoryId: cat(), dueDate: today(), dueTime: null, subs: const []);
      await store.flush();
      await store.reloaded;
      await sub.cancel();
      db.failPut = false;
      expect(failures, hasLength(1));
      expect(store.tasks.map((t) => t.title), ['gespeichert'], reason: 'nicht Gespeichertes darf nicht stehen bleiben');
      expect(store.taskById(keep.id), isNotNull);
    });

    test('Aufgabe und Unteraufgaben gehen zusammen in die Datenbank oder gar nicht', () async {
      // Befund DAT40-7: früher stand die Aufgabe danach ohne ihre Unteraufgaben in der Datenbank.
      db.failPutTable = subtasksTable.name;
      store.addTask(
        title: 'halb',
        categoryId: cat(),
        dueDate: today(),
        dueTime: null,
        subs: const [(title: 'a', done: false)],
      );
      await store.flush();
      await store.reloaded;
      db.failPutTable = null;
      expect(await db.all(tasksTable), isEmpty, reason: 'keine Aufgabe ohne ihre Unteraufgaben');
      expect(store.tasks, isEmpty);
    });

    test('refreshPending zählt auch nach einem Schreibfehler', () async {
      db.failPut = true;
      store.addTask(title: 'x', categoryId: cat(), dueDate: today(), dueTime: null, subs: const []);
      await expectLater(store.refreshPending(), completes);
      await store.reloaded;
      db.failPut = false;
      await store.refreshPending();
      expect(store.pending, await db.pendingCount());
    });

    test('applyRemote: scheitert das Schreiben, gilt die Zeile beim nächsten Abruf noch als neu', () async {
      final now = nowUtc();
      final row = Task(
        id: 'vom-server',
        title: 'vom Server',
        categoryId: cat(),
        dueDate: today(),
        dueTime: null,
        done: false,
        doneAt: null,
        createdAt: now,
        updatedAt: now,
      ).toJson();
      db.failPutAll = true;
      await expectLater(store.applyRemote(tasksTable, [row]), throwsA(anything));
      db.failPutAll = false;
      expect(store.taskById('vom-server'), isNull);
      expect(store.isNews(tasksTable, row), isTrue);
      await store.applyRemote(tasksTable, [row]);
      expect(store.taskById('vom-server')?.title, 'vom Server');
    });

    test('archiveOldDone: nach einem Rollback bleibt die Aufgabe im Speicher', () async {
      final t = store.addTask(title: 'alt', categoryId: cat(), dueDate: today(), dueTime: null, subs: const []);
      store.toggleTask(t);
      t.doneAt = nowUtc().subtract(const Duration(days: 30));
      await store.flush();
      await db.markClean(tasksTable, (await db.dirtyRows(tasksTable)).firstWhere((r) => r['id'] == t.id));
      // Erst die Zeile mit dem alten Erledigt-Datum speichern und als hochgeladen markieren.
      await db.put(tasksTable, t.toJson(), dirty: false);
      db.failArchive = true;
      await expectLater(store.archiveOldDone(), throwsA(anything));
      db.failArchive = false;
      expect(store.tasks.map((x) => x.id), contains(t.id));
      expect(store.olderWaiting(), 0);
    });
  });

  group('Kaputte Zeilen überspringen', () {
    Future<SettingsStore> settingsWith(Map<String, Object> prefs) async {
      SharedPreferences.resetStatic();
      SharedPreferences.setMockInitialValues(prefs);
      return SettingsStore(await SharedPreferences.getInstance());
    }

    test('Einstellungen mit falschen Typen: Standardwerte statt Absturz', () async {
      final s = await settingsWith({
        'settings.v1': '{"lang":7,"theme":3,"raster":"15","day_start":"x","updated_at":"kein Datum","dirty":"ja"}',
        'sync.v1':
            '{"mode":"cloud","url":1,"key":"k","owner":"h|u","cursor":{"tasks":3,"habits":"2026-01-01"},"unsent":"x"}',
        'device.v1': '{"week_first":"x","board_visible":[1],"board_hidden":"a"}',
      });
      expect(s.theme, 'himmel');
      expect(s.raster, 15);
      expect(s.dayStart, 6);
      expect(s.updatedAt, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      expect(s.dirty, isFalse);
      expect(s.syncMode, SyncMode.cloud);
      expect(s.cloud, isNull);
      expect(s.owner, 'h|u');
      expect(s.pullCursor, {'habits': '2026-01-01'});
      expect(s.unsent, isEmpty);
      expect(s.weekFirstDay, 0);
      expect(s.boardHidden, isEmpty);
    });

    test('Ungültige Werte über update werden wie beim Lesen begrenzt', () async {
      final s = await settingsWith({});
      final lang = s.lang;
      s.update((x) {
        x.dayStart = 20;
        x.dayEnd = 30;
        x.lang = 'xx';
      });
      expect(s.dayStart, SettingsStore.dayStartMax);
      expect(s.dayEnd, SettingsStore.dayEndMax);
      expect(s.dayEnd - s.dayStart, greaterThanOrEqualTo(SettingsStore.minDayHours));
      expect(s.lang, lang, reason: 'unbekannte Sprache bleibt aus');
    });

    test('Spalten der Kategorien: Doppelte werden beim Lesen und Ändern entfernt', () async {
      final s = await settingsWith({'device.v1': '{"board_cats":["a","a","b"],"board_order":["k-a","k-a"]}'});
      expect(s.boardCats, ['a', 'b']);
      expect(s.boardOrder, ['k-a']);
      s.updateDevice((x) => x.boardCats.add('b'));
      expect(s.boardCats, ['a', 'b']);
      s.updateDevice((x) => x.boardCats.remove('b'));
      expect(s.boardCats, ['a']);
    });

    test('Ansicht der Aufgaben: unbekannte Sortierung gilt als „nach Datum“', () async {
      final s = await settingsWith({'device.v1': '{"task_sort":"xyz","hide_done":"ja"}'});
      final ui = UiState(s);
      expect((ui.sort, ui.hideDone), (SortMode.date, false));
      ui.set((x) => x.sort = SortMode.name);
      expect(s.taskSort, 'name');
      ui.dispose();
    });

    test('Gültiges JSON, aber kein Objekt: kein Absturz', () async {
      final s = await settingsWith({'settings.v1': '[1,2]', 'device.v1': '"text"', 'sync.v1': '{"mode":"local"}'});
      expect(s.theme, 'himmel');
      expect(s.syncMode, SyncMode.local);
      expect(s.owner, isNull, reason: 'gültig gespeichert, nur ohne Konto');
    });

    test('Unlesbares sync.v1: Besitzer unbekannt, nicht „ohne Konto“', () async {
      for (final raw in ['kaputt', '[]', '{"owner":5}']) {
        final s = await settingsWith({'sync.v1': raw});
        expect(s.owner, SettingsStore.unknownOwner, reason: raw);
      }
      expect((await settingsWith({})).owner, isNull);
    });

    test('Einstellungen vom Server mit unlesbarem Zeitstempel werden nicht übernommen', () async {
      final s = await settingsWith({});
      expect(s.mergeRemote({'theme': 'wald', 'updated_at': 12}), isFalse);
      expect(s.theme, 'himmel');
    });

    test('Leeres oder überlanges Theme vom Server wird nicht übernommen, unbekanntes schon', () async {
      final s = await settingsWith({});
      var at = 1;
      bool merge(String theme) =>
          s.mergeRemote({'theme': theme, 'updated_at': DateTime.utc(2030, 1, 1, 0, 0, at++).toIso8601String()});
      expect(merge(''), isTrue);
      expect(s.theme, 'himmel');
      expect(merge('x' * (SettingsStore.themeIdMax + 1)), isTrue);
      expect(s.theme, 'himmel');
      expect(merge('neu-in-v9'), isTrue);
      expect(s.theme, 'neu-in-v9');
    });

    test('Unlesbare lokale Zeile: der Start geht weiter, die Zeile bleibt in der Datenbank', () async {
      final ok = store.addTask(title: 'ok', categoryId: cat(), dueDate: today(), dueTime: null, subs: const []);
      await store.flush();
      await db.put(tasksTable, {...ok.toJson(), 'id': 'kaputt', 'due_date': 'kein Datum'}, dirty: false);
      await store.load();
      expect(store.tasks.map((t) => t.title), ['ok']);
      expect(store.skippedLocal, 1);
      expect((await db.all(tasksTable)).map((r) => r['id']), contains('kaputt'));
    });

    test('Unlesbare Server-Zeile: wird übersprungen, die übrigen kommen an', () async {
      final now = nowUtc();
      Map<String, Object?> row(String id) => Task(
        id: id,
        title: id,
        categoryId: cat(),
        dueDate: today(),
        dueTime: null,
        done: false,
        doneAt: null,
        createdAt: now,
        updatedAt: now,
      ).toJson();
      await store.applyRemote(tasksTable, [
        row('a'),
        {...row('kaputt'), 'title': null},
        {...row('ohne-datum'), 'due_date': 7},
        row('b'),
      ]);
      expect(store.tasks.map((t) => t.id), containsAll(['a', 'b']));
      expect(store.taskById('kaputt'), isNull);
      expect(store.skippedRemote, 2);
      await store.applyRemote(habitLogsTable, [
        {'habit_id': 3, 'day': '2026-11-18', 'done': true, 'updated_at': now.toIso8601String()},
      ]);
      expect(store.skippedRemote, 3);
      expect(
        store.returningFromArchive([
          {'id': 'x', 'title': 1},
        ]),
        isEmpty,
      );
    });

    test('Eigene SQL-Datenbank: unbrauchbare Werte lassen die Seite nicht scheitern', () {
      final r = SqlBackend.fromDb(tasksTable, {
        'id': 'x',
        'remind_min': 'viel',
        'field_times': '{kaputt',
        'updated_at': '2026-11-18T10:00:00.000Z',
      });
      expect(r['remind_min'], 'viel');
      expect(r['field_times'], isNull);
    });
  });

  group('Einstellungen: Schreibfehler und unlesbare Adressen', () {
    Future<FailingPrefs> prefsWith(Map<String, Object> values) async {
      SharedPreferences.resetStatic();
      SharedPreferences.setMockInitialValues(values);
      return FailingPrefs(await SharedPreferences.getInstance());
    }

    test('Unlesbare Adresse in sync.v1: wie nicht eingerichtet, kein Fehler beim Anzeigen (DAT26-2)', () async {
      final prefs = await prefsWith({'sync.v1': '{"mode":"cloud","url":"http://[::1","key":"k","owner":"h|u"}'});
      final s = SettingsStore(prefs);
      expect(s.cloud, isNull);
      expect(const CloudConfig('http://[::1', 'k').host, '');
    });

    test('Ziel wechseln scheitert beim Speichern: das alte Ziel bleibt (DAT35-1, DAT38-2)', () async {
      final prefs = await prefsWith({});
      final s = SettingsStore(prefs);
      var notified = 0;
      s.addListener(() => notified++);
      prefs.failWrites = true;
      await expectLater(s.setCloud(const CloudConfig('https://abc.supabase.co', 'k')), throwsStateError);
      expect(s.syncMode, SyncMode.none);
      expect(s.cloud, isNull);
      expect(notified, 0);
      prefs.failWrites = false;
      await s.setCloud(const CloudConfig('https://abc.supabase.co', 'k'));
      expect(s.syncMode, SyncMode.cloud);
      expect(SettingsStore(prefs).cloud?.host, 'abc.supabase.co');
    });

    test('Vermerk nicht gespeichert: addUnsent meldet den Fehler (DAT35-1)', () async {
      final prefs = await prefsWith({});
      final s = SettingsStore(prefs);
      prefs.failWrites = true;
      await expectLater(s.addUnsent('tasks.notes'), throwsStateError);
    });

    test('Geräte- und Benutzer-Einstellungen: Schreibfehler landet nicht unbehandelt in der Zone (DAT39-1, DAT36-2)', () async {
      final prefs = await prefsWith({});
      final s = SettingsStore(prefs);
      prefs.failWrites = true;
      s.updateDevice((x) => x.weekFirstDay = 3);
      s.update((x) => x.theme = 'wald');
      await Future<void>.delayed(Duration.zero);
      expect(s.weekFirstDay, 3);
      expect(s.theme, 'wald');
    });
  });
}
