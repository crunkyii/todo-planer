import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../util/dates.dart';
import '../util/task_logic.dart';
import 'field_merge.dart';
import 'local_db.dart';
import 'models.dart';

/// Rückgängig-Aktion für die Snackbar.
typedef Undo = void Function();

/// Name und Farbe einer Standard-Kategorie beim ersten Start.
typedef DefaultCategory = ({String name, String color, int offset});

// Gleiche Positionen entstehen, wenn zwei Geräte vor dem Abgleich je etwas anlegen. Die ID
// entscheidet dann, damit die Reihenfolge auf allen Geräten und nach jedem Start gleich ist.
int _categoryOrder(TaskCategory a, TaskCategory b) =>
    a.position != b.position ? a.position.compareTo(b.position) : a.id.compareTo(b.id);

int _subOrder(Subtask a, Subtask b) =>
    a.position != b.position ? a.position.compareTo(b.position) : a.id.compareTo(b.id);

/// Alle Daten der App im Speicher – jede Änderung landet sofort in der lokalen
/// Datenbank und (mit `dirty`) in der Sync-Warteschlange.
class Store extends ChangeNotifier {
  Store(this.db);

  /// Die lokale Datenbank. Nur der Store schreibt hinein – alle anderen gehen über seine Methoden.
  final LocalDb db;

  final Map<String, TaskCategory> _cats = {};
  final Map<String, Task> _tasks = {};
  final Map<String, Subtask> _subs = {};
  final Map<String, Habit> _habits = {};
  final Map<String, HabitLog> _logs = {};
  final Map<String, WeekBlock> _blocks = {};
  final Map<String, BoardColumn> _columns = {};

  /// Merkzettel der erledigten Aufgaben, die nur noch online liegen (ID → Tag, Kategorie).
  final Map<String, ArchivedDone> _archived = {};

  /// Ältere erledigte Aufgaben, die gerade vom Server nachgeladen sind – nur im Speicher.
  /// Wird eine davon angefasst (wieder geöffnet, bearbeitet, gelöscht), zieht sie mit
  /// [_adopt] zurück in die lokale Datenbank.
  final Map<String, Task> _older = {};

  /// Merkzettel, zu denen der Server beim Nachladen keine alte erledigte Aufgabe (mehr)
  /// geliefert hat – der nächste Abruf stellt sie richtig; bis dahin nicht noch einmal fragen.
  final Set<String> _olderMissing = {};

  /// Der zuletzt gespeicherte Stand jeder Zeile, die feldweise zusammengeführt wird
  /// (`Tabelle|ID` → Zeile samt `field_times`). Die Modelle werden direkt geändert – erst der
  /// Vergleich mit diesem Stand zeigt, welche Felder sich geändert haben.
  final Map<String, Map<String, Object?>> _saved = {};

  /// Dasselbe für die nachgeladenen älteren Aufgaben und ihre Unteraufgaben in [_older]:
  /// der Stand vom Server. Getrennt von [_saved], weil diese Zeilen nicht am Gerät liegen.
  final Map<String, Map<String, Object?>> _olderSaved = {};

  static String _savedKey(TableSpec t, Object? id) => '${t.name}|$id';

  /// Merkt sich [json] (aus `toJson()`) als gespeicherten Stand; die Zeitstempel je Feld
  /// kommen aus [source], der Zeile aus der Datenbank oder vom Server. [older] = die Zeile
  /// gehört zu einer nachgeladenen Aufgabe und liegt nicht am Gerät.
  void _remember(TableSpec t, Map<String, Object?> json, Map<String, Object?> source, {bool older = false}) {
    if (t.groups.isEmpty) return;
    final times = validFieldTimes({...json, fieldTimesColumn: source[fieldTimesColumn]});
    (older ? _olderSaved : _saved)[_savedKey(t, json['id'])] = {
      ...json,
      fieldTimesColumn: times == null ? null : encodeFieldTimes(times),
    };
  }

  /// Wiederholte Aufgabe → die Aufgabe zum nächsten Termin, die beim Abhaken in dieser Sitzung
  /// entstanden ist. Nur diese nimmt „wieder öffnen“ zurück, nie eine selbst angelegte.
  /// Dazu der Stand der Kopie beim Anlegen ([_copyState]) – nur solange er gleich ist, gilt
  /// sie als unverändert.
  final Map<String, ({String id, String state})> _repeatCopies = {};

  /// Alles, was der Nutzer an einer Aufgabe ändern kann, samt Unteraufgaben (Titel, Haken, Reihenfolge).
  String _copyState(Task n) => jsonEncode([
    n.title,
    n.notes,
    n.categoryId,
    isoDate(n.dueDate),
    n.dueTime,
    n.remind,
    n.recurrence?.name,
    n.done,
    n.deleted,
    for (final s in _subs.values.where((s) => s.taskId == n.id && !s.deleted).toList()..sort(_subOrder))
      [s.title, s.done],
  ]);

  /// Aufgaben mit Änderungen, die noch nicht hochgeladen sind (Wolken-Symbol offline).
  /// Kommt wie [pending] aus der Datenbank ([refreshPending]); nach außen nur lesbar.
  Set<String> get pendingTaskIds => UnmodifiableSetView(_pendingTaskIds);
  Set<String> _pendingTaskIds = {};

  /// Wann eine Aufgabe zuletzt lokal geändert wurde (Zähler [_touchSeq]): Was während einer
  /// Abfrage in [refreshPending] dazukommt, steht noch nicht in deren Ergebnis.
  final Map<String, int> _touchedAt = {};
  int _touchSeq = 0;

  /// Wie viele Zeilen (aller Tabellen) noch auf den Upload warten.
  int get pending => _pending;
  int _pending = 0;

  /// Wird nach jeder lokalen Änderung aufgerufen – `AppServices` stößt damit den Sync an.
  /// (Erinnerungen und Widgets hängen als normale Zuhörer am Store.)
  VoidCallback? onLocalChange;

  // ---------- Lesen ----------

  List<TaskCategory> get categories => _cats.values.where((c) => !c.deleted).toList()..sort(_categoryOrder);

  List<Task> get tasks => _tasks.values.where((t) => !t.deleted).toList();

  /// Wie [tasks], dazu die nachgeladenen älteren erledigten (Aufgabenliste, Kalender, Export).
  List<Task> get tasksWithOlder => [...tasks, ..._older.values];

  /// Liegt die Aufgabe nur online (am Gerät gibt es nur ihren Merkzettel)?
  bool _onlyOnline(Object? id) => _archived.containsKey(id) && !_tasks.containsKey(id);

  bool _waiting(ArchivedDone a, String? categoryId, String? dueDay) =>
      a.due != null &&
      (categoryId == null || categoryIdFor(a.cat) == categoryId) &&
      (dueDay == null || a.due == dueDay) &&
      !_tasks.containsKey(a.id) &&
      !_older.containsKey(a.id) &&
      !_olderMissing.contains(a.id);

  /// Wie viele ältere erledigte Aufgaben nur online liegen und noch nicht nachgeladen sind –
  /// auf Wunsch nur die einer Kategorie oder eines Abgabetags (`JJJJ-MM-TT`).
  int olderWaiting({String? categoryId, String? dueDay}) =>
      _archived.values.where((a) => _waiting(a, categoryId, dueDay)).length;

  /// Die IDs der nächsten Seite zum Nachladen: zuletzt abgehakte zuerst.
  List<String> olderIdsToLoad({String? categoryId, String? dueDay, required int limit}) {
    final list = _archived.values.where((a) => _waiting(a, categoryId, dueDay)).toList()
      ..sort((a, b) => b.day.compareTo(a.day));
    return [for (final a in list.take(limit)) a.id];
  }

  List<Habit> get habits => _habits.values.where((h) => !h.deleted).toList()
    ..sort((a, b) => a.position != b.position ? a.position.compareTo(b.position) : a.createdAt.compareTo(b.createdAt));

  List<WeekBlock> get blocks => _blocks.values.where((b) => !b.deleted).toList();

  /// Die eigenen Spalten, in der Reihenfolge, in der sie angelegt wurden.
  List<BoardColumn> get boardColumns =>
      _columns.values.where((c) => !c.deleted).toList()
        ..sort((a, b) => a.position != b.position ? a.position.compareTo(b.position) : a.id.compareTo(b.id));

