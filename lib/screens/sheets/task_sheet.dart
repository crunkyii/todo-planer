import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../data/models.dart';
import '../../data/store.dart';
import '../../services/launch_commands.dart' show maxLaunchTitle;
import '../../theme/tokens.dart';
import '../../util/dates.dart';
import '../../util/fmt.dart';
import '../../util/task_logic.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/pickers.dart';
import '../../widgets/pressable.dart';
import '../../widgets/ui.dart';
import '../ui_state.dart';
import 'remind_field.dart';
import 'sheet_parts.dart';

/// Höchstlänge der Notiz in sichtbaren Zeichen (der Server erlaubt das Zehnfache, siehe schema.sql).
const maxNotesLength = 2000;

/// Welches Kärtchen unter „Fällig am“ / „Uhrzeit“ aufgeklappt ist.
enum _Picker { date, time }

/// Eine Zeile im Abschnitt „Unteraufgaben“. [id] ist gesetzt, wenn es die Unteraufgabe schon gibt.
class _SubEdit {
  _SubEdit(String text, {this.id}) : ctrl = TextEditingController(text: text), focus = FocusNode();
  final String? id;
  final TextEditingController ctrl;
  final FocusNode focus;
}

/// Eingabefeld für den Titel: Das Wort, das die Aufgabe jährlich macht („Geburtstag“),
/// wird farbig hinterlegt – so sieht man sofort, dass die Wiederholung aktiv ist. Mit selbst
/// gewählter Wiederholung ([marked] `false`) zählt das Wort nicht mehr und bleibt schlicht.
class _TitleController extends TextEditingController {
  _TitleController({super.text});

  bool marked = true;

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final m = marked ? yearlyMatch(text) : null;
    if (m == null) return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    final tok = context.tok;
    final mark = TextStyle(color: tok.p, fontWeight: FontWeight.w600, backgroundColor: tok.p.withValues(alpha: 0.16));
    // Das Wort, das die Tastatur gerade vorschlägt, bleibt unterstrichen – wie in jedem Textfeld.
    final composing = withComposing && value.isComposingRangeValid ? value.composing : null;
    const underline = TextStyle(decoration: TextDecoration.underline);
    final cuts = {
      0,
      m.start,
      m.end,
      text.length,
      if (composing != null) ...[composing.start, composing.end],
    }.toList()..sort();
    return TextSpan(
      style: style,
      children: [
        for (var i = 0; i + 1 < cuts.length; i++)
          TextSpan(
            text: text.substring(cuts[i], cuts[i + 1]),
            style: (cuts[i] >= m.start && cuts[i + 1] <= m.end ? mark : const TextStyle()).merge(
              composing != null && cuts[i] >= composing.start && cuts[i + 1] <= composing.end ? underline : null,
            ),
          ),
      ],
    );
  }
}

/// Neue Aufgabe oder Aufgabe bearbeiten: Titel, Kategorie, Abgabe, Uhrzeit, Unteraufgaben.
class TaskSheet extends StatefulWidget {
  const TaskSheet({super.key, required this.task, required this.preset, this.initialTitle, required this.ui});
  final Task? task;
  final DateTime? preset;

  /// Titel, mit dem eine neue Aufgabe beginnt (beim Bearbeiten ohne Wirkung).
  final String? initialTitle;
  final UiState ui;

  @override
  State<TaskSheet> createState() => _TaskSheetState();
}

class _TaskSheetState extends State<TaskSheet> {
  late final _TitleController _title;
  late final TextEditingController _notes;
  late String _cat;
  late DateTime _date;
  int? _time;
  late int? _remind;

  /// Die Benachrichtigung selbst gewählt – dann übernimmt eine neue Aufgabe beim Wechsel der
  /// Kategorie nicht mehr deren Voreinstellung.
  bool _remindTouched = false;
  late bool _dateTouched;
  late List<_SubEdit> _subs;

  /// Die Unteraufgaben, die es beim Öffnen gab (ID → Titel) – nur diese kann das Formular löschen.
  late final Map<String, String> _openedSubs;

  /// Der Stand beim Öffnen – gespeichert wird nur, was davon abweicht (siehe [changed]).
  late final ({String title, String notes, String cat, DateTime date, int? time, int remind, Recurrence? recurrence})?
  _opened;
  bool _catOpen = false;
  late bool _dateOpen;
  late bool _subsOpen;
  late bool _notesOpen;
  _Picker? _picker;
  String? _error;
  bool _remindError = false;

