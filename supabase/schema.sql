-- Todo-Liste: Datenbankschema für Supabase
-- Im Supabase-Dashboard unter "SQL Editor" komplett einfügen und auf "Run" klicken.
-- Das Skript kann gefahrlos mehrfach ausgeführt werden.
--
-- Die Tabellen haben (Ausnahmen siehe unten):
--   user_id    – wem die Zeile gehört (wird automatisch auf den angemeldeten User gesetzt)
--   updated_at – Zeitpunkt der letzten Änderung am Gerät
--   field_times – wann welches Feld zuletzt geändert wurde (JSON, z. B. {"title": "…", "due": "…"}).
--                 Damit gewinnt bei Konflikten je Feld der neuere Wert statt der ganzen Zeile.
--   synced_at  – wann die Zeile beim Server angekommen ist (die App lädt nur Neues herunter)
--   deleted    – "Grabstein": gelöschte Einträge bleiben als Zeile mit deleted = true stehen, damit
--                andere Geräte es erfahren. Sie werden nicht automatisch entfernt, weder hier noch am Gerät.
-- Ausnahmen: habit_logs und settings haben weder field_times noch deleted – dort gewinnt die
-- ganze Zeile mit dem neueren updated_at; bei habit_logs ersetzt done = false das Löschen.
-- settings hat keine id, sondern eine Zeile je user_id.
-- Row Level Security: jeder sieht und ändert nur seine eigenen Zeilen.

-- 1) Tabellen -----------------------------------------------------------------
-- Row Level Security direkt nach jedem „create table“: Bricht das Skript später ab oder läuft
-- es nicht als eine Transaktion, steht trotzdem keine Tabelle ohne RLS da.

create table if not exists public.categories (
  id          uuid        primary key,
  user_id     uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  name        text        not null check (char_length(name) between 1 and 300),
  color       text        not null check (color ~ '^#[0-9A-Fa-f]{6}$'),
  offset_days smallint    not null default 0 check (offset_days between 0 and 30),
  position    integer     not null default 0,
  updated_at  timestamptz not null default now(),
  synced_at   timestamptz not null default now(),
  deleted     boolean     not null default false
);
alter table public.categories enable row level security;

create table if not exists public.tasks (
  id          uuid        primary key,
  user_id     uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  title       text        not null check (char_length(title) between 1 and 2000),
  category_id uuid        not null,
  due_date    date        not null,
  due_time    time,
  done        boolean     not null default false,
  done_at     timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  synced_at   timestamptz not null default now(),
  deleted     boolean     not null default false
);
alter table public.tasks enable row level security;

create table if not exists public.subtasks (
  id          uuid        primary key,
  user_id     uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  task_id     uuid        not null,
  title       text        not null check (char_length(title) between 1 and 1200),
  done        boolean     not null default false,
  position    integer     not null default 0,
  updated_at  timestamptz not null default now(),
  synced_at   timestamptz not null default now(),
  deleted     boolean     not null default false
);
alter table public.subtasks enable row level security;

create table if not exists public.habits (
  id          uuid        primary key,
  user_id     uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  name        text        not null check (char_length(name) between 1 and 400),
  color       text        not null check (color ~ '^#[0-9A-Fa-f]{6}$'),
  position    integer     not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  synced_at   timestamptz not null default now(),
  deleted     boolean     not null default false
);
alter table public.habits enable row level security;

create table if not exists public.habit_logs (
  habit_id    uuid        not null,
  day         date        not null,
  user_id     uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  done        boolean     not null default true,
  updated_at  timestamptz not null default now(),
  synced_at   timestamptz not null default now(),
  primary key (habit_id, day)
);
alter table public.habit_logs enable row level security;

create table if not exists public.week_blocks (
  id          uuid        primary key,
  user_id     uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  name        text        not null check (char_length(name) between 1 and 600),
  color       text        not null check (color ~ '^#[0-9A-Fa-f]{6}$'),
  day         smallint    not null check (day between 0 and 6),
  start_min   smallint    not null check (start_min between 0 and 1439),
  end_min     smallint    not null check (end_min between 1 and 1440),
  repeat      boolean     not null default true,
  week_start  date,
  task_id     uuid,
  updated_at  timestamptz not null default now(),
  synced_at   timestamptz not null default now(),
  deleted     boolean     not null default false,
  check (end_min > start_min)
);
alter table public.week_blocks enable row level security;