  /// Die Kategorie einer Aufgabe. Gibt es sie nicht mehr (gelöscht, noch nicht abgeglichen),
  /// springt eine gleichnamige ein (nach [mergeDuplicateCategories] ist das ihre Nachfolgerin),
  /// sonst die erste vorhandene – und ganz ohne Kategorien ein namenloser Platzhalter, damit
  /// die Oberfläche nie ohne Farbe und Vorlauf dasteht.
  TaskCategory catOf(String id) {
    final c = _cats[id];
    if (c != null && !c.deleted) return c;
    final list = categories;
    if (list.isEmpty) {
      return c ?? TaskCategory(id: id, name: '', color: _placeholderColor, offset: 0, position: 0, updatedAt: nowUtc());
    }
    if (c == null) return list.first;
    final name = _nameKey(c.name);
    return list.firstWhere((k) => _nameKey(k.name) == name, orElse: () => list.first);
  }

  /// Die Kategorie, unter der eine Aufgabe mit der Kategorie [id] steht – die eine Stelle dafür
  /// (Zähler, Filter, Umhängen): Ist [id] hier als gelöscht bekannt, ihre Nachfolgerin wie in
  /// [catOf]; sonst [id] selbst. Eine noch unbekannte (noch nicht abgeglichene) bleibt, statt in
  /// die erste Kategorie zu rutschen.
  String categoryIdFor(String id) => _cats[id]?.deleted == true && categories.isNotEmpty ? catOf(id).id : id;

  /// Ist [id] eine hier bekannte, aber gelöschte Kategorie?
  bool categoryDeleted(String id) => _cats[id]?.deleted == true;

  /// Zwei Kategorien gelten als dieselbe, wenn ihre Namen bis auf Groß-/Kleinschreibung und
  /// Leerzeichen am Rand gleich sind.
  static String _nameKey(String name) => name.trim().toLowerCase();

  /// Farbe des Platzhalters in [catOf] (das Himmelblau der ersten Standard-Kategorie).
  static const _placeholderColor = '#3D9BE9';

  /// Liegt die ältere erledigte Aufgabe [id] schon nachgeladen im Speicher?
  bool isOlderLoaded(String id) => _older.containsKey(id);

  // Der aktuelle Stand eines Eintrags – `null`, wenn er (auch durch den Abgleich) gelöscht wurde.
  // Ein Sheet, das länger offen ist, holt sich damit vor dem Speichern das frische Objekt:
  // Der Abgleich ersetzt Objekte im Speicher, ein altes würde neuere Änderungen überschreiben.
  Task? taskById(String id) => _tasks[id]?.deleted == false ? _tasks[id] : _older[id];
  Habit? habitById(String id) => _habits[id]?.deleted == false ? _habits[id] : null;
  WeekBlock? blockById(String id) => _blocks[id]?.deleted == false ? _blocks[id] : null;
  BoardColumn? boardColumnById(String id) => _columns[id]?.deleted == false ? _columns[id] : null;
  TaskCategory? categoryById(String id) => _cats[id]?.deleted == false ? _cats[id] : null;

  bool habitDone(String habitId, String day) => _logs[HabitLog.keyOf(habitId, day)]?.done ?? false;

  /// Alle Tage (`JJJJ-MM-TT`, aufsteigend), an denen die Gewohnheit erledigt wurde.
  List<String> habitDoneDays(String habitId) => [
    for (final g in _logs.values)
      if (g.habitId == habitId && g.done) g.day,
  ]..sort();

  /// Erledigt-Einträge für die Statistik: auch gelöschte erledigte Aufgaben zählen,
  /// damit „Erledigte löschen“ die Statistik nicht leert. Aufgaben, die nur noch online
  /// liegen, kommen aus den Merkzetteln – so stimmt die Statistik auch offline. Was am Gerät
  /// liegt, zählt nur von dort (nie doppelt).
  List<({String day, String cat})> doneEntries() => [
    for (final t in _tasks.values)
      if (t.done && t.doneAt != null) (day: isoDate(t.doneAt!.toLocal()), cat: t.categoryId),
    for (final a in _archived.values)
      if (!_tasks.containsKey(a.id)) (day: a.day, cat: a.cat),
  ];

  // ---------- Laden ----------

  /// Liest alles aus der lokalen Datenbank in den Speicher (beim Start der App). Erst wird alles
  /// gelesen, dann der Speicher ersetzt – scheitert das Lesen, bleibt der bisherige Stand.
  Future<void> load() async {
    final rows = {for (final t in syncTables) t: await db.all(t)};
    final archived = await db.archived();
    final waiting = await db.pendingCount();
    _clearMemory();
    var skipped = 0;
    for (final MapEntry(key: t, value: list) in rows.entries) {
      for (final r in list) {
        // Eine Zeile, die das Modell nicht lesen kann, darf den Start nicht verhindern: Sie wird
        // übersprungen und gezählt, aber nicht gelöscht.
        try {
          _ingest(t, r);
        } on Object catch (e) {
          skipped++;
          debugPrint('Lokale Zeile in ${t.name} unlesbar: ${e.runtimeType}');
          continue;
        }
        if (r['dirty'] != 1) continue;
        // Wolken-Symbol: Aufgaben, deren eigene Zeile oder eine Unteraufgabe noch wartet.
        if (t == tasksTable) _pendingTaskIds.add(r['id'] as String);
        if (t == subtasksTable) _pendingTaskIds.add(r['task_id'] as String);
      }
    }
    for (final a in archived) {
      _archived[a.id] = a;
    }
    _attachSubs();
    _pending = waiting;
    skippedLocal = skipped;
    notifyListeners();
  }

  /// Lokale Zeilen, die beim letzten [load] unlesbar waren (übersprungen, nicht gelöscht).
  int skippedLocal = 0;

  /// Server-Zeilen, die [applyRemote] in dieser Sitzung nicht lesen konnte (übersprungen).
  int skippedRemote = 0;

  /// Legt eine Zeile – aus der lokalen Datenbank oder vom Server – als Modell im Speicher ab.
  void _ingest(TableSpec t, Map<String, Object?> row) {
    final Map<String, Object?> json;
    switch (t.name) {
      case 'categories':
        final c = TaskCategory.fromJson(row);
        _cats[c.id] = c;
        json = c.toJson();
      case 'tasks':
        final x = Task.fromJson(row);
        _tasks[x.id] = x;
        json = x.toJson();
      case 'subtasks':
        final s = Subtask.fromJson(row);
        _subs[s.id] = s;
        json = s.toJson();
      case 'habits':
        final h = Habit.fromJson(row);
        _habits[h.id] = h;
        json = h.toJson();
      case 'habit_logs':
        final l = HabitLog.fromJson(row);
        _logs[l.key] = l;
        return;
      case 'week_blocks':
        final b = WeekBlock.fromJson(row);
        _blocks[b.id] = b;
        json = b.toJson();
      case 'board_columns':
        final c = BoardColumn.fromJson(row);
        _columns[c.id] = c;
        json = c.toJson();
      default:
        throw ArgumentError.value(t.name, 'table');
    }
    _remember(t, json, row);
  }

  void _clearMemory() {
    _cats.clear();
    _tasks.clear();
    _subs.clear();
    _habits.clear();
    _logs.clear();
    _blocks.clear();
    _columns.clear();
    _saved.clear();
    _olderSaved.clear();
    _archived.clear();
    _older.clear();
    _olderMissing.clear();
    _pendingTaskIds.clear();
    _touchedAt.clear();
    _subsTouched.clear();
  }

  void _attachSubs() {
    _subsTouched.clear();
    for (final t in _tasks.values) {
      t.subs = [];
    }
    for (final s in _subs.values) {
      if (!s.deleted) _tasks[s.taskId]?.subs.add(s);
    }
    for (final t in _tasks.values) {
      t.subs.sort(_subOrder);
    }
  }

  /// Aufgaben, deren Unteraufgaben sich seit dem letzten [_changed] geändert haben.
  final Set<String> _subsTouched = {};

  /// Wie [_attachSubs], aber nur für die Aufgaben in [_subsTouched] – eine Änderung soll nicht
  /// die Unteraufgaben aller Aufgaben neu zusammensuchen.
  void _attachTouchedSubs() {
    if (_subsTouched.isEmpty) return;
    final byTask = <String, List<Subtask>>{for (final id in _subsTouched) id: []};
    for (final s in _subs.values) {
      if (!s.deleted) byTask[s.taskId]?.add(s);
    }
    byTask.forEach((id, subs) {
      _tasks[id]?.subs = subs..sort(_subOrder);
    });
    _subsTouched.clear();
  }

  /// Löscht alle Daten am Gerät (anderes Konto). Erst warten, bis begonnene Schreibvorgänge
  /// fertig sind, und den Speicher leeren, dann die Datenbank: Eine Änderung, die während des
  /// Löschens kommt, steht danach in beiden – nicht nur in der Datenbank, von wo sie beim
  /// nächsten Start als `dirty` ins neue Konto hochginge.
  Future<void> wipe() async {
    _wipes++;
    await flush();
    _clearMemory();
    _pending = 0;
    notifyListeners();
    await db.wipe();
    await refreshPending();
  }