  /// Die Wiederholung selbst gewählt (oder beim Öffnen schon gespeichert). Sonst schlägt der
  /// Titel sie vor: „Geburtstag“ → jährlich – und gespeichert wird keine, damit es so bleibt.
  late bool _repeatTouched;
  late Recurrence _repeat;

  // Vorschlag (und Hinweis „Wiederholt sich jedes Jahr“) nachziehen, sobald das Wort getippt ist.
  void _titleChanged() {
    if (_repeatTouched) return;
    final r = isYearly(_title.text) ? Recurrence.yearly : Recurrence.none;
    if (r != _repeat) setState(() => _repeat = r);
  }

  void _pickRepeat(Recurrence r) => setState(() {
    _repeat = r;
    _repeatTouched = true;
    _title.marked = false;
  });

  @override
  void initState() {
    super.initState();
    final store = context.app.store;
    final t = widget.task;
    final cats = store.categories;
    _title = _TitleController(text: t?.title ?? widget.initialTitle ?? '')..addListener(_titleChanged);
    _notes = TextEditingController(text: t?.notes ?? '');
    _repeatTouched = t?.recurrence != null;
    _title.marked = !_repeatTouched;
    _repeat = t == null ? (isYearly(_title.text) ? Recurrence.yearly : Recurrence.none) : repeatOf(t);
    final f = widget.ui.filterIn(cats);
    _cat =
        t?.categoryId ??
        (f != filterAll && f != filterHabits
            ? f
            // sonst die Kategorie, die man zuletzt am häufigsten benutzt hat
            : (suggestCategory(store.tasks, [for (final c in cats) c.id]) ?? ''));
    _date = t?.dueDate ?? widget.preset ?? addDays(today(), store.catOf(_cat).offset);
    _remind = t?.remind ?? store.catOf(_cat).remind;
    _time = t?.dueTime;
    _dateTouched = t != null || widget.preset != null;
    _subs = [for (final s in t?.subs ?? const <Subtask>[]) _SubEdit(s.title, id: s.id)];
    _openedSubs = {for (final s in _subs) s.id!: s.ctrl.text};
    _opened = t == null
        ? null
        : (
            title: t.title,
            notes: t.notes,
            cat: t.categoryId,
            date: t.dueDate,
            time: t.dueTime,
            remind: t.remind,
            recurrence: t.recurrence,
          );
    _dateOpen = widget.preset != null;
    _subsOpen = _subs.isNotEmpty;
    _notesOpen = _notes.text.isNotEmpty;
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    for (final s in _subs) {
      s.ctrl.dispose();
      s.focus.dispose();
    }
    super.dispose();
  }

  void _togglePicker(_Picker p) => setState(() => _picker = _picker == p ? null : p);

  void _addSub() {
    final s = _SubEdit('');
    setState(() => _subs.add(s));
    WidgetsBinding.instance.addPostFrameCallback((_) => s.focus.requestFocus());
  }