create table if not exists public.board_columns (
  id           uuid        primary key,
  user_id      uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  name         text        not null check (char_length(name) between 1 and 300),
  color        text        not null check (color ~ '^#[0-9A-Fa-f]{6}$'),
  category_ids text        not null default '' check (char_length(category_ids) <= 20000),
  periods      text        not null default '' check (char_length(periods) <= 200),
  status       text        not null default 'all' check (status in ('all', 'open', 'done')),
  query        text        not null default '' check (char_length(query) <= 600),
  position     integer     not null default 0,
  field_times  jsonb,
  updated_at   timestamptz not null default now(),
  synced_at    timestamptz not null default now(),
  deleted      boolean     not null default false
);
alter table public.board_columns enable row level security;

create table if not exists public.settings (
  user_id     uuid        primary key default auth.uid() references auth.users (id) on delete cascade,
  lang        text        not null default 'de' check (lang in ('de', 'en', 'es', 'fr', 'it')),
  theme       text        not null default 'himmel',
  mode        text        not null default 'light' check (mode in ('light', 'dark', 'system')),
  raster      smallint    not null default 15 check (raster in (5, 15, 30)),
  day_start   smallint    not null default 6 check (day_start between 4 and 10),
  day_end     smallint    not null default 22 check (day_end between 16 and 24),
  remind      boolean     not null default true,
  updated_at  timestamptz not null default now(),
  synced_at   timestamptz not null default now()
);
alter table public.settings enable row level security;

-- Längen-Grenzen: Die App begrenzt auf sichtbare Zeichen (30, 200, …). Postgres zählt
-- Codepunkte, und ein sichtbares Zeichen kann beliebig viele haben (kein fester Faktor) –
-- daher hier das Zehnfache, und die App lässt beim Tippen nicht mehr Codepunkte zu
-- (CodePointLimit in lib/widgets/ui.dart). Auch für schon angelegte Datenbanken neu setzen:
alter table public.categories  drop constraint if exists categories_name_check;
alter table public.categories  add  constraint categories_name_check  check (char_length(name) between 1 and 300);
alter table public.tasks       drop constraint if exists tasks_title_check;
alter table public.tasks       add  constraint tasks_title_check       check (char_length(title) between 1 and 2000);
alter table public.subtasks    drop constraint if exists subtasks_title_check;
alter table public.subtasks    add  constraint subtasks_title_check    check (char_length(title) between 1 and 1200);
alter table public.habits      drop constraint if exists habits_name_check;
alter table public.habits      add  constraint habits_name_check      check (char_length(name) between 1 and 400);
alter table public.week_blocks drop constraint if exists week_blocks_name_check;
alter table public.week_blocks add  constraint week_blocks_name_check check (char_length(name) between 1 and 600);

-- Spalten, die später dazugekommen sind (für schon angelegte Datenbanken):
alter table public.tasks add column if not exists notes text not null default '';
alter table public.tasks drop constraint if exists tasks_notes_check;
alter table public.tasks add  constraint tasks_notes_check check (char_length(notes) <= 20000);
alter table public.categories add column if not exists list_from text not null default 'always';
alter table public.categories drop constraint if exists categories_list_from_check;
alter table public.categories add  constraint categories_list_from_check
  check (list_from in ('always', 'week', 'tomorrow', 'today', 'never'));

-- Sprachen Spanisch, Französisch und Italienisch (seit 1.7.0):
alter table public.settings drop constraint if exists settings_lang_check;
alter table public.settings add  constraint settings_lang_check check (lang in ('de', 'en', 'es', 'fr', 'it'));

alter table public.categories  add column if not exists field_times jsonb;
alter table public.tasks       add column if not exists field_times jsonb;
alter table public.subtasks    add column if not exists field_times jsonb;
alter table public.habits      add column if not exists field_times jsonb;
alter table public.week_blocks add column if not exists field_times jsonb;