  /// Zählt jedes [wipe] – ein vorher begonnenes [refreshPending] setzt danach keinen alten Stand.
  int _wipes = 0;

  /// Legt die Standard-Kategorien an, falls keine (nicht gelöschte) da ist – also auch, wenn alle
  /// nur noch als gelöscht markiert sind (z. B. ein anderes Gerät hat offline die letzte gelöscht).
  void ensureDefaultCategories(List<DefaultCategory> defaults) {
    if (defaults.isEmpty || _cats.values.any((c) => !c.deleted)) return;
    var pos = 0;
    for (final d in defaults) {
      _put(
        TaskCategory(id: newId(), name: d.name, color: d.color, offset: d.offset, position: pos++, updatedAt: nowUtc()),
      );
    }
    _changed();
  }

  // ---------- Schreiben ----------

  final List<Future<void>> _writes = [];

  /// Wartet, bis alle lokalen Schreibvorgänge fertig sind (für Sync und Tests).
  Future<void> flush() async {
    _commit();
    while (_writes.isNotEmpty) {
      await Future.wait(List.of(_writes));
    }
  }

  /// Speichert ein Modell: im Speicher, in der lokalen Datenbank und – über `dirty` – in der
  /// Warteschlange für den Upload. Setzt `updatedAt` und stempelt die Felder, die sich
  /// geändert haben: Beim Abgleich gewinnt je Feld der neuere Wert (siehe `field_merge.dart`).
  void _put(Object model, {DateTime? at}) {
    final now = at ?? nowUtc();
    // Tabellen ohne Feld-Gruppen (Gewohnheits-Haken): der bisherige Stand der Zeile.
    final before = model is HabitLog ? model.updatedAt : null;
    final (TableSpec t, Map<String, Object?> Function() toJson, void Function(DateTime) setAt) = switch (model) {
      TaskCategory c => (categoriesTable, c.toJson, (at) => c.updatedAt = at),
      Task x => (tasksTable, x.toJson, (at) => x.updatedAt = at),
      Subtask s => (subtasksTable, s.toJson, (at) => s.updatedAt = at),
      Habit h => (habitsTable, h.toJson, (at) => h.updatedAt = at),
      HabitLog l => (habitLogsTable, l.toJson, (at) => l.updatedAt = at),
      WeekBlock b => (blocksTable, b.toJson, (at) => b.updatedAt = at),
      BoardColumn c => (boardColumnsTable, c.toJson, (at) => c.updatedAt = at),
      _ => throw ArgumentError(model),
    };
    switch (model) {
      case final TaskCategory c:
        _cats[c.id] = c;
      case final Task x:
        _adopt(x.id);
        _tasks[x.id] = x;
        _subsTouched.add(x.id);
      case final Subtask s:
        _adopt(s.taskId);
        _subs[s.id] = s;
        _subsTouched.add(s.taskId);
      case final Habit h:
        _habits[h.id] = h;
      case final HabitLog l:
        _logs[l.key] = l;
      case final WeekBlock b:
        _blocks[b.id] = b;
      case final BoardColumn c:
        _columns[c.id] = c;
    }
    setAt(before == null ? now : nextStamp(now, before));
    final json = toJson();
    if (t.groups.isNotEmpty) {
      final key = _savedKey(t, json['id']);
      final previous = _saved[key];
      final at = stampLocalChange(t, json, previous, now);
      if (at != now) setAt(at);
      _saved[key] = json;
      // Nichts geändert (z. B. „Speichern“ ohne Änderung): nicht noch einmal in die Warteschlange.
      final last = DateTime.tryParse('${previous?['updated_at']}');
      if (last != null && at.isAtSameMomentAs(last)) return;
    }
    switch (model) {
      case final Task x:
        _markPending(x.id);
      case final Subtask s:
        _markPending(s.taskId);
    }
    _queue(() => db.put(t, json, dirty: true));
  }

  /// Schreibschritte, die noch nicht an die Datenbank gegangen sind.
  final List<Future<void> Function()> _batch = [];

  /// Merkt einen Schreibschritt vor. Alles, was ein Aufruf synchron vormerkt (Aufgabe samt
  /// Unteraufgaben, Kategorie löschen samt Umhängen …), schreibt [_commit] in einer
  /// Transaktion: Endet die App mittendrin, bleibt kein halber Stand.
  void _queue(Future<void> Function() step) {
    if (_batch.isEmpty) scheduleMicrotask(_commit);
    _batch.add(step);
  }

  /// Schreibt die vorgemerkten Schritte in Reihenfolge in einer Transaktion.
  void _commit() {
    if (_batch.isEmpty) return;
    final steps = List.of(_batch);
    _batch.clear();
    _track(
      db.transaction(() async {
        for (final step in steps) {
          await step();
        }
      }),
    );
  }

  /// Schickt die Werte der Spalte [column] noch einmal hoch, als wären sie gerade geändert worden
  /// (der Server kannte sie bisher nicht). Nur die vom Standard abweichenden – den hat er schon.
  bool resend(TableSpec t, String column) {
    final (Iterable<Object> models, Object? standard) = switch ((t.name, column)) {
      ('tasks', 'remind_min') => (_tasks.values.where((x) => x.remind != 0), 0),
      ('tasks', 'recurrence') => (_tasks.values.where((x) => x.recurrence != null), null),
      ('categories', 'remind_min') => (_cats.values.where((c) => c.remind != 0), 0),
      ('week_blocks', 'remind_min') => (_blocks.values.where((b) => b.remind != remindNone), remindNone),
      ('week_blocks', 'task_id') => (_blocks.values.where((b) => b.taskId != null), null),
      _ => (const <Object>[], null),
    };
    final list = models.toList();
    for (final m in list) {
      final id = switch (m) {
        Task x => x.id,
        TaskCategory c => c.id,
        _ => (m as WeekBlock).id,
      };
      final key = _savedKey(t, id);
      // Mit dem Standardwert als vorigem Stand bekommt genau diese Spalte einen neuen Zeitstempel –
      // knapp nach dem bisherigen Stand der Zeile, nicht „jetzt“: Hat ein anderes Gerät die
      // Spalte inzwischen geändert, gewinnt dessen (neuerer) Wert.
      final before = _saved[key];
      if (before != null) _saved[key] = {...before, column: standard};
      _put(m, at: before == null ? null : _longAgo);
    }
    if (list.isNotEmpty) _changed();
    return list.isNotEmpty;
  }

  /// Früher als jeder Stand: [_put] stempelt damit knapp nach dem bisherigen Stand der Zeile.
  static final _longAgo = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  /// Merkt sich einen lokalen Schreibvorgang, damit [flush] auf ihn wartet. Scheitert er
  /// (Datenbank gesperrt, Speicher voll), siehe [_writeFailed].
  void _track(Future<void> write) {
    late final Future<void> f;
    f = write.then((_) {}, onError: _writeFailed).whenComplete(() => _writes.remove(f));
    _writes.add(f);
  }

  final _writeFailures = StreamController<void>.broadcast();

  /// Meldet, dass eine Änderung nicht in der lokalen Datenbank angekommen ist. Der Speicher
  /// wird danach neu aus der Datenbank geladen und zeigt wieder, was wirklich gespeichert ist.
  Stream<void> get writeFailures => _writeFailures.stream;

  Future<void>? _reloading;

  /// Läuft gerade ein Neuladen nach einem Schreibfehler, ist es danach fertig (für Tests).
  @visibleForTesting
  Future<void> get reloaded => _reloading ?? Future.value();

  void _writeFailed(Object e) {
    debugPrint('Lokales Speichern fehlgeschlagen: ${e.runtimeType}');
    if (!_writeFailures.isClosed) _writeFailures.add(null);
    _reloading ??= _reload().whenComplete(() => _reloading = null);
  }

  /// Baut den Speicher nach einem Schreibfehler neu aus der Datenbank auf – sonst zeigte die
  /// Oberfläche Änderungen, die nach dem nächsten Start weg wären, und der Abgleich hielte
  /// Zeilen für bekannt, die nie gespeichert wurden.
  Future<void> _reload() async {
    try {
      await flush();
      await load();
    } on Object catch (e) {
      debugPrint('Neu laden fehlgeschlagen: ${e.runtimeType}');
    }
  }

  @override
  void dispose() {
    unawaited(_writeFailures.close());
    super.dispose();
  }

