import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../data/settings_store.dart';
import '../l10n/gen/app_localizations.dart';
import '../services/widget_config.dart';
import '../theme/app_theme.dart';
import '../theme/color_math.dart';
import '../theme/tokens.dart';
import '../util/dates.dart';
import '../util/fmt.dart';
import '../widgets/pickers.dart';
import '../widgets/select.dart';
import '../widgets/ui.dart';

/// Holt den echten Inhalt für noch nicht gespeicherte Einstellungen (null: keiner da).
typedef LoadWidgetPreview = Future<WidgetPreviewData?> Function(WidgetConfig config);

/// Kleine eigene App für das Einstellungsfenster eines Startbildschirm-Widgets.
///
/// Android öffnet sie, wenn man ein Widget gedrückt hält und „Einstellungen“ wählt
/// (`WidgetConfigActivity.kt`, Einstieg `widgetConfigMain` in `main.dart`). Sie braucht
/// weder Datenbank noch Anmeldung – nur Sprache, Design und die Kategorien.
class WidgetConfigApp extends StatelessWidget {
  const WidgetConfigApp({
    super.key,
    required this.lang,
    required this.themeId,
    required this.mode,
    required this.kind,
    required this.initial,
    required this.categories,
    required this.loadPreview,
    required this.onSave,
    required this.onCancel,
  });

  final String lang;
  final String themeId;
  final AppMode mode;
  final WidgetKind kind;
  final WidgetConfig initial;
  final List<WidgetCategory> categories;
  final LoadWidgetPreview loadPreview;
  final ValueChanged<WidgetConfig> onSave;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      onGenerateTitle: (c) => AppLocalizations.of(c).widgetSettings,
      debugShowCheckedModeBanner: false,
      locale: Locale(lang),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
      theme: buildAppTheme(themeId, dark: false),
      darkTheme: buildAppTheme(themeId, dark: true),
      themeMode: themeModeOf(mode),
      scrollBehavior: const AppScrollBehavior(),
      builder: (context, child) => MediaQuery.withClampedTextScaling(maxScaleFactor: maxTextScale, child: child!),
      home: WidgetConfigScreen(
        themeId: themeId,
        kind: kind,
        initial: initial,
        categories: categories,
        loadPreview: loadPreview,
        onSave: onSave,
        onCancel: onCancel,
      ),
    );
  }
}

class WidgetConfigScreen extends StatefulWidget {
  const WidgetConfigScreen({
    super.key,
    required this.themeId,
    required this.kind,
    required this.initial,
    required this.categories,
    required this.loadPreview,
    required this.onSave,
    required this.onCancel,
  });

  final String themeId;
  final WidgetKind kind;
  final WidgetConfig initial;
  final List<WidgetCategory> categories;
  final LoadWidgetPreview loadPreview;
  final ValueChanged<WidgetConfig> onSave;
  final VoidCallback onCancel;

  @override
  State<WidgetConfigScreen> createState() => _WidgetConfigScreenState();
}

class _WidgetConfigScreenState extends State<WidgetConfigScreen> {
  late final WidgetConfig _cfg = widget.initial;

  @override
  void initState() {
    super.initState();
    // Inzwischen gelöschte Kategorien nicht weiter mitschleppen.
    _cfg.cats.removeWhere((id) => !widget.categories.any((c) => c.id == id));
    unawaited(_loadPreview());
  }

  void _set(VoidCallback change) {
    setState(change);
    unawaited(_loadPreview());
  }

  /// Was die Vorschau gerade zeigt. Bleibt bis zur Antwort auf die nächste Anfrage stehen, damit
  /// Titel, Zahl und Zeilen immer zusammenpassen und beim Laden nichts flackert.
  late WidgetPreviewContent _content;

  /// Der zuletzt angefragte Inhalt (null: noch keiner).
  WidgetPreviewContent? _wanted;

  /// Holt den Inhalt neu, wenn sich Inhalt, Zeitraum oder Kategorien geändert haben.
  Future<void> _loadPreview() async {
    final want = WidgetPreviewContent(kind: _shows, cats: {..._cfg.cats}, range: _cfg.range);
    if (_wanted?.sameSelection(want) ?? false) return;
    if (_wanted == null) _content = want;
    _wanted = want;
    final data = await widget.loadPreview(_cfg);
    // Inzwischen wurde etwas anderes gewählt: Diese Antwort ist veraltet.
    if (!mounted || !identical(_wanted, want)) return;
    setState(() => _content = want.loaded(data));
  }

