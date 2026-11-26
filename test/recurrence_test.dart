import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/app_services.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/l10n/gen/app_localizations.dart';
import 'package:todo_liste/util/dates.dart';
import 'package:todo_liste/util/fmt.dart';
import 'package:todo_liste/util/task_logic.dart';
import 'package:todo_liste/widgets/ui.dart';

import 'harness.dart';

Task _task(String title, {Recurrence? recurrence}) => Task(
  id: 't',
  title: title,
  categoryId: 'c',
  dueDate: DateTime(2026, 11, 18),
  dueTime: null,
  recurrence: recurrence,
  done: false,
  doneAt: null,
  createdAt: nowUtc(),
  updatedAt: nowUtc(),
);

void main() {
  group('Datum', () {
    test('Monatlich am 31.: im kürzeren Monat der letzte Tag, danach wieder der 31.', () {
      final jan31 = DateTime(2027, 1, 31);
      expect(addMonths(jan31, 1), DateTime(2027, 2, 28));
      expect(addMonths(DateTime(2028, 1, 31), 1), DateTime(2028, 2, 29), reason: 'Schaltjahr');
      expect(addMonths(jan31, 2), DateTime(2027, 3, 31));
      expect(addMonths(jan31, 3), DateTime(2027, 4, 30));
      expect(addMonths(DateTime(2026, 12, 15), 1), DateTime(2027, 1, 15), reason: 'über den Jahreswechsel');
      expect(nextOccurrence(Recurrence.monthly, jan31, jan31), DateTime(2027, 2, 28));
      // Spät abgehakt: vom ersten Termin aus gezählt, nicht vom 28. Februar.
      expect(nextOccurrence(Recurrence.monthly, jan31, DateTime(2027, 3, 2)), DateTime(2027, 3, 31));
    });

    test('Jährlich am 29.2.: im Nicht-Schaltjahr der 28.2. (wie bisher)', () {
      final leap = DateTime(2028, 2, 29);
      expect(nextOccurrence(Recurrence.yearly, leap, leap), DateTime(2029, 2, 28));
      expect(nextOccurrence(Recurrence.yearly, DateTime(2026, 12, 3), DateTime(2026, 11, 18)), DateTime(2027, 12, 3));
    });

    test('Täglich und wöchentlich: nie schon überfällig', () {
      final wed = DateTime(2026, 11, 18);
      expect(nextOccurrence(Recurrence.daily, wed, wed), DateTime(2026, 11, 19));
      expect(nextOccurrence(Recurrence.daily, DateTime(2026, 11, 1), wed), wed, reason: 'liegen geblieben');
      expect(nextOccurrence(Recurrence.weekly, wed, wed), DateTime(2026, 11, 25));
      // Zwei Wochen liegen geblieben: wieder ein Mittwoch, frühestens heute.
      expect(nextOccurrence(Recurrence.weekly, DateTime(2026, 11, 4), wed), wed);
      expect(nextOccurrence(Recurrence.weekly, DateTime(2026, 11, 3), wed), DateTime(2026, 11, 24));
      expect(nextOccurrence(Recurrence.none, wed, DateTime(2027)), wed);
    });

    test('Ohne gewählte Wiederholung entscheidet der Titel', () {
      expect(repeatOf(_task('Max Mustermanns Geburtstag')), Recurrence.yearly);
      expect(repeatOf(_task('Einkaufen')), Recurrence.none);
      expect(repeatOf(_task('Max Mustermanns Geburtstag', recurrence: Recurrence.none)), Recurrence.none);
      expect(repeatOf(_task('Einkaufen', recurrence: Recurrence.weekly)), Recurrence.weekly);
    });

    test('Gespeichert als Name, unbekannt oder fehlend = nach dem Titel', () {
      final j = _task('A', recurrence: Recurrence.monthly).toJson();
      expect(j['recurrence'], 'monthly');
      expect(Task.fromJson(j).recurrence, Recurrence.monthly);
      expect(Task.fromJson({...j}..remove('recurrence')).recurrence, isNull);
      expect(Task.fromJson({...j, 'recurrence': 'hourly'}).recurrence, isNull);
    });
  });

  group('Abhaken', () {
    late Store store;
    late String cat;
    setUp(() async {
      useFixedClock();
      store = Store(LocalDb(NativeDatabase.memory()));
      await store.load();
      store.addCategory(name: 'Termin', color: '#AABBCC', offset: 0);
      cat = store.categories.single.id;
    });
    tearDown(() async {
      await store.refreshPending();
      await store.db.close();
    });

    Task add(String title, DateTime due, {Recurrence? r}) =>
        store.addTask(title: title, categoryId: cat, dueDate: due, dueTime: 600, recurrence: r, subs: const []);

    test('Monatlich: nächster Termin mit derselben Wiederholung; wieder öffnen nimmt ihn zurück', () {
      final t = add('Miete', DateTime(2027, 1, 31), r: Recurrence.monthly);
      store.toggleTask(t);
      final next = store.tasks.singleWhere((x) => !x.done);
      expect((next.dueDate, next.recurrence, next.dueTime), (DateTime(2027, 2, 28), Recurrence.monthly, 600));
      store.toggleTask(t);
      expect(store.tasks, hasLength(1));
    });

    test('Täglich: aus heute wird morgen', () {
      final t = add('Blumen gießen', today(), r: Recurrence.daily);
      store.toggleTask(t);
      expect(store.tasks.singleWhere((x) => !x.done).dueDate, addDays(today(), 1));
    });

    test('Geburtstag ohne gespeicherte Wiederholung: wie bisher jährlich', () {
      final t = add('Max Mustermanns Geburtstag', DateTime(2026, 12, 3));
      store.toggleTask(t);
      final next = store.tasks.singleWhere((x) => !x.done);
      expect((next.dueDate, next.recurrence), (DateTime(2027, 12, 3), null));
    });

    test('Geburtstag mit „Nie“: kein Nachfolger', () {
      final t = add('Max Mustermanns Geburtstag', DateTime(2026, 12, 3), r: Recurrence.none);
      store.toggleTask(t);
      expect(store.tasks, hasLength(1));
    });

    test('Bearbeiten ohne Wiederholung lässt sie, wie sie ist; neu gewählt gilt', () async {
      final t = add('Sport', today(), r: Recurrence.weekly);
      void edit(Recurrence? r) => store.updateTask(
        t,
        title: t.title,
        categoryId: t.categoryId,
        dueDate: t.dueDate,
        dueTime: t.dueTime,
        subs: const [],
        recurrence: r,
      );
      edit(null);
      expect(t.recurrence, Recurrence.weekly);
      edit(Recurrence.none);
      expect(t.recurrence, Recurrence.none);
      await store.refreshPending();
      final again = Store(store.db);
      await again.load();
      expect(again.taskById(t.id)!.recurrence, Recurrence.none, reason: 'bleibt nach dem Neuladen');
    });
  });

  test('Datenbank von Version 10: alte Aufgaben ohne Wiederholung, Geburtstag bleibt jährlich', () async {
    final old = LocalDb(
      NativeDatabase.memory(
        setup: (db) {
          for (final t in syncTables) {
            final cols = t.columns.entries
                .where((e) => t != tasksTable || e.key != 'recurrence')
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
            'INSERT INTO tasks (id, title, notes, category_id, due_date, remind_min, done, created_at, updated_at, '
            'deleted, dirty) VALUES (\'t1\', \'Max Mustermanns Geburtstag\', \'\', \'c1\', \'2026-12-03\', 0, 0, '
            '\'2026-11-01T00:00:00Z\', \'2026-11-01T00:00:00Z\', 0, 1)',
          );
          db.execute('PRAGMA user_version = 10');
        },
      ),
    );
    final s = Store(old);
    await s.load();
    final t = s.taskById('t1')!;
    expect((t.recurrence, repeatOf(t)), (null, Recurrence.yearly));
    final row = (await old.dirtyRows(tasksTable)).single;
    expect(row.containsKey('recurrence'), isTrue);
    expect(row['recurrence'], isNull);
    await old.close();
  });

  group('Aufgaben-Blatt', () {
    Finder chip(String label) => find.widgetWithText(AppChip, label);
    bool selected(WidgetTester tester, String label) => tester.widget<AppChip>(chip(label)).selected;

    Future<void> openNew(WidgetTester tester, AppServices app, AppLocalizations l) async {
      await pumpApp(tester, app, size: const Size(412, 1400));
      await tester.tap(find.bySemanticsLabel(l.newTask).last);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(l.dateAndTime));
      await tester.pumpAndSettle();
    }

    testWidgets('Stichwort schlägt „Jährlich“ vor, solange man nicht selbst wählt', (tester) async {
      final l = l10n('de');
      final f = Fmt(l);
      useFixedClock();
      final app = await makeServices();
      await openNew(tester, app, l);
      for (final r in Recurrence.values) {
        expect(chip(f.repeatLabel(r)), findsOneWidget);
      }
      expect(selected(tester, l.repeatNever), isTrue);
      await tester.enterText(find.byType(EditableText).first, 'Max Mustermanns Geburtstag');
      await tester.pump();
      expect(selected(tester, l.yearly), isTrue);
      expect(find.text(l.yearlyHint), findsOneWidget);
      await tester.enterText(find.byType(EditableText).first, 'Einkaufen');
      await tester.pump();
      expect(selected(tester, l.repeatNever), isTrue, reason: 'Wort wieder weg');

      // Selbst gewählt: Das Stichwort ändert nichts mehr.
      await tester.tap(chip(l.monthly));
      await tester.pumpAndSettle();
      expect(find.text(l.monthlyHint), findsOneWidget);
      await tester.enterText(find.byType(EditableText).first, 'Max Mustermanns Geburtstag');
      await tester.pump();
      expect(selected(tester, l.monthly), isTrue);
      await tester.tap(find.bySemanticsLabel(l.add));
      await tester.pumpAndSettle();
      final t = app.store.tasks.single;
      expect(t.recurrence, Recurrence.monthly);
      expect(find.text(l.monthly), findsOneWidget, reason: 'steht auf der Karte');
      await finishApp(tester, app);
    });

    testWidgets('Geburtstag nicht angefasst: gespeichert wird nichts, es bleibt jährlich nach dem Titel', (
      tester,
    ) async {
      final l = l10n('de');
      useFixedClock();
      final app = await makeServices();
      await openNew(tester, app, l);
      await tester.enterText(find.byType(EditableText).first, 'Max Mustermanns Geburtstag');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(l.add));
      await tester.pumpAndSettle();
      final t = app.store.tasks.single;
      expect((t.recurrence, repeatOf(t)), (null, Recurrence.yearly));

      // Beim Bearbeiten steht „Jährlich“ da; „Nie“ gewählt schaltet die Wiederholung ab.
      await tester.tap(find.text(t.title));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(l.dateAndTime));
      await tester.pumpAndSettle();
      expect(selected(tester, l.yearly), isTrue);
      await tester.tap(chip(l.repeatNever));
      await tester.pumpAndSettle();
      expect(find.text(l.yearlyHint), findsNothing);
      await tester.tap(find.bySemanticsLabel(l.save));
      await tester.pumpAndSettle();
      expect(app.store.tasks.single.recurrence, Recurrence.none);
      expect(find.text(l.yearly), findsNothing);
      await finishApp(tester, app);
    });
  });
}