  /// Eine nachgeladene ältere Aufgabe wird angefasst: Sie zieht samt Unteraufgaben zurück in
  /// die lokale Datenbank und wird ab jetzt wieder ganz normal gespeichert und abgeglichen.
  void _adopt(String taskId) {
    final t = _older.remove(taskId);
    if (t == null) return;
    _tasks[t.id] = t;
    // Den Stand vom Server speichern, nicht das (vielleicht schon geänderte) Modell – die
    // Änderung selbst schreibt danach `_put` und stempelt nur die geänderten Felder.
    void restore(TableSpec table, String id, Map<String, Object?> Function() fallback) {
      final key = _savedKey(table, id);
      final row = _saved[key] = _olderSaved.remove(key) ?? fallback();
      _queue(() => db.put(table, row, dirty: false));
    }

    restore(tasksTable, t.id, t.toJson);
    for (final s in t.subs) {
      _subs[s.id] = s;
      restore(subtasksTable, s.id, s.toJson);
    }
    _unarchive(t.id);
  }

  /// Die Aufgabe liegt wieder am Gerät: Ihr Merkzettel fällt weg, sonst zählte sie doppelt.
  void _unarchive(String id) {
    if (_archived.remove(id) != null) _queue(() => db.removeArchived(id));
  }

  /// Alle Ansichten neu zeichnen, ohne etwas zu ändern (z. B. neuer Tag um Mitternacht).
  void touch() => notifyListeners();

  /// Zählt bei jeder Meldung hoch, nach der Daten anders aussehen können – nicht aber, wenn
  /// sich nur der Upload-Stand ([pending], [pendingTaskIds]) ändert. Ansichten merken sich
  /// damit teure Berechnungen (z. B. die Abschnitte der Aufgabenliste) und sparen sie sich,
  /// solange der Wert gleich bleibt.
  int get revision => _revision;
  int _revision = 0;

  @override
  void notifyListeners() {
    _revision++;
    super.notifyListeners();
  }

  /// Meldet, ohne [revision] zu erhöhen: Nur der Upload-Stand hat sich geändert.
  void _notifyUploadState() => super.notifyListeners();

  void _changed() {
    _commit();
    _attachTouchedSubs();
    notifyListeners();
    onLocalChange?.call();
    unawaited(refreshPending());
  }

  void _markPending(String taskId) {
    _pendingTaskIds.add(taskId);
    _touchedAt[taskId] = ++_touchSeq;
  }

  /// Zählt die Warteschlange neu und setzt das Wolken-Symbol nach dem Stand der Datenbank –
  /// was noch `dirty` ist, behält es, was oben ist, verliert es.
  Future<void> refreshPending() async {
    final wipes = _wipes;
    final start = _touchSeq;
    final int n;
    final Set<String> ids;
    try {
      await flush();
      n = await db.pendingCount();
      ids = await db.dirtyTaskIds();
    } on Object catch (e) {
      debugPrint('Warteschlange nicht zählbar: ${e.runtimeType}');
      return;
    }
    if (wipes != _wipes) return;
    // Während der Abfrage geändert: noch nicht im Ergebnis, wartet aber.
    ids.addAll([for (final MapEntry(:key, :value) in _touchedAt.entries) if (value > start) key]);
    _touchedAt.removeWhere((_, v) => v <= start);
    if (n == _pending && setEquals(ids, _pendingTaskIds)) return;
    _pending = n;
    _pendingTaskIds = ids;
    _notifyUploadState();
  }

  /// Nach dem Upload: Warteschlange und Wolken-Symbol neu aus der Datenbank.
  void markSynced() => unawaited(refreshPending());

  // ---------- Sync-Warteschlange (nur für den SyncService) ----------

  /// Zeilen von [t], die noch nicht hochgeladen sind.
  Future<List<Map<String, Object?>>> dirtyRows(TableSpec t) => db.dirtyRows(t);

  /// Nimmt hochgeladene Zeilen aus der Warteschlange – ein Commit für alle. Eine Zeile, die
  /// sich inzwischen wieder geändert hat, bleibt drin.
  Future<void> markClean(TableSpec t, List<Map<String, Object?>> rows) => db.transaction(() async {
    for (final r in rows) {
      await db.markClean(t, r);
    }
  });

  /// Stellt alles noch einmal in die Warteschlange (lokale Daten ziehen in ein neues Konto um).
  Future<void> markAllDirty() async {
    await db.markAllDirty();
    await refreshPending();
  }

  // Aufgaben

  Task addTask({
    required String title,
    String notes = '',
    required String categoryId,
    required DateTime dueDate,
    required int? dueTime,
    int remind = 0,
    Recurrence? recurrence,
    required List<({String title, bool done})> subs,
  }) {
    final now = nowUtc();
    final t = Task(
      id: newId(),
      title: title,
      notes: notes,
      categoryId: categoryId,
      dueDate: sod(dueDate),
      dueTime: dueTime,
      remind: remind,
      recurrence: recurrence,
      done: false,
      doneAt: null,
      createdAt: now,
      updatedAt: now,
    );
    _put(t);
    _writeSubs(t.id, subs);
    _changed();
    return t;
  }

  /// Speichert das Bearbeiten-Formular. Jedes Feld `null` (bei [dueTime]: nicht angegeben) =
  /// bleibt, wie es jetzt ist – das Formular übergibt nur, was der Nutzer geändert hat. Sonst
  /// überschriebe es Felder, die inzwischen ein anderes Gerät geändert hat.
  ///
  /// [subs] sind die Unteraufgaben in der Reihenfolge des Formulars – mit `id`, wenn es sie schon
  /// gab, ohne für neue; `title` `null` = Titel bleibt. [removedSubIds] sind die, die im Formular
  /// entfernt wurden. Abgeglichen wird nach ID, nicht nach Platz: Eine Unteraufgabe, die während
  /// des Bearbeitens am anderen Gerät dazukam, bleibt (hinten angehängt), und der Haken jeder
  /// Unteraufgabe bleibt, wie er jetzt ist.
  void updateTask(
    Task task, {
    String? title,
    String? categoryId,
    DateTime? dueDate,
    int? dueTime = keepTime,
    required List<({String? id, String? title})> subs,
    Set<String> removedSubIds = const {},
    String? notes,
    int? remind,
    Recurrence? recurrence,
  }) {
    final t = _current(task);
    t
      ..title = title ?? t.title
      ..notes = notes ?? t.notes
      ..categoryId = categoryId ?? t.categoryId
      ..dueDate = dueDate == null ? t.dueDate : sod(dueDate)
      ..dueTime = dueTime == keepTime ? t.dueTime : dueTime
      ..remind = remind ?? t.remind
      ..recurrence = recurrence ?? t.recurrence;
    _put(t);
    final rest = {for (final s in t.subs) s.id: s};
    var position = 0;
    for (final e in subs) {
      final s = rest.remove(e.id);
      final title = e.title;
      if (s == null) {
        // Mit ID, aber nicht mehr da: inzwischen am anderen Gerät gelöscht – die Löschung
        // gewinnt, auch wenn der Titel hier geändert wurde (sonst käme sie als Kopie zurück).
        if (e.id != null || title == null) continue;
        _newSub(t.id, title, done: false, position: position);
      } else if ((title != null && s.title != title) || s.position != position) {
        _put(
          s
            ..title = title ?? s.title
            ..position = position,
        );
      }
      position++;
    }
    for (final s in rest.values) {
      if (removedSubIds.contains(s.id)) {
        _put(s..deleted = true);
      } else {
        if (s.position != position) _put(s..position = position);
        position++;
      }
    }
    _changed();
  }

  /// Für [updateTask]: [dueTime] nicht angegeben oder [keepTime] = die Uhrzeit bleibt (`null`
  /// hieße „ohne Uhrzeit“).
  static const keepTime = -1;

  /// Das aktuelle Objekt zu [t]: Der Abgleich ersetzt Objekte im Speicher – ein festgehaltenes
  /// altes schriebe mit [_put] seine alten Werte als frische Änderung zurück.
  Task _current(Task t) => _tasks[t.id] ?? _older[t.id] ?? t;

  /// Setzt nur die Uhrzeit der Aufgabe (Minuten seit Mitternacht, `null` = ohne Uhrzeit) und
  /// ihre Benachrichtigung ([remind] `null` = bleibt).
  void setTaskTime(Task t, int? minutes, {int? remind}) {
    if (t.dueTime == minutes && (remind ?? t.remind) == t.remind) return;
    _put(
      t
        ..dueTime = minutes
        ..remind = remind ?? t.remind,
    );
    _changed();
  }

  /// Legt die Unteraufgaben einer neuen Aufgabe in der gegebenen Reihenfolge an.
  void _writeSubs(String taskId, List<({String title, bool done})> subs) {
    for (final (i, s) in subs.indexed) {
      _newSub(taskId, s.title, done: s.done, position: i);
    }
  }

