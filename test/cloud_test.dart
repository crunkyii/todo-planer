// Start von Supabase über [Cloud.init] – mit dem echten Paket, aber gegen den nachgebauten Server.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:todo_liste/data/cloud.dart';
import 'package:todo_liste/data/settings_store.dart';
import 'package:todo_liste/l10n/gen/app_localizations.dart';
import 'package:todo_liste/services/error_messages.dart';

import 'fake_supabase.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Echte HTTP-Anfragen an den nachgebauten Server zulassen (die Test-Bindung sperrt sie sonst).
  HttpOverrides.global = null;

  test('Ein Start-Link mit Anmelde-Daten meldet nicht an (DAT01-1)', () async {
    final server = await FakeSupabase.start();
    addTearDown(server.stop);
    SharedPreferences.setMockInitialValues({});

    // Wie ein präparierter Link `todoplaner://…#access_token=…`, mit dem die App gestartet wird
    // (Windows: Start-Argument, Android: Daten-URI des Intents) – er kommt über `app_links`.
    const links = EventChannel('com.llfbandit.app_links/events');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var listened = false;
    messenger.setMockStreamHandler(
      links,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          listened = true;
          sink.success(
            'todoplaner://tab/heute#access_token=fremd&refresh_token=fremd&expires_in=3600&token_type=bearer',
          );
        },
      ),
    );
    addTearDown(() => messenger.setMockStreamHandler(links, null));

    final cloud = Cloud();
    await cloud.init(CloudConfig(server.url, 'sb_publishable_test_key_123'));
    addTearDown(Supabase.instance.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(listened, isFalse, reason: 'die App braucht keinen Anmelde-Rückruf über Links');
    expect(server.calls['GET user'], isNull, reason: 'der Token aus dem Link darf nicht geprüft werden');
    expect(cloud.user, isNull);
  });

  group('Verbindungstest (testConnection)', () {
    late FakeSupabase server;
    setUp(() async => server = await FakeSupabase.start());
    tearDown(() => server.stop());

    test('eingerichtete Datenbank: erreichbar, genau eine Abfrage', () async {
      expect(await testConnection(server.url, 'k'), isTrue);
      expect(server.calls['GET categories'], 1);
    });

    test('SQL nicht ausgeführt (Tabelle fehlt) oder Server-Fehler: nicht erreichbar', () async {
      server.unknownTables.add('categories');
      expect(await testConnection(server.url, 'k'), isFalse);
      server
        ..unknownTables.clear()
        ..failReads = true;
      expect(await testConnection(server.url, 'k'), isFalse);
    });

    test('falsche Adresse: nicht erreichbar statt Absturz', () async {
      expect(await testConnection('http://localhost:1', 'k'), isFalse);
    });

    test('Server antwortet nicht: nach der Zeitgrenze nicht erreichbar', () async {
      server.stall = const Duration(seconds: 2);
      final watch = Stopwatch()..start();
      expect(await testConnection(server.url, 'k', timeout: const Duration(milliseconds: 200)), isFalse);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('Einrichtung prüfen (validateSetup)', () {
    const url = 'https://abcdefgh.supabase.co';
    String jwt(String payload) =>
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.${base64Url.encode(utf8.encode(payload)).replaceAll('=', '')}'
        '.c2lnbmF0dXItc2lnbmF0dXItc2lnbmF0dXI';

    test('Alter anon-Schlüssel (JWT) wird angenommen', () {
      expect(validateSetup(url, jwt('{"iss":"supabase","role":"anon","exp":1999999999}')), isNull);
    });

    test('Geheimer service_role-Schlüssel (JWT) wird abgelehnt – auch ohne Klartext im Schlüssel', () {
      final key = jwt('{"iss":"supabase","role" : "service_role","exp":1999999999}');
      expect(key.contains('service_role'), isFalse, reason: 'steckt nur Base64-kodiert darin');
      expect(validateSetup(url, key), SetupError.secretKey);
    });

    test('JWT mit unlesbarem Mittelteil: kein Absturz, Format-Fehler (DAT02-4)', () {
      expect(validateSetup(url, 'eyJ${'x' * 40}.%%%.sig'), SetupError.keyFormat);
      expect(validateSetup(url, 'eyJ${'x' * 40}'), SetupError.keyFormat);
      expect(validateSetup(url, 'eyJ${'x' * 20}.${'y' * 20}.${'z' * 20}'), SetupError.keyFormat);
      expect(validateSetup(url, 'eyJkurz'), SetupError.keyFormat);
      expect(validateSetup(url, jwt('{"iss":"supabase","exp":1999999999}')), SetupError.keyFormat);
      expect(validateSetup(url, jwt('[1,2,3]')), SetupError.keyFormat);
    });

    // DAT03-1: Die Rolle zählt nur auf oberster Ebene und nach dem JSON-Escape.
    test('service_role hinter verschachtelter Rolle oder JSON-Escape wird abgelehnt', () {
      expect(
        validateSetup(url, jwt('{"app_metadata":{"role":"admin"},"role":"service_role"}')),
        SetupError.secretKey,
      );
      expect(validateSetup(url, jwt(r'{"role":"service\u005frole"}')), SetupError.secretKey);
      expect(validateSetup(url, jwt('{"app_metadata":{"role":"service_role"},"role":"anon"}')), isNull);
    });

    test('JWT ohne Rolle oder mit fremder Rolle gilt nicht als anon-Key (DAT02-4)', () {
      expect(validateSetup(url, jwt('{"iss":"supabase","exp":1999999999}')), SetupError.keyFormat);
      expect(validateSetup(url, jwt('{"iss":"supabase","role":"authenticated"}')), SetupError.keyFormat);
    });

    test('Mitkopierte Fremdzeichen fallen schon bei der Formatprüfung auf (DAT02-4)', () {
      expect(validateSetup(url, 'sb_publishable_1234567890abc…'), SetupError.keyFormat);
      expect(validateSetup(url, '${jwt('{"role":"anon"}')}…'), SetupError.keyFormat);
    });
  });

  group('Verbindung und Start', () {
    late FakeSupabase server;
    setUp(() async {
      server = await FakeSupabase.start();
      SharedPreferences.setMockInitialValues({});
    });
    tearDown(() => server.stop());

    test('testConnection: erreichbarer Server ja, keiner nein', () async {
      expect(await testConnection(server.url, 'sb_publishable_test_key_123'), isTrue);
      expect(server.calls.keys.where((k) => k.contains('categories')), isNotEmpty);
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      expect(await testConnection('http://127.0.0.1:$port', 'sb_publishable_test_key_123'), isFalse);
    });

    test('Verbindungstest nennt den Grund und wirft nie (DAT04-1, ERR-11)', () async {
      expect(await findConnectionProblem(server.url, 'sb_publishable_test_key_123'), isNull);
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      final problem = await findConnectionProblem('http://127.0.0.1:$port', 'sb_publishable_test_key_123');
      expect(problem, isNotNull);
      final de = lookupAppLocalizations(const Locale('de'));
      expect(connectionProblemMessage(de, problem!), de.errNetwork, reason: 'Netz statt „SQL ausgeführt?“');
      // Auch eine unbrauchbare Adresse liefert einen Grund statt einer Ausnahme.
      expect(await findConnectionProblem('http://[', 'sb_publishable_test_key_123'), isNotNull);
    });

    test('Scheitert der Wechsel der Datenbank, gilt die alte nicht mehr (ERR-9)', () async {
      final cloud = Cloud();
      await cloud.init(CloudConfig(server.url, 'sb_publishable_test_key_123'));
      addTearDown(() async {
        try {
          await Supabase.instance.dispose();
        } on Object {
          // schon abgebaut
        }
      });
      await expectLater(cloud.init(const CloudConfig('http://[', 'sb_publishable_test_key_123')), throwsA(anything));
      expect(cloud.ready, isFalse);
      expect(cloud.user, isNull);
    });

    test('Cloud.init: einmal starten, gleiche Daten nicht neu, andere Datenbank wechseln', () async {
      final cloud = Cloud();
      expect(cloud.ready, isFalse);
      expect(cloud.user, isNull);
      await cloud.signOut(); // ohne Start: nichts zu tun
      final c = CloudConfig(server.url, 'sb_publishable_test_key_123');
      await cloud.init(c);
      addTearDown(Supabase.instance.dispose);
      expect(cloud.ready, isTrue);
      final first = cloud.client;
      await cloud.init(CloudConfig(server.url, 'sb_publishable_test_key_123'));
      expect(identical(cloud.client, first), isTrue, reason: 'dieselbe Datenbank: kein Neustart');

      final other = await FakeSupabase.start();
      addTearDown(other.stop);
      final switching = cloud.init(CloudConfig(other.url, 'sb_publishable_test_key_123'));
      // Während des Wechsels weder bereit noch angemeldet (PDAT01-1).
      expect(cloud.ready, isFalse);
      expect(cloud.session, isNull);
      await switching;
      expect(cloud.ready, isTrue);
      expect(identical(cloud.client, first), isFalse);
      expect(cloud.client.rest.url, startsWith(other.url));
    });

    // DAT01-3: Beim Wechsel der Datenbank wird die alte Sitzung abgemeldet, nicht nur liegen gelassen.
    test('Cloud.init: Wechsel der Datenbank meldet die alte Sitzung ab', () async {
      String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
      final exp = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
      final token = '${part({'alg': 'HS256'})}.${part({'sub': 'u1', 'role': 'authenticated', 'exp': exp})}.sig';
      final session = {
        'access_token': token,
        'refresh_token': 'refresh-1',
        'token_type': 'bearer',
        'expires_in': 3600,
        'expires_at': exp,
        'user': {
          'id': 'u1',
          'aud': 'authenticated',
          'app_metadata': <String, Object?>{},
          'user_metadata': <String, Object?>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      };
      // Beide Testserver laufen auf localhost – das Paket legt die Sitzung für beide unter
      // demselben Schlüssel ab. Ohne Abmelden wäre man in der neuen Datenbank sofort angemeldet.
      SharedPreferences.setMockInitialValues({'sb-localhost-auth-token': jsonEncode(session)});
      final cloud = Cloud();
      await cloud.init(CloudConfig(server.url, 'sb_publishable_test_key_123'));
      addTearDown(Supabase.instance.dispose);
      expect(cloud.user?.id, 'u1');
      // Das Paket stellt die gespeicherte Sitzung im Hintergrund wieder her – abwarten.
      await cloud.authChanges.firstWhere((s) => s.event == AuthChangeEvent.initialSession);

      final other = await FakeSupabase.start();
      addTearDown(other.stop);
      await cloud.init(CloudConfig(other.url, 'sb_publishable_test_key_123'));
      expect(server.calls['POST logout'], 1, reason: 'am alten Server abgemeldet');
      expect(cloud.session, isNull);
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getString('sb-localhost-auth-token'), isNull);
    });
  });
}
