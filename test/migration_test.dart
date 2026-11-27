// Migrationen der lokalen Datenbank gegen eine fest hingeschriebene Datei der Version 1 – nicht aus
// den heutigen Tabellen-Beschreibungen gebaut. Ein vergessener Schritt in `onUpgrade` fällt so auf.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/data/store.dart';

/// Die Tabellen der ersten Version, wie sie damals angelegt wurden (mit je einer Zeile).
const _version1 = [
  'CREATE TABLE "categories" ("id" TEXT NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL, '
      '"offset_days" INTEGER NOT NULL, "position" INTEGER NOT NULL, "updated_at" TEXT NOT NULL, '
      '"deleted" INTEGER NOT NULL, "dirty" INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("id"))',
  'CREATE TABLE "habits" ("id" TEXT NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL, '
      '"position" INTEGER NOT NULL, "created_at" TEXT NOT NULL, "updated_at" TEXT NOT NULL, '
      '"deleted" INTEGER NOT NULL, "dirty" INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("id"))',
  'CREATE TABLE "tasks" ("id" TEXT NOT NULL, "title" TEXT NOT NULL, "category_id" TEXT NOT NULL, '
      '"due_date" TEXT NOT NULL, "due_time" TEXT, "done" INTEGER NOT NULL, "done_at" TEXT, '
      '"created_at" TEXT NOT NULL, "updated_at" TEXT NOT NULL, "deleted" INTEGER NOT NULL, '
      '"dirty" INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("id"))',
  'CREATE TABLE "subtasks" ("id" TEXT NOT NULL, "task_id" TEXT NOT NULL, "title" TEXT NOT NULL, '
      '"done" INTEGER NOT NULL, "position" INTEGER NOT NULL, "updated_at" TEXT NOT NULL, '
      '"deleted" INTEGER NOT NULL, "dirty" INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("id"))',
  'CREATE TABLE "habit_logs" ("habit_id" TEXT NOT NULL, "day" TEXT NOT NULL, "done" INTEGER NOT NULL, '
      '"updated_at" TEXT NOT NULL, "dirty" INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("habit_id", "day"))',
  'CREATE TABLE "week_blocks" ("id" TEXT NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL, '
      '"day" INTEGER NOT NULL, "start_min" INTEGER NOT NULL, "end_min" INTEGER NOT NULL, '
      '"repeat" INTEGER NOT NULL, "week_start" TEXT, "updated_at" TEXT NOT NULL, "deleted" INTEGER NOT NULL, '
      '"dirty" INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("id"))',
  "INSERT INTO categories VALUES ('c1', 'Hausübung', '#3D9BE9', 1, 0, '2026-01-01T00:00:00.000Z', 0, 0)",
  "INSERT INTO habits VALUES ('h1', 'Lesen', '#34C38F', 0, '2026-01-01T00:00:00.000Z', "
      "'2026-01-01T00:00:00.000Z', 0, 0)",
  "INSERT INTO tasks VALUES ('t1', 'Von früher', 'c1', '2026-01-05', '08:30', 0, NULL, "
      "'2026-01-01T00:00:00.000Z', '2026-01-01T00:00:00.000Z', 0, 0)",
  "INSERT INTO subtasks VALUES ('s1', 't1', 'Seite 12', 1, 0, '2026-01-01T00:00:00.000Z', 0, 0)",
  "INSERT INTO habit_logs VALUES ('h1', '2026-01-02', 1, '2026-01-02T00:00:00.000Z', 0)",
  "INSERT INTO week_blocks VALUES ('b1', 'Sport', '#F07A5F', 0, 600, 660, 1, NULL, "
      "'2026-01-01T00:00:00.000Z', 0, 0)",
  'PRAGMA user_version = 1',
];

