import 'dart:convert';
import 'dart:math';

import 'package:cryptography/dart.dart';

import '../util/dates.dart';

/// Datenmodelle der App. Jedes Modell hat `toJson()` mit denselben Spaltennamen
/// wie in Supabase (`supabase/schema.sql`) und in der lokalen Datenbank.
/// `updatedAt` (UTC) ist die letzte Änderung; bei Konflikten gewinnt je Feld der neuere Wert
/// (siehe `field_merge.dart`).
/// `deleted` ist ein Grabstein, damit Löschungen auf andere Geräte kommen. Grabsteine bleiben
/// dauerhaft stehen, lokal wie am Server (siehe `supabase/schema.sql`).

final _rnd = Random.secure();

/// Zufällige UUID v4 (für Supabase-Spalten vom Typ uuid).
String newId() => _uuid(List<int>.generate(16, (_) => _rnd.nextInt(256)), version: 4);

/// Feste UUID aus [seed] (gleicher Text → gleiche ID, Version 8 aus SHA-256): Zwei Geräte, die
/// denselben Eintrag unabhängig anlegen, legen so dieselbe Zeile an statt zwei.
String derivedId(String seed) => _uuid(const DartSha256().hashSync(utf8.encode(seed)).bytes.sublist(0, 16), version: 8);

String _uuid(List<int> b, {required int version}) {
  b[6] = (b[6] & 0x0f) | (version << 4);
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

DateTime nowUtc() => clock().toUtc();

bool _b(Object? v) => v == true || v == 1;
DateTime _t(Object? v) => DateTime.parse(v as String).toUtc();
DateTime? _tn(Object? v) => v == null ? null : _t(v);
String _ts(DateTime d) => d.toUtc().toIso8601String();

/// So lange bleibt eine erledigte Aufgabe am Gerät. Danach liegt sie im Modus „Auf allen
/// Geräten“ nur noch in Supabase und wird bei Bedarf nachgeladen.
const doneKeepLocal = Duration(days: 7);

/// Merkzettel für eine erledigte Aufgabe, die nur noch online liegt (lokale Tabelle
/// `done_archive`, wird nicht abgeglichen). Daraus rechnet die Statistik auch offline:
/// [day] ist der Tag des Abhakens (`JJJJ-MM-TT`, lokale Zeit), [cat] die Kategorie.
/// [due] ist der Abgabetag – `null` bei einer gelöschten Aufgabe: Die zählt nur noch für
/// die Statistik und wird nie mehr angezeigt.
typedef ArchivedDone = ({String id, String day, String cat, String? due});

/// Ab welchem Abschnitt der Aufgaben-Liste die Aufgaben einer Kategorie zu sehen sind.
/// Die Namen stehen so in der Datenbank (`categories.list_from`) – nicht umbenennen.
enum ListFrom { always, week, tomorrow, today, never }

/// Welche Aufgaben eine eigene Spalte zeigt. Die Namen stehen so in der Datenbank
/// (`board_columns.status`) – nicht umbenennen.
enum ColumnStatus { all, open, done }

/// Eine eigene Spalte im Aufgaben-Tab (am Handy ein Abschnitt): alle Aufgaben, die zu ihren
/// Filtern passen (siehe `columnTasks`). Jeder leere Filter lässt alles durch.
class BoardColumn {
  BoardColumn({
    required this.id,
    required this.name,
    required this.color,
    required this.position,
    required this.updatedAt,
    this.categories = const [],
    this.periods = const [],
    this.status = ColumnStatus.all,
    this.query = '',
    this.deleted = false,
  });

  final String id;
  String name;
  String color;

  /// IDs der Kategorien.
  List<String> categories;

  /// Zeiträume (`Section.name`, ohne „erledigt“ – dafür gibt es [status]).
  List<String> periods;
  ColumnStatus status;

  /// Steht in Titel, Notiz oder einer Unteraufgabe.
  String query;
  int position;
  DateTime updatedAt;
  bool deleted;

  /// So heißt die Spalte in der Reihenfolge und bei den ausgeblendeten Listen.
  String get listId => 'c-$id';

  static String _join(List<String> list) => list.join(',');
  static List<String> _split(Object? v) => [
    for (final x in (v as String? ?? '').split(','))
      if (x.isNotEmpty) x,
  ];

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'category_ids': _join(categories),
    'periods': _join(periods),
    'status': status.name,
    'query': query,
    'position': position,
    'updated_at': _ts(updatedAt),
    'deleted': deleted,
  };

  factory BoardColumn.fromJson(Map<String, Object?> j) => BoardColumn(
    id: j['id'] as String,
    name: j['name'] as String,
    color: j['color'] as String,
    categories: _split(j['category_ids']),
    periods: _split(j['periods']),
    status: ColumnStatus.values.asNameMap()[j['status']] ?? ColumnStatus.all,
    query: j['query'] as String? ?? '',
    position: (j['position'] as num).toInt(),
    updatedAt: _t(j['updated_at']),
    deleted: _b(j['deleted']),
  );
}

