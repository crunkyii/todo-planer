-- ToDo Planer: Tabellen für den Abgleich mit einer eigenen PostgreSQL-Datenbank.
-- Legt die App beim Einrichten („Verbindung testen“) auch selbst an. Beliebig oft ausführbar.
-- Erzeugt aus lib/data/sql/sql_dialect.dart – nicht von Hand ändern (test/sql_dialect_test.dart prüft das).

CREATE TABLE IF NOT EXISTS "categories" ("id" TEXT NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL, "offset_days" BIGINT NOT NULL, "list_from" TEXT, "remind_min" BIGINT, "position" BIGINT NOT NULL, "updated_at" TEXT NOT NULL, "deleted" SMALLINT NOT NULL, "field_times" TEXT, "synced_at" TIMESTAMPTZ NOT NULL, PRIMARY KEY ("id"));

CREATE INDEX IF NOT EXISTS "categories_synced_at" ON "categories" ("synced_at");

CREATE TABLE IF NOT EXISTS "habits" ("id" TEXT NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL, "position" BIGINT NOT NULL, "created_at" TEXT NOT NULL, "updated_at" TEXT NOT NULL, "deleted" SMALLINT NOT NULL, "field_times" TEXT, "synced_at" TIMESTAMPTZ NOT NULL, PRIMARY KEY ("id"));

CREATE INDEX IF NOT EXISTS "habits_synced_at" ON "habits" ("synced_at");

CREATE TABLE IF NOT EXISTS "tasks" ("id" TEXT NOT NULL, "title" TEXT NOT NULL, "notes" TEXT, "category_id" TEXT NOT NULL, "due_date" TEXT NOT NULL, "due_time" TEXT, "remind_min" BIGINT, "recurrence" TEXT, "done" SMALLINT NOT NULL, "done_at" TEXT, "created_at" TEXT NOT NULL, "updated_at" TEXT NOT NULL, "deleted" SMALLINT NOT NULL, "field_times" TEXT, "synced_at" TIMESTAMPTZ NOT NULL, PRIMARY KEY ("id"));

CREATE INDEX IF NOT EXISTS "tasks_synced_at" ON "tasks" ("synced_at");

CREATE TABLE IF NOT EXISTS "subtasks" ("id" TEXT NOT NULL, "task_id" TEXT NOT NULL, "title" TEXT NOT NULL, "done" SMALLINT NOT NULL, "position" BIGINT NOT NULL, "updated_at" TEXT NOT NULL, "deleted" SMALLINT NOT NULL, "field_times" TEXT, "synced_at" TIMESTAMPTZ NOT NULL, PRIMARY KEY ("id"));

CREATE INDEX IF NOT EXISTS "subtasks_synced_at" ON "subtasks" ("synced_at");

CREATE TABLE IF NOT EXISTS "habit_logs" ("habit_id" TEXT NOT NULL, "day" TEXT NOT NULL, "done" SMALLINT NOT NULL, "updated_at" TEXT NOT NULL, "synced_at" TIMESTAMPTZ NOT NULL, PRIMARY KEY ("habit_id", "day"));

CREATE INDEX IF NOT EXISTS "habit_logs_synced_at" ON "habit_logs" ("synced_at");

CREATE TABLE IF NOT EXISTS "week_blocks" ("id" TEXT NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL, "day" BIGINT NOT NULL, "start_min" BIGINT NOT NULL, "end_min" BIGINT NOT NULL, "repeat" SMALLINT NOT NULL, "week_start" TEXT, "task_id" TEXT, "remind_min" BIGINT, "updated_at" TEXT NOT NULL, "deleted" SMALLINT NOT NULL, "field_times" TEXT, "synced_at" TIMESTAMPTZ NOT NULL, PRIMARY KEY ("id"));

CREATE INDEX IF NOT EXISTS "week_blocks_synced_at" ON "week_blocks" ("synced_at");

CREATE TABLE IF NOT EXISTS "board_columns" ("id" TEXT NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL, "category_ids" TEXT NOT NULL, "periods" TEXT NOT NULL, "status" TEXT NOT NULL, "query" TEXT NOT NULL, "position" BIGINT NOT NULL, "updated_at" TEXT NOT NULL, "deleted" SMALLINT NOT NULL, "field_times" TEXT, "synced_at" TIMESTAMPTZ NOT NULL, PRIMARY KEY ("id"));

CREATE INDEX IF NOT EXISTS "board_columns_synced_at" ON "board_columns" ("synced_at");

CREATE TABLE IF NOT EXISTS "settings" ("id" BIGINT NOT NULL, "lang" TEXT NOT NULL, "theme" TEXT NOT NULL, "mode" TEXT NOT NULL, "raster" BIGINT NOT NULL, "day_start" BIGINT NOT NULL, "day_end" BIGINT NOT NULL, "remind" SMALLINT NOT NULL, "updated_at" TEXT NOT NULL, "synced_at" TIMESTAMPTZ NOT NULL, PRIMARY KEY ("id"));

CREATE INDEX IF NOT EXISTS "settings_synced_at" ON "settings" ("synced_at");
