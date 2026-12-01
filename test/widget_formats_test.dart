// Das Android-Widget (WidgetData.kt) baut zwei Muster der Übersetzungen fest nach, statt sie aus dem
// JSON zu lesen: `weekdayShortWithDate` („Mo 24.11.“) und `dayWithTime` („Morgen, 23:00“). Es gibt
// keine Kotlin-Tests – darum prüft dieser Test, dass alle Sprachen diese Muster unverändert haben.
// Schlägt er fehl, Kotlin (dayLabel, subLabel) mit anpassen oder das Muster ins JSON übernehmen.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final arbs = Directory('lib/l10n').listSync().whereType<File>().where((f) => f.path.endsWith('.arb')).toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  test('es gibt Übersetzungen', () => expect(arbs, hasLength(greaterThanOrEqualTo(2))));

  for (final f in arbs) {
    final name = f.uri.pathSegments.last;
    test('$name: Muster wie im Android-Widget', () {
      final arb = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      expect(arb['weekdayShortWithDate'], '{weekday} {date}');
      expect(arb['dayWithTime'], '{day}, {time}');
    });
  }
}
