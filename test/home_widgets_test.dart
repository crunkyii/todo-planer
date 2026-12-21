import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' show AppLifecycleState, Scrollable;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/services/home_widgets.dart';
import 'package:todo_liste/services/widget_config.dart';
import 'package:todo_liste/util/dates.dart';
import 'package:todo_liste/util/fmt.dart';
import 'package:todo_liste/util/task_logic.dart';

import 'harness.dart';

/// Die Zusammenfassung, die die App für die Startbildschirm-Widgets schreibt.
void main() {
  setUpAll(initializeDateFormatting);

  testWidgets('enthält offene Aufgaben nach Fälligkeit, Gewohnheiten und Texte in der App-Sprache', (tester) async {
    useFixedClock(); // Mi, 18.11.2026
    for (final lang in ['de', 'en']) {
      final l = l10n(lang);
      final app = await makeServices(lang: lang);
      seedDemo(app.store, l);
      final snap = buildWidgetSnapshot(app.store, l, themeId: 'wald');
      final again = jsonDecode(jsonEncode(snap)) as Map<String, dynamic>; // muss als JSON speicherbar sein

      final tasks = (again['tasks'] as List).cast<Map<String, dynamic>>();
      expect(tasks.map((t) => t['t']), isNot(contains('Zimmer aufräumen')), reason: 'erledigte Aufgaben fehlen');
      expect(tasks.first['t'], 'Mathe S. 42 Nr. 3–7', reason: 'überfällige zuerst');
      expect(tasks.first['d'], '2026-11-17');
      // Reihenfolge und „heute“ wie in der App: nach dem Tag, ab dem die Aufgabe in der Liste steht
      // (Abgabe minus Vorlauf der Kategorie), nicht nach dem Abgabetag.
      final starts = tasks.map((t) => t['s'] as String).toList();
      expect(starts, [...starts]..sort(), reason: 'nach Listen-Tag sortiert');
      for (final t in app.store.tasks.where((t) => !t.done)) {
        final row = tasks.firstWhere((r) => r['t'] == t.title);
        expect(row['s'], isoDate(doDate(t, app.store.catOf(t.categoryId).offset)), reason: t.title);
        expect(row['d'], isoDate(t.dueDate), reason: t.title);
      }
      expect(tasks.any((t) => t['s'] != t['d']), isTrue, reason: 'die Demo hat Aufgaben mit Vorlauf');
      final trash = tasks.firstWhere((t) => t['t'] == 'Müll rausbringen');
      expect(trash['m'], 18 * 60);
      expect(trash['c'], startsWith('#'));

      final habits = (again['habits'] as List).cast<Map<String, dynamic>>();
      expect(habits.map((h) => h['n']), ['Wasser', 'Lesen', 'Sport']);
      expect(habits[0]['days'], contains(isoDate(today())), reason: 'Wasser ist heute erledigt');
      expect(habits[2]['days'], isEmpty);

      final labels = again['labels'] as Map<String, dynamic>;
      expect(labels['today'], l.today);
      expect(labels['upcoming'], l.widgetUpcoming);
      // „bis: {}“ – das Widget setzt Tag/Uhrzeit selbst ein
      expect(labels['until'], lang == 'en' ? 'by: {}' : 'bis: {}');
      // Bildschirmleser im Gewohnheiten-Widget: Name und Zustand (das Widget setzt den Namen ein)
      expect(labels['habitDone'], lang == 'en' ? '{}, done today' : '{}, heute erledigt');
      expect(labels['habitOpen'], lang == 'en' ? '{}, not done today' : '{}, heute offen');
      expect(labels['more'], lang == 'en' ? '+ {} more' : '+ {} weitere');
      // Monate für das Datum neben „Heute“ (das Widget rechnet den Tag selbst)
      expect(again['mon'], hasLength(12));
      expect((again['mon'] as List)[10], lang == 'en' ? 'Nov' : 'Nov.');
      expect(Fmt(l).widgetDate(DateTime(2026, 11, 18)), lang == 'en' ? 'NOV 18' : '18. NOV.');
      // Die Sprache steht nur noch in `lang` – das Widget leitet „Englisch“ daraus ab.
      expect(again['lang'], lang);
      expect(again.containsKey('en'), isFalse);
      expect(again['wd'], hasLength(7));
      expect(again['accent'], isNot(again['accentDark']));
      await finishApp(tester, app);
    }
  });

  testWidgets('fällige Aufgaben alle, künftige höchstens ${HomeWidgets.maxTasks} je Kategorie', (tester) async {
    useFixedClock();
    final l = l10n('de');
    final app = await makeServices();
    seedDemo(app.store, l);
    final [first, second, ...] = app.store.categories;
    for (final c in [first, second]) {
      app.store.updateCategory(c, name: c.name, color: c.color, offset: 0);
    }
    for (var i = 0; i < 100; i++) {
      app.store.addTask(
        title: 'Viele $i',
        categoryId: first.id,
        dueDate: addDays(today(), 1 + i),
        dueTime: null,
        subs: const [],
      );
    }
    // Mehr als die Grenze heute fällig: Die Zahl „heute“ muss trotzdem stimmen.
    for (var i = 0; i < 70; i++) {
      app.store.addTask(title: 'Heute $i', categoryId: second.id, dueDate: today(), dueTime: null, subs: const []);
    }
    app.store.addTask(
      title: 'Später',
      categoryId: second.id,
      dueDate: addDays(today(), 50),
      dueTime: null,
      subs: const [],
    );
    final snap = buildWidgetSnapshot(app.store, l, themeId: 'himmel');
    final tasks = (snap['tasks'] as List).cast<Map<String, dynamic>>();
    final day = isoDate(today());
    bool future(Map<String, dynamic> t) => (t['s'] as String).compareTo(day) > 0;
    final due = app.store.tasks.where(
      (t) => !t.done && !doDate(t, app.store.catOf(t.categoryId).offset).isAfter(today()),
    );
    expect(tasks.where((t) => !future(t)), hasLength(due.length), reason: 'alles Fällige und Überfällige');
    expect(tasks.where((t) => (t['t'] as String).startsWith('Heute ')), hasLength(70));
    expect(tasks.where((t) => t['k'] == first.id && future(t)), hasLength(HomeWidgets.maxTasks));
    expect(tasks.map((t) => t['t']), contains('Später'), reason: 'die Grenze gilt je Kategorie');
    final cats = {for (final c in (snap['cats'] as List).cast<Map<String, dynamic>>()) c['id']: c};
    final shownFirst = tasks.where((t) => t['k'] == first.id && future(t)).map((t) => t['s'] as String).toList();
    expect(cats[first.id]!['more'], isNotNull);
    expect(
      (cats[first.id]!['more'] as String).compareTo(shownFirst.last),
      greaterThanOrEqualTo(0),
      reason: 'ab diesem Tag fehlen Aufgaben',
    );
    expect(cats[second.id]!.containsKey('more'), isFalse, reason: 'nichts gekappt');
    await finishApp(tester, app);
  });

  testWidgets('im Widget abgehakte Gewohnheiten landen in den Daten der App', (tester) async {
    useFixedClock();
    final l = l10n('de');
    final app = await makeServices();
    seedDemo(app.store, l);
    final day = isoDate(today());
    final [wasser, lesen, sport] = app.store.habits;
    expect(app.store.habitDone(wasser.id, day), isTrue);
    expect(app.store.habitDone(sport.id, day), isFalse);

    // Die Zusammenfassung nennt die Gewohnheit, damit das Widget sagen kann, welche gemeint ist
    final snap = buildWidgetSnapshot(app.store, l, themeId: 'himmel');
    expect((snap['habits'] as List).map((h) => (h as Map)['id']), [wasser.id, lesen.id, sport.id]);

    // Merkzettel von Android: Sport abgehakt, Wasser wieder geöffnet, Lesen unverändert (ist schon offen)
    var notified = 0;
    void count() => notified++;
    app.store.addListener(count);
    final changed = applyWidgetHabitToggles(
      app.store,
      jsonEncode({'${sport.id}|$day': true, '${wasser.id}|$day': false, '${lesen.id}|$day': false}),
    );
    expect(changed, 2);
    expect(notified, 1, reason: 'eine Meldung für alle Tage (SVC22-2)');
    app.store.removeListener(count);
    expect(app.store.habitDone(sport.id, day), isTrue);
    expect(app.store.habitDone(wasser.id, day), isFalse);
    expect(app.store.habitDone(lesen.id, day), isFalse);
    // Dasselbe noch einmal ändert nichts (kein Hin-und-her)
    expect(applyWidgetHabitToggles(app.store, jsonEncode({'${sport.id}|$day': true})), 0);

    // Kaputtes und Unbekanntes wird übersprungen, nichts stürzt ab
    for (final bad in [null, '', 'kein json', '[1,2]', '{"x":true}', '{"gibts-nicht|$day":true}']) {
      expect(applyWidgetHabitToggles(app.store, bad), 0, reason: '$bad');
    }
    expect(applyWidgetHabitToggles(app.store, jsonEncode({'${lesen.id}|morgen': true, '${lesen.id}|$day': 'ja'})), 0);
    expect(app.store.habitDone(lesen.id, day), isFalse);
    await finishApp(tester, app);
  });

  testWidgets('Tipp im Widget mit Zeitpunkt: ein späterer Stand eines anderen Geräts gewinnt', (tester) async {
    useFixedClock();
    final l = l10n('de');
    final app = await makeServices();
    seedDemo(app.store, l);
    final day = isoDate(today());
    final [wasser, _, sport] = app.store.habits;
    final tap = nowUtc().subtract(const Duration(minutes: 5));
    Map<String, Object> entry(bool done, DateTime at) => {'d': done, 't': at.millisecondsSinceEpoch};

    // Am anderen Gerät nach dem Tipp wieder geöffnet (kam schon über den Abgleich): bleibt offen.
    await tester.runAsync(
      () => app.store.applyRemote(habitLogsTable, [
        {'habit_id': sport.id, 'day': day, 'done': false, 'updated_at': nowUtc().toIso8601String()},
      ]),
    );
    expect(applyWidgetHabitToggles(app.store, jsonEncode({'${sport.id}|$day': entry(true, tap)})), 0);
    expect(app.store.habitDone(sport.id, day), isFalse);

    // Ohne neueren Stand zählt der Tipp – mit seinem eigenen Zeitpunkt, nicht dem des Übernehmens.
    final before = app.store.habitDone(wasser.id, day);
    final wasserTap = nowUtc().add(const Duration(minutes: 1));
    expect(applyWidgetHabitToggles(app.store, jsonEncode({'${wasser.id}|$day': entry(!before, wasserTap)})), 1);
    expect(app.store.habitDone(wasser.id, day), !before);
    await tester.runAsync(app.store.flush);
    final rows = await tester.runAsync(() => app.store.db.all(habitLogsTable));
    final row = rows!.firstWhere((r) => r['habit_id'] == wasser.id && r['day'] == day);
    expect(DateTime.parse(row['updated_at'] as String).toUtc(), wasserTap);
    await finishApp(tester, app);
  });

  testWidgets('„In Aufgaben zeigen“ und Wochenbeginn stehen für das Widget in der Zusammenfassung', (tester) async {
    final l = l10n('de');
    final app = await makeServices();
    seedDemo(app.store, l);
    final [first, second, ...] = app.store.categories;
    app.store.updateCategory(
      first,
      name: first.name,
      color: first.color,
      offset: first.offset,
      listFrom: ListFrom.never,
    );
    app.store.updateCategory(
      second,
      name: second.name,
      color: second.color,
      offset: second.offset,
      listFrom: ListFrom.week,
    );
    weekFirstDay = 6;
    addTearDown(() => weekFirstDay = 0);
    final snap = jsonDecode(jsonEncode(buildWidgetSnapshot(app.store, l, themeId: 'himmel'))) as Map<String, dynamic>;
    final cats = {for (final c in (snap['cats'] as List).cast<Map<String, dynamic>>()) c['id']: c['l']};
    expect(cats[first.id], 'never');
    expect(cats[second.id], 'week');
    expect(cats.values.where((v) => v == 'always'), hasLength(app.store.categories.length - 2));
    expect(ListFrom.values.map((f) => f.name), [
      'always',
      'week',
      'tomorrow',
      'today',
      'never',
    ], reason: 'diese Namen liest WidgetData.shownInList (Kotlin)');
    expect(snap['wf'], 6);
    await finishApp(tester, app);
  });

  testWidgets('Aufgabe einer unbekannten Kategorie steht unter der Ersatz-Kategorie wie in der App', (tester) async {
    final l = l10n('de');
    final app = await makeServices();
    seedDemo(app.store, l);
    app.store.addTask(title: 'Verwaist', categoryId: 'gibt-es-nicht', dueDate: today(), dueTime: null, subs: const []);
    final cat = app.store.catOf('gibt-es-nicht');
    expect(cat.id, isNot('gibt-es-nicht'));
    final snap = buildWidgetSnapshot(app.store, l, themeId: 'wald');
    final row = (snap['tasks'] as List).cast<Map<String, Object?>>().firstWhere((t) => t['t'] == 'Verwaist');
    expect(row['k'], cat.id, reason: 'ein Widget für diese Kategorie zeigt sie');
    expect(row['c'], cat.color);
    await finishApp(tester, app);
  });

  testWidgets('Merkzettel aus dem Widget wird erst nach dem Speichern quittiert', (tester) async {
    useFixedClock();
    final l = l10n('de');
    final app = await makeServices();
    seedDemo(app.store, l);
    final day = isoDate(today());
    final sport = app.store.habits.last;
    final raw = jsonEncode({'${sport.id}|$day': true});
    final calls = <String>[];
    const channel = MethodChannel('todo_liste/widgets');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'takeHabitToggles') return raw;
      if (call.method == 'ackHabitToggles') {
        // Android streicht den Merkzettel erst, wenn die App ihn übernommen hat.
        expect(call.arguments, raw);
        expect(app.store.habitDone(sport.id, day), isTrue);
      }
      return null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await HomeWidgets().listen(() {}, store: app.store);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    }
    expect(calls.take(2), ['takeHabitToggles', 'ackHabitToggles']);
    expect(app.store.habitDone(sport.id, day), isTrue);
    await finishApp(tester, app);
  });

  testWidgets('scheitert das Aktualisieren, wird derselbe Stand beim nächsten Mal wieder versucht', (tester) async {
    // Befund ERR-10: Vorher galt der Stand schon vor dem Schreiben als erledigt.
    useFixedClock();
    final l = l10n('de');
    final app = await makeServices();
    seedDemo(app.store, l);
    var updates = 0;
    const channel = MethodChannel('todo_liste/widgets');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'update' && ++updates == 1) throw PlatformException(code: 'kaputt');
      return null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final w = HomeWidgets();
      await w.push(app.store, l, themeId: 'wald');
      await w.push(app.store, l, themeId: 'wald');
      await w.push(app.store, l, themeId: 'wald');
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    }
    expect(updates, 2, reason: 'nach dem Fehler noch einmal, danach unverändert nicht mehr');
    await finishApp(tester, app);
  });

  testWidgets('nach einem Merkzettel schreibt push die Zusammenfassung neu, auch ohne Änderung', (tester) async {
    // Befund SVC17-3: Android schreibt nach einem Haken selbst in die Zusammenfassung. Ging der
    // Haken in der App verloren (oder war er schon eingetragen), hielt push den alten Stand für
    // geschrieben und das Widget zeigte einen Haken, den es nicht gibt.
    useFixedClock();
    final l = l10n('de');
    final app = await makeServices();
    seedDemo(app.store, l);
    final day = isoDate(today());
    final sport = app.store.habits.last;
    final raw = jsonEncode({'${sport.id}|$day': app.store.habitDone(sport.id, day)});
    var updates = 0;
    const channel = MethodChannel('todo_liste/widgets');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'takeHabitToggles') return raw;
      if (call.method == 'update') updates++;
      return null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final w = HomeWidgets();
      await w.push(app.store, l, themeId: 'wald');
      await w.push(app.store, l, themeId: 'wald');
      expect(updates, 1, reason: 'gleicher Stand wird nicht zweimal geschrieben');
      await w.listen(() {}, store: app.store); // holt den Merkzettel; der Store bleibt gleich
      await w.push(app.store, l, themeId: 'wald');
      expect(updates, 2);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    }
    await finishApp(tester, app);
  });

  testWidgets('Abmelden der alten Shell nimmt der neuen weder „+“ noch die Gewohnheiten', (tester) async {
    final app = await makeServices();
    const channel = MethodChannel('todo_liste/widgets');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var takes = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'takeHabitToggles') takes++;
      return null;
    });
    Future<void> tapPlus() => messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('action', 'new_task')),
      (_) {},
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final w = HomeWidgets();
      var oldOpened = 0, newOpened = 0;
      void oldShell() => oldOpened++;
      void newShell() => newOpened++;
      await w.listen(oldShell, store: app.store);
      await w.listen(newShell, store: app.store);
      w.unlisten(oldShell); // dispose der alten Shell kommt nach listen der neuen
      await tapPlus();
      expect((oldOpened, newOpened), (0, 1));
      takes = 0;
      await w.applyHabitToggles();
      expect(takes, 1, reason: 'die neue Shell übernimmt weiter');

      w.unlisten(newShell); // z. B. abgemeldet: keine Shell mehr
      await w.applyHabitToggles();
      expect(takes, 1, reason: 'Merkzettel bleibt in Android liegen');
      await tapPlus();
      expect(newOpened, 1, reason: 'wird gemerkt, bis wieder jemand zuhört');
      await w.listen(newShell, store: app.store);
      expect(newOpened, 2);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    }
    await finishApp(tester, app);
  });

  testWidgets('Fehler beim Abholen der Haken oder des „+“-Starts landen nicht beim Aufrufer', (tester) async {
    // Befunde SVC18-1, SVC19-1.
    final app = await makeServices();
    final calls = <String>[];
    const channel = MethodChannel('todo_liste/widgets');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'takeHabitToggles') return 'kein json';
      if (call.method == 'initialAction') throw PlatformException(code: 'kaputt');
      return null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await HomeWidgets().listen(() {}, store: app.store);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    }
    expect(calls, contains('initialAction'));
    await finishApp(tester, app);
  });

  test('„+“ im Widget wird nachgereicht, sobald die App zuhört', () async {
    final w = HomeWidgets();
    var opened = 0;
    await w.listen(() => opened++);
    expect(opened, 0, reason: 'ohne Tipp öffnet sich nichts');
  });

  testWidgets('„+“ im Widget: sofort, beim Start und nachgereicht, wenn gerade niemand zuhört', (tester) async {
    const channel = MethodChannel('todo_liste/widgets');
    final messenger = tester.binding.defaultBinaryMessenger;
    String? initial = 'new_task';
    messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'initialAction' ? initial : null);
    Future<void> tipFromWidget() => messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('action', 'new_task')),
      (_) {},
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final w = HomeWidgets();
      var first = 0, second = 0;
      void firstShell() => first++;
      await w.listen(firstShell);
      expect(first, 1, reason: 'Start über „+“');
      initial = null;

      await tipFromWidget();
      expect(first, 2, reason: 'App hört zu: sofort');

      w.unlisten(firstShell); // wie beim Schließen der Shell
      await tipFromWidget();
      expect(first, 2);
      await w.listen(() => second++);
      expect((first, second), (2, 1), reason: 'nachgereicht, genau einmal');
      await w.listen(() => second++);
      expect(second, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  testWidgets('push: Zusammenfassung erst speichern, dann zeichnen; gleicher Stand schreibt nichts', (tester) async {
    useFixedClock();
    final l = l10n('de');
    final app = await makeServices();
    seedDemo(app.store, l);
    const channel = MethodChannel('todo_liste/widgets');
    final messenger = tester.binding.defaultBinaryMessenger;
    final saved = <String?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'update') saved.add((await SharedPreferences.getInstance()).getString(HomeWidgets.prefsKey));
      return null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final w = HomeWidgets();
      await w.push(app.store, l, themeId: 'wald');
      expect(saved, [jsonEncode(buildWidgetSnapshot(app.store, l, themeId: 'wald'))]);
      await w.push(app.store, l, themeId: 'wald');
      expect(saved, hasLength(1), reason: 'nichts geändert');
      await w.push(app.store, l, themeId: 'ozean');
      expect(saved, hasLength(2));
      expect(saved.last, jsonEncode(buildWidgetSnapshot(app.store, l, themeId: 'ozean')));
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    }
    await finishApp(tester, app);
  });

  test('Widgets am Startbildschirm: unbekannte Arten und unlesbare Einträge fallen weg', () {
    expect(parsePlacedWidgets(null), isEmpty);
    expect(
      parsePlacedWidgets([
        {'id': 7, 'kind': 'upcoming'},
        {'id': 8, 'kind': 'neu'},
        {'id': '9', 'kind': 'today'},
        'kaputt',
        {'id': 3, 'kind': 'count'},
      ]),
      [(id: 7, kind: WidgetKind.upcoming), (id: 3, kind: WidgetKind.count)],
    );
  });

  testWidgets('Optionen → Widgets: listet die Widgets am Startbildschirm und öffnet ihre Einstellungen', (tester) async {
    // Am Oppo (ColorOS) bietet der Startbildschirm beim Gedrückthalten keine „Einstellungen“ an –
    // vorher kam man dort gar nicht zu den Einstellungen eines Widgets.
    final l = l10n('de');
    final app = await makeServices();
    var placed = <Object?>[
      {'id': 4, 'kind': 'upcoming'},
      {'id': 9, 'kind': 'upcoming'},
      {'id': 5, 'kind': 'count'},
    ];
    final opened = <Object?>[];
    const channel = MethodChannel('todo_liste/widgets');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'placed') return placed;
      if (call.method == 'configure') {
        opened.add(call.arguments);
        return call.arguments != 9;
      }
      return null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await pumpApp(tester, app);
      await tester.tap(find.bySemanticsLabel(l.settings).first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text(l.widgetCountName), 200, scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
      expect(find.text(l.widgetsNumbered(l.widgetUpcoming, 1)), findsOneWidget);
      expect(find.text(l.widgetsNumbered(l.widgetUpcoming, 2)), findsOneWidget);
      expect(find.text(l.widgetCountName), findsOneWidget);

      await tester.ensureVisible(find.text(l.widgetCountName));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.widgetCountName));
      await tester.pumpAndSettle();
      expect(opened, [5]);

      // Inzwischen entfernt: Die Liste wird neu gelesen.
      placed = [
        {'id': 4, 'kind': 'upcoming'},
      ];
      await tester.ensureVisible(find.text(l.widgetsNumbered(l.widgetUpcoming, 2)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.widgetsNumbered(l.widgetUpcoming, 2)));
      await tester.pumpAndSettle();
      expect(opened, [5, 9]);
      expect(find.text(l.widgetUpcoming), findsOneWidget);
      expect(find.text(l.widgetCountName), findsNothing);

      placed = [];
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text(l.widgetsNone), findsOneWidget, reason: 'zurück in der App: neu gelesen');
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    }
    await finishApp(tester, app);
  });
}