  void _newSub(String taskId, String title, {required bool done, required int position, String? id}) => _put(
    Subtask(id: id ?? newId(), taskId: taskId, title: title, done: done, position: position, updatedAt: nowUtc()),
  );

  void toggleTask(Task t) {
    t.done = !t.done;
    t.doneAt = t.done ? nowUtc() : null;
    _put(t);
    if (repeatOf(t) != Recurrence.none) _repeatFollowUp(t);
    _changed();
  }

  /// Wiederholte Aufgaben (Geburtstag & Co. jährlich, sonst wie gewählt): Beim Abhaken entsteht
  /// dieselbe Aufgabe zum nächsten Termin – außer es gibt sie schon. Wird gleich wieder geöffnet
  /// (Versehen), verschwindet die eben angelegte, sofern sie noch unverändert ist; eine selbst
  /// angelegte oder bearbeitete bleibt immer stehen.
  void _repeatFollowUp(Task t) {
    final next = nextOccurrence(repeatOf(t), t.dueDate, today());
    if (!t.done) {
      final copy = _repeatCopies.remove(t.id);
      final made = _tasks[copy?.id];
      // Unverändert = genau so, wie sie angelegt wurde (auch Notiz und Unteraufgaben).
      if (made != null && _copyState(made) == copy!.state) _deleteTask(made);
      return;
    }
    // Fest aus Original und Termin abgeleitet: Haken zwei Geräte vor dem Abgleich ab, entsteht
    // dieselbe Folgeaufgabe statt zwei.
    final seed = 'repeat|${t.id}|${isoDate(next)}';
    final id = derivedId(seed);
    final exists =
        _tasks[id]?.deleted == false ||
        _tasks.values.any(
          (o) => !o.deleted && !o.done && o.id != t.id && o.title == t.title && sameDay(o.dueDate, next),
        );
    if (!exists) {
      final now = nowUtc();
      final n = Task(
        id: id,
        title: t.title,
        notes: t.notes,
        categoryId: t.categoryId,
        dueDate: next,
        dueTime: t.dueTime,
        remind: t.remind,
        recurrence: t.recurrence,
        done: false,
        doneAt: null,
        createdAt: now,
        updatedAt: now,
      );
      _put(n);
      for (final (i, s) in t.subs.indexed) {
        _newSub(n.id, s.title, done: false, position: i, id: derivedId('$seed|$i'));
      }
      _repeatCopies[t.id] = (id: n.id, state: _copyState(n));
    }
  }

  void toggleSub(Subtask s) {
    s.done = !s.done;
    _put(s);
    _changed();
  }

  /// Löscht die Aufgabe samt Unteraufgaben und gibt zurück, wie es rückgängig geht.
  /// Wiederhergestellt werden nur die Unteraufgaben, die *dieser* Aufruf gelöscht hat –
  /// nicht solche, die schon vorher (z. B. im Bearbeiten-Sheet) entfernt wurden.
  Undo _deleteTask(Task task) {
    final t = _current(task);
    _adopt(t.id);
    final subs = _subs.values.where((s) => s.taskId == t.id && !s.deleted).toList();
    for (final s in subs) {
      _put(s..deleted = true);
    }
    _put(t..deleted = true);
    // Rückgängig: nur die IDs merken und das Objekt von *dann* holen, nur `deleted` ändern.
    // Das festgehaltene Objekt kann der Abgleich inzwischen ersetzt haben – es zurückzuschreiben
    // überschriebe neuere Änderungen anderer Geräte. Ist es nicht mehr da (z. B. nach dem
    // Abmelden) oder schon wieder da, passiert nichts. So auch bei den anderen Rückgängig.
    final subIds = [for (final s in subs) s.id];
    return () {
      for (final id in subIds) {
        if (_subs[id] case final s? when s.deleted) _put(s..deleted = false);
      }
      if (_tasks[t.id] case final x? when x.deleted) _put(x..deleted = false);
    };
  }

  Undo deleteTask(Task t) {
    final restore = _deleteTask(t);
    _changed();
    return () {
      restore();
      _changed();
    };
  }

  /// Löscht alle erledigten Aufgaben – auch die nachgeladenen älteren. Ältere, die noch nicht
  /// nachgeladen sind, bleiben online liegen. Gibt `null` zurück, wenn es keine gibt.
  ({int count, Undo undo})? clearDone() {
    final removed = tasksWithOlder.where((t) => t.done).toList();
    if (removed.isEmpty) return null;
    final restores = [for (final t in removed) _deleteTask(t)];
    _changed();
    return (
      count: removed.length,
      undo: () {
        for (final r in restores) {
          r();
        }
        _changed();
      },
    );
  }

  // Kategorien

  void addCategory({
    required String name,
    required String color,
    required int offset,
    ListFrom listFrom = ListFrom.always,
    int remind = 0,
  }) {
    final pos = _cats.values.fold<int>(-1, (m, c) => c.position > m ? c.position : m) + 1;
    _put(
      TaskCategory(
        id: newId(),
        name: name,
        color: color,
        offset: offset,
        listFrom: listFrom,
        remind: remind,
        position: pos,
        updatedAt: nowUtc(),
      ),
    );
    _changed();
  }

  /// Jedes Feld `null` = unverändert (siehe [updateTask]). [remind] gilt nur für neue Aufgaben –
  /// die schon da sind, behalten ihre Benachrichtigung.
  void updateCategory(TaskCategory cat, {String? name, String? color, int? offset, ListFrom? listFrom, int? remind}) {
    final c = _cats[cat.id] ?? cat;
    _put(
      c
        ..name = name ?? c.name
        ..color = color ?? c.color
        ..offset = offset ?? c.offset
        ..listFrom = listFrom ?? c.listFrom
        ..remind = remind ?? c.remind,
    );
    _changed();
  }

  /// Löscht eine Kategorie; ihre Aufgaben wandern in die erste verbleibende.
  ({TaskCategory target, int moved, Undo undo})? deleteCategory(TaskCategory cat) {
    if (categories.length < 2) return null;
    final c = _cats[cat.id] ?? cat;
    _put(c..deleted = true);
    final target = categories.first;
    final moved = tasks.where((t) => t.categoryId == c.id).toList();
    for (final t in moved) {
      _put(t..categoryId = target.id);
    }
    // Eigene Spalten: ohne die Kategorie weiter; war es die einzige, gilt ihre Nachfolgerin –
    // ohne Kategorie stünde sonst plötzlich alles darin.
    final columns = <String, ({List<String> before, List<String> after})>{};
    for (final k in boardColumns.where((k) => k.categories.contains(c.id))) {
      final before = k.categories, rest = [...before]..remove(c.id);
      _put(k..categories = rest.isEmpty ? [target.id] : rest);
      columns[k.id] = (before: before, after: k.categories);
    }
    // Nachgeladene ältere Aufgaben stehen ab jetzt unter der Nachfolgerin wie alle anderen.
    _rehomeOlder();
    _changed();
    final movedIds = [for (final t in moved) t.id];
    return (
      target: target,
      moved: moved.length,
      // Wie bei [_deleteTask]: der Stand von dann. Zurück wandert nur, was seither niemand
      // anders verschoben oder geändert hat.
      undo: () {
        if (_cats[c.id] case final k? when k.deleted) _put(k..deleted = false);
        for (final id in movedIds) {
          if (_tasks[id] case final t? when t.categoryId == target.id) _put(t..categoryId = c.id);
        }
        columns.forEach((id, v) {
          if (_columns[id] case final k? when listEquals(k.categories, v.after)) _put(k..categories = v.before);
        });
        _rehomeOlder();
        _changed();
      },
    );
  }

  /// Führt Kategorien mit gleichem Namen zusammen (z. B. die Standard-Kategorien zweier
  /// Geräte nach dem ersten Abgleich). Behalten wird die mit der kleinsten ID – so
  /// entscheiden alle Geräte gleich und löschen nie beide.
  void mergeDuplicateCategories() {
    final byName = <String, List<TaskCategory>>{};
    for (final c in categories) {
      (byName[_nameKey(c.name)] ??= []).add(c);
    }
    var changed = false;
    for (final group in byName.values.where((g) => g.length > 1)) {
      group.sort((a, b) => a.id.compareTo(b.id));
      final keep = group.first;
      for (final dup in group.skip(1)) {
        for (final t in _tasks.values.where((t) => t.categoryId == dup.id).toList()) {
          _put(t..categoryId = keep.id);
        }
        for (final c in boardColumns.where((c) => c.categories.contains(dup.id))) {
          _put(c..categories = {for (final id in c.categories) id == dup.id ? keep.id : id}.toList());
        }
        _put(dup..deleted = true);
        changed = true;
      }
    }
    if (!changed) return;
    _rehomeOlder();
    _changed();
  }

