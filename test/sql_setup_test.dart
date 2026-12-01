import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mssql/mssql.dart' show MssqlException;
import 'package:mysql_client_plus/exception.dart' show MySQLServerException;
import 'package:todo_liste/data/settings_store.dart';
import 'package:todo_liste/data/sql/sql_backend.dart';
import 'package:todo_liste/data/sql/sql_config.dart';
import 'package:todo_liste/data/sync_service.dart';
import 'package:todo_liste/screens/setup_screen.dart';
import 'package:todo_liste/screens/shell.dart';
import 'package:todo_liste/services/error_messages.dart';
import 'package:todo_liste/widgets/ui.dart';

import 'fake_sql.dart';
import 'harness.dart';

/// Einrichtung „Eigene Datenbank“: Formular, Prüfung der Eingaben, TLS-Warnung, Verbindung
/// testen, Verbinden und Abmelden – gegen [FakeSqlServer], nie gegen einen echten Server.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  /// Das Eingabefeld unter der Beschriftung [label].
  Finder field(String label) =>
      find.descendant(of: find.widgetWithText(AppField, label), matching: find.byType(TextField));

  String textOf(WidgetTester t, String label) => t.widget<TextField>(field(label)).controller!.text;

  Future<void> type(WidgetTester t, String label, String text) async {
    await t.ensureVisible(field(label));
    await t.enterText(field(label), text);
    await t.pump();
  }

  for (final lang in ['de', 'en']) {
    final l = l10n(lang);

    testWidgets('Eigene Datenbank einrichten: prüfen, warnen, testen, verbinden, abmelden ($lang)', (tester) async {
      final server = FakeSqlServer(SqlKind.mysql);
      final app = await makeServices(
        lang: lang,
        syncMode: null,
        sync: (store, settings, c) => SyncService(
          store: store,
          settings: settings,
          cloud: c,
          sql: SqlBackend(config: () => settings.sql, open: server.connect),
        ),
      );
      await pumpApp(tester, app);
      await tap(tester, find.text(l.createAccount));

      // Dritte Wahl neben Supabase; erst danach erscheinen die Felder.
      expect(find.text(l.dbSupabase), findsOneWidget);
      expect(field(l.sqlHost), findsNothing);
      await tap(tester, find.text(l.dbOwnSql));
      for (final label in [l.sqlHost, l.sqlPort, l.sqlDatabase, l.sqlUser, l.sqlPassword]) {
        expect(field(label), findsOneWidget, reason: label);
      }
      expect(textOf(tester, l.sqlPort), '5432');
      await tap(tester, find.text(SqlKind.mysql.label));
      expect(textOf(tester, l.sqlPort), '3306', reason: 'Standard-Port wechselt mit');
      await tap(tester, find.text(SqlKind.mssql.label));
      expect(textOf(tester, l.sqlPort), '1433');
      await tap(tester, find.text(SqlKind.mysql.label));

      // Eingaben prüfen
      await tap(tester, find.text(l.connect).last);
      expect(find.text(l.errSqlHost), findsOneWidget);
      await type(tester, l.sqlHost, 'https://db.example.com');
      await tap(tester, find.text(l.connect).last);
      expect(find.text(l.errSqlHost), findsOneWidget);
      await type(tester, l.sqlHost, 'db.example.com');
      await type(tester, l.sqlPort, '99999');
      await tap(tester, find.text(l.connect).last);
      expect(find.text(l.errSqlPort), findsOneWidget);
      await type(tester, l.sqlPort, '3306');
      await tap(tester, find.text(l.connect).last);
      expect(find.text(l.errSqlDatabaseName), findsOneWidget);
      await type(tester, l.sqlDatabase, 'todo');
      await type(tester, l.sqlUser, 'max');
      await tap(tester, find.text(l.sqlTest));
      expect(find.text(l.errSqlPassword), findsOneWidget);
      expect(server.open + server.tables.length, 0, reason: 'ohne gültige Eingaben keine Verbindung');

      // TLS ist an; abschalten nur mit sichtbarer Warnung.
      expect(find.text(l.sqlTlsOffWarning), findsNothing);
      final tls = find.byWidgetPredicate((w) => w is AppSwitch && w.label == l.sqlTls);
      expect(tester.widget<AppSwitch>(tls).value, isTrue);
      await tap(tester, tls);
      expect(find.text(l.sqlTlsOffWarning), findsOneWidget);
      await tap(tester, tls);
      expect(find.text(l.sqlTlsOffWarning), findsNothing);

      // Server nicht erreichbar: verständliche Meldung, das Passwort steht nirgends.
      await type(tester, l.sqlPassword, 'geheim-123');
      server.reachable = false;
      await tap(tester, find.text(l.sqlTest));
      expect(find.text(l.errSqlConnect), findsOneWidget);
      final shown = [for (final e in find.byType(ErrorBox).evaluate()) (e.widget as ErrorBox).text].join(' ');
      expect(shown, isNot(contains('geheim')));

      // Verbindung testen legt die Tabellen an.
      server.reachable = true;
      await tap(tester, find.text(l.sqlTest));
      expect(find.text(l.sqlTestOk), findsOneWidget);
      expect(server.tables.keys, contains('tasks'));
      expect(server.lastConfig!.tls, isTrue);
      expect(app.settings.syncMode, SyncMode.none, reason: 'Testen übernimmt noch nichts');

      // Verbinden: ohne Konto direkt in die App, Modus „eigene Datenbank“.
      await tap(tester, find.text(l.connect).last);
      expect(find.byType(AppShell), findsOneWidget);
      expect(app.settings.syncMode, SyncMode.sql);
      expect(app.settings.sql!.host, 'db.example.com');
      expect(app.signedIn, isTrue);
      expect(app.sync.sql.polling, isTrue, reason: 'kein Realtime: regelmäßig nachsehen');

      // Abmelden: Passwort weg, die übrigen Zugangsdaten stehen wieder im Formular.
      await app.signOut();
      await tester.pumpAndSettle();
      expect(app.sync.sql.polling, isFalse);
      expect(app.settings.sql!.hasPassword, isFalse);
      expect(find.byType(SetupScreen), findsOneWidget);
      expect(textOf(tester, l.sqlHost), 'db.example.com');
      expect(textOf(tester, l.sqlPort), '3306');
      expect(textOf(tester, l.sqlPassword), '');
      // Zurück führt zum Willkommen (z. B. „Nur auf diesem Gerät“).
      await tap(tester, find.byWidgetPredicate((w) => w is IconBtn && w.label == l.back));
      expect(find.text(l.setupLocalTitle), findsOneWidget);

      await finishApp(tester, app);
    });
  }

  group('Fehlermeldungen der eigenen Datenbank', () {
    final l = l10n('de');
    test('verständlich und ohne die Meldung des Servers', () {
      expect(
        friendlyErrorMessage(l, const SqlConnectError(MySQLServerException("Access denied for user 'max'", 1045))),
        l.errSqlLogin,
      );
      expect(
        friendlyErrorMessage(l, const SqlConnectError(MssqlException('Login failed', errorCode: 18456))),
        l.errSqlLogin,
      );
      expect(
        friendlyErrorMessage(l, const SqlConnectError(MySQLServerException('Unknown database', 1049))),
        l.errSqlNoDatabase,
      );
      expect(friendlyErrorMessage(l, const MySQLServerException('command denied', 1142)), l.errSqlRights);
      expect(friendlyErrorMessage(l, const MySQLServerException('geheime Einzelheit', 1366)), l.errSqlServer('1366'));
      expect(friendlyErrorMessage(l, const SqlConnectError(SocketException('Connection refused'))), l.errSqlConnect);
      expect(
        friendlyErrorMessage(l, const SqlConnectError(HandshakeException('CERTIFICATE_VERIFY_FAILED'))),
        l.errSqlTls,
      );
      expect(errorLogLine(const MySQLServerException("Access denied for user 'max'", 1045)), isNot(contains('max')));
      expect(errorLogLine(const SqlConnectError(SocketException('x'))), contains('SocketException'));
    });
  });
}
