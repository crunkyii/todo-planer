import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_liste/data/field_merge.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/util/dates.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Store store;

  setUp(() async {
    store = Store(LocalDb(NativeDatabase.memory()));
    await store.load();
    store.ensureDefaultCategories([
      (name: 'Hausübung', color: '#3D9BE9', offset: 1),
      (name: 'Aufgabe', color: '#34C38F', offset: 0),
    ]);
  });

  tearDown(() async {
    await store.refreshPending();
    await store.db.close();
  });

  Task add(String title, {List<({String title, bool done})> subs = const []}) =>
      store.addTask(title: title, categoryId: store.categories.first.id, dueDate: today(), dueTime: null, subs: subs);

  test('Standard-Kategorien nur einmal', () {
    store.ensureDefaultCategories([(name: 'X', color: '#000000', offset: 0)]);
    expect(store.categories.map((c) => c.name), ['Hausübung', 'Aufgabe']);
  });

  test('Leere Listen: keine Kategorie, keine Gewohnheit – nichts geändert (DAT48-1, DAT66-1)', () async {
    final empty = Store(LocalDb(NativeDatabase.memory()));
    addTearDown(empty.db.close);
    await empty.load();
    var calls = 0;
    empty.onLocalChange = () => calls++;
    final before = empty.revision;
    empty.ensureDefaultCategories(const []);
    expect(empty.toggleAllHabitsToday(), isFalse, reason: 'nichts abgehakt');
    expect(empty.revision, before);
    expect(calls, 0, reason: 'kein Sync-Anstoß');
  });

  test('Eigene Spalte: Name und Suche nach Code-Points auf die Server-Grenze gekürzt (DAT62-1)', () {
    // Ein sichtbares Zeichen aus vielen Code-Points (Buchstabe mit 400 kombinierenden Zeichen).
    final zalgo = 'a${'́' * 400}';
    store.saveBoardColumn(
      null,
      name: zalgo,
      color: '#000000',
      categories: [],
      periods: [],
      status: ColumnStatus.all,
      query: zalgo * 2,
    );
    final c = store.boardColumns.single;
    expect(c.name.runes.length, 300);
    expect(c.query.runes.length, 600);
    store.saveBoardColumn(c, name: 'Schule');
    expect(store.boardColumnById(c.id)!.name, 'Schule');
    expect(store.boardColumnById(c.id)!.query.runes.length, 600);
  });

  test('Aufgabe anlegen, abhaken und wieder laden', () async {
    final t = add('Mathe', subs: [(title: 'Seite 12', done: false)]);
    store.toggleTask(t);
    await store.refreshPending();
    expect(store.pending, greaterThan(0));

    final again = Store(store.db);
    await again.load();
    final loaded = again.taskById(t.id)!;
    expect(loaded.title, 'Mathe');
    expect(loaded.done, isTrue);
    expect(loaded.subs.single.title, 'Seite 12');
  });

  test('revision: zählt bei Änderungen hoch, nicht beim bloßen Upload-Stand', () async {
    final t = add('Mathe');
    await store.refreshPending();
    var calls = 0;
    store.addListener(() => calls++);
    final before = store.revision;

    // Wie nach einem Upload: Die Zeilen sind oben, das Wolken-Symbol geht weg.
    for (final tbl in syncTables) {
      await store.markClean(tbl, await store.dirtyRows(tbl));
    }
    store.markSynced();
    await store.refreshPending();
    expect(store.pendingTaskIds, isEmpty);
    expect(calls, greaterThan(0), reason: 'Wolken-Symbole und Zähler melden sich weiter');
    expect(store.revision, before, reason: 'an den Daten hat sich nichts geändert');

    store.toggleTask(t);
    expect(store.revision, greaterThan(before));
    final afterToggle = store.revision;
    store.touch();
    expect(store.revision, greaterThan(afterToggle), reason: 'neuer Tag: neu rechnen');
  });

  test('Notiz: wird gespeichert, bleibt beim Bearbeiten ohne Notiz und übersteht den Neustart', () async {
    final t = store.addTask(
      title: 'Referat',
      notes: 'Folien 1–5\nQuellen am Ende',
      categoryId: store.categories.first.id,
      dueDate: today(),
      dueTime: null,
      subs: const [],
    );
    store.updateTask(t, title: 'Referat neu', categoryId: t.categoryId, dueDate: t.dueDate, dueTime: null, subs: []);
    expect(t.notes, 'Folien 1–5\nQuellen am Ende');
    await store.refreshPending();
    final reloaded = Store(store.db);
    await reloaded.load();
    expect(reloaded.taskById(t.id)!.notes, 'Folien 1–5\nQuellen am Ende');
  });

  test('In Aufgaben zeigen: wird gespeichert, bleibt beim Bearbeiten ohne Angabe und übersteht den Neustart', () async {
    store.addCategory(name: 'Geburtstag', color: '#AABBCC', offset: 0, listFrom: ListFrom.week);
    final c = store.categories.last;
    store.updateCategory(c, name: 'Geburtstage', color: c.color, offset: 0);
    expect(c.listFrom, ListFrom.week);
    await store.refreshPending();
    final reloaded = Store(store.db);
    await reloaded.load();
    expect(reloaded.categoryById(c.id)!.listFrom, ListFrom.week);
  });

  test('In Aufgaben zeigen: Zeile ohne oder mit unbekanntem Wert heißt „immer“', () async {
    final c = store.categories.first;
    final later = c.updatedAt.add(const Duration(minutes: 1)).toIso8601String();
    await store.applyRemote(categoriesTable, [
      {...c.toJson(), 'updated_at': later}..remove('list_from'),
    ]);
    expect(store.categoryById(c.id)!.listFrom, ListFrom.always);
    await store.applyRemote(categoriesTable, [
      {...c.toJson(), 'updated_at': c.updatedAt.add(const Duration(minutes: 2)).toIso8601String(), 'list_from': 'bald'},
    ]);
    expect(store.categoryById(c.id)!.listFrom, ListFrom.always);
  });

  test('Notiz: Zeile von einem Server ohne Spalte „notes“ ergibt eine leere Notiz', () async {
    final t = add('alt');
    final row = {...t.toJson(), 'updated_at': t.updatedAt.add(const Duration(minutes: 1)).toIso8601String()}
      ..remove('notes');
    await store.applyRemote(tasksTable, [row]);
    expect(store.taskById(t.id)!.notes, '');
  });

  test('Notiz: alte Datenbank am Gerät (Version 1) bekommt die Spalte dazu', () async {
    final old = LocalDb(
      NativeDatabase.memory(
        setup: (db) {
          db.execute(
            'CREATE TABLE "tasks" ("id" TEXT NOT NULL, "title" TEXT NOT NULL, "category_id" TEXT NOT NULL, '
            '"due_date" TEXT NOT NULL, "due_time" TEXT, "done" INTEGER NOT NULL, "done_at" TEXT, '
            '"created_at" TEXT NOT NULL, "updated_at" TEXT NOT NULL, "deleted" INTEGER NOT NULL, '
            '"dirty" INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("id"))',
          );
          db.execute(
            "INSERT INTO tasks VALUES ('t1', 'Von früher', 'c1', '2026-11-18', NULL, 0, NULL, "
            "'2026-11-01T00:00:00Z', '2026-11-01T00:00:00Z', 0, 0)",
          );
          for (final t in syncTables.where((t) => t.name != 'tasks')) {
            final cols = t.columns.entries.map((e) => '"${e.key}" ${e.value}').join(', ');
            db.execute(
              'CREATE TABLE "${t.name}" ($cols, "dirty" INTEGER NOT NULL DEFAULT 0, '
              'PRIMARY KEY (${t.keys.map((k) => '"$k"').join(', ')}))',
            );
          }
          db.execute('PRAGMA user_version = 1');
        },
      ),
    );
    final s = Store(old);
    await s.load();
    expect(s.taskById('t1')!.notes, '');
    s.updateTask(
      s.taskById('t1')!,
      title: 'Von früher',
      categoryId: 'c1',
      dueDate: today(),
      dueTime: null,
      subs: [],
      notes: 'neu',
    );
    await s.refreshPending();
    expect((await old.all(tasksTable)).single['notes'], 'neu');
    await old.close();
  });

  test('Alte Kategorie ohne „In der Liste ab“ (Version 5) geht wieder hoch', () async {
    final old = LocalDb(
      NativeDatabase.memory(
        setup: (db) {
          for (final t in syncTables) {
            final cols = t.columns.entries.map((e) => '"${e.key}" ${e.value}').join(', ');
            db.execute(
              'CREATE TABLE "${t.name}" ($cols, "dirty" INTEGER NOT NULL DEFAULT 0, '
              'PRIMARY KEY (${t.keys.map((k) => '"$k"').join(', ')}))',
            );
          }
          db.execute(
            'INSERT INTO categories (id, name, color, offset_days, list_from, position, updated_at, deleted, dirty) '
            "VALUES ('c1', 'Hausübung', '#3D9BE9', 1, NULL, 0, '2026-11-18T10:29:17Z', 0, 1)",
          );
          db.execute(
            'INSERT INTO tasks (id, title, notes, category_id, due_date, due_time, done, done_at, created_at, '
            'updated_at, deleted, dirty) '
            "VALUES ('t1', 'Von früher', NULL, 'c1', '2026-11-18', NULL, 0, NULL, '2026-11-01T00:00:00Z', "
            "'2026-11-01T00:00:00Z', 0, 1)",
          );
          db.execute(
            'CREATE TABLE "done_archive" ("id" TEXT NOT NULL PRIMARY KEY, "day" TEXT NOT NULL, '
            '"category_id" TEXT NOT NULL, "due_date" TEXT)',
          );
          db.execute('PRAGMA user_version = 5');
        },
      ),
    );
    final s = Store(old);
    await s.load();
    final cat = (await old.dirtyRows(categoriesTable)).single;
    expect(cat['list_from'], 'always');
    expect(cat['updated_at'], '2026-11-18T10:29:17Z', reason: 'bleibt in der Warteschlange und geht hoch');
    expect((await old.dirtyRows(tasksTable)).single['notes'], '');
    await old.close();
  });

  test('Unteraufgaben bearbeiten verwendet vorhandene wieder', () {
    final t = add('Referat', subs: [(title: 'A', done: false), (title: 'B', done: true)]);
    final firstId = t.subs.first.id;
    store.updateTask(
      t,
      title: 'Referat',
      categoryId: t.categoryId,
      dueDate: t.dueDate,
      dueTime: 9 * 60,
      subs: [(id: firstId, title: 'A2')],
      removedSubIds: {t.subs.last.id},
    );
    expect(t.subs.single.id, firstId);
    expect(t.subs.single.title, 'A2');
    expect(t.dueTime, 540);
  });

  test('Unteraufgaben bearbeiten: Haken bleibt, Unbekanntes bleibt, Neues kommt dazu', () {
    final t = add('Referat', subs: [(title: 'A', done: true), (title: 'B', done: false), (title: 'C', done: true)]);
    final [a, b, c] = t.subs;
    // Das Formular kannte nur A und B (C kam am anderen Gerät dazu): B entfernt, A umbenannt, D neu.
    store.updateTask(
      t,
      title: t.title,
      categoryId: t.categoryId,
      dueDate: t.dueDate,
      dueTime: null,
      subs: [(id: a.id, title: 'A2'), (id: null, title: 'D')],
      removedSubIds: {b.id},
    );
    expect(t.subs.map((s) => (s.title, s.done)), [('A2', true), ('D', false), ('C', true)]);
    expect(t.subs.map((s) => s.position), [0, 1, 2]);
    expect(t.subs.last.id, c.id);
  });

  test('Löschen mit Rückgängig, auch für Unteraufgaben', () {
    final t = add('Weg damit', subs: [(title: 'x', done: false)]);
    final undo = store.deleteTask(t);
    expect(store.tasks, isEmpty);
    undo();
    expect(store.tasks.single.subs.single.title, 'x');
  });

  test('Rückgängig holt keine früher entfernten Unteraufgaben zurück', () {
    final t = add('Referat', subs: [(title: 'A', done: false), (title: 'B', done: false)]);
    store.deleteTask(t)();
    // B im Bearbeiten-Sheet entfernen, dann erneut löschen und rückgängig machen
    store.updateTask(
      t,
      title: t.title,
      categoryId: t.categoryId,
      dueDate: t.dueDate,
      dueTime: null,
      subs: [(id: t.subs.first.id, title: 'A')],
      removedSubIds: {t.subs.last.id},
    );
    store.deleteTask(t)();
    expect(store.tasks.single.subs.map((s) => s.title), ['A']);
  });

  test('Erledigte löschen behält die Statistik', () {
    final a = add('a');
    add('b');
    store.toggleTask(a);
    final r = store.clearDone()!;
    expect(r.count, 1);
    expect(store.tasks.map((t) => t.title), ['b']);
    expect(store.doneEntries(), hasLength(1));
    r.undo();
    expect(store.tasks, hasLength(2));
    expect(store.clearDone(), isNotNull);
    expect(store.clearDone(), isNull);
  });

  test('Kategorie löschen verschiebt Aufgaben, letzte bleibt', () {
    final cats = store.categories;
    final t = store.addTask(title: 't', categoryId: cats.last.id, dueDate: today(), dueTime: null, subs: const []);
    final r = store.deleteCategory(cats.last)!;
    expect(r.moved, 1);
    expect(t.categoryId, cats.first.id);
    expect(store.deleteCategory(store.categories.single), isNull);
    r.undo();
    expect(t.categoryId, cats.last.id);
  });

  test('Gleichnamige Kategorien werden zusammengeführt', () {
    // Wie nach dem ersten Abgleich zweier Geräte: „Hausübung“ gibt es doppelt.
    store.addCategory(name: 'hausübung ', color: '#000000', offset: 0);
    final dup = store.categories.firstWhere((c) => c.name == 'hausübung ');
    final t = store.addTask(title: 't', categoryId: dup.id, dueDate: today(), dueTime: null, subs: const []);
    final keep = [dup, store.categories.first]..sort((a, b) => a.id.compareTo(b.id));

    store.mergeDuplicateCategories();
    expect(store.categories, hasLength(2));
    expect(store.categories.where((c) => c.id == keep.first.id), hasLength(1));
    expect(t.categoryId, keep.first.id);
  });

  Future<void> uploadAll() async {
    await store.flush();
    for (final t in syncTables) {
      await store.markClean(t, await store.dirtyRows(t));
    }
    store.markSynced();
    await store.refreshPending();
  }

  test('Speichern ohne Änderung legt nichts in die Warteschlange (DAT60-1, DAT49-3)', () async {
    final t = add('Mathe');
    await uploadAll();
    expect(store.pending, 0);
    store.updateTask(t, title: 'Mathe', categoryId: t.categoryId, dueDate: t.dueDate, dueTime: null, subs: []);
    await store.refreshPending();
    expect(store.pending, 0);
    expect(store.pendingTaskIds, isEmpty);
    store.updateTask(t, title: 'Mathe neu', categoryId: t.categoryId, dueDate: t.dueDate, dueTime: null, subs: []);
    await store.refreshPending();
    expect(store.pending, 1);
    expect(store.pendingTaskIds, {t.id});
  });

  test('Alle abhaken stempelt schon erledigte Gewohnheiten nicht neu (DAT66-2)', () async {
    store.addHabit(name: 'Wasser', color: '#3D9BE9');
    store.addHabit(name: 'Lesen', color: '#F5B83D');
    final k = isoDate(today());
    store.toggleHabitDay(store.habits.first.id, k);
    await uploadAll();
    store.toggleAllHabitsToday();
    await store.refreshPending();
    expect(store.pending, 1, reason: 'nur der Haken der zweiten Gewohnheit');
  });

  test('Gewohnheiten: alle abhaken und Serie', () {
    store.addHabit(name: 'Wasser', color: '#3D9BE9');
    store.addHabit(name: 'Lesen', color: '#F5B83D');
    expect(store.toggleAllHabitsToday(), isTrue);
    final k = isoDate(today());
    expect(store.habits.every((h) => store.habitDone(h.id, k)), isTrue);
    expect(store.habitStreak(store.habits.first.id), 1);
    expect(store.toggleAllHabitsToday(), isFalse);
    expect(store.habitDone(store.habits.first.id, k), isFalse);
  });

  test('Gewohnheit löschen: Grabstein zum Hochladen, Abhak-Tage bleiben, Rückgängig holt sie zurück', () async {
    store.addHabit(name: 'Lesen', color: '#F5B83D');
    final h = store.habits.single;
    final k = isoDate(today());
    store.toggleHabitDay(h.id, k);
    await store.refreshPending();
    for (final r in await store.db.dirtyRows(habitsTable)) {
      await store.db.markClean(habitsTable, r);
    }

    final undo = store.deleteHabit(h);
    expect(store.habits, isEmpty);
    await store.refreshPending();
    final row = (await store.db.dirtyRows(habitsTable)).singleWhere((r) => r['id'] == h.id);
    expect(row['deleted'], 1, reason: 'Grabstein, damit das Löschen auf andere Geräte kommt');

    final again = Store(store.db);
    await again.load();
    expect(again.habits, isEmpty, reason: 'bleibt nach dem Neustart gelöscht');

    undo();
    expect(store.habits.single.id, h.id);
    expect(store.habitDone(h.id, k), isTrue, reason: 'der Abhak-Eintrag geht beim Löschen nicht verloren');
    await store.refreshPending();
    expect((await store.db.dirtyRows(habitsTable)).singleWhere((r) => r['id'] == h.id)['deleted'], 0);
  });

  test('Wochenblöcke: wiederholt oder nur diese Woche', () {
    final ws = monday(DateTime.now());
    store.addBlocks(name: 'Schule', color: '#3D9BE9', days: [0, 1], start: 480, end: 780, repeat: true, weekStart: ws);
    store.addBlocks(name: 'Ausflug', color: '#F07A5F', days: [0], start: 900, end: 960, repeat: false, weekStart: ws);
    expect(store.blocksFor(0, ws).map((b) => b.name), ['Schule', 'Ausflug']);
    expect(store.blocksFor(0, addDays(ws, 7)).map((b) => b.name), ['Schule']);
  });

  test('catOf: Nach dem Zusammenlegen springt die gleichnamige Kategorie ein', () {
    store.addCategory(name: ' aufgabe', color: '#F07A5F', offset: 0);
    final twins = store.categories.where((c) => c.name.trim().toLowerCase() == 'aufgabe').toList();
    expect(twins, hasLength(2));
    store.mergeDuplicateCategories();
    final kept = store.categories.singleWhere((c) => c.name.trim().toLowerCase() == 'aufgabe');
    final gone = twins.firstWhere((c) => c.id != kept.id);
    expect(kept.id, isNot(store.categories.first.id));
    expect(store.catOf(gone.id).id, kept.id);
    expect(store.catOf('gibt-es-nicht').id, store.categories.first.id);
  });

  test('Server-Änderung: neuerer Stand gewinnt', () async {
    final t = add('lokal');
    await store.refreshPending();
    final older = {
      ...t.toJson(),
      'title': 'alt',
      'updated_at': t.updatedAt.subtract(const Duration(minutes: 1)).toIso8601String(),
    };
    await store.applyRemote(tasksTable, [older]);
    expect(store.taskById(t.id)!.title, 'lokal');
    final newer = {
      ...t.toJson(),
      'title': 'vom Handy',
      'updated_at': t.updatedAt.add(const Duration(minutes: 1)).toIso8601String(),
    };
    await store.applyRemote(tasksTable, [newer]);
    expect(store.taskById(t.id)!.title, 'vom Handy');
  });

  test('isNews: Echo des eigenen Uploads ist nichts Neues, ein späterer Stand schon', () {
    final t = add('eigene');
    expect(store.isNews(tasksTable, t.toJson()), isFalse);
    final later = {...t.toJson(), 'updated_at': t.updatedAt.add(const Duration(seconds: 1)).toIso8601String()};
    expect(store.isNews(tasksTable, later), isTrue);
    expect(store.isNews(tasksTable, {...t.toJson(), 'id': 'unbekannt'}), isTrue);
  });

  test('Warteschlange: markClean nur bei unverändertem Stand', () async {
    final t = add('sync');
    await store.refreshPending();
    final rows = await store.db.dirtyRows(tasksTable);
    expect(rows.map((r) => r['id']), contains(t.id));
    await store.db.markClean(tasksTable, rows.firstWhere((r) => r['id'] == t.id));
    expect((await store.db.dirtyRows(tasksTable)).where((r) => r['id'] == t.id), isEmpty);
  });

  group('Rückgängig und Formulare nach einem Abgleich', () {
    // Die Zeile, wie sie ein anderes Gerät eine Minute später hochgeladen hätte: nur [group]
    // ist neuer, alle anderen Felder haben ihren bisherigen Zeitstempel.
    Future<Map<String, Object?>> remote(TableSpec t, String id, String group, Map<String, Object?> change) async {
      await store.flush();
      final row = (await store.db.all(t)).firstWhere((r) => r['id'] == id);
      final times = Map<String, Object?>.from(decodeFieldTimes(row[fieldTimesColumn]) as Map);
      final at = nowUtc().add(const Duration(minutes: 1)).toIso8601String();
      return {
        ...row,
        ...change,
        fieldTimesColumn: {...times, group: at},
        'updated_at': at,
      };
    }

    test('Aufgabe: Rückgängig behält den neuen Titel und die am anderen Gerät abgehakte Unteraufgabe', () async {
      final t = add('alt', subs: [(title: 'x', done: false)]);
      final sub = t.subs.single;
      final undo = store.deleteTask(t);
      await store.applyRemote(tasksTable, [
        await remote(tasksTable, t.id, 'title', {'title': 'neu'}),
      ]);
      await store.applyRemote(subtasksTable, [
        await remote(subtasksTable, sub.id, 'done', {'done': 1}),
      ]);
      undo();
      final x = store.taskById(t.id)!;
      expect(x.title, 'neu');
      expect(x.subs.single.done, isTrue);
      await store.flush();
      final row = (await store.db.all(tasksTable)).firstWhere((r) => r['id'] == t.id);
      expect(row['title'], 'neu', reason: 'lokal wie am Server');
    });

    test('Abruf mit Feld-Stempeln, lokal wartet eine Änderung: Zeile bleibt in der Warteschlange', () async {
      Future<bool> dirty(String id) async => (await store.db.dirtyRows(tasksTable)).any((r) => r['id'] == id);
      final t = add('alt'), u = add('auch alt');
      await store.flush();
      await store.markClean(tasksTable, await store.db.dirtyRows(tasksTable));
      final fromServer = await remote(tasksTable, t.id, 'title', {'title': 'neu'});
      final plain = await remote(tasksTable, u.id, 'title', {'title': 'auch neu'});
      // Danach lokal eine andere Gruppe ändern – der Server kennt sie noch nicht.
      store.updateTask(t, notes: 'lokal', subs: const []);
      await store.flush();
      await store.applyRemote(tasksTable, [fromServer, plain]);
      await store.flush();
      final x = store.taskById(t.id)!;
      expect((x.title, x.notes), ('neu', 'lokal'));
      expect(await dirty(t.id), isTrue, reason: 'die Notiz hat der Server noch nicht');
      expect(await dirty(u.id), isFalse, reason: 'nichts Lokales: gilt als abgeglichen');
      final row = (await store.db.all(tasksTable)).firstWhere((r) => r['id'] == t.id);
      expect((row['title'], row['notes']), ('neu', 'lokal'));
    });

    test('Gewohnheit, Block, Spalte: Rückgängig ändert nur „gelöscht“', () async {
      store.addHabit(name: 'Lesen', color: '#000000');
      final h = store.habits.single;
      final undoH = store.deleteHabit(h);
      await store.applyRemote(habitsTable, [
        await remote(habitsTable, h.id, 'name', {'name': 'Lesen neu'}),
      ]);
      undoH();
      expect(store.habitById(h.id)!.name, 'Lesen neu');

      store.addBlocks(
        name: 'Sport',
        color: '#000000',
        days: [0],
        start: 600,
        end: 660,
        repeat: true,
        weekStart: today(),
      );
      final b = store.blocks.single;
      final undoB = store.deleteBlock(b);
      await store.applyRemote(blocksTable, [
        await remote(blocksTable, b.id, 'name', {'name': 'Sport neu'}),
      ]);
      undoB();
      expect(store.blockById(b.id)!.name, 'Sport neu');

      store.saveBoardColumn(
        null,
        name: 'Schule',
        color: '#000000',
        categories: [],
        periods: [],
        status: ColumnStatus.all,
        query: '',
      );
      final c = store.boardColumns.single;
      final undoC = store.deleteBoardColumn(c);
      await store.applyRemote(boardColumnsTable, [
        await remote(boardColumnsTable, c.id, 'name', {'name': 'Schule neu'}),
      ]);
      undoC();
      expect(store.boardColumnById(c.id)!.name, 'Schule neu');
    });

    test('Kategorie: Rückgängig behält die neue Farbe und holt nur unverschobene Aufgaben zurück', () async {
      final cats = store.categories;
      final gone = cats.last, target = cats.first;
      final stays = store.addTask(title: 'a', categoryId: gone.id, dueDate: today(), dueTime: null, subs: const []);
      final moved = store.addTask(title: 'b', categoryId: gone.id, dueDate: today(), dueTime: null, subs: const []);
      final r = store.deleteCategory(gone)!;
      expect(r.target.id, target.id);
      await store.applyRemote(categoriesTable, [
        await remote(categoriesTable, gone.id, 'color', {'color': '#111111'}),
      ]);
      // Am anderen Gerät inzwischen bewusst in die Ziel-Kategorie gelegt? Unbekannt – aber in eine dritte:
      store.addCategory(name: 'Dritte', color: '#222222', offset: 0);
      final third = store.categories.last;
      store.updateTask(moved, categoryId: third.id, subs: const []);
      r.undo();
      expect(store.categoryById(gone.id)!.color, '#111111');
      expect(store.taskById(stays.id)!.categoryId, gone.id);
      expect(store.taskById(moved.id)!.categoryId, third.id);
    });

    test('Formular mit altem Objekt: nur übergebene Felder ändern sich', () async {
      final t = add('Titel');
      final staleT = t;
      await store.applyRemote(tasksTable, [
        await remote(tasksTable, t.id, 'notes', {'notes': 'vom Handy'}),
      ]);
      store.updateTask(staleT, title: 'Titel neu', subs: const []);
      final x = store.taskById(t.id)!;
      expect((x.title, x.notes), ('Titel neu', 'vom Handy'));

      store.addHabit(name: 'Lesen', color: '#000000');
      final h = store.habits.single;
      await store.applyRemote(habitsTable, [
        await remote(habitsTable, h.id, 'name', {'name': 'Lesen neu'}),
      ]);
      store.updateHabit(h, color: '#FFFFFF');
      expect((store.habitById(h.id)!.name, store.habitById(h.id)!.color), ('Lesen neu', '#FFFFFF'));

      // Block verschieben (wie in der Woche) und Rückgängig: Name vom anderen Gerät bleibt.
      store.addBlocks(
        name: 'Sport',
        color: '#000000',
        days: [0],
        start: 600,
        end: 660,
        repeat: false,
        weekStart: today(),
      );
      final b = store.blocks.single;
      final week = b.weekStart;
      store.updateBlock(b, start: 700, end: 760, weekStart: addDays(today(), 7));
      await store.applyRemote(blocksTable, [
        await remote(blocksTable, b.id, 'name', {'name': 'Sport neu'}),
      ]);
      store.updateBlock(b, start: 600, end: 660, weekStart: addDays(today(), 7));
      final y = store.blockById(b.id)!;
      expect((y.name, y.start, y.end, y.weekStart), ('Sport neu', 600, 660, week));
    });
  });

  group('Mehrere Geräte: Randfälle', () {
    String later([int minutes = 1]) => nowUtc().add(Duration(minutes: minutes)).toIso8601String();

    test('Abruf einer Aufgabe: Unteraufgaben hängen schon vor dem Speichern wieder dran', () async {
      final t = add('alt', subs: [(title: 'x', done: false)]);
      await store.flush();
      final running = store.applyRemote(tasksTable, [
        {...t.toJson(), 'title': 'neu', 'updated_at': later()},
      ]);
      // In diesem Fenster gespeichertes Formular: findet die Unteraufgabe, legt keine zweite an.
      final x = store.taskById(t.id)!;
      expect(x.subs.map((s) => s.title), ['x']);
      store.updateTask(x, subs: [(id: x.subs.single.id, title: null)]);
      await running;
      expect(store.taskById(t.id)!.subs, hasLength(1));
    });

    test('Am anderen Gerät gelöschte Unteraufgabe kommt beim Speichern nicht als Kopie zurück', () async {
      final t = add('Aufgabe', subs: [(title: 'weg', done: false)]);
      final sub = t.subs.single;
      await store.applyRemote(subtasksTable, [
        {...sub.toJson(), 'deleted': true, 'updated_at': later()},
      ]);
      store.updateTask(store.taskById(t.id)!, subs: [(id: sub.id, title: 'umbenannt')]);
      expect(store.taskById(t.id)!.subs, isEmpty);
      await store.flush();
      expect((await store.db.all(subtasksTable)).where((r) => r['deleted'] != 1), isEmpty);
    });

    // Eine alte erledigte Aufgabe, die nur online liegt (Merkzettel), samt Unteraufgabe.
    Future<(Map<String, Object?>, Map<String, Object?>)> onlineOnly() async {
      final at = nowUtc().subtract(const Duration(days: 20));
      final task = Task(
        id: newId(),
        title: 'alt',
        categoryId: store.categories.first.id,
        dueDate: today(),
        dueTime: null,
        done: true,
        doneAt: at,
        createdAt: at,
        updatedAt: at,
      ).toJson();
      final sub = Subtask(
        id: newId(),
        taskId: task['id'] as String,
        title: 'Teil',
        done: false,
        position: 0,
        updatedAt: at,
      ).toJson();
      await store.applyRemote(tasksTable, [task]);
      expect(store.olderWaiting(), 1);
      return (task, sub);
    }

    test('Nachgeladene ältere Aufgabe: Änderung an der Unteraufgabe vom anderen Gerät kommt an', () async {
      final (task, sub) = await onlineOnly();
      final id = task['id'] as String;
      store.addOlder([id], [task], [sub]);
      expect(store.taskById(id)!.subs.single.title, 'Teil');
      await store.applyRemote(subtasksTable, [
        {...sub, 'title': 'Teil neu', 'updated_at': later()},
      ]);
      expect(store.taskById(id)!.subs.single.title, 'Teil neu');
      // Bleibt nur im Speicher: am Gerät liegt weiter nur der Merkzettel.
      await store.flush();
      expect(await store.db.all(subtasksTable), isEmpty);
      // Ein neuer Abruf mit dem alten Stand ändert nichts mehr.
      await store.applyRemote(subtasksTable, [sub]);
      expect(store.taskById(id)!.subs.single.title, 'Teil neu');
    });

    test('Vom Server nicht geliefert, beim nächsten Abruf wieder da: wieder nachladbar (DAT70-4)', () async {
      final (task, _) = await onlineOnly();
      final id = task['id'] as String;
      store.addOlder([id], const [], const []);
      expect(store.olderWaiting(), 0, reason: 'bis zum nächsten Abruf nicht noch einmal fragen');
      await store.applyRemote(tasksTable, [
        {...task, 'title': 'alt neu', 'updated_at': later()},
      ]);
      expect(store.olderWaiting(), 1);
      expect(store.olderIdsToLoad(limit: 5), [id]);
    });

    test('Nachladen mit veraltetem Stand: am anderen Gerät gelöschte Aufgabe erscheint nicht wieder', () async {
      final (task, sub) = await onlineOnly();
      final id = task['id'] as String;
      // Während des Holens bringt ein Abgleich die Löschung.
      await store.applyRemote(tasksTable, [
        {...task, 'deleted': true, 'updated_at': later()},
      ]);
      store.addOlder([id], [task], [sub]);
      expect(store.taskById(id), isNull);
      expect(store.tasksWithOlder.where((t) => t.id == id), isEmpty);
      expect(store.readOlder([task], [sub]), isEmpty, reason: 'auch nicht im Export');
    });

    test('Export: schon nachgeladene ältere Aufgaben kommen nicht doppelt', () async {
      final (task, sub) = await onlineOnly();
      store.addOlder([task['id'] as String], [task], [sub]);
      expect(store.tasksWithOlder.where((t) => t.id == task['id']), hasLength(1));
      expect(store.readOlder([task], [sub]), isEmpty);
    });

    Task yearly([String title = 'Geburtstag Max Mustermann']) => store.addTask(
      title: title,
      categoryId: store.categories.first.id,
      dueDate: today(),
      dueTime: null,
      recurrence: Recurrence.yearly,
      subs: [(title: 'Geschenk', done: false)],
    );
    Task? copyOf(Store s, Task t) => s.tasks.where((o) => o.title == t.title && o.id != t.id && !o.done).firstOrNull;

    test('Wieder öffnen: bearbeitete Folgeaufgabe (Notiz, Unteraufgabe) bleibt stehen', () {
      final t = yearly();
      store.toggleTask(t);
      final copy = copyOf(store, t)!;
      store.updateTask(copy, notes: 'Buch kaufen', subs: [(id: copy.subs.single.id, title: null)]);
      store.toggleTask(t);
      expect(copyOf(store, t)?.notes, 'Buch kaufen');

      final u = store.addTask(
        title: 'Jahrestag',
        categoryId: store.categories.first.id,
        dueDate: today(),
        dueTime: null,
        recurrence: Recurrence.yearly,
        subs: [(title: 'Blumen', done: false)],
      );
      store.toggleTask(u);
      final c = copyOf(store, u)!;
      store.updateTask(c, subs: [(id: c.subs.single.id, title: 'Rosen')]);
      store.toggleTask(u);
      expect(copyOf(store, u)?.subs.single.title, 'Rosen');

      // Unverändert: verschwindet wie bisher.
      final v = yearly('Namenstag');
      store.toggleTask(v);
      expect(copyOf(store, v), isNotNull);
      store.toggleTask(v);
      expect(copyOf(store, v), isNull);
    });

    test('Zwei Geräte haken vor dem Abgleich ab: dieselbe Folgeaufgabe, nicht zwei', () async {
      final t = yearly();
      await store.flush();
      final other = Store(LocalDb(NativeDatabase.memory()));
      await other.load();
      for (final table in [categoriesTable, tasksTable, subtasksTable]) {
        await other.applyRemote(table, await store.db.all(table));
      }
      store.toggleTask(t);
      other.toggleTask(other.taskById(t.id)!);
      final a = copyOf(store, t)!, b = copyOf(other, t)!;
      expect(b.id, a.id);
      expect(b.subs.single.id, a.subs.single.id);
      await other.refreshPending();
      await other.db.close();
    });

    test('Gleiche Position: Kategorien und Unteraufgaben stehen auf jedem Gerät gleich (DAT40-4, DAT46-2)', () async {
      final t = add('Aufgabe', subs: [(title: 'x', done: false)]);
      final sub = t.subs.single;
      final cat = store.categories.first;
      final pos = store.categories.map((c) => c.position).reduce((a, b) => a > b ? a : b) + 1;
      final at = later();
      // Zwei Geräte haben offline je eine Kategorie und eine Unteraufgabe mit derselben Position angelegt.
      // Der Abruf bringt die mit der größeren ID zuerst – sortiert wird trotzdem nach ID.
      await store.applyRemote(categoriesTable, [
        {...cat.toJson(), 'id': 'zz-cat', 'name': 'Z', 'position': pos, 'updated_at': at},
        {...cat.toJson(), 'id': 'aa-cat', 'name': 'A', 'position': pos, 'updated_at': at},
      ]);
      await store.applyRemote(subtasksTable, [
        {...sub.toJson(), 'id': 'zz-sub', 'title': 'Z', 'position': 7, 'updated_at': at},
        {...sub.toJson(), 'id': 'aa-sub', 'title': 'A', 'position': 7, 'updated_at': at},
      ]);
      expect(store.categories.map((c) => c.id).skip(store.categories.length - 2), ['aa-cat', 'zz-cat']);
      expect(store.taskById(t.id)!.subs.map((s) => s.id), [sub.id, 'aa-sub', 'zz-sub']);

      await store.flush();
      final again = Store(store.db);
      await again.load();
      expect(again.categories.map((c) => c.id).skip(again.categories.length - 2), ['aa-cat', 'zz-cat']);
      expect(again.taskById(t.id)!.subs.map((s) => s.id), [sub.id, 'aa-sub', 'zz-sub']);
    });

    test('Änderung während wipe: Speicher und Datenbank sind danach gleich (DAT40-6, DAT52-2)', () async {
      add('alt');
      await store.flush();
      final counting = store.refreshPending();
      final wiping = store.wipe();
      add('während des Löschens');
      await counting;
      await wiping;
      final again = Store(store.db);
      await again.load();
      expect(again.tasks.map((t) => t.title).toSet(), store.tasks.map((t) => t.title).toSet());
      expect(store.tasks.map((t) => t.title), isNot(contains('alt')));
      await store.refreshPending();
      expect(store.pending, again.pending);
    });
  });

  group('Einzelne Store-Funktionen', () {
    Future<Map<String, Object?>> row(TableSpec t, String id) async {
      await store.flush();
      return (await store.db.all(t)).firstWhere((r) => r['id'] == id);
    }

    Future<bool> dirty(TableSpec t, String id) async => (await store.db.dirtyRows(t)).any((r) => r['id'] == id);

    Future<void> clean() async {
      await store.flush();
      for (final t in [categoriesTable, tasksTable, subtasksTable, habitsTable, blocksTable, boardColumnsTable]) {
        await store.markClean(t, await store.db.dirtyRows(t));
      }
    }

    test('setTaskTime: ohne Änderung nichts, sonst Uhrzeit und Erinnerung, ohne remind bleibt sie', () async {
      final t = store.addTask(
        title: 'Block',
        categoryId: store.categories.first.id,
        dueDate: today(),
        dueTime: 600,
        remind: 30,
        subs: const [],
      );
      await clean();
      final before = await row(tasksTable, t.id);
      var calls = 0;
      store.addListener(() => calls++);

      store.setTaskTime(store.taskById(t.id)!, 600);
      store.setTaskTime(store.taskById(t.id)!, 600, remind: 30);
      expect(calls, 0);
      expect(await dirty(tasksTable, t.id), isFalse);
      expect((await row(tasksTable, t.id))['updated_at'], before['updated_at']);

      store.setTaskTime(store.taskById(t.id)!, 720, remind: remindNone);
      var x = store.taskById(t.id)!;
      expect((x.dueTime, x.remind), (720, remindNone));
      expect(await dirty(tasksTable, t.id), isTrue);
      final saved = await row(tasksTable, t.id);
      expect((saved['due_time'], saved['remind_min']), ('12:00', remindNone));

      store.setTaskTime(x, 780);
      x = store.taskById(t.id)!;
      expect((x.dueTime, x.remind), (780, remindNone), reason: 'remind weggelassen: alter Wert bleibt');
    });

    test('updateHabit: nur die geänderte Gruppe bekommt einen neuen Stempel, ohne Änderung bleibt updated_at', () async {
      store.addHabit(name: 'Lesen', color: '#000000');
      final h = store.habits.single;
      await clean();
      final before = await row(habitsTable, h.id);
      final oldTimes = decodeFieldTimes(before[fieldTimesColumn]) as Map;

      store.updateHabit(h, color: '#FFFFFF');
      final after = await row(habitsTable, h.id);
      final times = decodeFieldTimes(after[fieldTimesColumn]) as Map;
      expect((after['name'], after['color']), ('Lesen', '#FFFFFF'));
      expect(await dirty(habitsTable, h.id), isTrue);
      expect(DateTime.parse(times['color'] as String).isAfter(DateTime.parse(oldTimes['color'] as String)), isTrue);
      expect(
        (times['name'], times['position'], times['deleted']),
        (oldTimes['name'], oldTimes['position'], oldTimes['deleted']),
      );
      expect(after['updated_at'], times['color']);

      store.updateHabit(store.habitById(h.id)!, name: 'Lesen', color: '#FFFFFF');
      expect((await row(habitsTable, h.id))['updated_at'], after['updated_at'], reason: 'nichts geändert');
    });

    test('deleteBlock: weg aus blocks, in der Warteschlange; Rückgängig holt ihn zurück', () async {
      store.addBlocks(name: 'Sport', color: '#000000', days: [0], start: 600, end: 660, repeat: true, weekStart: today());
      final b = store.blocks.single;
      await clean();
      final undo = store.deleteBlock(b);
      expect(store.blocks, isEmpty);
      expect(store.blocksFor(0, monday(today())), isEmpty);
      expect(await dirty(blocksTable, b.id), isTrue);
      expect((await row(blocksTable, b.id))['deleted'], 1);

      await clean();
      undo();
      expect(store.blocks.map((x) => x.id), [b.id]);
      expect(await dirty(blocksTable, b.id), isTrue);
      expect((await row(blocksTable, b.id))['deleted'], 0);
    });

    test('deleteBoardColumn: Rückgängig ist wieder da und kommt am anderen Gerät an', () async {
      store.saveBoardColumn(
        null,
        name: 'Schule',
        color: '#000000',
        categories: [],
        periods: [],
        status: ColumnStatus.all,
        query: '',
      );
      final c = store.boardColumns.single;
      final other = Store(LocalDb(NativeDatabase.memory()));
      addTearDown(() async {
        await other.refreshPending();
        await other.db.close();
      });
      await other.load();
      Future<void> send() async {
        await store.flush();
        await other.applyRemote(boardColumnsTable, await store.db.dirtyRows(boardColumnsTable));
        await clean();
      }

      await send();
      expect(other.boardColumns.map((x) => x.id), [c.id]);
      final undo = store.deleteBoardColumn(c);
      await send();
      expect(other.boardColumns, isEmpty);
      undo();
      expect(store.boardColumns.map((x) => x.id), [c.id]);
      await send();
      expect(other.boardColumns.map((x) => x.name), ['Schule']);
    });

    test('markAllDirty: alles wieder in der Warteschlange (Umzug in ein neues Konto)', () async {
      final t = add('Mathe', subs: [(title: 'x', done: false)]);
      store.addHabit(name: 'Lesen', color: '#000000');
      await clean();
      await store.refreshPending();
      expect(store.pending, 0);
      await store.markAllDirty();
      expect(store.pending, greaterThan(0));
      expect(await dirty(tasksTable, t.id), isTrue);
      expect(await dirty(subtasksTable, t.subs.single.id), isTrue);
      expect(await dirty(habitsTable, store.habits.single.id), isTrue);
      expect(await dirty(categoriesTable, store.categories.first.id), isTrue);
    });
  });
}
