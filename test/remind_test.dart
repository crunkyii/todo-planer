import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_local_notifications/flutter_local_notifications.dart' show AndroidScheduleMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo_liste/app_services.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/l10n/gen/app_localizations.dart';
import 'package:todo_liste/screens/sheets/block_view_sheet.dart';
import 'package:todo_liste/screens/sheets/remind_field.dart';
import 'package:todo_liste/screens/sheets/task_sheet.dart';
import 'package:todo_liste/services/reminders.dart';
import 'package:todo_liste/util/dates.dart';
import 'package:todo_liste/util/fmt.dart';
import 'package:todo_liste/widgets/select.dart';
import 'package:todo_liste/widgets/ui.dart';

import 'harness.dart';

Task _task(DateTime due, {int? time, int remind = 0, bool done = false, String id = 't'}) => Task(
  id: id,
  title: id,
  categoryId: 'c',
  dueDate: due,
  dueTime: time,
  remind: remind,
  done: done,
  doneAt: done ? nowUtc() : null,
  createdAt: nowUtc(),
  updatedAt: nowUtc(),
);

WeekBlock _block({int day = 2, int start = 600, int remind = 15, bool repeat = true, String? taskId, String? week}) =>
    WeekBlock(
      id: 'b',
      name: 'Schule',
      color: '#3D9BE9',
      day: day,
      start: start,
      end: start + 60,
      repeat: repeat,
      weekStart: week,
      taskId: taskId,
      remind: remind,
      updatedAt: nowUtc(),
    );

class _FakeReminders extends Reminders {
  int asked = 0;
  bool? lastExact;

  @override
  Future<void> askExact() async {
    asked++;
    exactAllowed.value = true;
  }

