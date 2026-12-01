import '../local_db.dart';
import 'sql_config.dart';

/// Tabelle `settings` in der eigenen SQL-Datenbank: genau eine Zeile (`id` = 1). Die Datenbank
/// gehört einer Person – deshalb gibt es hier (anders als in Supabase) keine `user_id`.
const sqlSettingsTable = TableSpec(
  'settings',
  ['id'],
  {
    'id': 'INTEGER NOT NULL',
    'lang': 'TEXT NOT NULL',
    'theme': 'TEXT NOT NULL',
    'mode': 'TEXT NOT NULL',
    'raster': 'INTEGER NOT NULL',
    'day_start': 'INTEGER NOT NULL',
    'day_end': 'INTEGER NOT NULL',
    'remind': 'INTEGER NOT NULL',
    'updated_at': 'TEXT NOT NULL',
  },
  bools: {'remind'},
);

/// Die einzige Zeile von [sqlSettingsTable].
const sqlSettingsId = 1;

/// Alle Tabellen der eigenen SQL-Datenbank.
const sqlTables = [...syncTables, sqlSettingsTable];

/// Spalte mit der Server-Zeit des letzten Schreibens (wie `synced_at` in Supabase).
const syncedAtColumn = 'synced_at';

/// Index über `synced_at` je Tabelle.
String syncedAtIndex(TableSpec t) => '${t.name}_synced_at';

/// Die einzigen Namen, die je in einer Abfrage stehen dürfen: Tabellen, Spalten und Indizes
/// aus den festen Listen oben. Eingaben landen nie im SQL-Text, nur als Parameter.
final Set<String> sqlIdentifiers = {
  for (final t in sqlTables) ...[t.name, ...t.columns.keys, syncedAtIndex(t)],
  syncedAtColumn,
};

/// Was sich zwischen PostgreSQL, MySQL/MariaDB und SQL Server unterscheidet: Anführungszeichen
/// um Namen, Platzhalter, Datentypen, „jetzt“ der Server-Uhr, Sperren und `LIMIT`.
///
/// Platzhalter werden der Reihe nach vergeben – die Werte gehen als Liste in derselben
/// Reihenfolge mit ([SqlExecutor] ordnet sie dem Treiber zu).
abstract class SqlDialect {
  const SqlDialect();

  static SqlDialect of(SqlKind kind) => switch (kind) {
    SqlKind.postgres => const PostgresDialect(),
    SqlKind.mysql => const MysqlDialect(),
    SqlKind.mssql => const MssqlDialect(),
  };

  SqlKind get kind;

  /// Name in Anführungszeichen – nur Namen aus [sqlIdentifiers], sonst ein Fehler.
  String q(String name) {
    if (!sqlIdentifiers.contains(name)) throw ArgumentError.value(name, 'name', 'kein bekannter Tabellen-/Spaltenname');
    return quote(name);
  }

  String quote(String name);

  /// Platzhalter Nummer [i] (ab 0).
  String ph(int i);

  /// Platzhalter für einen Zeitpunkt, mit dem `synced_at` verglichen wird.
  String tsPh(int i) => ph(i);

  /// Der Wert zu [tsPh] (aus ISO-Text in UTC).
  Object tsValue(String iso);

  /// Jetzt nach der Uhr des Servers (UTC).
  String get now;

  /// `synced_at` als Text „YYYY-MM-DD HH:MM:SS.ffffff“ (UTC) – siehe [syncedAtToIso].
  String syncedAtText();

  /// Datentyp für Text in Schlüsseln (muss bei MySQL/SQL Server eine feste Länge haben).
  String get keyText;

  /// Datentyp für sonstigen Text.
  String get text;

  String get integer => 'BIGINT';

  /// Wahrheitswerte stehen als 0/1 (wie in der lokalen Datenbank) – überall gleich.
  String get boolean => 'SMALLINT';

  /// Datentyp für `synced_at` (Server-Zeit mit Mikrosekunden).
  String get timestamp;