-- Benachrichtigung: so viele Minuten vorher (0 = zum Zeitpunkt, -1 = keine):
alter table public.tasks       add column if not exists remind_min smallint not null default 0;
alter table public.tasks       drop constraint if exists tasks_remind_min_check;
alter table public.tasks       add  constraint tasks_remind_min_check       check (remind_min between -1 and 10080);
alter table public.week_blocks add column if not exists remind_min smallint not null default -1;
alter table public.week_blocks drop constraint if exists week_blocks_remind_min_check;
alter table public.week_blocks add  constraint week_blocks_remind_min_check check (remind_min between -1 and 10080);
-- Voreinstellung der Kategorie für neue Aufgaben (wie bei Aufgaben):
alter table public.categories  add column if not exists remind_min smallint not null default 0;
alter table public.categories  drop constraint if exists categories_remind_min_check;
alter table public.categories  add  constraint categories_remind_min_check  check (remind_min between -1 and 10080);

-- Die Aufgabe, aus der ein Block entstanden ist (ohne Fremdschlüssel: sie kann gelöscht sein).
alter table public.week_blocks add column if not exists task_id uuid;

-- Wiederholung einer Aufgabe; leer = nie gewählt (dann zählt der Titel, z. B. „Geburtstag“ → jährlich).
alter table public.tasks       add column if not exists recurrence text;
alter table public.tasks       drop constraint if exists tasks_recurrence_check;
alter table public.tasks       add  constraint tasks_recurrence_check       check (recurrence in ('none', 'daily', 'weekly', 'monthly', 'yearly'));

-- 2) Sync-Regeln: je Feld gewinnt der neuere Wert, synced_at setzt der Server ---
--
-- Ändern zwei Geräte dieselbe Zeile (z. B. offline am Handy den Titel, am PC das Datum),
-- sollen beide Änderungen gelten. Dafür schickt die App in field_times je Feld-Gruppe den
-- Zeitpunkt der letzten Änderung mit. Der Trigger vergleicht je Gruppe alt und neu und
-- behält den neueren Wert. Welche Spalten eine Gruppe bilden, steht unten beim Anlegen der
-- Trigger (Datum und Uhrzeit gehören zusammen, ebenso "erledigt" und "erledigt am").
--
-- Dieselbe Regel steht in der App in lib/data/field_merge.dart – beide Stellen gemeinsam ändern.
--
-- Zeilen ohne brauchbare Zeitstempel werden wie früher behandelt: Die ganze Zeile mit dem
-- neueren updated_at gewinnt. Das betrifft alte Zeilen, Tabellen ohne Gruppen (habit_logs,
-- settings) und ältere App-Versionen. Die kennen field_times nicht und ändern nur updated_at –
-- daran erkennt der Trigger sie: Brauchbar sind Zeitstempel nur, wenn der jüngste genau
-- updated_at ist.

-- Die Zeitstempel einer Zeile als JSON – oder null, wenn sie nicht brauchbar sind.
create or replace function public.sync_field_times(times jsonb, updated_at timestamptz)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  latest timestamptz;
begin
  if times is null or jsonb_typeof(times) <> 'object' or times = '{}'::jsonb or updated_at is null then
    return null;
  end if;
  -- Dieselbe Regel wie validFieldTimes in der App: nur Zeitpunkte als Text mit Zeitzone
  -- (ISO 8601). Der Cast allein nähme auch null, Zahlen, Zeiten ohne Zone und Wörter wie
  -- now, today oder infinity an.
  if exists (
    select 1 from jsonb_each(times)
    where jsonb_typeof(value) <> 'string'
       or value #>> '{}' !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}(:?\d{2})?)$'
  ) then
    return null;
  end if;
  select max(value::timestamptz) into latest from jsonb_each_text(times);
  if latest is distinct from updated_at then
    return null;
  end if;
  return times;
exception when data_exception then
  -- Unlesbarer Inhalt (Klasse 22: kein Datum, Überlauf, unbekannte Zeitzone): wie eine Zeile ohne
  -- Zeitstempel behandeln. Andere Fehler bleiben sichtbar.
  return null;
end;
$$;

create or replace function public.sync_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  -- Feld-Gruppen dieser Tabelle: {"gruppe": ["spalte", ...]}; ohne Angabe gilt die ganze Zeile
  grps      jsonb := case when tg_nargs > 0 then tg_argv[0]::jsonb end;
  new_times jsonb;
  old_times jsonb;
  old_row   jsonb;
  grp       text;
  cols      jsonb;
  col       text;
  new_at    timestamptz;
  old_at    timestamptz;
  keep      jsonb := '{}'::jsonb;  -- Spalten, die ihren alten Wert behalten
  times     jsonb := '{}'::jsonb;  -- Zeitstempel der zusammengeführten Zeile
  won       boolean := false;