  @override
  Future<bool> reschedule(List<Reminder> items, {required bool enabled, bool exact = false}) async {
    lastExact = exact;
    return true;
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUpAll(() async {
    await initializeDateFormatting();
    await loadTestFonts();
  });

  // Mittwoch, 18.11.2026, 9:00
  final now = DateTime(2026, 11, 18, 9);
  List<Reminder> tasks(List<Task> list) => upcomingReminders(list, (t) => '', now: now);
  List<Reminder> blocks(WeekBlock b, {bool Function(String)? done, DateTime? at}) => upcomingBlockReminders(
    (d) => wdIndex(d) == b.day && (b.repeat || b.weekStart == isoDate(monday(d))) ? [b] : const [],
    (b, day) => isoDate(day),
    taskDone: done,
    now: at ?? now,
  );

  group('Planung', () {
    test('Aufgabe: Vorlauf abgezogen, „Keine“ und schon vorbeigegangene fallen weg', () {
      final day = DateTime(2026, 11, 18);
      expect(tasks([_task(day, time: 600)]).single.at, DateTime(2026, 11, 18, 10));
      expect(tasks([_task(day, time: 600, remind: 30)]).single.at, DateTime(2026, 11, 18, 9, 30));
      expect(tasks([_task(day, time: 600, remind: 60)]), isEmpty, reason: '9:00 ist nicht mehr in der Zukunft');
      expect(tasks([_task(day, time: 600, remind: remindNone)]), isEmpty);
      expect(tasks([_task(day, remind: 30)]), isEmpty, reason: 'ohne Uhrzeit');
      expect(tasks([_task(day, time: 600, done: true)]), isEmpty);
    });

    test('Knapp vor „jetzt“ (unter 5 Sekunden) wird nicht mehr geplant – das Plugin lehnte es ab', () {
      final day = DateTime(2026, 11, 18);
      List<Reminder> at(DateTime n) => upcomingReminders([_task(day, time: 600)], (t) => '', now: n);
      expect(at(DateTime(2026, 11, 18, 9, 59, 57)), isEmpty);
      expect(at(DateTime(2026, 11, 18, 9, 59, 50)), hasLength(1));
      expect(blocks(_block(), at: DateTime(2026, 11, 18, 9, 44, 57)).first.at, DateTime(2026, 11, 25, 9, 45));
    });

    test('Sortiert nach der Benachrichtigung, nicht nach der Fälligkeit', () {
      final day = DateTime(2026, 11, 20);
      final list = tasks([_task(day, time: 600, id: 'spät'), _task(day, time: 660, remind: 24 * 60, id: 'früh')]);
      expect([for (final r in list) r.title], ['früh', 'spät']);
    });

    test('Ganze Tage und Rest: erst Kalendertage zurück, dann echte Minuten', () {
      final day = DateTime(2026, 11, 25);
      expect(tasks([_task(day, time: 600, remind: 24 * 60 + 60)]).single.at, DateTime(2026, 11, 24, 9));
      expect(tasks([_task(day, time: 600, remind: 24 * 60 + 30)]).single.at, DateTime(2026, 11, 24, 9, 30));
      expect(tasks([_task(day, time: 30, remind: 2 * 24 * 60 + 60)]).single.at, DateTime(2026, 11, 22, 23, 30));
    });

    test('„1 Tag vorher“ bleibt über die Zeitumstellung dieselbe Uhrzeit', () {
      // Ohne Zeitumstellung in der Zone des Rechners (z. B. UTC) wäre auch ein einfaches
      // Abziehen von 24 Stunden richtig – dann sagt der Test nichts und wird übersprungen.
      if (DateTime(2026, 10, 25, 10).timeZoneOffset == DateTime(2026, 10, 24, 10).timeZoneOffset) {
        markTestSkipped('Zeitzone ohne Zeitumstellung am 25.10.2026');
        return;
      }
      final list = upcomingReminders(
        [_task(DateTime(2026, 10, 25), time: 600, remind: 24 * 60)],
        (t) => '',
        now: DateTime(2026, 10, 20),
      );
      expect(list.single.at, DateTime(2026, 10, 24, 10));
    });

    test('Wöchentlicher Block: die nächsten zwei Wochen, je mit eigener Nummer', () {
      final list = blocks(_block());
      expect([for (final r in list) r.at], [DateTime(2026, 11, 18, 9, 45), DateTime(2026, 11, 25, 9, 45)]);
      expect({for (final r in list) r.id}, hasLength(2));
      expect(blocks(_block(remind: remindNone)), isEmpty);
      // Heute schon vorbei: erst nächste Woche.
      expect(blocks(_block(), at: DateTime(2026, 11, 18, 9, 50)).first.at, DateTime(2026, 11, 25, 9, 45));
    });

    test('Einmaliger Block nur in seiner Woche; Block um Mitternacht meldet sich am Vortag', () {
      expect(blocks(_block(repeat: false, week: '2026-11-16')), hasLength(1));
      expect(blocks(_block(repeat: false, week: '2026-11-09')), isEmpty);
      final list = blocks(_block(day: 3, start: 0));
      expect((list.first.at, list.first.body), (DateTime(2026, 11, 18, 23, 45), '2026-11-19'));
    });

    test('Eine Woche Vorlauf: auch Blöcke, die selbst noch weiter weg sind', () {
      final list = blocks(_block(remind: remindMax));
      expect([for (final r in list) r.body], ['2026-11-25', '2026-12-02']);
    });

    test('Block mit erledigter Aufgabe schweigt; gleichzeitig mit der Aufgabe kommt nur eine', () {
      final b = _block(taskId: 't');
      expect(
        blocks(
          _block(repeat: false, week: '2026-11-16', taskId: 't'),
          done: (_) => true,
        ),
        isEmpty,
      );
      final own = tasks([_task(DateTime(2026, 11, 18), time: 600, remind: 15)]);
      expect(
        mergeReminders(own, blocks(b)),
        hasLength(2),
        reason: 'heute nur die der Aufgabe, nächste Woche der Block',
      );
      expect(mergeReminders(own, blocks(_block(remind: 5, taskId: 't'))), hasLength(3));
    });
  });

  test('Wöchentlicher Block zu einer erledigten Aufgabe geht weiter', () {
    expect(blocks(_block(taskId: 't'), done: (_) => true), hasLength(2));
  });

  group('Speichern', () {
    late Store store;
    setUp(() async {
      store = Store(LocalDb(NativeDatabase.memory()));
      await store.load();
      store.addCategory(name: 'HÜ', color: '#AABBCC', offset: 0);
    });
    tearDown(() async {
      await store.refreshPending(); // erst alles schreiben
      await store.db.close();
    });

    test('Aufgabe und Block behalten den Vorlauf nach dem Neuladen', () async {
      final t = store.addTask(
        title: 'A',
        categoryId: store.categories.single.id,
        dueDate: today(),
        dueTime: 600,
        remind: 25,
        subs: const [],
      );
      store.addBlocks(
        name: 'B',
        color: '#AABBCC',
        days: [0],
        start: 480,
        end: 540,
        repeat: true,
        weekStart: today(),
        remind: 10,
      );
      await store.refreshPending();
      final again = Store(store.db);
      await again.load();
      expect((again.taskById(t.id)!.remind, again.blocks.single.remind), (25, 10));
      // Verschieben lässt die Benachrichtigung, wie sie ist.
      final b = store.blocks.single;
      store.updateBlock(b, name: 'B', color: b.color, day: 0, start: 500, end: 560, repeat: true, weekStart: today());
      expect(b.remind, 10);
    });

    test('Ohne Angabe wie bisher: Aufgaben zum Zeitpunkt, Blöcke gar nicht', () {
      final t = _task(today()).toJson()..remove('remind_min');
      final b = _block().toJson()..remove('remind_min');
      expect((Task.fromJson(t).remind, WeekBlock.fromJson(b).remind), (0, remindNone));
      expect(Task.fromJson({...t, 'remind_min': 999999}).remind, remindMax);
      expect(Task.fromJson({...t, 'remind_min': -99}).remind, remindNone);
    });

    test('Kategorie: Benachrichtigung als Voreinstellung; Ändern lässt bestehende Aufgaben, wie sie sind', () async {
      store.addCategory(name: 'Arzt', color: '#AABBCC', offset: 0, remind: 30);
      final c = store.categories.firstWhere((k) => k.name == 'Arzt');
      final t = store.addTask(title: 'A', categoryId: c.id, dueDate: today(), dueTime: 600, remind: c.remind, subs: const []);
      store.updateCategory(c, name: c.name, color: c.color, offset: 0, remind: remindNone);
      store.updateCategory(c, name: 'Ärztin', color: c.color, offset: 0); // ohne Angabe: bleibt
      await store.refreshPending();
      final again = Store(store.db);
      await again.load();
      expect(again.categoryById(c.id)!.remind, remindNone);
      expect(again.taskById(t.id)!.remind, 30, reason: 'die Aufgabe behält ihren Wert');
      expect(store.categories.firstWhere((k) => k.name == 'HÜ').remind, 0, reason: 'Standard wie bisher');
      final json = c.toJson()..remove('remind_min');
      expect(TaskCategory.fromJson(json).remind, 0);
    });

    test('Geburtstag im nächsten Jahr: derselbe Vorlauf', () {
      final t = store.addTask(
        title: 'Geburtstag Max Mustermann',
        categoryId: store.categories.single.id,
        dueDate: today(),
        dueTime: 600,
        remind: 60,
        subs: const [],
      );
      store.toggleTask(t);
      expect(store.tasks.singleWhere((x) => x.id != t.id).remind, 60);
    });

    test('Datenbank von Version 7: Werte wie bisher', () async {
      final old = LocalDb(
        NativeDatabase.memory(
          setup: (db) {
            for (final t in syncTables) {
              final cols = t.columns.entries
                  .where((e) => e.key != 'remind_min')
                  .map((e) => '"${e.key}" ${e.value}')
                  .join(', ');
              db.execute(
                'CREATE TABLE "${t.name}" ($cols, "dirty" INTEGER NOT NULL DEFAULT 0, '
                'PRIMARY KEY (${t.keys.map((k) => '"$k"').join(', ')}))',
              );
            }
            db.execute(
              'CREATE TABLE "done_archive" ("id" TEXT NOT NULL PRIMARY KEY, "day" TEXT NOT NULL, '
              '"category_id" TEXT NOT NULL, "due_date" TEXT)',
            );
            db.execute(
              'INSERT INTO tasks (id, title, notes, category_id, due_date, done, created_at, updated_at, deleted, dirty) '
              "VALUES ('t1', 'Alt', '', 'c1', '2026-11-18', 0, '2026-11-01T00:00:00Z', '2026-11-01T00:00:00Z', 0, 1)",
            );
            db.execute(
              'INSERT INTO week_blocks (id, name, color, day, start_min, end_min, repeat, updated_at, deleted, dirty) '
              "VALUES ('b1', 'Alt', '#AABBCC', 0, 480, 540, 1, '2026-11-01T00:00:00Z', 0, 1)",
            );
            db.execute('PRAGMA user_version = 7');
          },
        ),
      );
      final s = Store(old);
      await s.load();
      expect((s.taskById('t1')!.remind, s.blocks.single.remind), (0, remindNone));
      expect((await old.dirtyRows(tasksTable)).single['remind_min'], 0, reason: 'geht mit Wert hoch');
      expect((await old.dirtyRows(blocksTable)).single['remind_min'], remindNone);
      await old.close();
    });

    test('Datenbank von Version 9: Kategorien beginnen wie bisher zur Uhrzeit', () async {
      final old = LocalDb(
        NativeDatabase.memory(
          setup: (db) {
            for (final t in syncTables) {
              final cols = t.columns.entries
                  .where((e) => t != categoriesTable || e.key != 'remind_min')
                  .map((e) => '"${e.key}" ${e.value}')
                  .join(', ');
              db.execute(
                'CREATE TABLE "${t.name}" ($cols, "dirty" INTEGER NOT NULL DEFAULT 0, '
                'PRIMARY KEY (${t.keys.map((k) => '"$k"').join(', ')}))',
              );
            }
            db.execute(
              'CREATE TABLE "done_archive" ("id" TEXT NOT NULL PRIMARY KEY, "day" TEXT NOT NULL, '
              '"category_id" TEXT NOT NULL, "due_date" TEXT)',
            );
            db.execute(
              'INSERT INTO categories (id, name, color, offset_days, list_from, position, updated_at, deleted, dirty) '
              "VALUES ('c1', 'Alt', '#AABBCC', 0, 'always', 0, '2026-11-01T00:00:00Z', 0, 1)",
            );
            db.execute('PRAGMA user_version = 9');
          },
        ),
      );
      final s = Store(old);
      await s.load();
      expect(s.categoryById('c1')!.remind, 0);
      expect((await old.dirtyRows(categoriesTable)).single['remind_min'], 0, reason: 'geht mit Wert hoch');
      await old.close();
    });
  });

  group('Formulare', () {
    Finder row(AppLocalizations l) => find.bySemanticsLabel(RegExp('^${l.notification}'));

    testWidgets('Neue Aufgabe: fertige Zeit wählen', (tester) async {
      final l = l10n('de');
      useFixedClock();
      final app = await makeServices();
      await pumpApp(tester, app);
      await tester.tap(find.bySemanticsLabel(l.newTask).last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, 'Arzt');
      await tester.tap(find.bySemanticsLabel(l.dateAndTime));
      await tester.pumpAndSettle();
      expect(find.text(l.remindNeedsTime), findsOneWidget, reason: 'noch keine Uhrzeit');
      await choose(tester, row(l), Fmt(l).remindLabel(15));
      await tester.tap(find.bySemanticsLabel(l.add));
      await tester.pumpAndSettle();
      expect(app.store.tasks.singleWhere((t) => t.title == 'Arzt').remind, 15);
      await finishApp(tester, app);
    });

    testWidgets('Aufgabe: eigene Minuten; ungültige Zahl wird nicht gespeichert', (tester) async {
      final l = l10n('de');
      useFixedClock();
      final app = await makeServices();
      await pumpApp(tester, app, size: const Size(412, 1400));
      await tester.tap(find.bySemanticsLabel(l.newTask).last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, 'Zug');
      await tester.tap(find.bySemanticsLabel(l.dateAndTime));
      await tester.pumpAndSettle();
      await choose(tester, row(l), l.remindCustom);
      final field = find.descendant(of: find.byType(RemindField), matching: find.byType(EditableText));
      for (final bad in ['', '0', '10081', 'zwei']) {
        await tester.enterText(field, bad);
        await tester.tap(find.bySemanticsLabel(l.add));
        await tester.pumpAndSettle();
        expect(find.text(l.errRemindMinutes), findsOneWidget, reason: '„$bad“');
        expect(app.store.tasks.where((t) => t.title == 'Zug'), isEmpty);
      }
      await tester.enterText(field, '42');
      await tester.tap(find.bySemanticsLabel(l.add));
      await tester.pumpAndSettle();
      expect(app.store.tasks.singleWhere((t) => t.title == 'Zug').remind, 42);
      await finishApp(tester, app);
    });

    testWidgets('Ungültige eigene Zeit: zuklappen und speichern zeigt Feld und Meldung, „Keine“ geht', (tester) async {
      final l = l10n('de');
      useFixedClock();
      final app = await makeServices();
      await pumpApp(tester, app, size: const Size(412, 1400));
      await tester.tap(find.bySemanticsLabel(l.newTask).last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, 'Bus');
      await tester.tap(find.bySemanticsLabel(l.dateAndTime));
      await tester.pumpAndSettle();
      await choose(tester, row(l), l.remindCustom);
      await tester.tap(find.bySemanticsLabel(l.dateAndTime));
      await tester.pumpAndSettle();
      expect(find.byType(RemindField), findsNothing);
      await tester.tap(find.bySemanticsLabel(l.add));
      await tester.pumpAndSettle();
      expect(find.text(l.errRemindMinutes), findsOneWidget);
      expect(find.text(l.remindMinutes), findsOneWidget, reason: 'das Feld ist wieder da');
      await choose(tester, row(l), l.remindNone);
      expect(find.text(l.errRemindMinutes), findsNothing);
      await tester.tap(find.bySemanticsLabel(l.add));
      await tester.pumpAndSettle();
      expect(app.store.tasks.singleWhere((t) => t.title == 'Bus').remind, remindNone);
      await finishApp(tester, app);
    });

    testWidgets('Block aus einer Aufgabe des Tages: „Keine“ gilt dann auch für die Aufgabe', (tester) async {
      final l = l10n('de');
      useFixedClock();
      final app = await makeServices();
      app.ensureCategoriesNow(l);
      final t = app.store.addTask(
        title: 'Referat',
        categoryId: app.store.categories.last.id,
        dueDate: today(),
        dueTime: null,
        subs: const [],
      );
      await pumpApp(tester, app, size: const Size(412, 1400));
      await tester.tap(find.bySemanticsLabel(l.weeklyPlan));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(l.newBlock).last);
      await tester.pumpAndSettle();
      int? shown() => tester.widget<SelectRow<int>>(selectRow(l.notification)).value as int?;
      expect(shown(), remindNone);
      await tester.tap(find.text('Referat').last);
      await tester.pumpAndSettle();
      expect(shown(), 0, reason: 'die Aufgabe meldet sich zu ihrer Zeit');
      await choose(tester, row(l), l.remindNone);
      await tester.tap(find.text(l.save));
      await tester.pumpAndSettle();
      expect(app.store.blocks.single.remind, remindNone);
      expect(app.store.taskById(t.id)!.hasTime, isTrue);
      expect(app.store.taskById(t.id)!.remind, remindNone);
      await finishApp(tester, app);
    });

    testWidgets('Block: Benachrichtigung steht in der Ansicht und lässt sich auf „Keine“ stellen', (tester) async {
      final l = l10n('de');
      useFixedClock();
      final app = await makeServices();
      app.store.addBlocks(
        name: 'Turnen',
        color: '#AABBCC',
        days: [2],
        start: 600,
        end: 660,
        repeat: true,
        weekStart: monday(today()),
        remind: 25,
      );
      await pumpApp(tester, app, size: const Size(412, 1400));
      await tester.tap(find.bySemanticsLabel(l.weeklyPlan));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turnen').first);
      await tester.pumpAndSettle();
      final view = find.byType(BlockViewSheet);
      expect(find.descendant(of: view, matching: find.textContaining(Fmt(l).remindLabel(25))), findsOneWidget);
      await tester.tap(find.descendant(of: view, matching: find.bySemanticsLabel(l.moreOptions)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.edit));
      await tester.pumpAndSettle();
      // Der eigene Wert (25) ist als Möglichkeit dabei.
      expect(tester.widget<SelectRow<int>>(find.byType(SelectRow<int>)).value, 25);
      await choose(tester, row(l), l.remindNone);
      await tester.tap(find.text(l.save));
      await tester.pumpAndSettle();
      expect(app.store.blocks.singleWhere((b) => b.name == 'Turnen').remind, remindNone);
      await finishApp(tester, app);
    });

    testWidgets('Kategorie: Benachrichtigung wählen und speichern', (tester) async {
      final l = l10n('de');
      useFixedClock();
      final app = await makeServices();
      app.ensureCategoriesNow(l);
      await pumpApp(tester, app, size: const Size(412, 1400));
      await tester.tap(find.bySemanticsLabel(l.settings));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.categories).last);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(l.newCategory).last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, 'Arzt');
      await choose(tester, row(l), Fmt(l).remindLabel(60));
      await tester.tap(find.text(l.save).last);
      await tester.pumpAndSettle();
      expect(app.store.categories.singleWhere((c) => c.name == 'Arzt').remind, 60);
      await finishApp(tester, app);
    });

    group('Neue Aufgabe übernimmt die Voreinstellung der Kategorie', () {
      Future<void> pickCategory(WidgetTester tester, AppLocalizations l, String from, String to) async {
        await tester.tap(find.bySemanticsLabel(l.categoryLabel(from)));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: find.byType(TaskSheet), matching: find.widgetWithText(AppChip, to)));
        await tester.pumpAndSettle();
      }

      Future<AppServices> start(WidgetTester tester, AppLocalizations l) async {
        useFixedClock();
        final app = await makeServices();
        app.store
          ..addCategory(name: 'Termine', color: '#AABBCC', offset: 0, remind: 30)
          ..addCategory(name: 'Schule', color: '#3D9BE9', offset: 0, remind: remindNone);
        await pumpApp(tester, app, size: const Size(412, 1400));
        return app;
      }

      Future<void> openNew(WidgetTester tester, AppLocalizations l) async {
        await tester.tap(find.bySemanticsLabel(l.newTask).last);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(EditableText).first, 'Max Mustermann anrufen');
        await tester.tap(find.bySemanticsLabel(l.dateAndTime));
        await tester.pumpAndSettle();
      }

      int? shown(WidgetTester tester, AppLocalizations l) =>
          tester.widget<SelectRow<int>>(selectRow(l.notification)).value as int?;

      Future<int> save(WidgetTester tester, AppLocalizations l, AppServices app) async {
        await tester.tap(find.bySemanticsLabel(l.add));
        await tester.pumpAndSettle();
        return app.store.tasks.singleWhere((t) => t.title == 'Max Mustermann anrufen').remind;
      }

      testWidgets('Kategorie wechseln, solange nichts selbst gewählt ist', (tester) async {
        final l = l10n('de');
        final app = await start(tester, l);
        await openNew(tester, l);
        expect(shown(tester, l), 30);
        await pickCategory(tester, l, 'Termine', 'Schule');
        expect(shown(tester, l), remindNone);
        await pickCategory(tester, l, 'Schule', 'Termine');
        expect(shown(tester, l), 30);
        expect(await save(tester, l, app), 30);
        await finishApp(tester, app);
      });

      testWidgets('Selbst gewählt: bleibt beim Wechsel der Kategorie', (tester) async {
        final l = l10n('de');
        final app = await start(tester, l);
        await openNew(tester, l);
        await choose(tester, row(l), Fmt(l).remindLabel(15));
        await pickCategory(tester, l, 'Termine', 'Schule');
        expect(shown(tester, l), 15);
        expect(await save(tester, l, app), 15);
        await finishApp(tester, app);
      });

      testWidgets('Bearbeiten: eine andere Kategorie ändert die Benachrichtigung nicht', (tester) async {
        final l = l10n('de');
        final app = await start(tester, l);
        final t = app.store.addTask(
          title: 'Zahnarzt',
          categoryId: app.store.categories.first.id,
          dueDate: today(),
          dueTime: 600,
          remind: 5,
          subs: const [],
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Zahnarzt').first);
        await tester.pumpAndSettle();
        await pickCategory(tester, l, 'Termine', 'Schule');
        await tester.tap(find.bySemanticsLabel(l.save));
        await tester.pumpAndSettle();
        final saved = app.store.taskById(t.id)!;
        expect((saved.categoryId, saved.remind), (app.store.categories.last.id, 5));
        await finishApp(tester, app);
      });
    });

    testWidgets('Sind Erinnerungen in den Optionen aus, steht es dabei', (tester) async {
      final l = l10n('de');
      useFixedClock();
      final app = await makeServices();
      app.settings.update((s) => s.remind = false);
      await pumpApp(tester, app);
      await tester.tap(find.bySemanticsLabel(l.newTask).last);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(l.dateAndTime));
      await tester.pumpAndSettle();
      expect(find.text(l.remindOff), findsOneWidget);
      await finishApp(tester, app);
    });
  });

  group('Pünktliche Benachrichtigungen', () {
    Future<(bool, List<AndroidScheduleMode>)> plan({required bool exact, bool denied = false}) async {
      final modes = <AndroidScheduleMode>[];
      final ok = await scheduleExactOrInexact((m) async {
        modes.add(m);
        if (denied && m == AndroidScheduleMode.exactAllowWhileIdle) {
          throw PlatformException(code: 'exact_alarms_not_permitted');
        }
      }, exact: exact);
      return (ok, modes);
    }

    test('mit Erlaubnis genau, ohne ungenau, bei Verweigerung wird trotzdem geplant', () async {
      const genau = AndroidScheduleMode.exactAllowWhileIdle, ungenau = AndroidScheduleMode.inexactAllowWhileIdle;
      final a = await plan(exact: true), b = await plan(exact: false), c = await plan(exact: true, denied: true);
      expect((a.$1, b.$1, c.$1), (true, false, false));
      expect(
        [a.$2, b.$2, c.$2],
        [
          [genau],
          [ungenau],
          [genau, ungenau],
        ],
      );
    });

    test('Scheitert ein Eintrag, werden die übrigen trotzdem geplant', () async {
      final n = DateTime(2026, 11, 18, 9);
      Reminder r(int id, {int min = 60}) => Reminder(
        id: id,
        at: n.add(Duration(minutes: min)),
        title: '$id',
        body: '',
      );
      final planned = <int>[];
      final ok = await scheduleEach([r(1), r(2), r(3, min: 0), r(4)], (x) async {
        if (x.id == 2) throw PlatformException(code: 'invalid_date');
        planned.add(x.id);
      }, now: () => n);
      expect(ok, isFalse);
      expect(planned, [1, 4], reason: '3 ist inzwischen zu knapp und fällt still weg');
      expect(await scheduleEach([r(1)], (_) async {}, now: () => n), isTrue);
      expect(await scheduleEach([r(1)], (_) async => fail('veraltet'), stale: () => true, now: () => n), isTrue);
    });

    test('Linux: nach der echten Uhr – nach dem Ruhezustand sofort, nicht um die Schlafdauer später', () {
      var n = DateTime(2026, 11, 18, 9);
      final shown = <int>[];
      final alarms = WallClockAlarms((r) => shown.add(r.id), now: () => n);
      addTearDown(alarms.clear);
      Reminder r(int id, int min) => Reminder(id: id, at: n.add(Duration(minutes: min)), title: '', body: '');
      alarms
        ..add(r(2, 120))
        ..add(r(1, 10))
        ..add(r(3, 180));
      expect(alarms.nextWait, const Duration(seconds: 30), reason: 'nie lange auf einen Timer verlassen');
      // Zwei Stunden zugeklappt: Dart-Timer standen still, die Uhr nicht.
      n = n.add(const Duration(hours: 2));
      alarms.check();
      expect(shown, [1, 2]);
      expect(alarms.pending.map((x) => x.id), [3]);
      n = n.add(const Duration(minutes: 59, seconds: 50));
      expect(alarms.nextWait, const Duration(seconds: 10), reason: 'kurz davor auf die Sekunde');
      alarms.clear();
      expect(alarms.nextWait, isNull);
    });

    test('Anderer Plattformfehler beim genauen Planen gilt nicht als „nicht erlaubt“ (SVC34-1)', () async {
      final modes = <AndroidScheduleMode>[];
      await expectLater(
        scheduleExactOrInexact((m) async {
          modes.add(m);
          throw PlatformException(code: 'invalid_icon');
        }, exact: true),
        throwsA(isA<PlatformException>()),
      );
      expect(modes, [AndroidScheduleMode.exactAllowWhileIdle], reason: 'kein stiller Rückfall auf ungenau');
    });

    testWidgets('Benachrichtigungen verweigert: Hinweis unter „Erinnerungen“ (SVC29-1)', (tester) async {
      final l = l10n('de');
      final reminders = _FakeReminders();
      final app = await makeServices(reminders: reminders);
      await pumpApp(tester, app);
      await tester.tap(find.bySemanticsLabel(l.settings).last);
      await tester.pumpAndSettle();
      expect(find.text(l.remindBlocked, skipOffstage: false), findsNothing);

      reminders.notificationsAllowed.value = false;
      await tester.pumpAndSettle();
      expect(find.text(l.remindBlocked, skipOffstage: false), findsOneWidget);
      expect(find.text(l.remindBlockedSub, skipOffstage: false), findsOneWidget);

      app.settings.update((s) => s.remind = false);
      await tester.pumpAndSettle();
      expect(find.text(l.remindBlocked, skipOffstage: false), findsNothing, reason: 'Erinnerungen ausgeschaltet');
      await finishApp(tester, app);
    });

    testWidgets('Schalter: nur mit Android, fragt nur beim Einschalten, abwählbar', (tester) async {
      final l = l10n('de');
      final reminders = _FakeReminders();
      final app = await makeServices(reminders: reminders);
      await pumpApp(tester, app);
      await tester.tap(find.bySemanticsLabel(l.settings).last);
      await tester.pumpAndSettle();
      expect(find.text(l.exactRemind, skipOffstage: false), findsNothing);

      reminders.exactAllowed.value = false;
      await tester.pumpAndSettle();
      expect(reminders.asked, 0);
      final toggle = find.byWidgetPredicate((w) => w is AppSwitch && w.label == l.exactRemind);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      bool on() => tester.widget<AppSwitch>(toggle).value;
      expect(on(), isFalse);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect((reminders.asked, on()), (1, true));
      await tester.pump(const Duration(seconds: 1));
      expect(reminders.lastExact, isTrue);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect((on(), reminders.asked, reminders.lastExact), (false, 1, false));
      expect(app.settings.remind, isTrue);

      // Das System entzieht die Erlaubnis: neu geplant, ohne zu fragen.
      app.settings.updateDevice((s) => s.exactRemind = true);
      await tester.pump(const Duration(seconds: 1));
      expect(reminders.lastExact, isTrue);
      reminders.exactAllowed.value = false;
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect((on(), reminders.asked, reminders.lastExact), (false, 1, false));
      await finishApp(tester, app);
    });
  });

  test('Texte: Minuten, Stunden, Tage in allen Sprachen', () {
    final de = Fmt(l10n('de'));
    expect(
      [
        for (final m in [remindNone, 0, 15, 90, 24 * 60, remindMax]) de.remindLabel(m),
      ],
      ['Keine', 'Zum Zeitpunkt', '15 Min. vorher', '1 Std. 30 Min. vorher', '1 Tag vorher', '1 Woche vorher'],
    );
    expect(Fmt(l10n('en')).remindLabel(15), '15 min before');
    expect(Fmt(l10n('es')).remindLabel(15), '15 min antes');
    expect(Fmt(l10n('fr')).remindLabel(15), '15 min avant');
    expect(Fmt(l10n('it')).remindLabel(15), '15 min prima');
  });

  test('Android: kleines Icon ist eine eigene, einfarbige Vektor-Datei und übersteht das Schrumpfen', () {
    // Das adaptive App-Icon hat einen vollflächigen Hintergrund – als Benachrichtigungs-Icon
    // zeigte Android davon nur einen weißen Fleck.
    const res = 'android/app/src/main/res';
    final icon = File('$res/drawable/${Reminders.androidIcon}.xml');
    expect(icon.existsSync(), isTrue);
    final xml = icon.readAsStringSync();
    expect(xml, contains('<vector'));
    expect(RegExp(r'fillColor="#FFFFFFFF"').allMatches(xml), isNotEmpty);
    expect(xml, isNot(contains('<adaptive-icon')));
    expect(File('$res/raw/keep.xml').readAsStringSync(), contains('@drawable/${Reminders.androidIcon}'));
  });
}
