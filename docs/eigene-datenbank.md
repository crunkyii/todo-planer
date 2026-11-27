# Eigene SQL-Datenbank

Neben „Nur auf diesem Gerät“ und Supabase kann die App mit einer **eigenen SQL-Datenbank**
abgleichen: **PostgreSQL**, **MySQL/MariaDB** oder **SQL Server**. Die App verbindet sich direkt
(reines Dart, auf Windows, Android und Linux gleich) und gleicht genauso ab wie mit Supabase:
Änderungen liegen zuerst am Gerät, gehen hoch, sobald der Server erreichbar ist, und zwei Geräte
führen feldweise zusammen (`lib/data/field_merge.dart`).

## Einrichten

1. Datenbank und einen eigenen Benutzer nur für die App anlegen (siehe unten je System).
2. In der App: *Konto erstellen* bzw. *Optionen → Andere Datenbank verbinden* → **Eigene Datenbank**.
3. System wählen (der Standard-Port 5432 / 3306 / 1433 wird eingetragen), Server, Datenbank,
   Benutzer und Passwort eingeben.
4. **Verbindung testen** – legt dabei die Tabellen an (beliebig oft ausführbar). Danach **Verbinden**.

Die Tabellen legt die App selbst an (`create table if not exists` bzw. bei SQL Server
`IF OBJECT_ID(...) IS NULL`, jeweils mit Index auf `synced_at`). Wer sie lieber selbst anlegt,
findet dieselben Anweisungen in [`sql/postgres.sql`](../sql/postgres.sql),
[`sql/mysql.sql`](../sql/mysql.sql) und [`sql/mssql.sql`](../sql/mssql.sql). Die Dateien werden
aus `lib/data/sql/sql_dialect.dart` erzeugt; `test/sql_dialect_test.dart` prüft, dass sie zum
App-Text passen (neu schreiben: `UPDATE_SQL=1 flutter test test/sql_dialect_test.dart`).

### Rechte des Datenbank-Benutzers

Die App braucht: Tabellen und Indizes **anlegen**, Zeilen **lesen**, **einfügen** und **ändern**.
Löschen braucht sie nicht – Gelöschtes bleibt als Zeile mit `deleted = 1`.

**PostgreSQL**

```sql
CREATE USER todo_app WITH PASSWORD '…';
CREATE DATABASE todo OWNER todo_app;   -- als Besitzer darf er im Schema public Tabellen anlegen
```

Ohne eigene Datenbank: `GRANT CONNECT ON DATABASE … TO todo_app; GRANT USAGE, CREATE ON SCHEMA public TO todo_app;`.

**MySQL / MariaDB**

```sql
CREATE DATABASE todo CHARACTER SET utf8mb4;
CREATE USER 'todo_app'@'%' IDENTIFIED BY '…' REQUIRE SSL;
GRANT CREATE, INDEX, SELECT, INSERT, UPDATE ON todo.* TO 'todo_app'@'%';
```

**SQL Server**

```sql
CREATE LOGIN todo_app WITH PASSWORD = '…';
USE todo;
CREATE USER todo_app FOR LOGIN todo_app WITH DEFAULT_SCHEMA = dbo;
GRANT CREATE TABLE TO todo_app;
GRANT ALTER, SELECT, INSERT, UPDATE ON SCHEMA::dbo TO todo_app;
```

## Wie abgeglichen wird

- **Ein Konto = ein Datenbank-Benutzer.** Die Datenbank gehört einer Person. Deshalb gibt es in
  den SQL-Tabellen keine `user_id` (in Supabase trennt sie die Konten per RLS); die Einstellungen
  stehen in `settings` als eine Zeile mit `id = 1`. Wer auf die Datenbank zugreifen darf, sieht alles.
- **Zusammenführen ohne Trigger.** Je hochgeladene Zeile liest die App in einer Transaktion die
  vorhandene Zeile sperrend (`FOR UPDATE`, bei SQL Server `WITH (UPDLOCK, ROWLOCK)`), führt mit
  derselben Regel wie `sync_guard` in `supabase/schema.sql` zusammen (`lib/data/sql/sql_merge.dart`:
  ein älterer Stand überschreibt nie einen neueren, je Feld-Gruppe gewinnt der neuere Wert) und
  schreibt. `synced_at` setzt die Uhr des Servers (`now()`, `UTC_TIMESTAMP(6)`, `SYSUTCDATETIME()`).
- **Nur Parameter.** Werte gehen nie in den SQL-Text, sondern als Parameter (bei MySQL als
  Prepared Statement). Tabellen- und Spaltennamen kommen nur aus der festen Liste der App.
- **Datentypen.** Wahrheitswerte stehen als `SMALLINT` 0/1, Zeitstempel der Zeilen und
  `field_times` als Text (wie in der lokalen Datenbank), `synced_at` als Zeitstempel mit Mikrosekunden.

## Sicherheit

- **TLS ist standardmäßig an und prüft das Zertifikat.** Selbst signierte Zertifikate werden
  abgelehnt; das Zertifikat muss zum eingegebenen Server passen. TLS abschalten geht nur mit
  sichtbarer Warnung im Formular – dann gehen Daten und Passwort unverschlüsselt durchs Netz.
- **Das Passwort liegt unverschlüsselt am Gerät** – wie der Supabase-Key in den Einstellungen der
  App (`lib/data/settings_store.dart`). Darum einen eigenen Benutzer nur mit den Rechten oben nehmen.
  Es steht nie im Log, in Fehlermeldungen oder Toasts; Meldungen des Servers werden in
  verständliche Texte übersetzt (`lib/services/error_messages.dart`), ohne ihren Wortlaut zu zeigen.
- **Abmelden** (Optionen) vergisst das Passwort. Server, Datenbank und Benutzer bleiben im
  Formular stehen; die Daten bleiben am Gerät.

## Grenzen

- **Kein Realtime.** Solange die App offen ist, sieht sie alle **30 Sekunden** und nach jeder
  eigenen Änderung nach. Änderungen von einem anderen Gerät kommen also mit bis zu einer halben
  Minute Verzögerung an.
- **Passwort unverschlüsselt am Gerät** (siehe oben).
- **Spätere neue Spalten** legt die App nicht nachträglich an (`create table if not exists`
  ändert bestehende Tabellen nicht). Bringt eine spätere Version neue Spalten, steht das in den
  Release-Notes samt `ALTER TABLE`.
- Wechsel zwischen Supabase, eigener Datenbank und „Nur auf diesem Gerät“ wie beim Kontowechsel:
  Gehören die Daten am Gerät zu einer anderen Datenbank, werden sie verworfen; Daten ohne Konto
  werden hochgeladen.

---

[← Zurück zum README](../README.md)