  String typeOf(TableSpec t, String column) {
    final sqlite = t.columns[column]!;
    final base = t.bools.contains(column)
        ? boolean
        : sqlite.startsWith('INTEGER')
        ? integer
        : t.keys.contains(column)
        ? keyText
        : text;
    return sqlite.contains('NOT NULL') ? '$base NOT NULL' : base;
  }

  String _columnDefs(TableSpec t) => [
    for (final c in t.columns.keys) '${q(c)} ${typeOf(t, c)}',
    '${q(syncedAtColumn)} $timestamp NOT NULL',
  ].join(', ');

  String _keyList(TableSpec t) => t.keys.map(q).join(', ');

  /// Legt [t] samt Index an, wenn es sie noch nicht gibt – beliebig oft ausführbar.
  List<String> createTable(TableSpec t);

  /// Alles, was die App beim Einrichten anlegt, der Reihe nach.
  List<String> setupStatements() => [for (final t in sqlTables) ...createTable(t)];

  /// Die Spalten von [t] samt `synced_at` als Text.
  String selectList(TableSpec t) =>
      [for (final c in t.columns.keys) q(c), '${syncedAtText()} AS ${q(syncedAtColumn)}'].join(', ');

  /// Zeilen ab einem Zeitpunkt ([since] = Platzhalter 0), nach `synced_at`, höchstens [limit].
  ///
  /// Mit [after]: nur Zeilen nach (`synced_at`, Schlüssel) – Platzhalter 0 und 1 der Zeitpunkt,
  /// dann je Schlüssel einer (bzw. bei zwei Schlüsseln: erster, erster, zweiter), siehe
  /// [sinceParams]. Sortiert wird nach `synced_at` und den Schlüsseln.
  String selectSince(TableSpec t, {required bool since, bool after = false, required int limit});

  /// Die Bedingung zu [selectSince].
  String _sinceWhere(TableSpec t, {required bool since, required bool after}) {
    if (!since) return '';
    final s = q(syncedAtColumn);
    if (!after) return ' WHERE $s >= ${tsPh(0)}';
    var i = 2;
    String keys(int k) {
      final c = q(t.keys[k]);
      if (k == t.keys.length - 1) return '$c > ${ph(i++)}';
      final gt = '$c > ${ph(i++)}', eq = '$c = ${ph(i++)}';
      return '($gt OR ($eq AND ${keys(k + 1)}))';
    }

    return ' WHERE ($s > ${tsPh(0)} OR ($s = ${tsPh(1)} AND ${keys(0)}))';
  }

  String _sinceOrder(TableSpec t) => ' ORDER BY ${[syncedAtColumn, ...t.keys].map(q).join(', ')}';

  /// Die Werte zu den Platzhaltern von [selectSince] mit [after].
  List<Object?> sinceParams(TableSpec t, String since, List<Object?> after) => [
    tsValue(since),
    tsValue(since),
    for (var k = 0; k < t.keys.length; k++) ...[after[k], if (k < t.keys.length - 1) after[k]],
  ];

  /// Zeilen, deren [column] einen von [n] Werten hat (Platzhalter 0 … n-1).
  String selectIn(TableSpec t, String column, int n) =>
      'SELECT ${selectList(t)} FROM ${q(t.name)} WHERE ${q(column)} IN (${[for (var i = 0; i < n; i++) ph(i)].join(', ')})';

  /// Die Zeile mit den Schlüsseln (Platzhalter der Reihe nach) lesen und bis zum Ende der
  /// Transaktion für andere sperren.
  String selectForUpdate(TableSpec t);

  String _keyWhere(TableSpec t, int from) =>
      [for (final (i, k) in t.keys.indexed) '${q(k)} = ${ph(from + i)}'].join(' AND ');

  /// Neue Zeile: alle Spalten der Reihe nach, `synced_at` setzt der Server.
  String insert(TableSpec t) {
    final cols = t.columns.keys.toList();
    return 'INSERT INTO ${q(t.name)} (${[...cols.map(q), q(syncedAtColumn)].join(', ')}) '
        'VALUES (${[for (var i = 0; i < cols.length; i++) ph(i), now].join(', ')})';
  }

