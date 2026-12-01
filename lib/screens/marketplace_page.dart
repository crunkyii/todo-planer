import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_services.dart';
import '../l10n/gen/app_localizations.dart';
import '../services/marketplace.dart';
import '../theme/tokens.dart';
import '../widgets/app_icon.dart';
import '../widgets/overlays.dart';
import '../widgets/theme_preview.dart';
import '../widgets/ui.dart';

/// Optionen → „Erweiterungen“.
Future<void> openMarketplace(BuildContext context) =>
    Navigator.of(context).push<void>(slideInRoute((_) => const MarketplacePage()));

/// Ein Recht in Klartext.
String rightText(AppLocalizations l, PluginRight r) => switch (r) {
  PluginRight.tasksRead => l.rightTasksRead,
  PluginRight.tasksWrite => l.rightTasksWrite,
  PluginRight.filesOwn => l.rightFilesOwn,
};

Ic _rightIcon(PluginRight r) => switch (r) {
  PluginRight.tasksRead => Ic.eye,
  PluginRight.tasksWrite => Ic.database,
  PluginRight.filesOwn => Ic.notes,
};

/// Marktplatz: Suche, darunter „Themes“ und „Plugins“.
class MarketplacePage extends StatefulWidget {
  const MarketplacePage({super.key});

  @override
  State<MarketplacePage> createState() => _MarketplacePageState();
}

class _MarketplacePageState extends State<MarketplacePage> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(MarketEntry e, String lang, String q) =>
      q.isEmpty || [e.nameIn(lang), e.descriptionIn(lang), e.author].any((t) => t.toLowerCase().contains(q));

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final app = AppScope.of(context);
    return AppPage(
      title: l.extensions,
      backLabel: l.back,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Semantics(
            label: l.extSearch,
            child: AppInput(
              controller: _search,
              hint: l.extSearch,
              filled: true,
              height: 40,
              fontSize: Fs.body,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
            ),
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: app.settings,
            builder: (context, _) {
              final q = _search.text.trim().toLowerCase();
              final lang = app.settings.lang;
              final sections = [
                (l.extThemes, ExtKind.theme),
                (l.extPlugins, ExtKind.plugin),
              ].map((s) => (s.$1, app.catalog.of(s.$2).where((e) => _matches(e, lang, q)).toList()));
              final children = [
                for (final (title, entries) in sections)
                  if (entries.isNotEmpty) ...[CapsHeading(title), for (final e in entries) _EntryRow(entry: e)],
              ];
              return ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: children.isEmpty ? [EmptyState(icon: Ic.search, text: l.nothingFound)] : children,
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Untertitel: „Installiert“ bzw. „Installiert, aus“ – oder nichts.
String? _state(AppLocalizations l, AppServices app, MarketEntry e) => !app.settings.isInstalled(e.id)
    ? null
    : app.settings.isOn(e.id) || e.kind == ExtKind.theme
    ? l.extStateOn
    : l.extStateOff;

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry});
  final MarketEntry entry;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final app = context.app;
    final lang = app.settings.lang;
    final colors = entry.colors?.tokens(dark: context.tok.dark);
    return SetRow(
      title: entry.nameIn(lang),
      subtitle: [
        entry.descriptionIn(lang),
        l.extByline(entry.author, entry.version),
        ?_state(l, app, entry),
      ].join('\n'),
      leading: colors == null ? AppIcon(Ic.ext, size: 24, color: context.tok.sub) : Dot(colors.p, size: Sizes.dotLarge),
      chevron: true,
      onTap: () => Navigator.of(context).push<void>(slideInRoute((_) => MarketEntryPage(entry: entry))),
    );
  }
}

/// Ein Eintrag: Beschreibung, Vorschau (Theme) bzw. Rechte (Plugin), Links, Installieren/Entfernen
/// und Ein/Aus.
class MarketEntryPage extends StatelessWidget {
  const MarketEntryPage({super.key, required this.entry});
  final MarketEntry entry;

