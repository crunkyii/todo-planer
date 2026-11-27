import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../data/models.dart';
import '../../theme/tokens.dart';
import '../../util/fmt.dart';
import '../../util/task_logic.dart';
import '../../widgets/pickers.dart';
import '../../widgets/select.dart';
import '../../widgets/ui.dart';
import '../ui_state.dart';
import 'remind_field.dart';
import 'sheet_parts.dart';

/// Neue Kategorie oder Kategorie bearbeiten: Name, Farbe, Vorlauf („wann erledigen“),
/// ab welchem Abschnitt ihre Aufgaben in der Liste stehen und die Benachrichtigung, mit der
/// neue Aufgaben darin beginnen.
class CategorySheet extends StatefulWidget {
  const CategorySheet({super.key, required this.cat, required this.ui});
  final TaskCategory? cat;
  final UiState ui;

  @override
  State<CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<CategorySheet> {
  late final TextEditingController _name = TextEditingController(text: widget.cat?.name ?? '');
  late String _color = widget.cat?.color ?? ColorPreset.mintGreen.hex;
  late int _offset = widget.cat?.offset ?? 0;
  late ListFrom _listFrom = widget.cat?.listFrom ?? ListFrom.always;
  late int? _remind = widget.cat?.remind ?? 0;

  /// Der Stand beim Öffnen – gespeichert wird nur, was davon abweicht (siehe [changed]).
  late final ({String name, String color, int offset, ListFrom listFrom, int remind})? _opened;
  bool _remindError = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final c = widget.cat;
    _opened = c == null
        ? null
        : (name: c.name, color: c.color, offset: c.offset, listFrom: c.listFrom, remind: c.remind);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final l = context.l;
    final app = context.app;
    final name = _name.text.trim();
    // Der Stand von jetzt, nicht der vom Öffnen (siehe TaskSheet).
    final opened = widget.cat;
    final c = opened == null ? null : app.store.categoryById(opened.id);
    if (opened != null && c == null) return closeSheetItemGone(context);
    String? err;
    if (name.isEmpty) {
      err = l.errName;
    } else if (app.store.categories.any((k) => k.name.toLowerCase() == name.toLowerCase() && k.id != c?.id)) {
      err = l.errCategoryExists;
    }
    final remind = _remind;
    if (err != null || remind == null) {
      setState(() {
        _error = err;
        _remindError = remind == null;
      });
      return;
    }
    if (c == null) {
      app.store.addCategory(name: name, color: _color, offset: _offset, listFrom: _listFrom, remind: remind);
    } else {
      final o = _opened;
      app.store.updateCategory(
        c,
        name: changed(name, o?.name),
        color: changed(_color, o?.color),
        offset: changed(_offset, o?.offset),
        listFrom: changed(_listFrom, o?.listFrom),
        remind: changed(remind, o?.remind),
      );
    }
    Navigator.pop(context);
    app.snack.show(l.saved);
  }

  void _delete() {
    final app = context.app;
    final l = context.l;
    final c = app.store.categoryById(widget.cat!.id);
    if (c == null) return closeSheetItemGone(context);
    Navigator.pop(context);
    final r = app.store.deleteCategory(c);
    if (r == null) return;
    if (widget.ui.filter == c.id) widget.ui.set((s) => s.filter = filterAll);
    app.snack.show(r.moved > 0 ? l.deletedCatMoved(c.name, r.target.name) : l.deletedItem(c.name), undo: r.undo);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final f = Fmt.of(context);
    final edit = widget.cat != null;
    final canDelete = edit && context.app.store.categories.length > 1;
    return SheetBody(
      footer: [
        if (_error != null) SheetError(_error!),
        SheetActions(onSave: _save, onDelete: canDelete ? _delete : null),
      ],
      children: [
        SheetTitle(edit ? l.editCategory : l.newCategory),
        AppField(
          label: l.name,
          controller: _name,
          hint: l.categoryHint,
          maxLength: 30,
          autofocus: true,
          onSubmitted: (_) => _save(),
        ),
        LabeledField(
          label: l.color,
          child: ColorChoice(value: _color, onChanged: (c) => setState(() => _color = c)),
        ),
        SelectRow<int>(
          title: l.doWhen,
          padding: const EdgeInsets.symmetric(vertical: 8),
          options: [
            // Ein anderer Vorlauf (z. B. von einem anderen Gerät) bleibt sichtbar und wählbar.
            for (final o in ({0, 1, 2, 7, _offset}.toList()..sort())) (o, f.offsetLabel(o)),
          ],
          value: _offset,
          onChanged: (v) => setState(() => _offset = v),
        ),
        SelectRow<ListFrom>(
          title: l.showInTasks,
          padding: const EdgeInsets.symmetric(vertical: 8),
          options: [for (final o in ListFrom.values) (o, f.listFromLabel(o))],
          value: _listFrom,
          onChanged: (v) => setState(() => _listFrom = v),
        ),
        RemindField(
          value: _remind,
          error: _remindError ? l.errRemindMinutes : null,
          onChanged: (v) => setState(() {
            _remind = v;
            _remindError = false;
          }),
        ),
      ],
    );
  }
}