  /// Hängt um, was noch an einer hier gelöschten Kategorie hängt – z. B. Aufgaben, die ein
  /// anderes Gerät offline darin angelegt hat und die erst nach dem Löschen ankommen, oder
  /// Spalten, die sie noch nennen. Läuft nach jedem Abruf. Unbekannte Kategorien bleiben.
  void reassignOrphans() {
    if (categories.isEmpty) return;
    var changed = false;
    for (final t in _tasks.values.where((t) => !t.deleted && categoryDeleted(t.categoryId)).toList()) {
      _put(t..categoryId = categoryIdFor(t.categoryId));
      changed = true;
    }
    for (final k in boardColumns) {
      final ids = {for (final id in k.categories) categoryIdFor(id)}.toList();
      if (listEquals(ids, k.categories)) continue;
      _put(k..categories = ids);
      changed = true;
    }
    final older = _rehomeOlder();
    if (changed) {
      _changed();
    } else if (older) {
      notifyListeners();
    }
  }

  /// Nachgeladene ältere Aufgaben ([_older]) unter die gültige Kategorie stellen – nur im
  /// Speicher, ausgehend vom Stand des Servers. Wird so eine Aufgabe angefasst, geht die
  /// Kategorie als Änderung mit hoch. `true`, wenn sich etwas geändert hat.
  bool _rehomeOlder() {
    var changed = false;
    for (final x in _older.values) {
      final raw = _olderSaved[_savedKey(tasksTable, x.id)]?['category_id'];
      final id = categoryIdFor(raw is String ? raw : x.categoryId);
      if (x.categoryId == id) continue;
      x.categoryId = id;
      changed = true;
    }
    return changed;
  }

  int openCount(String catId) => tasks.where((t) => t.categoryId == catId && !t.done).length;

  // Eigene Spalten

  /// Legt eine Spalte an oder ändert [column]. Beim Ändern: `null` = bleibt (siehe [updateTask]).
  void saveBoardColumn(
    BoardColumn? column, {
    String? name,
    String? color,
    List<String>? categories,
    List<String>? periods,
    ColumnStatus? status,
    String? query,
  }) {
    final c = column == null
        ? BoardColumn(
            id: newId(),
            name: name ?? '',
            color: color ?? '',
            position: _columns.values.fold<int>(-1, (m, c) => c.position > m ? c.position : m) + 1,
            updatedAt: nowUtc(),
          )
        : _columns[column.id] ?? column;
    // Das Eingabefeld zählt sichtbare Zeichen, der Server Code-Points (`char_length`): Ein
    // sichtbares Zeichen kann aus vielen bestehen – über der Grenze lehnte er die Zeile ab.
    _put(
      c
        ..name = _maxRunes(name ?? c.name, 300)
        ..color = color ?? c.color
        ..categories = categories ?? c.categories
        ..periods = periods ?? c.periods
        ..status = status ?? c.status
        ..query = _maxRunes(query ?? c.query, 600),
    );
    _changed();
  }

  /// Kürzt [s] auf höchstens [max] Code-Points (so zählt der Server mit `char_length`).
  static String _maxRunes(String s, int max) =>
      s.runes.length <= max ? s : String.fromCharCodes(s.runes.take(max));

  Undo deleteBoardColumn(BoardColumn column) {
    final c = _columns[column.id] ?? column;
    _put(c..deleted = true);
    _changed();
    return () {
      if (_columns[c.id] case final k? when k.deleted) _put(k..deleted = false);
      _changed();
    };
  }

  // Gewohnheiten

  void addHabit({required String name, required String color}) {
    final pos = _habits.values.fold<int>(-1, (m, h) => h.position > m ? h.position : m) + 1;
    final now = nowUtc();
    _put(Habit(id: newId(), name: name, color: color, position: pos, createdAt: now, updatedAt: now));
    _changed();
  }

  /// `null` = bleibt (siehe [updateTask]).
  void updateHabit(Habit habit, {String? name, String? color}) {
    final h = _habits[habit.id] ?? habit;
    _put(
      h
        ..name = name ?? h.name
        ..color = color ?? h.color,
    );
    _changed();
  }

  Undo deleteHabit(Habit habit) {
    final h = _habits[habit.id] ?? habit;
    _put(h..deleted = true);
    _changed();
    return () {
      if (_habits[h.id] case final x? when x.deleted) _put(x..deleted = false);
      _changed();
    };
  }

  void _setLog(String habitId, String day, bool done, {DateTime? at}) {
    final l =
        _logs[HabitLog.keyOf(habitId, day)] ??
        HabitLog(habitId: habitId, day: day, done: false, updatedAt: at ?? nowUtc());
    _put(l..done = done, at: at);
  }

  /// Hakt einen Tag einer Gewohnheit ab oder öffnet ihn wieder. Gibt den neuen Zustand zurück.
  bool toggleHabitDay(String habitId, String day) {
    final on = !habitDone(habitId, day);
    _setLog(habitId, day, on);
    _changed();
    return on;
  }

  /// Setzt einen Tag einer Gewohnheit auf [done] – mit [at] als Zeitpunkt der Änderung (z. B. ein
  /// Tipp im Widget, der erst später ankommt). Ist der Tag seit [at] schon geändert worden (etwa
  /// über den Abgleich von einem anderen Gerät), bleibt dieser neuere Stand. `true`, wenn sich
  /// etwas geändert hat.
  bool setHabitDay(String habitId, String day, bool done, {DateTime? at}) =>
      setHabitDays([(habitId: habitId, day: day, done: done, at: at)]) == 1;

  /// Wie [setHabitDay] für mehrere Tage auf einmal – mit nur einer Meldung und einem Abgleich.
  /// Gibt zurück, wie viele Tage sich geändert haben.
  int setHabitDays(Iterable<({String habitId, String day, bool done, DateTime? at})> days) {
    var changed = 0;
    for (final (:habitId, :day, :done, :at) in days) {
      final l = _logs[HabitLog.keyOf(habitId, day)];
      if (l != null && at != null && !l.updatedAt.isBefore(at)) continue;
      if (habitDone(habitId, day) == done) continue;
      _setLog(habitId, day, done, at: at);
      changed++;
    }
    if (changed > 0) _changed();
    return changed;
  }

  /// Alle Gewohnheiten für heute abhaken – oder alle wieder öffnen, wenn schon alle erledigt sind.
  bool toggleAllHabitsToday() {
    final k = isoDate(today());
    final hs = habits;
    // Ohne Gewohnheiten gibt es nichts abzuhaken – kein Schreiben, kein Sync-Anstoß.
    if (hs.isEmpty) return false;
    final all = hs.every((h) => habitDone(h.id, k));
    for (final h in hs) {
      // Schon im Zielzustand: nicht neu stempeln und nicht noch einmal hochladen.
      if (habitDone(h.id, k) != !all) _setLog(h.id, k, !all);
    }
    _changed();
    return !all;
  }

  int habitStreak(String habitId) => streak((d) => habitDone(habitId, isoDate(d)));

  // Wochenblöcke

  int addBlocks({
    required String name,
    required String color,
    required List<int> days,
    required int start,
    required int end,
    required bool repeat,
    required DateTime weekStart,
    String? taskId,
    int remind = remindNone,
  }) {
    for (final d in days) {
      _put(
        WeekBlock(
          id: newId(),
          name: name,
          color: color,
          day: d,
          start: start,
          end: end,
          repeat: repeat,
          weekStart: repeat ? null : _blockWeek(weekStart, d),
          taskId: taskId,
          remind: remind,
          updatedAt: nowUtc(),
        ),
      );
    }
    _changed();
    return days.length;
  }

  /// `null` = bleibt (siehe [updateTask]). [weekStart] ist die gezeigte Woche: Ändert sich
  /// [day] oder [repeat], merkt sich ein einmaliger Block danach seine Woche.
  void updateBlock(
    WeekBlock block, {
    String? name,
    String? color,
    int? day,
    int? start,
    int? end,
    bool? repeat,
    required DateTime weekStart,
    int? remind,
  }) {
    final b = _blocks[block.id] ?? block;
    final d = day ?? b.day, once = !(repeat ?? b.repeat);
    _put(
      b
        ..name = name ?? b.name
        ..color = color ?? b.color
        ..day = d
        ..start = start ?? b.start
        ..end = end ?? b.end
        ..repeat = !once
        ..weekStart = day == null && repeat == null ? b.weekStart : (once ? _blockWeek(weekStart, d) : null)
        ..remind = remind ?? b.remind,
    );
    _changed();
  }

  Undo deleteBlock(WeekBlock block) {
    final b = _blocks[block.id] ?? block;
    _put(b..deleted = true);
    _changed();
    return () {
      if (_blocks[b.id] case final x? when x.deleted) _put(x..deleted = false);
      _changed();
    };
  }