  Future<void> _install(BuildContext context) async {
    final app = context.app;
    if (entry.kind == ExtKind.plugin && !await showRightsDialog(context, entry)) return;
    app.installExtension(entry);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final tok = context.tok;
    final app = AppScope.of(context);
    final lang = app.settings.lang;
    final theme = entry.kind == ExtKind.theme;
    return AppPage(
      title: entry.nameIn(lang),
      backLabel: l.back,
      children: [
        Expanded(
          child: ListenableBuilder(
            listenable: app.settings,
            builder: (context, _) {
              final installed = app.settings.isInstalled(entry.id);
              return ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: Text(
                      entry.descriptionIn(lang),
                      style: TextStyle(fontSize: Fs.body, height: 1.4, color: tok.text),
                    ),
                  ),
                  if (entry.colors case final colors?) ...[CapsHeading(l.extPreview), _Preview(colors: colors)],
                  if (entry.rights.isNotEmpty) ...[
                    CapsHeading(l.extRights),
                    for (final r in entry.rights)
                      SetRow(
                        title: rightText(l, r),
                        leading: AppIcon(_rightIcon(r), size: 22, color: tok.sub),
                      ),
                  ],
                  CapsHeading(l.extDetails),
                  SetRow(title: l.extAuthor, inline: true, trailing: _Value(entry.author)),
                  SetRow(title: l.extVersion, inline: true, trailing: _Value(entry.version)),
                  SetRow(title: l.extNeedsApp, inline: true, trailing: _Value(entry.minApp)),
                  if (entry.links.isNotEmpty) ...[
                    CapsHeading(l.extLinks),
                    for (final link in entry.links)
                      SetRow(
                        title: textIn(link.label, lang),
                        subtitle: link.url.toString(),
                        inline: true,
                        trailing: AppIcon(Ic.ext, size: 20, color: tok.sub),
                        onTap: () => unawaited(launchUrl(link.url, mode: LaunchMode.externalApplication)),
                      ),
                  ],
                  const SizedBox(height: 16),
                  if (installed) ...[
                    SetRow(
                      title: theme ? l.extUseTheme : l.extEnabled,
                      inline: true,
                      trailing: AppSwitch(
                        value: app.settings.isOn(entry.id),
                        label: theme ? l.extUseTheme : l.extEnabled,
                        onChanged: (v) => app.setExtensionOn(entry, v),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: AppButton(
                          label: l.extRemove,
                          icon: Ic.trash,
                          kind: BtnKind.danger,
                          onTap: () => unawaited(app.removeExtension(entry)),
                        ),
                      ),
                    ),
                  ] else
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: AppButton(
                        label: l.extInstall,
                        icon: Ic.plus,
                        big: true,
                        onTap: () => unawaited(_install(context)),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Value extends StatelessWidget {
  const _Value(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: Fs.base, color: context.tok.sub, fontFeatures: Fs.tabular),
  );
}

/// Hell und dunkel nebeneinander – so sieht das Theme aus, bevor man es verwendet.
class _Preview extends StatelessWidget {
  const _Preview({required this.colors});
  final ThemeColors colors;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    Widget card(bool dark) {
      final t = colors.tokens(dark: dark);
      final mode = dark ? l.dark : l.light;
      return Semantics(
        label: l.extPreviewOf(mode),
        image: true,
        child: Column(
          children: [
            SizedBox(
              width: 96,
              height: 128,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Sizes.rTheme),
                child: ThemePreview(primary: t.p, bg: t.bg, card: t.card, edge: t.lineSoft),
              ),
            ),
            const SizedBox(height: 6),
            ExcludeSemantics(
              child: Text(mode, style: TextStyle(fontSize: Fs.meta, color: context.tok.sub)),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Row(children: [card(false), const SizedBox(width: 16), card(true)]),
    );
  }
}

/// Vor dem Installieren eines Plugins: was es darf, in Klartext. `true` = installieren.
Future<bool> showRightsDialog(BuildContext context, MarketEntry entry) async {
  final l = context.l;
  final tok = context.tok;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: tok.surf,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Sizes.rSheet)),
      title: Text(
        l.extInstallTitle(entry.nameIn(context.app.settings.lang)),
        style: TextStyle(fontSize: Fs.sheetTitle, color: tok.text),
      ),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l.extInstallIntro,
                style: TextStyle(fontSize: Fs.body, color: tok.text),
              ),
              const SizedBox(height: 8),
              for (final r in entry.rights)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppIcon(_rightIcon(r), size: 20, color: tok.p),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          rightText(l, r),
                          style: TextStyle(fontSize: Fs.base, color: tok.text),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                l.extInstallNote,
                style: TextStyle(fontSize: Fs.meta, color: tok.sub),
              ),
            ],
          ),
        ),
      ),
      actions: [
        AppButton(label: l.cancel, kind: BtnKind.text, onTap: () => Navigator.pop(context, false)),
        AppButton(label: l.extInstall, onTap: () => Navigator.pop(context, true)),
      ],
    ),
  );
  return ok ?? false;
}
