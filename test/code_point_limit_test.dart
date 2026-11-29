import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_liste/widgets/ui.dart';

/// Texte mit vielen Codepunkten je Zeichen dürfen die Grenze am Server nicht überschreiten (TSW03-2).
void main() {
  TextEditingValue v(String s) => TextEditingValue(text: s);

  // „Zalgo“-Buchstabe: ein sichtbares Zeichen aus 15 Codepunkten.
  final zalgo = 'a${'́' * 14}';

  test('mehr Codepunkte als erlaubt: Eingabe wird nicht übernommen', () {
    final limit = CodePointLimit(30 * codePointsPerChar);
    final ok = zalgo * 20; // 300 Codepunkte
    expect(limit.formatEditUpdate(v(''), v(ok)).text, ok);
    final tooMany = zalgo * 21; // 21 Zeichen, aber 315 Codepunkte > 300
    expect(limit.formatEditUpdate(v(ok), v(tooMany)).text, ok);
  });

  test('Löschen geht immer, auch wenn der Text schon zu lang ist', () {
    final limit = CodePointLimit(10);
    final long = 'x' * 20;
    expect(limit.formatEditUpdate(v(long), v('x' * 19)).text, 'x' * 19);
  });
}