begin
  if tg_op = 'UPDATE' then
    -- Eine Zeile kann nie einem anderen User "geschenkt" werden
    new.user_id := old.user_id;
    if grps is not null then
      old_row   := to_jsonb(old);
      new_times := public.sync_field_times(to_jsonb(new) -> 'field_times', new.updated_at);
      old_times := public.sync_field_times(old_row -> 'field_times', old.updated_at);
    end if;
    if new_times is null or old_times is null then
      -- Wie früher: Ein älterer Stand darf einen neueren nicht überschreiben
      if new.updated_at < old.updated_at then
        return null;
      end if;
      -- Derselbe Stand noch einmal, aber ohne Zeitstempel je Feld (ältere App-Version):
      -- nichts ändern, sonst gingen die vorhandenen Zeitstempel verloren
      if grps is not null and new_times is null and new.updated_at = old.updated_at then
        return null;
      end if;
      -- Die neue Zeile gilt als Ganzes. Passen ihre Zeitstempel nicht zu ihr (ältere
      -- App-Version), verfallen sie.
      if grps is not null and new_times is null then
        new := jsonb_populate_record(new, jsonb_build_object('field_times', null));
      end if;
    else
      -- Zeitstempel von Gruppen, die hier nicht stehen (neuere App-Version): je Schlüssel der
      -- neuere. Sonst ginge der Stempel verloren, und der jüngste wäre nicht mehr updated_at.
      for grp in select key from jsonb_each(old_times) union select key from jsonb_each(new_times) loop
        if not grps ? grp then
          times := times || jsonb_build_object(grp, greatest((old_times ->> grp)::timestamptz, (new_times ->> grp)::timestamptz));
        end if;
      end loop;
      -- Je Gruppe gewinnt der neuere Wert
      for grp, cols in select key, value from jsonb_each(grps) loop
        -- Fehlt die Gruppe in den mitgeschickten Zeitstempeln, kennt der Absender sie nicht
        -- (ältere App-Version): Sie gilt als nicht geändert und behält ihren Wert.
        new_at := (new_times ->> grp)::timestamptz;
        old_at := coalesce((old_times ->> grp)::timestamptz, old.updated_at);
        if new_at is not null and new_at > old_at then
          won   := true;
          times := times || jsonb_build_object(grp, new_at);
        else
          times := times || jsonb_build_object(grp, old_at);
          for col in select jsonb_array_elements_text(cols) loop
            keep := keep || jsonb_build_object(col, old_row -> col);
          end loop;
        end if;
      end loop;
      -- Nichts Neueres dabei: Die Zeile bleibt, wie sie ist
      if not won then
        return null;
      end if;
      keep := keep || jsonb_build_object(
        'field_times', times,
        'updated_at', greatest(new.updated_at, old.updated_at)
      );
      new := jsonb_populate_record(new, keep);
    end if;
  elsif grps is not null
    and public.sync_field_times(to_jsonb(new) -> 'field_times', new.updated_at) is null then
    -- Neue Zeile: Unbrauchbare Zeitstempel verfallen wie beim Ändern.
    new := jsonb_populate_record(new, jsonb_build_object('field_times', null));
  end if;
  new.synced_at := now();
  return new;
end;
$$;

