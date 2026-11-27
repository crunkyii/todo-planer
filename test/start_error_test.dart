import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo_liste/data/local_db.dart' show DatabaseTooNew;
import 'package:todo_liste/screens/start_error.dart';

import 'harness.dart';

/// Scheitert der Start vor `runApp`, kommt eine Fehler-App statt gar keinem Fenster (Befund ERR-1).
void main() {
  test('Ohne Fehler kommt die App selbst', () async {
    const app = SizedBox();
    expect(await startOrError(() async => app), same(app));
  });

  testWidgets('Wirft der Start, zeigt eine Fehler-App, was los ist', (tester) async {
    // Die Fehler-App kennt die Einstellungen nicht: Sie nimmt die Sprache des Geräts.
    tester.platformDispatcher.localesTestValue = const [Locale('de')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final l = l10n('de');
    final w = await tester.runAsync(() => startOrError(() async => throw StateError('kaputt')));
    expect(w, isA<StartErrorApp>());
    await tester.pumpWidget(w!);
    await tester.pumpAndSettle();
    expect(find.text(l.startErrorTitle), findsOneWidget);
    // Nur die Art des Fehlers, nie die Meldung (kann Daten enthalten).
    expect(find.text(l.startErrorBody('StateError')), findsOneWidget);
    expect(find.textContaining('kaputt'), findsNothing);
  });

  testWidgets('Datenbank von einer neueren Version: sagt das, statt „neu öffnen“ zu raten (DAT09-1)', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('de')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final l = l10n('de');
    final w = await tester.runAsync(() => startOrError(() async => throw const DatabaseTooNew(12, 11)));
    await tester.pumpWidget(w!);
    await tester.pumpAndSettle();
    expect(find.text(l.startErrorTooNew), findsOneWidget);
  });
}
