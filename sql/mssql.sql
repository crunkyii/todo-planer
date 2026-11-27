-- ToDo Planer: Tabellen für den Abgleich mit einer eigenen SQL Server-Datenbank.
-- Legt die App beim Einrichten („Verbindung testen“) auch selbst an. Beliebig oft ausführbar.
-- Erzeugt aus lib/data/sql/sql_dialect.dart – nicht von Hand ändern (test/sql_dialect_test.dart prüft das).

IF OBJECT_ID(N'categories', N'U') IS NULL CREATE TABLE [categories] ([id] NVARCHAR(100) NOT NULL, [name] NVARCHAR(MAX) NOT NULL, [color] NVARCHAR(MAX) NOT NULL, [offset_days] BIGINT NOT NULL, [list_from] NVARCHAR(MAX), [remind_min] BIGINT, [position] BIGINT NOT NULL, [updated_at] NVARCHAR(MAX) NOT NULL, [deleted] SMALLINT NOT NULL, [field_times] NVARCHAR(MAX), [synced_at] DATETIME2(6) NOT NULL, PRIMARY KEY ([id]));

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'categories_synced_at' AND object_id = OBJECT_ID(N'categories')) CREATE INDEX [categories_synced_at] ON [categories] ([synced_at]);

IF OBJECT_ID(N'habits', N'U') IS NULL CREATE TABLE [habits] ([id] NVARCHAR(100) NOT NULL, [name] NVARCHAR(MAX) NOT NULL, [color] NVARCHAR(MAX) NOT NULL, [position] BIGINT NOT NULL, [created_at] NVARCHAR(MAX) NOT NULL, [updated_at] NVARCHAR(MAX) NOT NULL, [deleted] SMALLINT NOT NULL, [field_times] NVARCHAR(MAX), [synced_at] DATETIME2(6) NOT NULL, PRIMARY KEY ([id]));

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'habits_synced_at' AND object_id = OBJECT_ID(N'habits')) CREATE INDEX [habits_synced_at] ON [habits] ([synced_at]);

IF OBJECT_ID(N'tasks', N'U') IS NULL CREATE TABLE [tasks] ([id] NVARCHAR(100) NOT NULL, [title] NVARCHAR(MAX) NOT NULL, [notes] NVARCHAR(MAX), [category_id] NVARCHAR(MAX) NOT NULL, [due_date] NVARCHAR(MAX) NOT NULL, [due_time] NVARCHAR(MAX), [remind_min] BIGINT, [recurrence] NVARCHAR(MAX), [done] SMALLINT NOT NULL, [done_at] NVARCHAR(MAX), [created_at] NVARCHAR(MAX) NOT NULL, [updated_at] NVARCHAR(MAX) NOT NULL, [deleted] SMALLINT NOT NULL, [field_times] NVARCHAR(MAX), [synced_at] DATETIME2(6) NOT NULL, PRIMARY KEY ([id]));

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'tasks_synced_at' AND object_id = OBJECT_ID(N'tasks')) CREATE INDEX [tasks_synced_at] ON [tasks] ([synced_at]);

IF OBJECT_ID(N'subtasks', N'U') IS NULL CREATE TABLE [subtasks] ([id] NVARCHAR(100) NOT NULL, [task_id] NVARCHAR(MAX) NOT NULL, [title] NVARCHAR(MAX) NOT NULL, [done] SMALLINT NOT NULL, [position] BIGINT NOT NULL, [updated_at] NVARCHAR(MAX) NOT NULL, [deleted] SMALLINT NOT NULL, [field_times] NVARCHAR(MAX), [synced_at] DATETIME2(6) NOT NULL, PRIMARY KEY ([id]));

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'subtasks_synced_at' AND object_id = OBJECT_ID(N'subtasks')) CREATE INDEX [subtasks_synced_at] ON [subtasks] ([synced_at]);

IF OBJECT_ID(N'habit_logs', N'U') IS NULL CREATE TABLE [habit_logs] ([habit_id] NVARCHAR(100) NOT NULL, [day] NVARCHAR(100) NOT NULL, [done] SMALLINT NOT NULL, [updated_at] NVARCHAR(MAX) NOT NULL, [synced_at] DATETIME2(6) NOT NULL, PRIMARY KEY ([habit_id], [day]));

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'habit_logs_synced_at' AND object_id = OBJECT_ID(N'habit_logs')) CREATE INDEX [habit_logs_synced_at] ON [habit_logs] ([synced_at]);

IF OBJECT_ID(N'week_blocks', N'U') IS NULL CREATE TABLE [week_blocks] ([id] NVARCHAR(100) NOT NULL, [name] NVARCHAR(MAX) NOT NULL, [color] NVARCHAR(MAX) NOT NULL, [day] BIGINT NOT NULL, [start_min] BIGINT NOT NULL, [end_min] BIGINT NOT NULL, [repeat] SMALLINT NOT NULL, [week_start] NVARCHAR(MAX), [task_id] NVARCHAR(MAX), [remind_min] BIGINT, [updated_at] NVARCHAR(MAX) NOT NULL, [deleted] SMALLINT NOT NULL, [field_times] NVARCHAR(MAX), [synced_at] DATETIME2(6) NOT NULL, PRIMARY KEY ([id]));

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'week_blocks_synced_at' AND object_id = OBJECT_ID(N'week_blocks')) CREATE INDEX [week_blocks_synced_at] ON [week_blocks] ([synced_at]);

IF OBJECT_ID(N'board_columns', N'U') IS NULL CREATE TABLE [board_columns] ([id] NVARCHAR(100) NOT NULL, [name] NVARCHAR(MAX) NOT NULL, [color] NVARCHAR(MAX) NOT NULL, [category_ids] NVARCHAR(MAX) NOT NULL, [periods] NVARCHAR(MAX) NOT NULL, [status] NVARCHAR(MAX) NOT NULL, [query] NVARCHAR(MAX) NOT NULL, [position] BIGINT NOT NULL, [updated_at] NVARCHAR(MAX) NOT NULL, [deleted] SMALLINT NOT NULL, [field_times] NVARCHAR(MAX), [synced_at] DATETIME2(6) NOT NULL, PRIMARY KEY ([id]));

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'board_columns_synced_at' AND object_id = OBJECT_ID(N'board_columns')) CREATE INDEX [board_columns_synced_at] ON [board_columns] ([synced_at]);

IF OBJECT_ID(N'settings', N'U') IS NULL CREATE TABLE [settings] ([id] BIGINT NOT NULL, [lang] NVARCHAR(MAX) NOT NULL, [theme] NVARCHAR(MAX) NOT NULL, [mode] NVARCHAR(MAX) NOT NULL, [raster] BIGINT NOT NULL, [day_start] BIGINT NOT NULL, [day_end] BIGINT NOT NULL, [remind] SMALLINT NOT NULL, [updated_at] NVARCHAR(MAX) NOT NULL, [synced_at] DATETIME2(6) NOT NULL, PRIMARY KEY ([id]));

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'settings_synced_at' AND object_id = OBJECT_ID(N'settings')) CREATE INDEX [settings_synced_at] ON [settings] ([synced_at]);
