import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../l10n/gen/app_localizations.dart';
import '../services/home_widgets.dart';
import '../services/widget_config.dart';
import '../widgets/ui.dart';

/// Name einer Widget-Art, wie sie auch in der Widget-Auswahl des Startbildschirms heißt.
String widgetKindName(AppLocalizations l, WidgetKind kind) => switch (kind) {
  WidgetKind.today => l.today,
  WidgetKind.upcoming => l.widgetUpcoming,
  WidgetKind.habits => l.habits,
  WidgetKind.count => l.widgetCountName,
};

/// Optionen → „Widgets“ (nur Android): jedes Widget am Startbildschirm mit seinen Einstellungen.
///
/// Manche Startbildschirme (z. B. ColorOS) bieten beim Gedrückthalten keine „Einstellungen“ an –
/// von hier aus geht es überall. Die Liste wird neu gelesen, wenn man in die App zurückkommt
/// (Widget hinzugefügt, entfernt oder gerade eingestellt).
class WidgetsSection extends StatefulWidget {
  const WidgetsSection({super.key, required this.widgets});
  final HomeWidgets widgets;

  @override
  State<WidgetsSection> createState() => _WidgetsSectionState();
}

class _WidgetsSectionState extends State<WidgetsSection> {
  List<PlacedWidget>? _placed;
  late final AppLifecycleListener _resume;

  @override
  void initState() {
    super.initState();
    _resume = AppLifecycleListener(onResume: () => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _resume.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final placed = await widget.widgets.placed();
    if (mounted) setState(() => _placed = placed);
  }

  Future<void> _open(PlacedWidget w) async {
    // Inzwischen vom Startbildschirm entfernt: Liste auffrischen statt nichts zu tun.
    if (!await widget.widgets.configure(w.id)) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final placed = _placed;
    // Noch nicht gelesen: keine leere Überschrift zeigen (Android antwortet gleich).
    if (placed == null) return const SizedBox.shrink();
    // Mehrere Widgets derselben Art bekommen eine Nummer, damit man sie auseinanderhält.
    final total = <WidgetKind, int>{};
    for (final w in placed) {
      total[w.kind] = (total[w.kind] ?? 0) + 1;
    }
    final seen = <WidgetKind, int>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CapsHeading(l.widgetsHeading),
        if (placed.isEmpty) SetRow(title: l.widgetsNone),
        for (final w in placed)
          SetRow(
            title: total[w.kind]! > 1
                ? l.widgetsNumbered(widgetKindName(l, w.kind), seen[w.kind] = (seen[w.kind] ?? 0) + 1)
                : widgetKindName(l, w.kind),
            subtitle: l.widgetsTapToEdit,
            chevron: true,
            onTap: () => unawaited(_open(w)),
          ),
      ],
    );
  }
}