  /// Der Tag mit Wochentag [day] (0 = Montag) in der gezeigten Woche ab [shownStart].
  static DateTime dayInWeek(DateTime shownStart, int day) => addDays(shownStart, (day - wdIndex(shownStart)) % 7);

  /// Einmalige Blöcke merken sich den Montag ihrer Woche – auch wenn die gezeigte Woche
  /// an einem anderen Tag beginnt ([shownStart]).
  static String _blockWeek(DateTime shownStart, int day) => isoDate(monday(dayInWeek(shownStart, day)));

  /// Blöcke am Tag [date]: die wöchentlichen dieses Wochentags und die einmaligen dieser Woche.
  List<WeekBlock> blocksOn(DateTime date) => blocksFor(wdIndex(date), monday(date));

  /// Aufgaben (IDs), für die am Tag [date] schon ein Block eingeplant ist.
  Set<String> plannedOn(DateTime date) => {for (final b in blocksOn(date)) ?b.taskId};

  /// Sortiert [tasks] stabil so um, dass die an [date] schon eingeplanten hinten stehen –
  /// in der Auswahl sind sie dann nicht mehr im Weg.
  List<Task> plannedLast(List<Task> tasks, DateTime date) {
    final planned = plannedOn(date);
    if (planned.isEmpty) return tasks;
    return [...tasks.where((t) => !planned.contains(t.id)), ...tasks.where((t) => planned.contains(t.id))];
  }

  /// Blöcke eines Wochentags (0 = Montag) in der Woche ab dem Montag [weekStart].
  List<WeekBlock> blocksFor(int day, DateTime weekStart) {
    final w = isoDate(weekStart);
    return blocks.where((b) => b.day == day && (b.repeat || b.weekStart == w)).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
  }

  // ---------- Sync: Änderungen von Supabase übernehmen ----------

  /// Übernimmt Zeilen vom Server. Je Feld gewinnt der neuere Wert (siehe `field_merge.dart`);
  /// lokale Änderungen, die neuer sind, bleiben und werden später hochgeladen. Zeilen ohne
  /// Zeitstempel je Feld gewinnen oder verlieren wie früher als Ganzes nach `updated_at`.
  ///
  /// Ältere erledigte Aufgaben (siehe [doneKeepLocal]), die nicht am Gerät liegen, werden
  /// gar nicht erst gespeichert – es bleibt nur ihr Merkzettel für die Statistik. So füllt
  /// das erste Anmelden auf einem neuen Gerät die Statistik, ohne alles herunterzuladen, und
  /// eine ausgelagerte Aufgabe kommt beim nächsten Abruf nicht zurück. Hat ein anderes Gerät
  /// sie verändert (z. B. wieder geöffnet), ist sie nicht mehr „alt erledigt“ und kommt
  /// normal an.
  ///
  /// [returning] (nur bei Unteraufgaben): Aufgaben, die gerade aus dem Archiv zurückkommen –
  /// ihre Unteraufgaben werden übernommen, obwohl die Aufgabe selbst noch nur online liegt.
  Future<void> applyRemote(TableSpec t, List<Map<String, Object?>> rows, {Set<String> returning = const {}}) async {
    if (rows.isEmpty) return;
    final now = nowUtc();
    final accepted = <Map<String, Object?>>[];
    final ahead = <Map<String, Object?>>[];
    final notes = <ArchivedDone>[];
    var olderChanged = false;
    for (final r in rows) {
      // Eine unlesbare Zeile (z. B. direkt in der Datenbank geändert) überspringen und zählen –
      // sonst bliebe der Abruf dieser und aller folgenden Tabellen für immer hängen.
      try {
        if (t.name == 'tasks' && !_tasks.containsKey(r['id'])) {
          final x = Task.fromJson(r);
          final loaded = _older[x.id];
          olderChanged = olderChanged || loaded != null;
          final stays = x.isOldDone(now) && !x.deleted;
          if (loaded != null && stays) {
            // Gerade nachgeladen und angezeigt: den neuen Stand zeigen. Die Unteraufgaben und
            // ihr gemerkter Stand bleiben – sonst bekäme eine Änderung daran keinen Zeitstempel.
            _older[x.id] = x..subs = loaded.subs;
            _remember(t, x.toJson(), r, older: true);
          } else if (loaded != null) {
            // Gelöscht oder nicht mehr „alt erledigt“: Sie ist keine Nachgeladene mehr.
            _older.remove(x.id);
            _olderSaved.remove(_savedKey(tasksTable, x.id));
            for (final s in loaded.subs) {
              _olderSaved.remove(_savedKey(subtasksTable, s.id));
            }
          }
          if (x.isOldDone(now)) {
            // Der Server hat sie wieder geliefert: „Ältere laden“ darf sie erneut anfragen.
            _olderMissing.remove(x.id);
            final a = x.archived;
            if (_archived[x.id] != a) {
              _archived[x.id] = a;
              notes.add(a);
              olderChanged = true;
            }
            continue;
          }
        }
        // Unteraufgaben einer nachgeladenen älteren Aufgabe: im Speicher bei ihr ablösen, sonst
        // zeigte sie (und speicherte beim Anfassen) dauerhaft den alten Stand.
        final older = t.name == 'subtasks' && !returning.contains(r['task_id']) ? _older[r['task_id']] : null;
        if (older != null) {
          olderChanged = _olderSub(older, r) || olderChanged;
          continue;
        }
        // Unteraufgaben einer ausgelagerten Aufgabe bleiben ebenfalls online.
        if (t.name == 'subtasks' && _onlyOnline(r['task_id']) && !returning.contains(r['task_id'])) continue;
        final merged = _merge(t, r);
        if (merged == null) continue;
        _ingest(t, merged.row);
        (merged.ahead ? ahead : accepted).add(merged.row);
        if (t.name == 'tasks') _unarchive(merged.row['id'] as String);
      } on Object catch (e) {
        skippedRemote++;
        debugPrint('Zeile in ${t.name} vom Server unlesbar: ${e.runtimeType}');
      }
    }
    final changed = accepted.isNotEmpty || ahead.isNotEmpty || olderChanged;
    // Die Unteraufgaben gleich wieder anhängen, nicht erst nach dem Warten auf die Datenbank:
    // `_ingest` legt neue Aufgaben-Objekte ohne Unteraufgaben ab. Speicherte der Nutzer in
    // diesem Fenster das Formular, fände es keine und legte alle noch einmal an.
    if (changed) {
      _attachSubs();
      // Neuer Stand vom Server (oder eine dort gelöschte Kategorie): wieder unter die gültige.
      _rehomeOlder();
    }
    // Alle Schreibvorgänge sofort abschicken (ohne `await` dazwischen): Ändert der Nutzer
    // währenddessen eine dieser Zeilen, landet seine Änderung sicher danach in der Datenbank.
    try {
      await [
        if (notes.isNotEmpty) db.putArchived(notes),
        if (accepted.isNotEmpty) db.putAll(t, accepted, dirty: false),
        // Zusammengeführt, aber mit lokalen Änderungen, die der Server noch nicht hat: bleibt
        // in der Warteschlange.
        if (ahead.isNotEmpty) db.putAll(t, ahead, dirty: true),
      ].wait;
    } on Object catch (e) {
      // Der Speicher ist schon geändert, die Datenbank nicht: neu laden, sonst hielte der
      // nächste Abruf diese Zeilen für bekannt. Der Fehler bricht den Abgleich ab, der Zeiger
      // des Abrufs rückt nicht weiter.
      await _reload();
      // Die eigentliche Ursache weiterreichen, nicht die Hülle von `.wait` (fürs Log).
      if (e is ParallelWaitError<Object?, List<AsyncError?>>) {
        final first = e.errors.nonNulls.first;
        Error.throwWithStackTrace(first.error, first.stackTrace);
      }
      rethrow;
    }
    if (changed) notifyListeners();
  }

  /// Übernimmt die Server-Zeile [r] einer Unteraufgabe der nachgeladenen Aufgabe [o] – nur in
  /// den Speicher, wie die Aufgabe selbst. `true`, wenn sich etwas geändert hat.
  bool _olderSub(Task o, Map<String, Object?> r) {
    final merged = _merge(subtasksTable, r, older: true);
    if (merged == null) return false;
    final s = Subtask.fromJson(merged.row);
    _remember(subtasksTable, s.toJson(), merged.row, older: true);
    o.subs = [
      for (final x in o.subs)
        if (x.id != s.id) x,
      if (!s.deleted) s,
    ]..sort(_subOrder);
    return true;
  }

