// Gegenstück zur Probe-App (tool/probe/update_probe.dart): spielt am PC die Release-Seite.
//
//   dart run tool/probe/serve.dart keygen
//       Legt einen Wegwerf-Schlüssel in build/probe/ an und gibt den öffentlichen Teil aus
//       (für `--dart-define=PROBE_KEY=…`). Hat nichts mit dem echten Signier-Schlüssel zu tun.
//
//   dart run tool/probe/serve.dart serve <neue.apk> <version> [kaputt]
//       Signiert die APK mit dem Wegwerf-Schlüssel und bietet `latest.json` und die APK auf
//       127.0.0.1:8765 an. Mit „kaputt“ kommt eine veränderte APK – die App darf den Installer
//       dann nicht öffnen. Nur eine Debug-APK wird angeboten (siehe [isDebugApk]).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:todo_liste/services/update_manifest.dart';

final _ed = Ed25519();
final _keyFile = File('build/probe/probe.key');

Future<Map<String, String>> _entry(
  String name,
  List<int> bytes,
  String version,
  SimpleKeyPair pair, {
  bool android = false,
}) async {
  final hash = await Sha256().hash(bytes);
  final signature = await _ed.sign(signedMessage(version, hash.bytes, android: android), keyPair: pair);
  return {'url': '${releaseDownloadBase}v$version/$name', 'signature': base64Encode(signature.bytes)};
}

/// Ist [apk] eine Debug-Version? Nur sie hat die App-ID der Test-Kopie. Ohne `--debug` entstünde
/// eine Release-APK mit der ID der echten App – als Update angeboten, ersetzte sie am Handy die
/// echte App. Erkennbar ist eine Debug-APK am Dart-Kernel für den JIT-Modus, den nur sie enthält
/// (Dateinamen stehen im Inhaltsverzeichnis der ZIP-Datei unkomprimiert).
bool isDebugApk(List<int> apk) => _contains(apk, ascii.encode('assets/flutter_assets/kernel_blob.bin'));

bool _contains(List<int> data, List<int> part) {
  outer:
  for (var i = 0; i + part.length <= data.length; i++) {
    if (data[i] != part[0]) continue;
    for (var j = 1; j < part.length; j++) {
      if (data[i + j] != part[j]) continue outer;
    }
    return true;
  }
  return false;
}

Future<void> _keygen() async {
  final pair = await _ed.newKeyPair();
  _keyFile.parent.createSync(recursive: true);
  _keyFile.writeAsStringSync(base64Encode(await pair.extractPrivateKeyBytes()));
  stdout.writeln(base64Encode((await pair.extractPublicKey()).bytes));
}

Future<void> _serve(String apkPath, String version, {required bool broken}) async {
  if (!_keyFile.existsSync()) throw StateError('Kein Schlüssel unter ${_keyFile.path} – zuerst „keygen“ ausführen.');
  if (!File(apkPath).existsSync()) throw ArgumentError('Datei fehlt: $apkPath');
  if (parseVersion(version) == null) throw ArgumentError('Ungültige Version: $version');
  final pair = await _ed.newKeyPairFromSeed(base64Decode(_keyFile.readAsStringSync().trim()));
  final apk = File(apkPath).readAsBytesSync();
  if (!isDebugApk(apk)) {
    stderr.writeln('$apkPath ist keine Debug-APK (mit --debug bauen) – sie ersetzte am Handy die echte App.');
    exitCode = 65;
    return;
  }
  final apkName = 'todo-planer-$version.apk';
  // Ein einziges verändertes Byte reicht, damit die Signatur nicht mehr passt.
  final changed = Uint8List.fromList(apk)..[0] ^= 1;
  // Oben muss ein Windows-Eintrag stehen, sonst ist die Datei ungültig – hier nur ein Platzhalter.
  final manifest = jsonEncode({
    'version': version,
    ...await _entry('todo-planer-$version-setup.exe', const [0], version, pair),
    'android': await _entry(apkName, apk, version, pair, android: true),
  });
  UpdateManifest.parse(manifest);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8765);
  final mode = broken ? ' (veränderte APK)' : '';
  stdout.writeln('Bereit auf 127.0.0.1:8765 – Version $version$mode. Ende mit Strg+C.');
  await for (final request in server) {
    final name = request.uri.pathSegments.lastOrNull;
    stdout.writeln('${request.method} ${request.uri.path}');
    if (name == 'latest.json') {
      request.response.write(manifest);
    } else if (name == apkName) {
      request.response.contentLength = apk.length;
      request.response.add(broken ? changed : apk);
    } else {
      request.response.statusCode = HttpStatus.notFound;
    }
    await request.response.close();
  }
}

Future<void> main(List<String> args) async {
  // Bekannte Bedienfehler als kurze Meldung statt Stacktrace; alles andere bleibt laut.
  try {
    await _run(args);
  } on StateError catch (e) {
    _fail(e.message);
  } on ArgumentError catch (e) {
    _fail('${e.message}');
  } on SocketException catch (e) {
    _fail('Port 8765 nicht nutzbar: ${e.osError?.message ?? e.message}');
  }
}

void _fail(String message) {
  stderr.writeln(message);
  exitCode = 1;
}

Future<void> _run(List<String> args) async {
  switch (args) {
    case ['keygen']:
      await _keygen();
    case ['serve', final apk, final version]:
      await _serve(apk, version, broken: false);
    case ['serve', final apk, final version, 'kaputt']:
      await _serve(apk, version, broken: true);
    default:
      stderr.writeln('Aufruf: serve.dart keygen | serve <neue.apk> <version> [kaputt]');
      exitCode = 64;
  }
}
