// Start von Supabase über [Cloud.init] – mit dem echten Paket, aber gegen den nachgebauten Server.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:todo_liste/data/cloud.dart';
import 'package:todo_liste/data/settings_store.dart';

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
}