  void _toggleCat(String id) => _set(() {
    if (!_cfg.cats.remove(id)) _cfg.cats.add(id);
    // Alle einzeln angewählt ist dasselbe wie „Alle“.
    if (_cfg.cats.length == widget.categories.length) _cfg.cats.clear();
  });

  /// Chip nur so breit wie sein Text (sonst füllt er die ganze Zeile).
  Widget _chip(AppChip chip) => IntrinsicWidth(child: chip);

  /// Was das Widget mit den gewählten Einstellungen zeigt.
  WidgetKind get _shows => _cfg.shows(widget.kind);

  @override
  Widget build(BuildContext context) {
    final tok = context.tok;
    final l = context.l;
    final withCats = _shows != WidgetKind.habits && widget.categories.isNotEmpty;
    return Scaffold(
      backgroundColor: tok.bg,
      body: SafeArea(
        child: Column(
          children: [
            TopBar(title: l.widgetSettings, onBack: widget.onCancel, backLabel: l.cancel),
            // Die Vorschau bleibt oben stehen, damit man jede Änderung sofort sieht.
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: WidgetPreview(
                config: _cfg,
                content: _content,
                themeId: widget.themeId,
                categories: widget.categories,
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  if (widget.kind != WidgetKind.count)
                    SelectRow<WidgetKind>(
                      title: l.widgetContent,
                      subtitle: l.widgetContentHint,
                      options: [
                        (WidgetKind.today, l.today),
                        (WidgetKind.upcoming, l.widgetUpcoming),
                        (WidgetKind.habits, l.habits),
                      ],
                      value: _shows,
                      onChanged: (v) => _set(() => _cfg.content = v),
                    ),
                  if (_shows == WidgetKind.upcoming) ...[
                    SelectRow<WidgetRange>(
                      title: l.widgetRange,
                      subtitle: l.widgetRangeHint,
                      options: [for (final r in WidgetRange.values) (r, rangeLabel(l, r))],
                      value: _cfg.range,
                      onChanged: (v) => _set(() => _cfg.range = v),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                      child: Text(
                        l.widgetRangeNote,
                        style: TextStyle(fontSize: Fs.meta, color: tok.sub),
                      ),
                    ),
                  ],
                  if (withCats) ...[
                    CapsHeading(l.categories),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _chip(AppChip(label: l.all, selected: _cfg.cats.isEmpty, onTap: () => _set(_cfg.cats.clear))),
                          for (final c in widget.categories)
                            _chip(
                              AppChip(
                                label: c.name,
                                selected: _cfg.cats.contains(c.id),
                                colors: tok.item(c.color),
                                onTap: () => _toggleCat(c.id),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  CapsHeading(l.widgetBackground),
                  SetRow(
                    title: l.widgetShowBackground,
                    inline: true,
                    trailing: AppSwitch(
                      value: _cfg.background,
                      label: l.widgetShowBackground,
                      onChanged: (v) => _set(() => _cfg.background = v),
                    ),
                  ),
                  SelectRow<AppMode>(
                    title: l.widgetBgColor,
                    options: [(AppMode.light, l.light), (AppMode.dark, l.dark), (AppMode.system, l.system)],
                    value: _cfg.mode,
                    onChanged: (v) => _set(() => _cfg.mode = v),
                  ),
                  if (_cfg.background) ...[
                    SelectRow<WidgetShape>(
                      title: l.widgetShape,
                      options: [
                        (WidgetShape.round, l.widgetShapeRound),
                        (WidgetShape.soft, l.widgetShapeSoft),
                        (WidgetShape.square, l.widgetShapeSquare),
                      ],
                      value: _cfg.shape,
                      onChanged: (v) => _set(() => _cfg.shape = v),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: Text(
                        l.widgetTransparency(_cfg.transparency),
                        style: TextStyle(fontSize: Fs.base, color: tok.text),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Slider(
                        value: _cfg.transparency.toDouble(),
                        max: 100,
                        divisions: 20,
                        label: l.widgetTransparency(_cfg.transparency),
                        onChanged: (v) => _set(() => _cfg.transparency = v.round()),
                      ),
                    ),
                  ],
                  CapsHeading(l.color),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _chip(
                          AppChip(
                            label: l.widgetColorApp,
                            selected: _cfg.color == null,
                            onTap: () => _set(() => _cfg.color = null),
                          ),
                        ),
                        const SizedBox(height: 12),
                        ColorChoice(value: _cfg.color, onChanged: (c) => _set(() => _cfg.color = c)),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                    child: Text(
                      l.widgetHint,
                      style: TextStyle(fontSize: Fs.small, color: tok.sub),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  AppButton(label: l.cancel, kind: BtnKind.text, onTap: widget.onCancel),
                  const SizedBox(width: 8),
                  AppButton(label: l.save, onTap: () => widget.onSave(_cfg)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Name eines Zeitraums für die Auswahl („3 Tage“ … „Alles“).
String rangeLabel(AppLocalizations l, WidgetRange r) => switch (r) {
  WidgetRange.days3 => l.widgetRange3d,
  WidgetRange.week => l.widgetRange1w,
  WidgetRange.weeks2 => l.widgetRange2w,
  WidgetRange.month => l.widgetRange1m,
  WidgetRange.all => l.widgetRangeAll,
};

/// Inhalt der Vorschau: die Auswahl und was Android dafür geliefert hat.
class WidgetPreviewContent {
  const WidgetPreviewContent({
    required this.kind,
    required this.cats,
    required this.range,
    this.data,
    this.loading = true,
  });

  final WidgetKind kind;
  final Set<String> cats;
  final WidgetRange range;

  /// Echter Inhalt; null, solange geladen wird oder wenn es keinen gibt (dann Beispiele).
  final WidgetPreviewData? data;
  final bool loading;

  WidgetPreviewContent loaded(WidgetPreviewData? data) =>
      WidgetPreviewContent(kind: kind, cats: cats, range: range, data: data, loading: false);

  bool sameSelection(WidgetPreviewContent o) => kind == o.kind && range == o.range && setEquals(cats, o.cats);
}

/// Vorschau: so sieht das Widget mit den gewählten Einstellungen ungefähr aus. Das Aussehen kommt
/// aus [config], Titel und Zeilen aus [content].
class WidgetPreview extends StatelessWidget {
  const WidgetPreview({
    super.key,
    required this.config,
    required this.content,
    required this.themeId,
    required this.categories,
  });

  final WidgetConfig config;
  final WidgetPreviewContent content;
  final String themeId;
  final List<WidgetCategory> categories;

  @override
  Widget build(BuildContext context) {
    final tok = context.tok;
    final l = context.l;
    final f = Fmt.of(context);
    final WidgetPreviewContent(:kind, :cats, :range, :data, :loading) = content;
    final dark = switch (config.mode) {
      AppMode.light => false,
      AppMode.dark => true,
      AppMode.system => MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
    final pal = WidgetPalette.of(dark: dark);
    final tint = config.tint(dark: dark);
    final accent = tint?.accent ?? AppTokens.build(themeOf(themeId), dark: dark).p;
    final bg = (tint?.bg ?? pal.bg).withValues(alpha: 1 - config.transparency / 100);
    final shown = [
      for (final c in categories)
        if (cats.isEmpty || cats.contains(c.id)) c,
    ];
    final base = switch (kind) {
      WidgetKind.upcoming => l.widgetUpcoming,
      WidgetKind.habits => l.habits,
      _ => l.today,
    };
    // Wie am Handy: die gewählten Kategorien stehen hinter dem Titel („Heute · Test, Termin“).
    final title = cats.isEmpty || kind == WidgetKind.habits || kind == WidgetKind.count
        ? base
        : '$base · ${shown.map((c) => c.name).join(', ')}';

    Widget row(WidgetPreviewRow r) => Row(
      children: [
        Container(
          width: 4,
          height: 28,
          decoration: BoxDecoration(color: r.color, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                r.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: pal.text),
              ),
              if (r.sub.isNotEmpty)
                Text(
                  r.sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: r.late ? pal.overdue : pal.sub),
                ),
            ],
          ),
        ),
        if (r.done case final done?)
          Icon(done ? Icons.check_circle_rounded : Icons.circle_outlined, size: 22, color: done ? r.color : pal.sub),
      ],
    );

    // Unsichtbare Zeile mit zwei Textzeilen: hält den Platz frei, damit die Vorschau immer gleich
    // hoch ist und die Einstellungen darunter beim Umschalten nicht springen.
    final spacer = Visibility.maintain(
      visible: false,
      child: row((title: ' ', sub: ' ', color: accent, late: false, done: null)),
    );
    Widget slot(WidgetPreviewRow? r) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Stack(alignment: Alignment.centerLeft, children: [spacer, if (r != null) row(r)]),
    );

    // Neben dem Titel wie am Handy: das Datum („Heute“) bzw. das Ende des Zeitraums („Demnächst“).
    final rangeEnd = kind == WidgetKind.upcoming ? range.end(today()) : null;
    final beside = switch (kind) {
      WidgetKind.today => f.widgetDate(today()),
      WidgetKind.upcoming when rangeEnd != null => l.widgetUntilDate(f.inText(f.wdDayMon(rangeEnd))),
      _ => null,
    };

    // Zweite Zeile wie am Handy: heute Fälliges nur mit Uhrzeit, sonst der Tag – immer mit „bis:“.
    String due(int i) => l.widgetUntil(i == 0 ? f.time(14 * 60) : l.tomorrow);
    String sub(int i) => kind == WidgetKind.habits ? (i == 0 ? l.today : l.tomorrow) : due(i);

    // Beispiele, wenn Android nichts liefert. Beim ersten Laden bleibt es leer: Kurz gezeigte
    // Beispiele sähen wie falsche Aufgaben aus.
    WidgetPreviewData samples() {
      if (kind == WidgetKind.count) return const WidgetPreviewData(count: '3');
      final named = kind == WidgetKind.habits ? const <WidgetCategory>[] : shown.take(2).toList();
      final rows = <WidgetPreviewRow>[
        if (named.isEmpty)
          for (final i in [0, 1]) (title: title, sub: sub(i), color: accent, late: false, done: null)
        else
          for (final (i, c) in named.indexed)
            (title: c.name, sub: due(i), color: parseHex(c.color), late: false, done: null),
      ];
      return WidgetPreviewData(count: kind == WidgetKind.habits ? '1/2' : '${rows.length}', rows: rows);
    }

    final view = data ?? (loading ? const WidgetPreviewData(count: '') : samples());

    final Widget child;
    if (kind == WidgetKind.count) {
      child = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            view.count,
            style: TextStyle(fontSize: 30, height: 1.1, fontWeight: FontWeight.bold, color: accent),
          ),
          Text(title, style: TextStyle(fontSize: 12, color: pal.text)),
        ],
      );
    } else {
      child = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                // Wie am Handy: Datum bzw. Zeitraum steht kleiner neben dem Titel.
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: base),
                      if (beside != null)
                        TextSpan(
                          text: ' $beside',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.normal),
                        ),
                      TextSpan(text: title.substring(base.length)),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: pal.text),
                ),
              ),
              Text(
                view.count,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: accent),
              ),
            ],
          ),
          Stack(
            alignment: Alignment.center,
            children: [
              Column(
                children: [for (var i = 0; i < WidgetPreviewData.maxRows; i++) slot(view.rows.elementAtOrNull(i))],
              ),
              if (view.rows.isEmpty)
                Text(
                  view.empty,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: pal.sub),
                ),
            ],
          ),
        ],
      );
    }

    return Semantics(
      label: l.widgetPreview,
      container: true,
      child: ExcludeSemantics(
        child: Container(
          key: const ValueKey('widget-preview-wallpaper'),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          alignment: Alignment.center,
          // „Hintergrundbild“, damit man Transparenz und Form erkennt.
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Sizes.rCardLarge),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [tok.p, tok.item(ColorPreset.lavender.hex).c, tok.item(ColorPreset.coral.hex).c],
            ),
          ),
          child: AnimatedContainer(
            key: const ValueKey('widget-preview'),
            duration: Motion.of(context, Motion.fast),
            width: kind == WidgetKind.count ? 96 : 240,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            decoration: BoxDecoration(
              color: config.background ? bg : bg.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(config.shape.radius),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
