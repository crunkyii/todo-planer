import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/sql/sql_config.dart';
import 'package:todo_liste/data/sql/sql_dialect.dart';

/// Eigene SQL-Datenbank: erzeugter SQL-Text, Platzhalter, Datentypen und die Skripte in `sql/`.
/// Es wird nie eine echte Datenbank benutzt.
void main() {
  const pg = PostgresDialect(), my = MysqlDialect(), ms = MssqlDialect();
  const all = [pg, my, ms];

  /// Alle Anweisungen, die die App je schickt.
  List<String> statements(SqlDialect d) => [
    ...d.setupStatements(),
    for (final t in sqlTables) ...[
      d.selectSince(t, since: true, limit: 500),
      d.selectSince(t, since: false, limit: 500),
      d.selectIn(t, t.keys.first, 3),
      d.selectForUpdate(t),
      d.insert(t),
      d.update(t),
    ],
  ];

  group('Skripte in sql/', () {
    for (final d in all) {
      test('sql/${d.kind.name}.sql ist aus der App erzeugt', () {
        final file = File('sql/${d.kind.name}.sql');
        // Neu schreiben: UPDATE_SQL=1 flutter test test/sql_dialect_test.dart
        if (Platform.environment['UPDATE_SQL'] == '1') file.writeAsStringSync(d.script());
        expect(file.readAsStringSync().replaceAll('\r\n', '\n'), d.script());
      });
    }

    test('jede Tabelle der App steht im Skript, dazu settings', () {
      for (final d in all) {
        final s = d.script();
        for (final t in syncTables) {
          expect(s, contains(d.quote(t.name)), reason: '${d.kind.name}: ${t.name}');
          for (final c in t.columns.keys) {
            expect(s, contains(d.quote(c)), reason: '${d.kind.name}: ${t.name}.$c');
          }
        }
        expect(s, contains(d.quote('settings')));
        expect(s, isNot(contains('user_id')));
      }
    });
  });

  group('Tabellen anlegen', () {
    test('wiederholt ausführbar und mit Index auf synced_at', () {
      expect(pg.createTable(tasksTable), [
        startsWith('CREATE TABLE IF NOT EXISTS "tasks" ('),
        'CREATE INDEX IF NOT EXISTS "tasks_synced_at" ON "tasks" ("synced_at")',
      ]);
      expect(
        my.createTable(tasksTable).single,
        allOf(
          startsWith('CREATE TABLE IF NOT EXISTS `tasks` ('),
          contains('INDEX `tasks_synced_at` (`synced_at`)'),
          endsWith('ENGINE=InnoDB DEFAULT CHARSET=utf8mb4'),
        ),
      );
      expect(ms.createTable(tasksTable), [
        startsWith("IF OBJECT_ID(N'tasks', N'U') IS NULL CREATE TABLE [tasks] ("),
        "IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'tasks_synced_at' AND object_id = OBJECT_ID(N'tasks')) "
            'CREATE INDEX [tasks_synced_at] ON [tasks] ([synced_at])',
      ]);
    });

    test('Datentypen je Datenbank', () {
      expect(pg.typeOf(tasksTable, 'id'), 'TEXT NOT NULL');
      expect(my.typeOf(tasksTable, 'id'), 'VARCHAR(100) NOT NULL');
      expect(ms.typeOf(tasksTable, 'id'), 'NVARCHAR(100) NOT NULL');
      expect(my.typeOf(tasksTable, 'notes'), 'MEDIUMTEXT');
      expect(ms.typeOf(tasksTable, 'title'), 'NVARCHAR(MAX) NOT NULL');
      for (final d in all) {
        expect(d.typeOf(tasksTable, 'done'), 'SMALLINT NOT NULL', reason: d.kind.name);
        expect(d.typeOf(tasksTable, 'remind_min'), 'BIGINT', reason: d.kind.name);
      }
      // Schlüssel aus zwei Spalten
      expect(my.typeOf(habitLogsTable, 'day'), 'VARCHAR(100) NOT NULL');
      expect(pg.createTable(habitLogsTable).first, contains('PRIMARY KEY ("habit_id", "day")'));
      expect(pg.createTable(tasksTable).first, contains('"synced_at" TIMESTAMPTZ NOT NULL'));
      expect(my.createTable(tasksTable).first, contains('`synced_at` DATETIME(6) NOT NULL'));
      expect(ms.createTable(tasksTable).first, contains('[synced_at] DATETIME2(6) NOT NULL'));
    });
  });

  group('Abfragen und Platzhalter', () {
    test('Abruf seit synced_at, sortiert und begrenzt', () {
      expect(
        pg.selectSince(habitLogsTable, since: true, limit: 500),
        'SELECT "habit_id", "day", "done", "updated_at", '
        "to_char(\"synced_at\" AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') AS \"synced_at\" "
        'FROM "habit_logs" WHERE "synced_at" >= @p0 ORDER BY "synced_at", "habit_id", "day" LIMIT 500',
      );
      expect(
        my.selectSince(habitLogsTable, since: true, limit: 500),
        'SELECT `habit_id`, `day`, `done`, `updated_at`, '
        "DATE_FORMAT(`synced_at`, '%Y-%m-%d %H:%i:%s.%f') AS `synced_at` "
        'FROM `habit_logs` WHERE `synced_at` >= CAST(? AS DATETIME(6)) ORDER BY `synced_at`, `habit_id`, `day` LIMIT 500',
      );
      expect(
        ms.selectSince(habitLogsTable, since: true, limit: 500),
        'SELECT TOP (500) [habit_id], [day], [done], [updated_at], '
        'CONVERT(VARCHAR(26), [synced_at], 121) AS [synced_at] '
        'FROM [habit_logs] WHERE [synced_at] >= CAST(@p0 AS DATETIME2(6)) ORDER BY [synced_at], [habit_id], [day]',
      );
      expect(pg.selectSince(habitLogsTable, since: false, limit: 10), isNot(contains('WHERE')));
    });

    test('Weiterblättern nach (synced_at, Schlüssel) – auch bei zwei Schlüsseln', () {
      expect(
        pg.selectSince(tasksTable, since: true, after: true, limit: 500),
        endsWith(
          'WHERE ("synced_at" > @p0 OR ("synced_at" = @p1 AND "id" > @p2)) ORDER BY "synced_at", "id" LIMIT 500',
        ),
      );
      expect(
        ms.selectSince(habitLogsTable, since: true, after: true, limit: 500),
        endsWith(
          'WHERE ([synced_at] > CAST(@p0 AS DATETIME2(6)) OR ([synced_at] = CAST(@p1 AS DATETIME2(6)) AND '
          '([habit_id] > @p2 OR ([habit_id] = @p3 AND [day] > @p4)))) ORDER BY [synced_at], [habit_id], [day]',
        ),
      );
      expect(my.sinceParams(habitLogsTable, '2026-11-18T12:00:00.000Z', ['h', '2026-11-18']), [
        '2026-11-18 12:00:00.000000',
        '2026-11-18 12:00:00.000000',
        'h',
        'h',
        '2026-11-18',
      ]);
    });

    test('Sperrendes Lesen je Zeile', () {
      expect(
        pg.selectForUpdate(habitLogsTable),
        'SELECT "habit_id", "day", "done", "updated_at" FROM "habit_logs" WHERE "habit_id" = @p0 AND "day" = @p1 FOR UPDATE',
      );
      expect(
        my.selectForUpdate(habitLogsTable),
        'SELECT `habit_id`, `day`, `done`, `updated_at` FROM `habit_logs` WHERE `habit_id` = ? AND `day` = ? FOR UPDATE',
      );
      expect(
        ms.selectForUpdate(habitLogsTable),
        'SELECT [habit_id], [day], [done], [updated_at] FROM [habit_logs] WITH (UPDLOCK, ROWLOCK) WHERE [habit_id] = @p0 AND [day] = @p1',
      );
    });

    test('Schreiben: synced_at setzt die Uhr des Servers', () {
      expect(
        pg.insert(habitLogsTable),
        'INSERT INTO "habit_logs" ("habit_id", "day", "done", "updated_at", "synced_at") VALUES (@p0, @p1, @p2, @p3, now())',
      );
      expect(
        my.insert(habitLogsTable),
        'INSERT INTO `habit_logs` (`habit_id`, `day`, `done`, `updated_at`, `synced_at`) VALUES (?, ?, ?, ?, UTC_TIMESTAMP(6))',
      );
      expect(
        ms.insert(habitLogsTable),
        'INSERT INTO [habit_logs] ([habit_id], [day], [done], [updated_at], [synced_at]) VALUES (@p0, @p1, @p2, @p3, SYSUTCDATETIME())',
      );
      expect(
        pg.update(habitLogsTable),
        'UPDATE "habit_logs" SET "done" = @p0, "updated_at" = @p1, "synced_at" = now() WHERE "habit_id" = @p2 AND "day" = @p3',
      );
      expect(
        ms.update(habitLogsTable),
        'UPDATE [habit_logs] SET [done] = @p0, [updated_at] = @p1, [synced_at] = SYSUTCDATETIME() WHERE [habit_id] = @p2 AND [day] = @p3',
      );
      expect(my.selectIn(tasksTable, 'id', 3), endsWith('FROM `tasks` WHERE `id` IN (?, ?, ?)'));
      expect(pg.selectIn(tasksTable, 'id', 3), endsWith('FROM "tasks" WHERE "id" IN (@p0, @p1, @p2)'));
    });

    test('Platzhalter der Reihe nach, einer je Wert', () {
      for (final t in sqlTables) {
        final n = t.columns.length;
        expect(RegExp(r'@p\d+').allMatches(pg.insert(t)).map((m) => m[0]), [for (var i = 0; i < n; i++) '@p$i']);
        expect('?'.allMatches(my.insert(t)).length, n);
        expect(RegExp(r'@p\d+').allMatches(ms.update(t)).length, n);
        expect('?'.allMatches(my.selectForUpdate(t)).length, t.keys.length);
      }
    });

    test('Zeitpunkte für den Vergleich mit synced_at', () {
      expect(pg.tsValue('2026-11-18T12:00:00.123456Z'), DateTime.utc(2026, 11, 18, 12, 0, 0, 123, 456));
      expect(my.tsValue('2026-11-18T12:00:00.5Z'), '2026-11-18 12:00:00.500000');
      expect(ms.tsValue('2026-11-18T13:00:00+01:00'), '2026-11-18 12:00:00.000000');
      expect(syncedAtToIso('2026-11-18 12:00:00.123456'), '2026-11-18T12:00:00.123456Z');
      expect(syncedAtToIso(DateTime.utc(2026, 11, 18, 12)), '2026-11-18T12:00:00.000Z');
      // Hin und zurück ohne Verlust (der Abruf blättert damit weiter).
      const iso = '2026-11-18T12:00:00.000001Z';
      expect(syncedAtToIso(isoToSqlText(iso)), iso);
    });
  });

  group('Namen nur aus der festen Liste', () {
    test('q() lehnt unbekannte Namen ab', () {
      for (final d in all) {
        expect(() => d.q('tasks; DROP TABLE tasks'), throwsArgumentError);
        expect(() => d.q('users'), throwsArgumentError);
        expect(d.q('tasks'), d.quote('tasks'));
      }
    });

    test('jeder Name in jeder Anweisung kommt aus sqlIdentifiers', () {
      final quoted = {pg: RegExp(r'"([^"]+)"'), my: RegExp(r'`([^`]+)`'), ms: RegExp(r'\[([^\]]+)\]')};
      for (final d in all) {
        for (final s in statements(d)) {
          for (final m in quoted[d]!.allMatches(s)) {
            expect(sqlIdentifiers, contains(m[1]), reason: '${d.kind.name}: $s');
          }
        }
      }
      // Die Liste selbst besteht nur aus den Tabellen der App.
      expect(sqlIdentifiers.every((n) => RegExp(r'^[a-z_]+$').hasMatch(n)), isTrue);
    });
  });

  group('Einrichtung', () {
    test('Standard-Ports', () {
      expect([for (final k in SqlKind.values) k.defaultPort], [5432, 3306, 1433]);
    });

    test('Eingaben prüfen', () {
      SqlSetupError? v({
        String host = 'db.example.com',
        String port = '5432',
        String db = 'todo',
        String user = 'max',
        String pw = 'x',
      }) => validateSqlSetup(host: host, port: port, database: db, user: user, password: pw);
      expect(v(), isNull);
      expect(v(host: ''), SqlSetupError.host);
      expect(v(host: 'https://db.example.com'), SqlSetupError.host);
      expect(v(host: 'db example'), SqlSetupError.host);
      expect(v(port: '0'), SqlSetupError.port);
      expect(v(port: '70000'), SqlSetupError.port);
      expect(v(port: 'abc'), SqlSetupError.port);
      expect(v(db: ' '), SqlSetupError.database);
      expect(v(user: ''), SqlSetupError.user);
      expect(v(pw: ''), SqlSetupError.password);
    });

    test('Zugang speichern und laden; das Passwort steht nie in toString', () {
      const c = SqlConfig(
        kind: SqlKind.mssql,
        host: 'h',
        port: 1433,
        database: 'd',
        user: 'max',
        password: 'geheim',
        tls: false,
      );
      final back = SqlConfig.fromJson(c.toJson())!;
      expect(back.toJson(), c.toJson());
      expect('$c', isNot(contains('geheim')));
      expect(c.withoutPassword().hasPassword, isFalse);
      expect(SqlConfig.fromJson({'kind': 'oracle'}), isNull);
      expect(c.owner, 'sql:mssql://h:1433/d|max');
    });
  });
}