class TaskCategory {
  TaskCategory({
    required this.id,
    required this.name,
    required this.color,
    required this.offset,
    required this.position,
    required this.updatedAt,
    this.listFrom = ListFrom.always,
    this.remind = 0,
    this.deleted = false,
  });

  final String id;
  String name;
  String color;

  /// Vorlauf in Tagen: so viele Tage vor der Fälligkeit erscheint die Aufgabe.
  int offset;

  /// z. B. Geburtstage erst ab „Diese Woche“ zeigen, damit die Liste nicht so voll ist.
  ListFrom listFrom;

  /// Voreinstellung für neue Aufgaben: Benachrichtigung so viele Minuten vorher oder
  /// [remindNone]. Standard 0 (zur Uhrzeit) – so wie neue Aufgaben bisher.
  int remind;
  int position;
  DateTime updatedAt;
  bool deleted;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'offset_days': offset,
    'list_from': listFrom.name,
    'remind_min': remind,
    'position': position,
    'updated_at': _ts(updatedAt),
    'deleted': deleted,
  };

  factory TaskCategory.fromJson(Map<String, Object?> j) => TaskCategory(
    id: j['id'] as String,
    name: j['name'] as String,
    color: j['color'] as String,
    offset: (j['offset_days'] as num).toInt(),
    // Fehlt (älterer Server/alte Zeile) oder unbekannt: immer zeigen.
    listFrom: ListFrom.values.asNameMap()[j['list_from']] ?? ListFrom.always,
    remind: _remind(j['remind_min'], 0),
    position: (j['position'] as num).toInt(),
    updatedAt: _t(j['updated_at']),
    deleted: _b(j['deleted']),
  );
}

class Subtask {
  Subtask({
    required this.id,
    required this.taskId,
    required this.title,
    required this.done,
    required this.position,
    required this.updatedAt,
    this.deleted = false,
  });

  final String id;
  final String taskId;
  String title;
  bool done;
  int position;
  DateTime updatedAt;
  bool deleted;

  Map<String, Object?> toJson() => {
    'id': id,
    'task_id': taskId,
    'title': title,
    'done': done,
    'position': position,
    'updated_at': _ts(updatedAt),
    'deleted': deleted,
  };

  factory Subtask.fromJson(Map<String, Object?> j) => Subtask(
    id: j['id'] as String,
    taskId: j['task_id'] as String,
    title: j['title'] as String,
    done: _b(j['done']),
    position: (j['position'] as num).toInt(),
    updatedAt: _t(j['updated_at']),
    deleted: _b(j['deleted']),
  );
}

/// Benachrichtigung einer Aufgabe oder eines Blocks: so viele Minuten vorher
/// (0 = genau zum Zeitpunkt) oder [remindNone]. Steht so in der Datenbank (`remind_min`).
const remindNone = -1;

/// Frühestens eine Woche vorher.
const remindMax = 7 * 24 * 60;