  /// Vorhandene Zeile: alle Spalten außer den Schlüsseln der Reihe nach, dann die Schlüssel.
  String update(TableSpec t) {
    final cols = t.columns.keys.where((c) => !t.keys.contains(c)).toList();
    final set = [for (final (i, c) in cols.indexed) '${q(c)} = ${ph(i)}', '${q(syncedAtColumn)} = $now'].join(', ');
    return 'UPDATE ${q(t.name)} SET $set WHERE ${_keyWhere(t, cols.length)}';
  }

  /// Das ganze Skript zum Einfügen im SQL-Werkzeug (`sql/*.sql`).
  String script() {
    final head = [
      '-- ToDo Planer: Tabellen für den Abgleich mit einer eigenen ${kind.label}-Datenbank.',
      '-- Legt die App beim Einrichten („Verbindung testen“) auch selbst an. Beliebig oft ausführbar.',
      '-- Erzeugt aus lib/data/sql/sql_dialect.dart – nicht von Hand ändern (test/sql_dialect_test.dart prüft das).',
    ];
    return '${head.join('\n')}\n\n${setupStatements().map((s) => '$s;').join('\n\n')}\n';
  }
}

class PostgresDialect extends SqlDialect {
  const PostgresDialect();

  @override
  SqlKind get kind => SqlKind.postgres;

  @override
  String quote(String name) => '"$name"';

  @override
  String ph(int i) => '@p$i';

  /// Der Treiber schickt einen `DateTime` als `timestamptz`.
  @override
  Object tsValue(String iso) => DateTime.parse(iso).toUtc();

  @override
  String get now => 'now()';

  @override
  String syncedAtText() => "to_char(${q(syncedAtColumn)} AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS.US')";

  @override
  String get keyText => 'TEXT';

  @override
  String get text => 'TEXT';

  @override
  String get timestamp => 'TIMESTAMPTZ';

  @override
  List<String> createTable(TableSpec t) => [
    'CREATE TABLE IF NOT EXISTS ${q(t.name)} (${_columnDefs(t)}, PRIMARY KEY (${_keyList(t)}))',
    'CREATE INDEX IF NOT EXISTS ${q(syncedAtIndex(t))} ON ${q(t.name)} (${q(syncedAtColumn)})',
  ];

  @override
  String selectSince(TableSpec t, {required bool since, bool after = false, required int limit}) =>
      'SELECT ${selectList(t)} FROM ${q(t.name)}'
      '${_sinceWhere(t, since: since, after: after)}${_sinceOrder(t)} LIMIT $limit';

  @override
  String selectForUpdate(TableSpec t) =>
      'SELECT ${t.columns.keys.map(q).join(', ')} FROM ${q(t.name)} WHERE ${_keyWhere(t, 0)} FOR UPDATE';
}

class MysqlDialect extends SqlDialect {
  const MysqlDialect();

  @override
  SqlKind get kind => SqlKind.mysql;

  @override
  String quote(String name) => '`$name`';

  /// Echte Prepared Statements: `?` der Reihe nach.
  @override
  String ph(int i) => '?';

  @override
  String tsPh(int i) => 'CAST(? AS DATETIME(6))';

  @override
  Object tsValue(String iso) => isoToSqlText(iso);

  @override
  String get now => 'UTC_TIMESTAMP(6)';

  @override
  String syncedAtText() => "DATE_FORMAT(${q(syncedAtColumn)}, '%Y-%m-%d %H:%i:%s.%f')";

  @override
  String get keyText => 'VARCHAR(100)';

  @override
  String get text => 'MEDIUMTEXT';

  @override
  String get timestamp => 'DATETIME(6)';