  /// Aufgaben aus [rows], die bisher nur online lagen und jetzt verändert zurückkommen. Ihre
  /// Unteraufgaben holt der Abgleich eigens dazu: Die haben sich nicht geändert und kämen
  /// über den normalen Abruf nicht noch einmal.
  List<String> returningFromArchive(List<Map<String, Object?>> rows) {
    final now = nowUtc();
    return [
      for (final r in rows)
        if (_onlyOnline(r['id']))
          if (_read(() => Task.fromJson(r)) case final x? when !x.isOldDone(now)) x.id,
    ];
  }

  /// Liest ein Modell aus einer Server-Zeile – `null`, wenn sie unlesbar ist.
  static T? _read<T>(T Function() read) {
    try {
      return read();
    } on Object {
      return null;
    }
  }

  // ---------- Ältere erledigte Aufgaben: nur online ----------

  /// Nimmt erledigte Aufgaben vom Gerät, die vor mehr als [doneKeepLocal] abgehakt wurden
  /// und schon hochgeladen sind (samt Unteraufgaben). Nur der `SyncService` ruft das auf,
  /// also nur im Modus „Auf allen Geräten“ mit Konto. Das ist kein Löschen – in Supabase
  /// ändert sich nichts. Was noch in der Warteschlange steht, bleibt am Gerät.
  /// Gibt zurück, wie viele Aufgaben ausgelagert wurden.
  Future<int> archiveOldDone() async {
    final now = nowUtc();
    if (!_tasks.values.any((t) => t.isOldDone(now))) return 0;
    await flush();
    final waiting = await db.dirtyTaskIds();
    // Während der Abfrage hat sich etwas geändert: beim nächsten Abgleich wieder versuchen.
    if (_writes.isNotEmpty) return 0;
    final gone = [
      for (final t in _tasks.values)
        if (t.isOldDone(now) && !waiting.contains(t.id)) t,
    ];
    if (gone.isEmpty) return 0;
    final ids = {for (final t in gone) t.id};
    final notes = [for (final t in gone) t.archived];
    // Der gespeicherte Stand wandert mit: zu den nachgeladenen, wenn die Aufgabe zu sehen bleibt.
    void forget(TableSpec table, String id, {required bool keep}) {
      final row = _saved.remove(_savedKey(table, id));
      if (keep && row != null) _olderSaved[_savedKey(table, id)] = row;
    }

    for (final s in _subs.values.where((s) => ids.contains(s.taskId))) {
      forget(subtasksTable, s.id, keep: !s.deleted && _tasks[s.taskId]?.deleted == false);
    }
    _tasks.removeWhere((id, _) => ids.contains(id));
    _subs.removeWhere((_, s) => ids.contains(s.taskId));
    for (final (i, t) in gone.indexed) {
      _archived[t.id] = notes[i];
      forget(tasksTable, t.id, keep: !t.deleted);
      // Bis zum Ende der Sitzung bleibt sie zu sehen – es soll nichts unter der Hand verschwinden.
      if (!t.deleted) _older[t.id] = t;
    }
    notifyListeners();
    try {
      await db.moveToArchive(notes);
    } on Object {
      // Die Datenbank hat alles zurückgenommen: der Speicher auch.
      await _reload();
      rethrow;
    }
    await flush();
    return gone.length;
  }

  /// Legt nachgeladene ältere erledigte Aufgaben im Speicher ab (nicht in der lokalen
  /// Datenbank). [requested] sind die angefragten IDs: Was der Server dazu nicht (mehr) als
  /// alte erledigte Aufgabe liefert, wird in dieser Sitzung nicht noch einmal angefragt.
  void addOlder(List<String> requested, List<Map<String, Object?>> tasks, List<Map<String, Object?>> subs) {
    final taskRows = {for (final r in tasks) r['id']: r}, subRows = {for (final r in subs) r['id']: r};
    // Passt eine Zeile nicht mehr zum Merkzettel, hat ein Abgleich während des Holens Neueres
    // gebracht (z. B. am anderen Gerät gelöscht): nicht ablegen, aber später wieder anfragen.
    final stale = {
      for (final r in tasks)
        if (_read(() => Task.fromJson(r)) case final x? when _stale(x)) x.id,
    };
    for (final x in readOlder(tasks, subs)) {
      _older[x.id] = x;
      _remember(tasksTable, x.toJson(), taskRows[x.id]!, older: true);
      for (final s in x.subs) {
        _remember(subtasksTable, s.toJson(), subRows[s.id]!, older: true);
      }
    }
    _olderMissing.addAll(
      requested.where((id) => !_older.containsKey(id) && !_tasks.containsKey(id) && !stale.contains(id)),
    );
    _rehomeOlder();
    notifyListeners();
  }

  /// Macht aus Server-Zeilen die älteren erledigten Aufgaben samt Unteraufgaben, ohne sie zu
  /// behalten (für den Export). Was am Gerät liegt oder nicht mehr dazugehört, bleibt weg.
  List<Task> readOlder(List<Map<String, Object?>> tasks, List<Map<String, Object?>> subs) {
    final now = nowUtc();
    final subsOf = <String, List<Subtask>>{};
    for (final r in subs) {
      final s = _read(() => Subtask.fromJson(r));
      if (s != null && !s.deleted) (subsOf[s.taskId] ??= []).add(s);
    }
    return [
      for (final r in tasks)
        if (_read(() => Task.fromJson(r)) case final x?
            when !x.deleted && x.isOldDone(now) && _onlyOnline(x.id) && !_older.containsKey(x.id) && !_stale(x))
          x..subs = ((subsOf[x.id] ?? [])..sort(_subOrder)),
    ];
  }

  /// Die nur online liegende Aufgabe [x] (vom Server geholt) passt nicht mehr zu ihrem
  /// Merkzettel: Der Abgleich hat inzwischen einen anderen Stand gebracht, [x] ist veraltet.
  bool _stale(Task x) {
    final a = _archived[x.id];
    return a != null && x.done && x.doneAt != null && a != x.archived;
  }

  /// Ob die Server-Zeile [r] etwas Neues bringt: `false`, wenn hier schon derselbe oder ein
  /// neuerer Stand liegt – so auch beim Echo des eigenen Uploads über Realtime.
  bool isNews(TableSpec t, Map<String, Object?> r) => _merge(t, r) != null;

  /// Die Zeile, die nach dem Abruf von [r] hier gelten soll – `null`, wenn [r] nichts Neues
  /// bringt. `ahead` = sie enthält lokale Änderungen, die der Server noch nicht hat.
  /// [older] = die Zeile gehört zu einer nachgeladenen Aufgabe (Stand in [_olderSaved]).
  ({Map<String, Object?> row, bool ahead})? _merge(TableSpec t, Map<String, Object?> remote, {bool older = false}) {
    // Fehlt dem Server eine neuere Spalte (älteres `schema.sql`), bleibt ihr Wert am Gerät –
    // sonst löschte jeder Abruf, was nur hier gespeichert ist. `field_times` nicht: Ohne sie
    // gilt die Zeile vom Server als Ganzes.
    final saved = (older ? _olderSaved : _saved)[_savedKey(t, remote['id'])];
    final r = {
      for (final k in t.columns.keys)
        if (!remote.containsKey(k) && k != fieldTimesColumn && saved != null) k: saved[k],
      ...remote,
    };
    Map<String, Object?> columns() => {for (final k in t.columns.keys) k: r[k]};
    if (t.groups.isEmpty) {
      // Gewohnheits-Haken: nur ein Feld, die neuere Zeile gewinnt.
      final existing = _logs[HabitLog.keyOf(r['habit_id'] as String, (r['day'] as String).substring(0, 10))];
      final newer = existing == null || DateTime.parse(r['updated_at'] as String).toUtc().isAfter(existing.updatedAt);
      return newer ? (row: columns(), ahead: false) : null;
    }
    final local = saved;
    if (local == null) return (row: columns(), ahead: false);
    // Über das Modell gelesen, damit die Werte so aussehen wie die gespeicherten (z. B. Uhrzeit).
    final same = switch (t.name) {
      'categories' => TaskCategory.fromJson(r).toJson(),
      'tasks' => Task.fromJson(r).toJson(),
      'subtasks' => Subtask.fromJson(r).toJson(),
      'habits' => Habit.fromJson(r).toJson(),
      'week_blocks' => WeekBlock.fromJson(r).toJson(),
      'board_columns' => BoardColumn.fromJson(r).toJson(),
      // Neue Tabelle mit Feld-Gruppen hier ergänzen, sonst liefe die rohe Server-Zeile weiter.
      _ => throw StateError('_merge: ${t.name} fehlt'),
    };
    return mergeRemote(t, local, {...same, fieldTimesColumn: r[fieldTimesColumn]});
  }
}
