// Marktplatz (Optionen → Erweiterungen): Katalog lesen und ablehnen, Installieren/Entfernen/Ein-Aus,
// Themes auf die Tokens abbilden (mit Rückfall auf das Standard-Theme), Seite und Rechte-Dialog.
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo_liste/app.dart';
import 'package:todo_liste/screens/marketplace_page.dart';
import 'package:todo_liste/screens/settings_tab.dart';
import 'package:todo_liste/services/marketplace.dart';
import 'package:todo_liste/theme/app_theme.dart';
import 'package:todo_liste/theme/color_math.dart';
import 'package:todo_liste/theme/tokens.dart';
import 'package:todo_liste/widgets/ui.dart';

import 'harness.dart';

/// Ein gültiges Theme; [patch] ändert einzelne Felder (`null` = Feld entfernen).
Map<String, Object?> _theme([Map<String, Object?> patch = const {}]) => {
  'id': 'test-theme',
  'kind': 'theme',
  'name': {'de': 'Probe', 'en': 'Sample'},
  'description': {'de': 'Ein Test', 'en': 'A test'},
  'author': 'Max Mustermann',
  'version': '1.0.0',
  'minApp': '1.0.0',
  'colors': {
    'light': {'primary': '#3366CC'},
    'dark': {'primary': '#88AAFF'},
  },
  ...patch,
}..removeWhere((_, v) => v == null);

