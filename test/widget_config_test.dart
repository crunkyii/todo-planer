import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo_liste/data/settings_store.dart';
import 'package:todo_liste/screens/widget_config_screen.dart';
import 'package:todo_liste/services/home_widgets.dart';
import 'package:todo_liste/services/widget_config.dart';
import 'package:todo_liste/theme/color_math.dart';
import 'package:todo_liste/theme/tokens.dart';
import 'package:todo_liste/widgets/pickers.dart';
import 'package:todo_liste/widgets/select.dart';
import 'package:todo_liste/widgets/ui.dart';

import 'harness.dart';

/// Einstellungen der Startbildschirm-Widgets: Kategorien, Hintergrund, Form, hell/dunkel,
/// Transparenz, Farbe.
void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await loadTestFonts();
  });

  const cats = <WidgetCategory>[
    (id: 'hu', name: 'Hausübung', color: '#3D9BE9'),
    (id: 'test', name: 'Test', color: '#F0745A'),
    (id: 'termin', name: 'Termin', color: '#9B7FE6'),
  ];

  Future<({List<WidgetConfig> saved, List<int> cancelled})> open(
    WidgetTester tester, {
    WidgetKind kind = WidgetKind.today,
    WidgetConfig? initial,
    String lang = 'de',
    AppMode mode = AppMode.light,
    Size size = const Size(412, 915),
    List<WidgetCategory> categories = cats,
    LoadWidgetPreview? loadPreview,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saved = <WidgetConfig>[];
    final cancelled = <int>[];
    await tester.pumpWidget(
      WidgetConfigApp(
        lang: lang,
        themeId: 'himmel',
        mode: mode,
        kind: kind,
        initial: initial ?? WidgetConfig(),
        categories: categories,
        loadPreview: loadPreview ?? (_) async => null,
        onSave: saved.add,
        onCancel: () => cancelled.add(1),
      ),
    );
    await tester.pumpAndSettle();
    return (saved: saved, cancelled: cancelled);
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  BoxDecoration preview(WidgetTester tester) =>
      tester.widget<AnimatedContainer>(find.byKey(const ValueKey('widget-preview'))).decoration! as BoxDecoration;

  group('Einstellungen speichern und lesen', () {
    test('Standard: alle Kategorien, Hintergrund an, rund, wie das Telefon, deckend, App-Farbe', () {
      final c = WidgetConfig.fromJson(const {});
      expect(c.cats, isEmpty);
      expect(c.background, isTrue);
      expect(c.shape, WidgetShape.round);
      expect(c.mode, AppMode.system);
      expect(c.transparency, 0);
      expect(c.color, isNull);
      expect(c.toJson().containsKey('bgLight'), isFalse, reason: 'ohne eigene Farbe rechnet Android selbst');
    });

    test('hin und zurück bleibt alles gleich; mit Farbe stehen die fertigen Farben dabei', () {
      final c = WidgetConfig(
        cats: {'hu', 'test'},
        background: false,
        shape: WidgetShape.square,
        mode: AppMode.dark,
        transparency: 35,
        color: '#F0745A',
      );
      final json = jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>;
      final back = WidgetConfig.fromJson(json);
      expect(back.cats, {'hu', 'test'});
      expect(back.background, isFalse);
      expect(back.shape, WidgetShape.square);
      expect(back.mode, AppMode.dark);
      expect(back.transparency, 35);
      expect(back.color, '#F0745A');
      for (final key in ['bgLight', 'bgDark', 'accentLight', 'accentDark']) {
        expect(json[key], matches(RegExp(r'^#[0-9A-Fa-f]{6}$')), reason: key);
      }
      expect(json['bgLight'], isNot(json['bgDark']));
      // Der Akzent muss auf dem getönten Hintergrund gut lesbar sein.
      for (final dark in [false, true]) {
        final t = c.tint(dark: dark)!;
        expect(contrast(t.accent, t.bg), greaterThanOrEqualTo(4.5), reason: 'dunkel: $dark');
      }
    });

    test('Inhalt: nur Listen sind erlaubt, sonst wie beim Hinzufügen', () {
      expect(WidgetConfig.fromJson(const {}).content, isNull);
      expect(WidgetConfig.fromJson(const {'content': 'habits'}).content, WidgetKind.habits);
      expect(WidgetConfig.fromJson(const {'content': 'count'}).content, isNull);
      expect(WidgetConfig.fromJson(const {'content': 3}).content, isNull);
      final c = WidgetConfig(content: WidgetKind.today);
      expect(c.shows(WidgetKind.habits), WidgetKind.today);
      expect(c.shows(WidgetKind.count), WidgetKind.count, reason: '„Anzahl“ bleibt eine Zahl');
      expect(WidgetConfig().shows(WidgetKind.upcoming), WidgetKind.upcoming);
      expect(
        WidgetConfig.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>).content,
        WidgetKind.today,
      );
    });

    test('Zeitraum: neu „Alles“, hin und zurück gleich, Ende wie am Handy', () {
      expect(WidgetConfig().range, WidgetRange.all);
      expect(WidgetConfig.fromJson(const {'range': 'quatsch'}).range, WidgetRange.all);
      final c = WidgetConfig(range: WidgetRange.weeks2);
      expect(c.toJson()['range'], 'weeks2');
      expect(
        WidgetConfig.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>).range,
        WidgetRange.weeks2,
      );
      final d = DateTime(2026, 11, 20);
      expect(WidgetRange.days3.end(d), DateTime(2026, 11, 23));
      expect(WidgetRange.week.end(d), DateTime(2026, 11, 27));
      expect(WidgetRange.weeks2.end(d), DateTime(2026, 12, 4));
      expect(WidgetRange.month.end(d), DateTime(2026, 12, 20));
      expect(WidgetRange.month.end(DateTime(2027, 1, 31)), DateTime(2027, 2, 28), reason: 'kein 31. Februar');
      for (final r in [WidgetRange.days3, WidgetRange.week, WidgetRange.month]) {
        expect(r.end(DateTime(2026, 11, 20, 15, 30)), r.end(d), reason: '$r: Uhrzeit zählt nicht');
      }
      expect(WidgetRange.month.end(DateTime(2026, 12, 15)), DateTime(2027, 1, 15));
      expect(WidgetRange.all.end(d), isNull);
    });

    test('kaputte Werte fallen auf den Standard zurück', () {
      final c = WidgetConfig.fromJson(const {
        'cats': ['a', 5, null],
        'bg': 'nein',
        'shape': 'stern',
        'mode': 7,
        'alpha': 400,
        'color': 'rot',
      });
      expect(c.cats, {'a'});
      expect(c.background, isTrue);
      expect(c.shape, WidgetShape.round);
      expect(c.mode, AppMode.system);
      expect(c.transparency, 100);
      expect(c.color, isNull);
      expect(WidgetConfig.fromJson(const {'alpha': -3}).transparency, 0);
      // jsonDecode liest 1e400 als unendlich – das darf nicht werfen.
      expect(WidgetConfig.fromJson(jsonDecode('{"alpha": 1e400}') as Map<String, Object?>).transparency, 0);
    });

    test('Kategorien kommen aus der Zusammenfassung der App', () {
      expect(widgetCategories(null), isEmpty);
      expect(widgetCategories('kein json'), isEmpty);
      expect(widgetCategories('{"cats":"x"}'), isEmpty);
      final got = widgetCategories(
        '{"cats":[{"id":"a","n":"Test","c":"#112233"},{"id":7},{"id":"b","n":"Termin","c":"#445566"}]}',
      );
      expect(got.map((c) => c.name), ['Test', 'Termin']);
    });

    testWidgets('die App schreibt Kategorien und die Kategorie jeder Aufgabe mit', (tester) async {
      useFixedClock();
      final l = l10n('de');
      final app = await makeServices();
      seedDemo(app.store, l);
      final snap = jsonDecode(jsonEncode(buildWidgetSnapshot(app.store, l, themeId: 'himmel'))) as Map<String, dynamic>;
      expect((snap['labels'] as Map)['untilDate'], 'bis {}');
      final got = widgetCategories(jsonEncode(snap));
      expect(got.map((c) => c.name), app.store.categories.map((c) => c.name));
      final ids = got.map((c) => c.id).toSet();
      for (final t in (snap['tasks'] as List).cast<Map<String, dynamic>>()) {
        expect(ids, contains(t['k']), reason: '${t['t']}');
      }
      await finishApp(tester, app);
    });

    testWidgets('Fenster fragt Android nach Art und Stand und meldet das Ergebnis', (tester) async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('todo_liste/widget_config');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'init' ? {'kind': 'count', 'config': '{"shape":"soft","cats":["hu"]}'} : null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      final start = await WidgetConfigChannel.init();
      expect(start.kind, WidgetKind.count);
      expect(start.config.shape, WidgetShape.soft);
      expect(start.config.cats, {'hu'});
      await WidgetConfigChannel.save(start.config..transparency = 20);
      expect(calls.last.method, 'save');
      expect((jsonDecode(calls.last.arguments as String) as Map)['alpha'], 20);
      await WidgetConfigChannel.cancel();
      expect(calls.last.method, 'cancel');

      // Noch nie eingestellt oder kaputt gespeichert: Standard
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => {'kind': 'unbekannt', 'config': '{kaputt'},
      );
      final fresh = await WidgetConfigChannel.init();
      expect(fresh.kind, WidgetKind.today);
      expect(fresh.config.shape, WidgetShape.round);

      // Kanal meldet einen Fehler (Befund SVCV02-2): ebenfalls Standard, kein Absturz beim Start
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(code: 'kaputt'),
      );
      final failed = await WidgetConfigChannel.init();
      expect(failed.kind, WidgetKind.today);
      expect(failed.config.shape, WidgetShape.round);

      // Neues Widget (config fehlt oder ist null), JSON ohne Map, gar keine Antwort: Standard
      for (final answer in <Map<String, Object?>?>[
        {'kind': 'count'},
        {'kind': 'count', 'config': null},
        {'kind': 'count', 'config': '[]'},
        {'kind': 'count', 'config': '"text"'},
        null,
      ]) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => answer);
        final r = await WidgetConfigChannel.init();
        expect(r.kind, answer == null ? WidgetKind.today : WidgetKind.count, reason: '$answer');
        expect(r.config.toJson(), WidgetConfig.fromJson(const {}).toJson(), reason: '$answer');
      }
    });
  });

  group('Vorschau mit echten Daten', () {
    const channel = MethodChannel('todo_liste/widget_config');
    WidgetPreviewRow task(String title, {String sub = '', bool late = false}) =>
        (title: title, sub: sub, color: const Color(0xFF3D9BE9), late: late, done: null);
    Finder inPreview(String text) =>
        find.descendant(of: find.byType(WidgetPreview), matching: find.text(text, findRichText: true));

    void answer(WidgetTester tester, Future<Object?>? Function(MethodCall call) handler) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, handler);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    test('Farben der Vorschau sind die der Widgets (widget_colors.xml)', () {
      for (final (dir, pal) in [('values', WidgetPalette.light), ('values-night', WidgetPalette.dark)]) {
        final xml = File('android/app/src/main/res/$dir/widget_colors.xml').readAsStringSync();
        for (final (name, color) in [('bg', pal.bg), ('text', pal.text), ('sub', pal.sub), ('overdue', pal.overdue)]) {
          final hex = RegExp('name="widget_$name">(#[0-9A-Fa-f]{6})<').firstMatch(xml)![1]!;
          expect(color, parseHex(hex), reason: '$dir: $name');
        }
      }
    });

    testWidgets('Zeilen, Zahl und Überfällig kommen aus Android, mit den ungespeicherten Einstellungen', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      answer(tester, (call) async {
        calls.add(call);
        return {
          'count': '12',
          'rows': [
            // Kotlin schickt Farben als Int mit Vorzeichen.
            {'title': 'Mathe', 'sub': 'Überfällig · bis: Gestern', 'color': 0xFF3D9BE9 - 0x100000000, 'late': true},
            {'title': 'Zahnarzt', 'sub': 'bis: 15:30', 'color': 0xFF9B7FE6 - 0x100000000, 'late': false},
            {'title': 'Dritte', 'sub': '', 'color': 0, 'late': false},
          ],
          'empty': 'Nichts fällig',
        };
      });
      await open(tester, loadPreview: WidgetConfigChannel.preview);
      expect(calls.single.method, 'preview');
      expect(inPreview('12'), findsOneWidget);
      expect(inPreview('Mathe'), findsOneWidget);
      expect(inPreview('Zahnarzt'), findsOneWidget);
      expect(inPreview('Dritte'), findsNothing);
      expect(inPreview('Hausübung'), findsNothing, reason: 'keine Beispiele');
      expect(inPreview('Nichts fällig'), findsNothing);
      Color? colorOf(String text) => tester.widget<Text>(find.text(text)).style!.color;
      expect(colorOf('Überfällig · bis: Gestern'), WidgetPalette.light.overdue);
      expect(colorOf('bis: 15:30'), WidgetPalette.light.sub);
      final bars = tester
          .widgetList<Container>(find.descendant(of: find.byType(WidgetPreview), matching: find.byType(Container)))
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .map((d) => d.color);
      expect(bars, containsAll([const Color(0xFF3D9BE9), const Color(0xFF9B7FE6)]));

      await tap(tester, find.widgetWithText(AppChip, 'Test'));
      expect((jsonDecode(calls.last.arguments as String) as Map)['cats'], ['test']);
      await choose(tester, selectRow(l10n('de').widgetContent), l10n('de').widgetUpcoming);
      expect((jsonDecode(calls.last.arguments as String) as Map)['content'], 'upcoming');
      await choose(tester, selectRow(l10n('de').widgetRange), l10n('de').widgetRange1w);
      expect((jsonDecode(calls.last.arguments as String) as Map)['range'], 'week');
      expect(calls, hasLength(4));

      // Nur das Aussehen geändert: kein neuer Abruf.
      await choose(tester, selectRow(l10n('de').widgetBgColor), l10n('de').dark);
      expect(calls, hasLength(4));
      expect(colorOf('Überfällig · bis: Gestern'), WidgetPalette.dark.overdue);
    });

    testWidgets('Gewohnheiten mit Haken; die Zahl beim Widget „Anzahl“', (tester) async {
      await open(
        tester,
        kind: WidgetKind.habits,
        loadPreview: (_) async => const WidgetPreviewData(
          count: '1/5',
          rows: [
            (title: 'Lesen', sub: '', color: Color(0xFF58C48C), late: false, done: true),
            (title: 'Laufen', sub: '', color: Color(0xFF58C48C), late: false, done: false),
          ],
        ),
      );
      expect(inPreview('1/5'), findsOneWidget);
      Icon icon(IconData i) => tester.widget(find.descendant(of: find.byType(WidgetPreview), matching: find.byIcon(i)));
      expect(icon(Icons.check_circle_rounded).color, const Color(0xFF58C48C));
      expect(icon(Icons.circle_outlined).color, WidgetPalette.light.sub);

      await tester.pumpWidget(const SizedBox());
      await open(
        tester,
        kind: WidgetKind.count,
        loadPreview: (_) async => const WidgetPreviewData(count: '7'),
      );
      expect(inPreview('7'), findsOneWidget);
    });

    testWidgets('leere Liste zeigt den Text des Widgets, die Höhe bleibt gleich', (tester) async {
      final l = l10n('de');
      await open(
        tester,
        loadPreview: (c) async => switch (c.content) {
          WidgetKind.habits => WidgetPreviewData(count: '0/0', empty: l.widgetNoHabits),
          _ when c.cats.isEmpty => WidgetPreviewData(
            count: '1',
            rows: [task('Mathe', sub: 'bis: 15:30')],
          ),
          _ => WidgetPreviewData(count: '0', empty: l.nothingDue),
        },
      );
      final height = tester.getSize(find.byKey(const ValueKey('widget-preview'))).height;
      await tap(tester, find.widgetWithText(AppChip, 'Test'));
      expect(inPreview(l.nothingDue), findsOneWidget);
      expect(inPreview('0'), findsOneWidget);
      expect(tester.getSize(find.byKey(const ValueKey('widget-preview'))).height, height);
      await choose(tester, selectRow(l.widgetContent), l.habits);
      expect(inPreview(l.widgetNoHabits), findsOneWidget);
      expect(tester.getSize(find.byKey(const ValueKey('widget-preview'))).height, height);
    });

    testWidgets('Kanal fehlt, scheitert oder antwortet unbrauchbar: Beispiele wie bisher', (tester) async {
      for (final handler in <Future<Object?>? Function(MethodCall)>[
        (_) async => throw MissingPluginException(),
        (_) async => throw PlatformException(code: 'kaputt'),
        (_) async => null,
        (_) async => 'text',
        (_) async => {'count': 3, 'rows': <Object?>[], 'empty': ''},
      ]) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, handler);
        addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
        await open(tester, loadPreview: WidgetConfigChannel.preview);
        expect(tester.takeException(), isNull);
        expect(inPreview('Hausübung'), findsOneWidget);
        expect(inPreview('Test'), findsOneWidget);
        expect(inPreview('2'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('verspätete Antwort zählt nicht; beim Laden bleibt der alte Inhalt stehen', (tester) async {
      final l = l10n('de');
      final pending = <Completer<WidgetPreviewData?>>[];
      await open(
        tester,
        loadPreview: (_) {
          pending.add(Completer());
          return pending.last.future;
        },
      );
      expect(inPreview('Hausübung'), findsNothing, reason: 'beim ersten Laden keine Beispiele aufblitzen lassen');
      pending[0].complete(WidgetPreviewData(count: '5', rows: [task('Alt')]));
      await tester.pumpAndSettle();
      expect(inPreview('Alt'), findsOneWidget);

      await tap(tester, find.widgetWithText(AppChip, 'Test'));
      await tap(tester, find.widgetWithText(AppChip, 'Termin'));
      expect(pending, hasLength(3));
      expect(inPreview('Alt'), findsOneWidget);
      expect(inPreview('5'), findsOneWidget);

      pending[2].complete(WidgetPreviewData(count: '1', rows: [task('Neu')]));
      await tester.pumpAndSettle();
      pending[1].complete(WidgetPreviewData(count: '9', rows: [task('Veraltet')]));
      await tester.pumpAndSettle();
      expect(inPreview('Neu'), findsOneWidget);
      expect(inPreview('Veraltet'), findsNothing);

      // Fenster schon zu, wenn die Antwort kommt: kein Fehler.
      await tap(tester, find.widgetWithText(AppChip, l.all));
      await tester.pumpWidget(const SizedBox());
      pending[3].complete(null);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('Einstellungsfenster', () {
    testWidgets('Kategorien an- und wieder abwählen', (tester) async {
      final l = l10n('de');
      final r = await open(tester);
      bool on(String label) => tester.widget<AppChip>(find.widgetWithText(AppChip, label)).selected;
      expect(on(l.all), isTrue);
      await tap(tester, find.widgetWithText(AppChip, 'Hausübung'));
      await tap(tester, find.widgetWithText(AppChip, 'Test'));
      expect(on(l.all), isFalse);
      expect(on('Hausübung') && on('Test') && !on('Termin'), isTrue);
      await tap(tester, find.widgetWithText(AppChip, 'Hausübung')); // wieder abwählen
      expect(on('Hausübung'), isFalse);
      await tap(tester, find.text(l.save));
      expect(r.saved.single.cats, {'test'});

      // Alles abgewählt = alle; alle einzeln angewählt = alle
      await tap(tester, find.widgetWithText(AppChip, 'Test'));
      expect(on(l.all), isTrue);
      for (final c in cats) {
        await tap(tester, find.widgetWithText(AppChip, c.name));
      }
      expect(on(l.all), isTrue);
      expect(on('Termin'), isFalse);
      await tap(tester, find.widgetWithText(AppChip, 'Termin'));
      await tap(tester, find.widgetWithText(AppChip, l.all));
      await tap(tester, find.text(l.save));
      expect(r.saved.last.cats, isEmpty);
    });

    testWidgets('gelöschte Kategorien werden nicht weiter mitgespeichert', (tester) async {
      final r = await open(tester, initial: WidgetConfig(cats: {'termin', 'gibt-es-nicht-mehr'}));
      await tap(tester, find.text(l10n('de').save));
      expect(r.saved.single.cats, {'termin'});
    });

    testWidgets('Hintergrund, Form, hell/dunkel, Transparenz und Farbe – die Vorschau zeigt es sofort', (tester) async {
      final l = l10n('de');
      final r = await open(tester);
      expect(preview(tester).color, WidgetPalette.light.bg);
      expect(preview(tester).borderRadius, BorderRadius.circular(WidgetShape.round.radius));

      await choose(tester, selectRow(l.widgetBgColor), l.dark);
      expect(preview(tester).color, WidgetPalette.dark.bg);
      await choose(tester, selectRow(l.widgetShape), l.widgetShapeSquare);
      expect(preview(tester).borderRadius, BorderRadius.circular(0));
      await choose(tester, selectRow(l.widgetShape), l.widgetShapeSoft);
      expect(preview(tester).borderRadius, BorderRadius.circular(WidgetShape.soft.radius));

      // Transparenz: Regler ganz nach rechts
      final slider = find.byType(Slider);
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      await tester.drag(slider, const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(find.text(l.widgetTransparency(100)), findsOneWidget);
      expect(preview(tester).color!.a, 0);
      await tester.tapAt(tester.getCenter(slider));
      await tester.pumpAndSettle();
      expect(find.text(l.widgetTransparency(50)), findsOneWidget);
      expect(preview(tester).color!.a, closeTo(0.5, 0.01));

      // Farbe wählen und wieder zurück auf „Wie App-Design“
      await tap(tester, find.bySemanticsLabel(presetName(l, ColorPreset.coral)));
      final coral = WidgetConfig(color: ColorPreset.coral.hex).tint(dark: true)!.bg;
      expect(preview(tester).color!.withValues(alpha: 1), coral);
      expect(tester.widget<AppChip>(find.widgetWithText(AppChip, l.widgetColorApp)).selected, isFalse);
      await tap(tester, find.text(l.save));
      final c = r.saved.single;
      expect(c.mode, AppMode.dark);
      expect(c.shape, WidgetShape.soft);
      expect(c.transparency, 50);
      expect(c.color!.toLowerCase(), ColorPreset.coral.hex.toLowerCase());
      await tap(tester, find.widgetWithText(AppChip, l.widgetColorApp));
      await tap(tester, find.text(l.save));
      expect(r.saved.last.color, isNull);

      // Hintergrund aus: Form und Transparenz verschwinden, die Vorschau ist durchsichtig
      await tap(tester, find.byType(AppSwitch));
      expect(find.byType(Slider), findsNothing);
      expect(selectRow(l.widgetShape), findsNothing);
      expect(preview(tester).color!.a, 0);
      await tap(tester, find.text(l.save));
      expect(r.saved.last.background, isFalse);
      expect(r.saved.last.mode, AppMode.dark, reason: 'hell/dunkel bleibt für die Schriftfarbe');
    });

    testWidgets('Bild der Einstellungsseite', (tester) async {
      // Die Vorschau zeigt das heutige Datum – ohne feste Uhr passt das Bild nur am Tag der Aufnahme.
      useFixedClock();
      await open(
        tester,
        initial: WidgetConfig(cats: {'hu', 'test'}, transparency: 30, color: ColorPreset.lavender.hex),
      );
      await expectLater(
        find.byType(WidgetConfigApp),
        matchesGoldenFile('goldens/widget-einstellungen_412_light_de.png'),
      );
    });

    testWidgets('Bild: Demnächst mit Zeitraum', (tester) async {
      useFixedClock();
      await open(
        tester,
        kind: WidgetKind.upcoming,
        initial: WidgetConfig(range: WidgetRange.week),
      );
      await expectLater(find.byType(WidgetConfigApp), matchesGoldenFile('goldens/widget-zeitraum_412_light_de.png'));
    });

    testWidgets('„System“ folgt dem Telefon', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await open(tester, mode: AppMode.system);
      expect(preview(tester).color, WidgetPalette.dark.bg);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(preview(tester).color, WidgetPalette.light.bg);
    });

    testWidgets('Inhalt umstellen: jedes Listen-Widget zeigt Heute, Demnächst oder Gewohnheiten', (tester) async {
      final l = l10n('de');
      final r = await open(tester, kind: WidgetKind.habits);
      SelectRow<WidgetKind> seg() => tester.widget(find.byType(SelectRow<WidgetKind>));
      expect(seg().value, WidgetKind.habits);
      expect(find.widgetWithText(AppChip, 'Hausübung'), findsNothing);

      // Auf „Heute“: Kategorien gibt es jetzt, die Vorschau zeigt Aufgaben.
      seg().onChanged(WidgetKind.today);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppChip, 'Hausübung'), findsOneWidget);
      expect(tester.widget<WidgetPreview>(find.byType(WidgetPreview)).content.kind, WidgetKind.today);
      seg().onChanged(WidgetKind.upcoming);
      await tester.pumpAndSettle();
      expect(tester.widget<WidgetPreview>(find.byType(WidgetPreview)).content.kind, WidgetKind.upcoming);
      await tap(tester, find.text(l.save));
      expect(r.saved.single.content, WidgetKind.upcoming);
      expect(r.saved.single.toJson()['content'], 'upcoming');
    });

    testWidgets('Zeitraum nur bei „Demnächst“; die Vorschau zeigt, bis wann', (tester) async {
      useFixedClock(DateTime(2026, 11, 20, 9));
      final l = l10n('de');
      final r = await open(tester, kind: WidgetKind.today);
      expect(selectRow(l.widgetRange), findsNothing);
      await choose(tester, selectRow(l.widgetContent), l.widgetUpcoming);
      expect(selectRow(l.widgetRange), findsOneWidget);
      expect(find.text(l.widgetRangeNote), findsOneWidget);
      final handle = tester.ensureSemantics();
      expect(find.bySemanticsLabel('${l.widgetRange}, ${l.widgetRangeHint}: ${l.widgetRangeAll}'), findsOneWidget);
      handle.dispose();
      expect(find.descendant(of: selectRow(l.widgetRange), matching: find.text(l.widgetRangeAll)), findsOneWidget);
      expect(find.textContaining(l.widgetUntilDate(''), findRichText: true), findsNothing);
      await choose(tester, selectRow(l.widgetRange), l.widgetRange1w);
      expect(find.textContaining(l.widgetUntilDate('Fr 27. Nov.'), findRichText: true), findsOneWidget);
      await tap(tester, find.text(l.save));
      expect(r.saved.single.range, WidgetRange.week);
      expect(r.saved.single.toJson()['range'], 'week');
    });

    testWidgets('das Widget „Anzahl“ hat keine Inhalt-Wahl', (tester) async {
      await open(tester, kind: WidgetKind.count);
      expect(find.byType(SelectRow<WidgetKind>), findsNothing);
      expect(find.text(l10n('de').widgetContent), findsNothing);
    });

    testWidgets('Gewohnheiten-Widget hat keine Kategorien; Abbrechen speichert nichts', (tester) async {
      final l = l10n('de');
      final r = await open(tester, kind: WidgetKind.habits);
      expect(find.widgetWithText(AppChip, 'Hausübung'), findsNothing);
      expect(find.text(l.widgetShowBackground), findsOneWidget);
      await tap(tester, find.text(l.cancel));
      expect(r.saved, isEmpty);
      expect(r.cancelled, hasLength(1));
      await tap(tester, find.bySemanticsLabel(l.cancel).first); // Pfeil oben
      expect(r.cancelled, hasLength(2));
    });

    testWidgets('passt auf kleine Bildschirme, Englisch, dunkel, große Schrift und alle Widget-Arten', (tester) async {
      for (final kind in WidgetKind.values) {
        for (final (lang, mode, size, scale) in [
          ('de', AppMode.light, const Size(320, 568), 1.0),
          ('en', AppMode.dark, const Size(412, 915), 2.0),
          ('de', AppMode.light, const Size(1000, 700), 1.3),
        ]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await open(
            tester,
            kind: kind,
            lang: lang,
            mode: mode,
            size: size,
            categories: [...cats, (id: 'lang', name: 'Ziemlich lange Kategorie Nr. 12', color: '#58C48C')],
          );
          expect(tester.takeException(), isNull, reason: '$kind $lang $size ×$scale');
          expect(find.text(l10n(lang).widgetSettings), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        }
      }
    });
  });
}
