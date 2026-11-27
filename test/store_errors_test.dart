import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/util/dates.dart';

/// Lokale Datenbank, deren Schreibvorgänge der Test scheitern lassen kann (Datenbank gesperrt,
/// Speicher voll).
class FailingDb extends LocalDb {
  FailingDb() : super(NativeDatabase.memory());

  bool failPut = false, failPutAll = false, failArchive = false;

  static Future<void> _error() => Future.error(StateError('Datenbank gesperrt'));

  @override
  Future<void> put(TableSpec t, Map<String, Object?> row, {required bool dirty}) =>
      failPut ? _error() : super.put(t, row, dirty: dirty);

  @override
  Future<void> putAll(TableSpec t, Iterable<Map<String, Object?>> rows, {required bool dirty}) =>
      failPutAll ? _error() : super.putAll(t, rows, dirty: dirty);

  @override
  Future<void> moveToArchive(Iterable<ArchivedDone> entries) => failArchive ? _error() : super.moveToArchive(entries);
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
      final keep = store.addTask(title: 'gespeichert', categoryId: cat(), dueDate: today(), dueTime: null, subs: const []);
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
}