int _remind(Object? v, int orElse) => v is num ? v.toInt().clamp(remindNone, remindMax) : orElse;

/// Wie oft sich eine Aufgabe wiederholt: Beim Abhaken entsteht dieselbe Aufgabe zum nächsten
/// Termin (siehe `Store.toggleTask`). Die Namen stehen so in der Datenbank (`tasks.recurrence`)
/// – nicht umbenennen.
enum Recurrence { none, daily, weekly, monthly, yearly }

class Task {
  Task({
    required this.id,
    required this.title,
    this.notes = '',
    required this.categoryId,
    required this.dueDate,
    required this.dueTime,
    this.remind = 0,
    this.recurrence,
    required this.done,
    required this.doneAt,
    required this.createdAt,
    required this.updatedAt,
    this.deleted = false,
  });

  final String id;
  String title;

  /// Längere Beschreibung („Notiz“); leer = keine.
  String notes;
  String categoryId;

  /// Fälligkeitstag (lokales Datum, ohne Uhrzeit).
  DateTime dueDate;

  /// Uhrzeit in Minuten seit Mitternacht oder `null` = ganztägig.
  int? dueTime;

  /// Minuten vor [due], zu denen die Benachrichtigung kommt, oder [remindNone] (nur mit Uhrzeit).
  int remind;

  /// Selbst gewählte Wiederholung. `null` = nie gewählt: Dann entscheidet der Titel
  /// („Geburtstag“ → jährlich, siehe `repeatOf`) – so wie bei Aufgaben von früher.
  Recurrence? recurrence;
  bool done;
  DateTime? doneAt;
  final DateTime createdAt;
  DateTime updatedAt;
  bool deleted;

  /// Nicht gelöschte Unteraufgaben, sortiert. Wird vom Store gepflegt.
  List<Subtask> subs = [];

  bool get hasTime => dueTime != null;

  /// Vor mehr als [doneKeepLocal] abgehakt: so eine Aufgabe liegt im Modus „Auf allen
  /// Geräten“ nur noch online.
  bool isOldDone(DateTime now) => done && doneAt != null && doneAt!.isBefore(now.subtract(doneKeepLocal));

  /// Der Merkzettel, der am Gerät bleibt, wenn die Aufgabe nur noch online liegt.
  ArchivedDone get archived =>
      (id: id, day: isoDate(doneAt!.toLocal()), cat: categoryId, due: deleted ? null : isoDate(dueDate));

  /// Fälligkeit als lokaler Zeitpunkt (ganztägig = Mitternacht).
  /// Über Stunde/Minute gebaut, nicht mit `add`: Am Tag der Zeitumstellung hat der Tag
  /// 23 oder 25 Stunden, sonst würde aus 8:00 plötzlich 9:00 bzw. 7:00.
  DateTime get due => DateTime(dueDate.year, dueDate.month, dueDate.day, (dueTime ?? 0) ~/ 60, (dueTime ?? 0) % 60);

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'notes': notes,
    'category_id': categoryId,
    'due_date': isoDate(dueDate),
    'due_time': dueTime == null ? null : hmString(dueTime!),
    'remind_min': remind,
    'recurrence': recurrence?.name,
    'done': done,
    'done_at': doneAt == null ? null : _ts(doneAt!),
    'created_at': _ts(createdAt),
    'updated_at': _ts(updatedAt),
    'deleted': deleted,
  };

  factory Task.fromJson(Map<String, Object?> j) => Task(
    id: j['id'] as String,
    title: j['title'] as String,
    notes: j['notes'] as String? ?? '',
    categoryId: j['category_id'] as String,
    dueDate: parseIsoDate(j['due_date'] as String),
    dueTime: j['due_time'] == null ? null : parseHm(j['due_time'] as String),
    remind: _remind(j['remind_min'], 0),
    // Fehlt (älterer Server/alte Zeile) oder unbekannt: nach dem Titel wie bisher.
    recurrence: Recurrence.values.asNameMap()[j['recurrence']],
    done: _b(j['done']),
    doneAt: _tn(j['done_at']),
    createdAt: _t(j['created_at']),
    updatedAt: _t(j['updated_at']),
    deleted: _b(j['deleted']),
  );
}