  /// MySQL kennt kein `CREATE INDEX IF NOT EXISTS` – der Index steht deshalb in der Tabelle.
  @override
  List<String> createTable(TableSpec t) => [
    'CREATE TABLE IF NOT EXISTS ${q(t.name)} (${_columnDefs(t)}, PRIMARY KEY (${_keyList(t)}), '
        'INDEX ${q(syncedAtIndex(t))} (${q(syncedAtColumn)})) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4',
  ];

  @override
  String selectSince(TableSpec t, {required bool since, bool after = false, required int limit}) =>
      'SELECT ${selectList(t)} FROM ${q(t.name)}'
      '${_sinceWhere(t, since: since, after: after)}${_sinceOrder(t)} LIMIT $limit';

  @override
  String selectForUpdate(TableSpec t) =>
      'SELECT ${t.columns.keys.map(q).join(', ')} FROM ${q(t.name)} WHERE ${_keyWhere(t, 0)} FOR UPDATE';
}

class MssqlDialect extends SqlDialect {
  const MssqlDialect();

  @override
  SqlKind get kind => SqlKind.mssql;

  @override
  String quote(String name) => '[$name]';

  @override
  String ph(int i) => '@p$i';

  @override
  String tsPh(int i) => 'CAST(${ph(i)} AS DATETIME2(6))';

  @override
  Object tsValue(String iso) => isoToSqlText(iso);

  @override
  String get now => 'SYSUTCDATETIME()';

  /// Stil 121: „yyyy-mm-dd hh:mi:ss.ffffff“ (bei `DATETIME2(6)` mit sechs Stellen).
  @override
  String syncedAtText() => 'CONVERT(VARCHAR(26), ${q(syncedAtColumn)}, 121)';

  @override
  String get keyText => 'NVARCHAR(100)';

  @override
  String get text => 'NVARCHAR(MAX)';

  @override
  String get timestamp => 'DATETIME2(6)';

  /// Name als Text für `OBJECT_ID` und `sys.indexes` (nur bekannte Namen).
  String _lit(String name) {
    q(name); // prüft den Namen
    return "N'$name'";
  }

  @override
  List<String> createTable(TableSpec t) => [
    'IF OBJECT_ID(${_lit(t.name)}, N\'U\') IS NULL '
        'CREATE TABLE ${q(t.name)} (${_columnDefs(t)}, PRIMARY KEY (${_keyList(t)}))',
    'IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = ${_lit(syncedAtIndex(t))} '
        'AND object_id = OBJECT_ID(${_lit(t.name)})) '
        'CREATE INDEX ${q(syncedAtIndex(t))} ON ${q(t.name)} (${q(syncedAtColumn)})',
  ];

  @override
  String selectSince(TableSpec t, {required bool since, bool after = false, required int limit}) =>
      'SELECT TOP ($limit) ${selectList(t)} FROM ${q(t.name)}'
      '${_sinceWhere(t, since: since, after: after)}${_sinceOrder(t)}';

  @override
  String selectForUpdate(TableSpec t) =>
      'SELECT ${t.columns.keys.map(q).join(', ')} FROM ${q(t.name)} WITH (UPDLOCK, ROWLOCK) WHERE ${_keyWhere(t, 0)}';
}

/// ISO-Zeitpunkt → „YYYY-MM-DD HH:MM:SS.ffffff“ in UTC (so vergleichen MySQL und SQL Server).
String isoToSqlText(String iso) {
  final d = DateTime.parse(iso).toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  final frac = (d.millisecond * 1000 + d.microsecond).toString().padLeft(6, '0');
  return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)} '
      '${two(d.hour)}:${two(d.minute)}:${two(d.second)}.$frac';
}

/// „YYYY-MM-DD HH:MM:SS[.f…]“ (UTC, von [SqlDialect.syncedAtText]) → ISO-Text wie aus Supabase.
String syncedAtToIso(Object? v) {
  if (v is DateTime) return v.toUtc().toIso8601String();
  final s = '$v'.trim().replaceFirst(' ', 'T');
  final d = DateTime.parse(RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(s) ? s : '${s}Z');
  return d.toUtc().toIso8601String();
}
