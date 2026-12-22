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

  // Ohne den Text im JSON (Daten einer älteren App-Version) nimmt das Widget den aus den Ressourcen.
  for (final lang in ['de', 'en', 'es', 'fr', 'it']) {
    test('$lang: letzte Zeile in App und Android-Ressourcen gleich', () {
      final arb = jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync()) as Map<String, dynamic>;
      final dir = lang == 'en' ? 'values' : 'values-$lang';
      final xml = File('android/app/src/main/res/$dir/widget_strings.xml').readAsStringSync();
      String res(String name) => RegExp('<string name="$name">(.*)</string>').firstMatch(xml)!.group(1)!;
      expect(res('widget_fb_more'), (arb['widgetMoreRows'] as String).replaceAll('{count}', '{}'));
      expect(res('widget_fb_more_in_app'), arb['widgetMoreInApp']);
    });
  }
}