do $$
declare
  t text;
  -- Feld-Gruppen je Tabelle (dieselben wie in der App: lib/data/local_db.dart).
  -- Tabellen, die hier fehlen, gewinnen oder verlieren als ganze Zeile.
  field_groups constant jsonb := '{
    "categories":  {"name": ["name"], "color": ["color"], "offset": ["offset_days"], "list_from": ["list_from"], "remind": ["remind_min"], "position": ["position"], "deleted": ["deleted"]},
    "tasks":       {"title": ["title"], "notes": ["notes"], "category": ["category_id"], "due": ["due_date", "due_time"], "remind": ["remind_min"], "recurrence": ["recurrence"], "done": ["done", "done_at"], "deleted": ["deleted"]},
    "subtasks":    {"title": ["title"], "done": ["done"], "position": ["position"], "deleted": ["deleted"]},
    "habits":      {"name": ["name"], "color": ["color"], "position": ["position"], "deleted": ["deleted"]},
    "week_blocks": {"name": ["name"], "color": ["color"], "time": ["day", "start_min", "end_min", "repeat", "week_start"], "task": ["task_id"], "remind": ["remind_min"], "deleted": ["deleted"]},
    "board_columns": {"name": ["name"], "color": ["color"], "categories": ["category_ids"], "periods": ["periods"], "status": ["status"], "query": ["query"], "position": ["position"], "deleted": ["deleted"]}
  }';
begin
  foreach t in array array['categories', 'tasks', 'subtasks', 'habits', 'habit_logs', 'week_blocks', 'board_columns', 'settings'] loop
    execute format('drop trigger if exists %I on public.%I', t || '_sync_guard', t);
    if field_groups ? t then
      -- Schutzgrenze für die Zeitstempel je Feld (die App braucht nur wenige hundert Byte)
      execute format('alter table public.%I drop constraint if exists %I', t, t || '_field_times_check');
      execute format('alter table public.%I add constraint %I check (field_times is null or octet_length(field_times::text) <= 4000)', t, t || '_field_times_check');
      execute format('create trigger %I before insert or update on public.%I for each row execute function public.sync_guard(%L)', t || '_sync_guard', t, field_groups -> t);
    else
      execute format('create trigger %I before insert or update on public.%I for each row execute function public.sync_guard()', t || '_sync_guard', t);
    end if;
    execute format('create index if not exists %I on public.%I (user_id, synced_at)', t || '_user_synced_idx', t);

    -- 3) Row Level Security: nur eigene Zeilen
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t || '_select_own', t);
    execute format('create policy %I on public.%I for select to authenticated using ((select auth.uid()) = user_id)', t || '_select_own', t);
    execute format('drop policy if exists %I on public.%I', t || '_insert_own', t);
    execute format('create policy %I on public.%I for insert to authenticated with check ((select auth.uid()) = user_id)', t || '_insert_own', t);
    execute format('drop policy if exists %I on public.%I', t || '_update_own', t);
    execute format('create policy %I on public.%I for update to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id)', t || '_update_own', t);
    execute format('drop policy if exists %I on public.%I', t || '_delete_own', t);
    execute format('create policy %I on public.%I for delete to authenticated using ((select auth.uid()) = user_id)', t || '_delete_own', t);

    -- 3b) Zugriff über die API freigeben. Neuere Supabase-Projekte machen neue Tabellen nicht
    -- mehr von selbst sichtbar („permission denied“), ältere geben anon alle Rechte – die werden
    -- hier zuerst entzogen. Was jemand sieht, regeln weiter die Regeln oben: Angemeldete nur
    -- ihre eigenen Zeilen. Abgemeldete (anon) dürfen nur categories lesen (ohne Regel: keine
    -- Zeile) – damit prüft die App beim Einrichten, ob die Tabellen da sind. Ohne Recht kann
    -- anon auch keine Realtime-Meldungen der übrigen Tabellen abonnieren.
    execute format('revoke all on public.%I from anon', t);
    if t = 'categories' then
      execute format('grant select on public.%I to anon', t);
    end if;
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);

    -- 4) Realtime: andere Geräte bekommen Änderungen sofort mit
    --    (ohne die Publication, z. B. eigener Postgres, entfällt nur dieser Schritt)
    if exists (select 1 from pg_publication where pubname = 'supabase_realtime') and not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t
    ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end;
$$;

-- Die Trigger rufen diese Funktion als angemeldeter Nutzer auf. Das Standardrecht von public (und damit
-- anon über /rest/v1/rpc) wird entzogen; sync_guard() braucht als Trigger-Funktion gar kein Aufrufrecht.
revoke execute on function public.sync_field_times(jsonb, timestamptz) from public, anon;
revoke execute on function public.sync_guard() from public, anon;
grant execute on function public.sync_field_times(jsonb, timestamptz) to authenticated;

-- Supabase (PostgREST) neue Spalten sofort bekannt machen
notify pgrst, 'reload schema';