Catalog _catalog(List<Object> entries, {String appVersion = '1.8.0', String platform = 'windows'}) {
  final files = {for (var i = 0; i < entries.length; i++) 'x/e$i.json': entries[i]};
  return Catalog.parse(
    jsonEncode({'entries': files.keys.toList()}),
    (p) => switch (files[p]) {
      final String raw => raw,
      final Object json => jsonEncode(json),
      null => null,
    },
    appVersion: appVersion,
    platform: platform,
  );
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUpAll(() async {
    await initializeDateFormatting();
    await loadTestFonts();
  });

  group('Katalog', () {
    test('der mitgelieferte Katalog: zwei Themes und Flick', () {
      final c = testCatalog();
      expect(c.of(ExtKind.theme).map((e) => e.id), ['nordlicht', 'papier']);
      expect(c.of(ExtKind.plugin).map((e) => e.id), [flickPluginId]);
      final flick = c.byId(flickPluginId)!;
      expect(flick.rights, PluginRight.values);
      expect(flick.links.single.url.toString(), 'https://github.com/Whiskey-Bravo/flick');
      expect(flick.nameIn('fr'), 'Flick', reason: 'andere Sprachen nehmen Englisch');
      expect(c.byId('papier')!.descriptionIn('it'), c.byId('papier')!.descriptionIn('en'));
      // Flick gibt es nur unter Windows, und nichts für eine ältere App.
      expect(testCatalog(platform: 'android').byId(flickPluginId), isNull);
      expect(testCatalog(platform: 'linux').of(ExtKind.theme), hasLength(2));
      expect(testCatalog(appVersion: '1.7.9').entries, isEmpty);
    });

    test('gültige Einträge werden angeboten', () {
      final c = _catalog([_theme()]);
      final e = c.byId('test-theme')!;
      expect(e.nameIn('de'), 'Probe');
      expect(e.nameIn('en'), 'Sample');
      expect(e.colors!.light['primary'], parseHex('#3366CC'));
    });

    test('ungültige Einträge oder solche für eine neuere App werden nicht angeboten', () {
      final bad = <String, Object>{
        'kaputtes JSON': '{"id": ',
        'kein Objekt': [1, 2],
        'ID mit Großbuchstaben': _theme({'id': 'Theme'}),
        'ID zu kurz': _theme({'id': 'a'}),
        'unbekannte Art': _theme({'kind': 'skript'}),
        'Name ohne Englisch': _theme({
          'name': {'de': 'Probe'},
        }),
        'leere Beschreibung': _theme({
          'description': {'de': ' ', 'en': 'x'},
        }),
        'ohne Autor': _theme({'author': null}),
        'Version unlesbar': _theme({'version': 'neu'}),
        'braucht neuere App': _theme({'minApp': '1.9.0'}),
        'Farbe kaputt': _theme({
          'colors': {
            'light': {'primary': '#33G6CC'},
            'dark': {'primary': '#88AAFF'},
          },
        }),
        'Farbe zu kurz': _theme({
          'colors': {
            'light': {'primary': '#36C'},
            'dark': {'primary': '#88AAFF'},
          },
        }),
        'unbekannte Farbe': _theme({
          'colors': {
            'light': {'primary': '#3366CC', 'font': '#000000'},
            'dark': {'primary': '#88AAFF'},
          },
        }),
        'ohne Dunkel': _theme({
          'colors': {
            'light': {'primary': '#3366CC'},
          },
        }),
        'ohne Hauptfarbe': _theme({
          'colors': {
            'light': {'bg': '#FFFFFF'},
            'dark': {'primary': '#88AAFF'},
          },
        }),
        'Text unlesbar': _theme({
          'colors': {
            'light': {'primary': '#3366CC', 'text': '#EEEEEE'},
            'dark': {'primary': '#88AAFF'},
          },
        }),
        'Theme mit Rechten': _theme({
          'rights': ['tasks.read'],
        }),
        'unbekanntes Recht': _theme({
          'kind': 'plugin',
          'colors': null,
          'rights': ['net.all'],
        }),
        'Link ohne https': _theme({
          'links': [
            {
              'label': {'de': 'x', 'en': 'x'},
              'url': 'http://example.com',
            },
          ],
        }),
        'unbekanntes System': _theme({
          'platforms': ['ios'],
        }),
      };
      for (final MapEntry(:key, :value) in bad.entries) {
        expect(_catalog([value]).entries, isEmpty, reason: key);
      }
      // Doppelte ID: nur der erste zählt; ein guter Eintrag neben kaputten bleibt.
      final c = _catalog([
        _theme(),
        '{',
        _theme({'author': 'Zweiter'}),
        _theme({'id': 'zweites'}),
      ]);
      expect(c.entries.map((e) => (e.id, e.author)), [('test-theme', 'Max Mustermann'), ('zweites', 'Max Mustermann')]);
      // Pfade nach oben und ein kaputtes index.json.
      expect(
        Catalog.parse(
          '{"entries": ["../geheim.json"]}',
          (_) => jsonEncode(_theme()),
          appVersion: '9.0.0',
          platform: 'windows',
        ).entries,
        isEmpty,
      );
      expect(Catalog.parse('nicht json', (_) => null, appVersion: '1.8.0', platform: 'windows').entries, isEmpty);
    });
  });

  group('Themes', () {
    test('Farben landen in den Tokens, der Rest wird wie bei den eigenen Themes berechnet', () {
      final colors = testCatalog().byId('papier')!.colors!;
      final light = colors.tokens(dark: false), dark = colors.tokens(dark: true);
      expect(light.bg, parseHex('#F7F1E6'));
      expect(light.text, parseHex('#2B2118'));
      expect(dark.card, parseHex('#27221C'));
      expect(dark.dark, isTrue);
      // Nicht angegeben: berechnet aus der Hauptfarbe.
      final base = AppTokens.build(AppThemeDef('', parseHex('#9A5B2E')), dark: false);
      expect(light.p, base.p);
      expect(light.line, base.line);
      final t = buildAppTheme('himmel', dark: true, custom: colors);
      expect(t.extension<AppTokens>()!.bg, parseHex('#1B1713'));
      expect(t.colorScheme.surface, parseHex('#24201B'));
      for (final e in testCatalog().of(ExtKind.theme)) {
        expect(e.colors!.readable, isTrue, reason: e.id);
      }
    });

    testWidgets('eingeschaltetes Theme gilt; fehlt es im Katalog, gilt wieder das Standard-Theme', (tester) async {
      useFixedClock();
      var app = await makeServices(
        theme: 'mint',
        device: {
          'ext': {'nordlicht': true},
        },
      );
      expect(app.marketTheme, same(app.catalog.byId('nordlicht')!.colors));
      await pumpApp(tester, app);
      expect(Theme.of(tester.element(find.byType(RootGate))).extension<AppTokens>()!.bg, parseHex('#EEF6F6'));
      await finishApp(tester, app);

      // Ungültig oder nicht mehr im Katalog: zurück auf das gewählte Theme der App.
      app = await makeServices(
        theme: 'mint',
        catalog: _catalog([]),
        device: {
          'ext': {'nordlicht': true},
        },
      );
      expect(app.marketTheme, isNull);
      await pumpApp(tester, app);
      final tok = Theme.of(tester.element(find.byType(RootGate))).extension<AppTokens>()!;
      expect(tok.p, AppTokens.build(themeOf('mint'), dark: false).p);
      await finishApp(tester, app);
    });
  });

  group('Installieren', () {
    testWidgets('Installieren, Ein/Aus und Entfernen werden gespeichert', (tester) async {
      var app = await makeServices();
      final c = app.catalog;
      final nord = c.byId('nordlicht')!, papier = c.byId('papier')!;
      app.installExtension(nord);
      expect(app.settings.isInstalled('nordlicht'), isTrue);
      expect(app.settings.isOn('nordlicht'), isFalse, reason: 'Themes erst nach „Theme verwenden“');
      expect(app.marketTheme, isNull);
      app.setExtensionOn(nord, true);
      expect(app.marketTheme, nord.colors);
      app.installExtension(papier);
      app.setExtensionOn(papier, true);
      expect(app.settings.isOn('nordlicht'), isFalse, reason: 'nur ein Theme auf einmal');
      expect(app.marketTheme, papier.colors);
      app.installExtension(c.byId(flickPluginId)!);
      expect(app.settings.isOn(flickPluginId), isTrue, reason: 'Plugins sind nach dem Installieren an');
      app.setExtensionOn(c.byId(flickPluginId)!, false);
      await app.removeExtension(nord);
      // Nicht installiert: Einschalten tut nichts.
      app.setExtensionOn(nord, true);
      expect(app.settings.isInstalled('nordlicht'), isFalse);
      expect(app.settings.toRow().containsKey('ext'), isFalse, reason: 'nur an diesem Gerät');
      app.dispose();

      app = await makeServices(keepPrefs: true);
      expect(app.settings.extensions, {'papier': true, flickPluginId: false});
      expect(app.marketTheme, same(app.catalog.byId('papier')!.colors));
      app.dispose();
    });
  });

  group('Seite „Erweiterungen“', () {
    Future<void> openPage(WidgetTester tester) async {
      final l = l10n('de');
      await tester.tap(find.bySemanticsLabel(l.settings).first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(l.extensionsSub),
        300,
        scrollable: find.descendant(of: find.byType(SettingsTab), matching: find.byType(Scrollable)).first,
      );
      await tester.tap(find.text(l.extensionsSub));
      await tester.pumpAndSettle();
      expect(find.byType(MarketplacePage), findsOneWidget);
    }

    testWidgets('Liste mit Suche, Bereichen und Angaben je Eintrag', (tester) async {
      useFixedClock();
      final app = await makeServices();
      final l = l10n('de');
      await pumpApp(tester, app, size: const Size(412, 1600));
      await openPage(tester);
      expect(find.text(l.extThemes.toUpperCase()), findsOneWidget);
      expect(find.text(l.extPlugins.toUpperCase()), findsOneWidget);
      expect(find.text('Nordlicht'), findsOneWidget);
      expect(find.text('Papier'), findsOneWidget);
      expect(find.text('Flick'), findsOneWidget);
      expect(find.textContaining(l.extByline('ToDo Planer', '1.0.0')), findsNWidgets(3));

      await tester.enterText(find.byType(TextField), 'launcher');
      await tester.pumpAndSettle();
      expect(find.text('Flick'), findsOneWidget);
      expect(find.text('Nordlicht'), findsNothing);
      expect(find.text(l.extThemes.toUpperCase()), findsNothing);

      await tester.enterText(find.byType(TextField), 'gibt es nicht');
      await tester.pumpAndSettle();
      expect(find.text(l.nothingFound), findsOneWidget);
      await finishApp(tester, app);
    });

    testWidgets('Plugin: Rechte-Dialog vor dem Installieren, dann Ein/Aus und Entfernen', (tester) async {
      useFixedClock();
      final app = await makeServices();
      final l = l10n('de');
      await pumpApp(tester, app, size: const Size(412, 1600));
      await openPage(tester);
      await tester.tap(find.text('Flick'));
      await tester.pumpAndSettle();
      expect(find.byType(MarketEntryPage), findsOneWidget);
      for (final r in [l.rightTasksRead, l.rightTasksWrite, l.rightFilesOwn]) {
        expect(find.text(r), findsOneWidget, reason: 'Rechte stehen auf der Seite');
      }
      expect(find.text('https://github.com/Whiskey-Bravo/flick'), findsOneWidget);

      // Abbrechen installiert nichts.
      await tester.tap(find.bySemanticsLabel(l.extInstall));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(l.extInstallTitle('Flick')), findsOneWidget);
      expect(find.text(l.extInstallIntro), findsOneWidget);
      for (final r in [l.rightTasksRead, l.rightTasksWrite, l.rightFilesOwn]) {
        expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(r)), findsOneWidget);
      }
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.bySemanticsLabel(l.cancel)));
      await tester.pumpAndSettle();
      expect(app.settings.isInstalled(flickPluginId), isFalse);

      await tester.tap(find.bySemanticsLabel(l.extInstall));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.bySemanticsLabel(l.extInstall)));
      await tester.pumpAndSettle();
      expect(app.settings.isOn(flickPluginId), isTrue);

      final toggle = find.byWidgetPredicate((w) => w is AppSwitch && w.label == l.extEnabled);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(app.settings.isOn(flickPluginId), isFalse);
      expect(app.settings.isInstalled(flickPluginId), isTrue);

      await tester.ensureVisible(find.text(l.extRemove));
      await tester.tap(find.text(l.extRemove));
      await tester.pumpAndSettle();
      expect(app.settings.isInstalled(flickPluginId), isFalse);
      expect(find.bySemanticsLabel(l.extInstall), findsOneWidget);

      // Zurück in der Liste: Zustand steht beim Eintrag.
      await tester.tap(find.bySemanticsLabel(l.back).last);
      await tester.pumpAndSettle();
      expect(find.textContaining(l.extStateOn), findsNothing);
      await finishApp(tester, app);
    });

    testWidgets('Theme: Vorschau hell und dunkel, ohne Rechte-Dialog, dann verwenden', (tester) async {
      useFixedClock();
      final app = await makeServices();
      final l = l10n('de');
      await pumpApp(tester, app, size: const Size(412, 1600));
      await openPage(tester);
      await tester.tap(find.text('Nordlicht'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(l.extPreviewOf(l.light)), findsOneWidget);
      expect(find.bySemanticsLabel(l.extPreviewOf(l.dark)), findsOneWidget);
      expect(find.text(l.extRights.toUpperCase()), findsNothing);
      await tester.tap(find.bySemanticsLabel(l.extInstall));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(app.settings.isInstalled('nordlicht'), isTrue);
      expect(app.marketTheme, isNull, reason: 'erst die Vorschau, dann übernehmen');

      final use = find.byWidgetPredicate((w) => w is AppSwitch && w.label == l.extUseTheme);
      await tester.ensureVisible(use);
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(app.marketTheme, isNotNull);
      final tok = Theme.of(tester.element(find.byType(MarketEntryPage))).extension<AppTokens>()!;
      expect(toHex(tok.bg), '#EEF6F6');

      // Ein eigenes Theme in den Optionen antippen schaltet das aus dem Marktplatz aus.
      await tester.tap(find.bySemanticsLabel(l.back).last);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(l.back).last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.bySemanticsLabel(l.themeMint),
        -300,
        scrollable: find.descendant(of: find.byType(SettingsTab), matching: find.byType(Scrollable)).first,
      );
      await tester.tap(find.bySemanticsLabel(l.themeMint));
      await tester.pumpAndSettle();
      expect(app.marketTheme, isNull);
      expect(app.settings.isInstalled('nordlicht'), isTrue);
      expect(app.settings.theme, 'mint');
      await finishApp(tester, app);
    });
  });
}