/// Spalten jeder Tabelle (Name → Typ, NOT NULL, Teil des Schlüssels) – ohne Reihenfolge, denn
/// `ALTER TABLE` hängt neue Spalten hinten an.
Future<Map<String, Map<String, (String, int, int)>>> _schema(LocalDb db) async {
  final tables = await db.customSelect("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name").get();
  return {
    for (final t in tables)
      t.data['name'] as String: {
        for (final c in await db.customSelect('PRAGMA table_info("${t.data['name']}")').get())
          c.data['name'] as String: (
            (c.data['type'] as String).toUpperCase(),
            c.data['notnull'] as int,
            c.data['pk'] as int,
          ),
      },
  };
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('Version 1 → heute: dieselben Tabellen und Spalten wie eine frische Datenbank', () async {
    final fresh = LocalDb(NativeDatabase.memory());
    final old = LocalDb(
      NativeDatabase.memory(
        setup: (raw) {
          for (final sql in _version1) {
            raw.execute(sql);
          }
        },
      ),
    );
    addTearDown(fresh.close);
    addTearDown(old.close);
    expect(await _schema(old), await _schema(fresh));
    final version = await old.customSelect('PRAGMA user_version').getSingle();
    expect(version.data['user_version'], old.schemaVersion);
  });

  test('Version 1 → heute: die alten Zeilen sind lesbar und bekommen die Standardwerte', () async {
    final db = LocalDb(
      NativeDatabase.memory(
        setup: (raw) {
          for (final sql in _version1) {
            raw.execute(sql);
          }
        },
      ),
    );
    addTearDown(db.close);
    final s = Store(db);
    await s.load();
    expect(s.skippedLocal, 0);
    final c = s.categoryById('c1')!;
    expect((c.name, c.listFrom, c.remind), ('Hausübung', ListFrom.always, 0));
    final t = s.taskById('t1')!;
    expect((t.title, t.notes, t.dueTime, t.remind, t.recurrence), ('Von früher', '', 8 * 60 + 30, 0, null));
    expect(t.subs.single.done, isTrue);
    final b = s.blockById('b1')!;
    expect((b.name, b.taskId, b.remind), ('Sport', null, remindNone));
    expect(s.habitDone('h1', '2026-01-02'), isTrue);
    expect(s.boardColumns, isEmpty);
    expect(await db.archived(), isEmpty);

    // Schreiben geht in alle Tabellen (eine fehlende Spalte ließe es still scheitern).
    s.updateTask(t, notes: 'neu', subs: const []);
    s.updateBlock(b, name: 'Sport neu', weekStart: DateTime(2026));
    s.saveBoardColumn(null, name: 'Schule', color: '#3D9BE9');
    await s.flush();
    final again = Store(db);
    await again.load();
    expect(again.taskById('t1')!.notes, 'neu');
    expect(again.blockById('b1')!.name, 'Sport neu');
    expect(again.boardColumns.single.name, 'Schule');
  });
  test('Abgebrochenes Update: alle Schritte noch einmal über eine schon umgebaute Datei', () async {
    // Spalten und Tabellen sind schon da, `user_version` steht aber noch auf 1 – so bleibt eine
    // Datei zurück, wenn die App mitten im Umbau beendet wird. Ein zweiter Lauf darf nicht scheitern.
    final dir = Directory.systemTemp.createTempSync('migration-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/todo.sqlite');
    final first = LocalDb(
      NativeDatabase(
        file,
        setup: (raw) {
          for (final sql in _version1) {
            raw.execute(sql);
          }
        },
      ),
    );
    await Store(first).load();
    await first.close();

    final again = LocalDb(NativeDatabase(file, setup: (raw) => raw.execute('PRAGMA user_version = 1')));
    addTearDown(again.close);
    final s = Store(again);
    await s.load();
    expect(s.taskById('t1')!.title, 'Von früher');
    final fresh = LocalDb(NativeDatabase.memory());
    addTearDown(fresh.close);
    expect(await _schema(again), await _schema(fresh));
    final version = await again.customSelect('PRAGMA user_version').getSingle();
    expect(version.data['user_version'], again.schemaVersion);
  });
}
