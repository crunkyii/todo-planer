import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/release/sign.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('sign_key_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  File keyWith(String content) => File('${dir.path}${Platform.pathSeparator}key')..writeAsStringSync(content);

  // INFRA-1: base64Decode hängt den gelesenen Text an die FormatException – der Fehler darf ihn nicht zeigen.
  test('beschädigte Schlüsseldatei: Fehler nennt nur den Pfad, nie den Inhalt', () async {
    const secret = 'GEHEIMERSCHLUESSELGEHEIMERSCHLUESSEL0123456789ab!cd';
    final file = keyWith(secret);
    Object? error;
    try {
      await loadSigningKey(file);
    } catch (e) {
      error = e;
    }
    expect(error, isA<StateError>());
    expect('$error', contains(file.path));
    expect('$error', isNot(contains('GEHEIM')));
  });

  test('Schlüssel mit falscher Länge: ebenfalls nur der Pfad', () async {
    final file = keyWith(base64Encode(List.filled(7, 42)));
    await expectLater(
      loadSigningKey(file),
      throwsA(isA<StateError>().having((e) => e.message, 'message', isNot(contains(base64Encode(List.filled(7, 42)))))),
    );
  });

  test('gültige Schlüsseldatei wird gelesen', () async {
    final file = keyWith(base64Encode(List.filled(32, 7)));
    final pair = await loadSigningKey(file);
    expect((await pair.extractPublicKey()).bytes, hasLength(32));
  });
}
