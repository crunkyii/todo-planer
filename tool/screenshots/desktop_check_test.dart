// Zeichnet jeden Tab in typischen PC-Fenstergrößen nach `build/shots/` – zum Durchsehen, wie die App
// am Computer aussieht (erfundene Beispiel-Daten, ohne Gerät und ohne Datenbank):
//
//   flutter test tool/screenshots/desktop_check_test.dart --update-goldens
//
// Nur mit `--update-goldens` sinnvoll: `build/` ist nicht im Repo, ohne den Schalter fehlt jedes
// Vergleichsbild und alle Tests schlagen fehl.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo_liste/l10n/gen/app_localizations.dart';

import '../../test/harness.dart';

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.tap(f);
  await t.pumpAndSettle();
}

typedef _Shot = ({String file, Future<void> Function(WidgetTester, AppLocalizations) open});

final _shots = <_Shot>[
  (file: 'aufgaben', open: (t, l) async {}),
  (file: 'aufgabe-neu', open: (t, l) => _tap(t, find.bySemanticsLabel(l.newTask).last)),
  (file: 'kalender', open: (t, l) => _tap(t, find.bySemanticsLabel(l.navCalendar))),
  (file: 'woche', open: (t, l) => _tap(t, find.bySemanticsLabel(l.weeklyPlan))),
  (file: 'statistik', open: (t, l) => _tap(t, find.bySemanticsLabel(l.statistics))),
  (file: 'optionen', open: (t, l) => _tap(t, find.bySemanticsLabel(l.settings))),
];

/// Maximiertes Fenster auf Full HD, kleiner Laptop, halber Bildschirm, knapp unter dem Umschaltpunkt
/// auf das schmale Layout (`Sizes.wideWidth`) und der Laptop noch einmal dunkel.
const _sizes = <String, ({Size size, String mode})>{
  '1920': (size: Size(1920, 1009), mode: 'light'),
  '1366': (size: Size(1366, 705), mode: 'light'),
  '960': (size: Size(960, 1009), mode: 'light'),
  '880': (size: Size(880, 1009), mode: 'light'),
  '1366-dunkel': (size: Size(1366, 705), mode: 'dark'),
};

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUpAll(() async {
    await initializeDateFormatting();
    await loadTestFonts();
  });

  for (final size in _sizes.entries) {
    for (final s in _shots) {
      testWidgets('PC ${size.key} ${s.file}', (tester) async {
        useFixedClock();
        final l = l10n('de');
        final app = await makeServices(mode: size.value.mode);
        seedDemo(app.store, l);
        await pumpApp(tester, app, size: size.value.size);
        // Auch wenn der Vergleich scheitert aufräumen – sonst überdecken offene Timer die Ursache.
        try {
          await s.open(tester, l);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('../../build/shots/${size.key}-${s.file}.png'),
          );
        } finally {
          await finishApp(tester, app);
        }
      });
    }
  }
}