class Habit {
  Habit({
    required this.id,
    required this.name,
    required this.color,
    required this.position,
    required this.createdAt,
    required this.updatedAt,
    this.deleted = false,
  });

  final String id;
  String name;
  String color;
  int position;
  final DateTime createdAt;
  DateTime updatedAt;
  bool deleted;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'position': position,
    'created_at': _ts(createdAt),
    'updated_at': _ts(updatedAt),
    'deleted': deleted,
  };

  factory Habit.fromJson(Map<String, Object?> j) => Habit(
    id: j['id'] as String,
    name: j['name'] as String,
    color: j['color'] as String,
    position: (j['position'] as num).toInt(),
    createdAt: _t(j['created_at']),
    updatedAt: _t(j['updated_at']),
    deleted: _b(j['deleted']),
  );
}

/// Ein abgehakter (oder wieder geöffneter) Tag einer Gewohnheit.
class HabitLog {
  HabitLog({required this.habitId, required this.day, required this.done, required this.updatedAt});

  final String habitId;

  /// Tag als `yyyy-mm-dd`.
  final String day;
  bool done;
  DateTime updatedAt;

  /// Schlüssel eines Eintrags im Speicher: Gewohnheit und Tag.
  static String keyOf(String habitId, String day) => '$habitId|$day';

  String get key => keyOf(habitId, day);

  Map<String, Object?> toJson() => {'habit_id': habitId, 'day': day, 'done': done, 'updated_at': _ts(updatedAt)};

  factory HabitLog.fromJson(Map<String, Object?> j) => HabitLog(
    habitId: j['habit_id'] as String,
    day: (j['day'] as String).substring(0, 10),
    done: _b(j['done']),
    updatedAt: _t(j['updated_at']),
  );
}

/// Ein Block im Wochenplan.
class WeekBlock {
  WeekBlock({
    required this.id,
    required this.name,
    required this.color,
    required this.day,
    required this.start,
    required this.end,
    required this.repeat,
    required this.weekStart,
    required this.updatedAt,
    this.deleted = false,
    this.taskId,
    this.remind = remindNone,
  });

  final String id;
  String name;
  String color;

  /// Die Aufgabe, aus der der Block entstanden ist (`null` = freier Block). Sie kann inzwischen
  /// gelöscht oder nur noch online sein – dann zeigt die Ansicht des Blocks sie nicht.
  String? taskId;

  /// Minuten vor dem Beginn, zu denen die Benachrichtigung kommt, oder [remindNone].
  int remind;

  /// Wochentag 0 = Montag … 6 = Sonntag.
  int day;

  /// Minuten seit Mitternacht.
  int start;
  int end;

  /// `true` = jede Woche, sonst nur in der Woche [weekStart] (Montag, `yyyy-mm-dd`).
  bool repeat;
  String? weekStart;
  DateTime updatedAt;
  bool deleted;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'day': day,
    'start_min': start,
    'end_min': end,
    'repeat': repeat,
    'week_start': weekStart,
    'task_id': taskId,
    'remind_min': remind,
    'updated_at': _ts(updatedAt),
    'deleted': deleted,
  };

  factory WeekBlock.fromJson(Map<String, Object?> j) => WeekBlock(
    id: j['id'] as String,
    name: j['name'] as String,
    color: j['color'] as String,
    day: (j['day'] as num).toInt(),
    start: (j['start_min'] as num).toInt(),
    end: (j['end_min'] as num).toInt(),
    repeat: _b(j['repeat']),
    weekStart: (j['week_start'] as String?)?.substring(0, 10),
    taskId: j['task_id'] as String?,
    remind: _remind(j['remind_min'], remindNone),
    updatedAt: _t(j['updated_at']),
    deleted: _b(j['deleted']),
  );
}