  void _save() {
    final app = context.app;
    final l = context.l;
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = l.errTaskTitle);
      return;
    }
    final remind = _remind;
    if (remind == null) {
      setState(() {
        _error = null;
        _remindError = true;
        _dateOpen = true; // sonst sieht man weder Feld noch Meldung
      });
      return;
    }
    // Der Stand von jetzt, nicht der vom Öffnen: Der Abgleich kann die Aufgabe inzwischen
    // ersetzt (abgehakt, Unteraufgabe erledigt) oder gelöscht haben.
    final opened = widget.task;
    final t = opened == null ? null : app.store.taskById(opened.id);
    if (opened != null && t == null) return closeSheetItemGone(context);
    final subs = [
      for (final s in _subs)
        if (s.ctrl.text.trim().isNotEmpty) (id: s.id, title: s.ctrl.text.trim()),
    ];
    final notes = _notes.text.trim();
    // Wurde die gewählte Kategorie inzwischen (z. B. auf einem anderen Gerät) gelöscht,
    // landet die Aufgabe in ihrer Nachfolgerin – nie mit leerer Kategorie.
    if (app.store.categories.isEmpty) app.ensureCategoriesNow(l);
    final cat = app.store.catOf(_cat).id;
    if (t == null) {
      app.store.addTask(
        title: title,
        notes: notes,
        categoryId: cat,
        dueDate: _date,
        dueTime: _time,
        remind: remind,
        recurrence: _repeatTouched ? _repeat : null,
        subs: [for (final s in subs) (title: s.title, done: false)],
      );
    } else {
      // Entfernt ist, was beim Öffnen da war und jetzt fehlt (gelöscht oder leer gemacht) –
      // was erst danach am anderen Gerät dazukam, bleibt.
      final kept = {for (final s in subs) s.id};
      final o = _opened!;
      // Nur, was der Nutzer geändert hat – sonst überschriebe das Formular, was ein anderes
      // Gerät inzwischen geändert hat. Liegt die Aufgabe in einer gelöschten Kategorie, zieht sie
      // trotzdem in die Nachfolgerin – nicht aber bei einer hier noch unbekannten (Kategorien
      // noch nicht abgeglichen): Dann zeigte `catOf` nur ersatzweise die erste.
      final repeat = _repeatTouched ? _repeat : null;
      app.store.updateTask(
        t,
        title: changed(title, o.title),
        categoryId: _cat != o.cat || app.store.categoryDeleted(t.categoryId) ? cat : null,
        dueDate: sameDay(_date, o.date) ? null : _date,
        dueTime: _time == o.time ? Store.keepTime : _time,
        remind: changed(remind, o.remind),
        recurrence: repeat == o.recurrence ? null : repeat,
        subs: [for (final s in subs) (id: s.id, title: s.id != null && _openedSubs[s.id] == s.title ? null : s.title)],
        removedSubIds: _openedSubs.keys.toSet().difference(kept),
        notes: changed(notes, o.notes),
      );
    }
    Navigator.pop(context);
    showSavedToast(context, isNew: t == null);
  }

  void _delete() {
    final app = context.app;
    final l = context.l;
    final t = app.store.taskById(widget.task!.id);
    if (t == null) return closeSheetItemGone(context);
    Navigator.pop(context);
    final undo = app.store.deleteTask(t);
    app.snack.show(l.deletedItem(t.title), undo: undo);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final tok = context.tok;
    final f = Fmt.of(context);
    final store = context.app.store;
    final cat = store.catOf(_cat);
    final cc = tok.item(cat.color);
    final due = f.dayTime(_date, _time);
    final infoText = cat.offset > 0
        ? l.infoListFrom(l.infoHandIn(f.inText(due)), f.inText(f.day(addDays(_date, -cat.offset))))
        : l.infoDue(f.inText(due));
    final isEdit = widget.task != null;
    final repeatHint = f.repeatHint(_repeat);

    return SheetBody(
      footer: [
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(
            children: [
              // Chip und Symbole in einer eigenen Reihe: So bekommt der Chip den ganzen freien
              // Platz (bis zur Maximalbreite) und muss ihn nicht mit einem Spacer teilen.
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Pressable(
                        onTap: () => setState(() => _catOpen = !_catOpen),
                        semanticLabel: l.categoryLabel(cat.name),
                        excludeChildSemantics: true,
                        child: Container(
                          height: 36,
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width <= Sizes.narrowWidth ? 112 : 150,
                          ),
                          padding: const EdgeInsets.fromLTRB(10, 0, 12, 0),
                          margin: const EdgeInsets.only(right: 4),
                          decoration: BoxDecoration(color: cc.ct, borderRadius: BorderRadius.circular(Sizes.rPill)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Dot(cc.c),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  cat.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: Fs.base, fontWeight: FontWeight.w500, color: cc.ci),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconBtn(
                      Ic.calendar,
                      size: 22,
                      label: l.dateAndTime,
                      pressed: _dateOpen,
                      onTap: () => setState(() => _dateOpen = !_dateOpen),
                    ),
                    IconBtn(
                      Ic.subtasks,
                      size: 22,
                      label: l.subtasks,
                      pressed: _subsOpen,
                      onTap: () {
                        setState(() => _subsOpen = !_subsOpen);
                        if (_subsOpen && _subs.isEmpty) _addSub();
                      },
                    ),
                    IconBtn(
                      Ic.notes,
                      size: 22,
                      label: l.notes,
                      pressed: _notesOpen,
                      onTap: () => setState(() => _notesOpen = !_notesOpen),
                    ),
                    if (isEdit) IconBtn(Ic.trash, size: 22, label: l.deleteTask, onTap: _delete),
                  ],
                ),
              ),
              Pressable(
                onTap: _save,
                semanticLabel: isEdit ? l.save : l.add,
                child: Container(
                  width: 52,
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: tok.p, shape: BoxShape.circle),
                  child: AppIcon(isEdit ? Ic.check : Ic.send, size: 24, stroke: 2.2, color: tok.onP),
                ),
              ),
            ],
          ),
        ),
      ],
      children: [
        AppInput(
          controller: _title,
          hint: l.newTask,
          semanticLabel: l.task,
          maxLength: maxLaunchTitle,
          filled: true,
          height: 52,
          fontSize: Fs.slim,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
        ),
        if (_error != null) SheetError(_error!, margin: const EdgeInsets.fromLTRB(6, 8, 6, 0)),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 0),
          child: Text(
            infoText,
            style: TextStyle(fontSize: Fs.meta, color: tok.sub, fontFeatures: Fs.tabular),
          ),
        ),
        if (repeatHint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
            child: Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  AppIcon(Ic.sync, size: 15, color: tok.p),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      repeatHint,
                      style: TextStyle(fontSize: Fs.meta, fontWeight: FontWeight.w500, color: tok.p),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (_catOpen)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final k in store.categories)
                  AppChip(
                    label: k.name,
                    selected: k.id == _cat,
                    colors: tok.item(k.color),
                    height: 34,
                    onTap: () => setState(() {
                      _cat = k.id;
                      _catOpen = false;
                      if (!_dateTouched) _date = addDays(today(), k.offset);
                      if (widget.task == null && !_remindTouched) {
                        _remind = k.remind;
                        _remindError = false;
                      }
                    }),
                  ),
              ],
            ),
          ),
        if (_dateOpen)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DateTimeButton(
                        icon: Ic.calendar,
                        label: l.dueOn,
                        value: f.dateLabel(_date),
                        open: _picker == _Picker.date,
                        onTap: () => _togglePicker(_Picker.date),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DateTimeButton(
                        icon: Ic.clock,
                        label: l.time,
                        value: _time == null ? l.none : f.time(_time!),
                        open: _picker == _Picker.time,
                        onTap: () => _togglePicker(_Picker.time),
                      ),
                    ),
                  ],
                ),
                if (_picker == _Picker.date)
                  PopCard(
                    child: MiniCalendar(
                      selected: _date,
                      onPick: (d) => setState(() {
                        _date = d;
                        _dateTouched = true;
                      }),
                    ),
                  ),
                if (_picker == _Picker.time)
                  PopCard(
                    child: TimeWheel(
                      value: _time,
                      step: 5,
                      quick: [
                        (minutes: null, label: l.timeNone),
                        for (final h in const [8, 12, 16, 20]) (minutes: h * 60, label: f.time(h * 60)),
                      ],
                      onQuick: (q) => setState(() {
                        _time = q.minutes;
                        _dateTouched = true;
                      }),
                      onChanged: (v) => setState(() {
                        _time = v;
                        _dateTouched = true;
                      }),
                    ),
                  ),
                RemindField(
                  value: _remind,
                  hasTime: _time != null,
                  error: _remindError ? l.errRemindMinutes : null,
                  onChanged: (v) => setState(() {
                    _remind = v;
                    _remindTouched = true;
                    _remindError = false;
                  }),
                ),
                LabeledField(
                  label: l.repeat,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final r in Recurrence.values)
                        // Nur so breit wie der Text – sonst füllte jeder Chip eine ganze Zeile.
                        IntrinsicWidth(
                          child: AppChip(
                            label: f.repeatLabel(r),
                            selected: r == _repeat,
                            height: 34,
                            onTap: () => _pickRepeat(r),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (_subsOpen)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final s in _subs)
                  Padding(
                    key: ObjectKey(s),
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: AppInput(
                            controller: s.ctrl,
                            focusNode: s.focus,
                            hint: l.subtask,
                            semanticLabel: l.subtask,
                            maxLength: 120,
                            height: 40,
                            fontSize: Fs.body,
                            textInputAction: TextInputAction.next,
                            onSubmitted: (_) => _addSub(),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconBtn(
                          Ic.x,
                          size: 18,
                          label: l.removeSubtask,
                          onTap: () => setState(() {
                            _subs.remove(s);
                            s.ctrl.dispose();
                            s.focus.dispose();
                          }),
                        ),
                      ],
                    ),
                  ),
                // Gehört zum Eingeben: Die Tastatur bleibt offen und springt ins neue Feld.
                TextFieldTapRegion(
                  child: AppButton(label: l.subtask, icon: Ic.plus, kind: BtnKind.text, padding: 8, onTap: _addSub),
                ),
              ],
            ),
          ),
        if (_notesOpen)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: AppInput(
              controller: _notes,
              hint: l.notesHint,
              semanticLabel: l.notes,
              maxLength: maxNotesLength,
              multiline: true,
              fontSize: Fs.meta + 1.5,
              autofocus: widget.task == null || _notes.text.isEmpty,
            ),
          ),
      ],
    );
  }
}
