import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../data/settings_store.dart';
import '../l10n/gen/app_localizations.dart';
import '../services/error_messages.dart';
import '../services/marketplace.dart';
import '../services/updater.dart';
import '../theme/color_math.dart';
import '../theme/tokens.dart';
import '../util/fmt.dart';
import '../widgets/app_icon.dart';
import '../widgets/pressable.dart';
import '../widgets/layout.dart';
import '../widgets/select.dart';
import '../widgets/theme_preview.dart';
import '../widgets/ui.dart';
import 'flick_guide_page.dart';
import 'language_page.dart';
import 'marketplace_page.dart';
import 'sheets.dart';
import 'ui_state.dart';
import 'widgets_section.dart';

String themeName(AppLocalizations l, String id) => switch (id) {
  'ozean' => l.themeOzean,
  'mint' => l.themeMint,
  'wald' => l.themeWald,
  'sonne' => l.themeSonne,
  'abendrot' => l.themeAbendrot,
  'beere' => l.themeBeere,
  'lavendel' => l.themeLavendel,
  'nord' => l.themeNord,
  'graphit' => l.themeGraphit,
  _ => l.themeHimmel,
};

/// Tab „Optionen“: Theme, Darstellung, Sprache, Aufgaben, Wochenplan, Speicherort.
class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key, required this.ui});
  final UiState ui;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app, app.settings, app.store, app.sync, ?app.updater, app.reminders.exactAllowed, app.reminders.notificationsAllowed]),
      builder: (context, _) {
        final s = app.settings;
        final l = context.l;
        final cloud = s.syncs;
        return Column(
          children: [
            TopBar(title: l.settings),
            Expanded(
              child: ListView(
                padding: EdgeInsets.only(bottom: ShellLayout.bottomOf(context)),
                children: [
                  CapsHeading(l.theme),
                  _Themes(app: app),
                  SelectRow<AppMode>(
                    title: l.appearance,
                    options: [(AppMode.light, l.light), (AppMode.dark, l.dark), (AppMode.system, l.system)],
                    value: s.mode,
                    onChanged: (v) => s.update((x) => x.mode = v),
                  ),
                  SetRow(
                    title: l.language,
                    inline: true,
                    onTap: () => openLanguagePage(context, s),
                    trailing: LangValue(lang: s.lang),
                    value: nativeLangName(l, s.lang),
                  ),
                  CapsHeading(l.navTasks),
                  SetRow(
                    title: l.categories,
                    subtitle: l.categoriesCount(app.store.categories.length),
                    chevron: true,
                    onTap: () => ui.set((x) {
                      x.enterDir = 1;
                      x.cats = true;
                    }),
                  ),
                  SetRow(
                    title: l.reminders,
                    inline: true,
                    trailing: AppSwitch(
                      value: s.remind,
                      label: l.reminders,
                      onChanged: (v) => s.update((x) => x.remind = v),
                    ),
                  ),
                  if (s.remind && app.reminders.notificationsAllowed.value == false)
                    SetRow(title: l.remindBlocked, subtitle: l.remindBlockedSub),
                  if (app.reminders.exactAllowed.value case final allowed? when s.remind)
                    SetRow(
                      title: l.exactRemind,
                      subtitle: l.exactRemindSub,
                      inline: true,
                      trailing: AppSwitch(
                        value: s.exactRemind && allowed,
                        label: l.exactRemind,
                        onChanged: (v) {
                          s.updateDevice((x) => x.exactRemind = v);
                          if (v && !allowed) unawaited(app.reminders.askExact());
                        },
                      ),
                    ),
                  if (app.homeWidgets.supported) WidgetsSection(widgets: app.homeWidgets),
                  CapsHeading(l.weeklyPlan),
                  SelectRow<int>(
                    title: l.weekStartsOn,
                    options: [for (var i = 0; i < 7; i++) (i, Fmt.of(context).wdLong(i))],
                    value: s.weekFirstDay,
                    onChanged: (v) {
                      s.updateDevice((x) => x.weekFirstDay = v);
                      ui.weekFirstDayChanged();
                    },
                  ),
                  SelectRow<int>(
                    title: l.grid,
                    options: [for (final r in SettingsStore.rasterChoices) (r, '$r')],
                    value: s.raster,
                    onChanged: (v) => s.update((x) => x.raster = v),
                  ),
                  SelectRow<int>(
                    title: l.dayStarts,
                    options: _hours(context, SettingsStore.dayStartMin, SettingsStore.dayStartMax),
                    value: s.dayStart,
                    onChanged: (v) => s.update((x) => x.dayStart = v),
                  ),
                  SelectRow<int>(
                    title: l.dayEnds,
                    options: _hours(context, SettingsStore.dayEndMin, SettingsStore.dayEndMax),
                    value: s.dayEnd,
                    onChanged: (v) => s.update((x) => x.dayEnd = v),
                  ),
                  CapsHeading(l.storage),
                  if (cloud) ..._cloudRows(context, app) else ..._localRows(context, app),
                  SetRow(
                    title: l.exportData,
                    subtitle: l.exportSub,
                    chevron: true,
                    onTap: () => Sheets(context, ui).export(),
                  ),
                  CapsHeading(l.extensions),
                  SetRow(
                    title: l.extensions,
                    subtitle: l.extensionsSub,
                    chevron: true,
                    onTap: () => openMarketplace(context),
                  ),
                  // Flick ist ein Plugin: ohne installiertes und eingeschaltetes Plugin kein Abschnitt.
                  if (app.flickActive) ..._flickRows(context, app),
                  if (app.updater case final u? when u.supported) ...[CapsHeading(l.updates), _UpdateRow(updater: u)],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// Stunden von [from] bis [to] als „06:00“.
  static List<(int, String)> _hours(BuildContext context, int from, int to) {
    final f = Fmt.of(context);
    return [for (var h = from; h <= to; h++) (h, f.time(h * 60))];
  }

  List<Widget> _cloudRows(BuildContext context, AppServices app) {
    final l = context.l;
    final tok = context.tok;
    final sync = app.sync;
    final online = sync.online;
    final pending = app.store.pending;
    final failed = sync.lastError;
    final (icon, text) = !online
        ? (Ic.cloudoff, pending > 0 ? l.offlinePending(pending) : l.offline)
        : sync.syncing
        ? (Ic.sync, l.syncing)
        : failed != null
        ? (Ic.alert, l.syncFailed)
        : pending > 0
        ? (Ic.sync, l.syncing)
        : (Ic.cloudok, l.synced);
    // Warum etwas nicht abgeglichen ist: Fehler, abgelehnte und unlesbare Zeilen.
    final skipped = app.store.skippedLocal + app.store.skippedRemote;
    final problems = [
      if (online && failed != null) friendlyErrorMessage(l, failed),
      if (sync.rejected > 0)
        [l.syncRejected(sync.rejected), if (sync.rejectedCode case final c?) l.syncErrorCode(c)].join(' · '),
      if (skipped > 0) l.rowsSkipped(skipped),
    ];
    // Eigene SQL-Datenbank: angemeldet mit dem Datenbank-Benutzer statt mit E-Mail.
    final sql = app.settings.syncMode == SyncMode.sql ? app.settings.sql : null;
    return [
      SetRow(
        title: l.database,
        subtitle: sql?.label ?? app.settings.cloud?.host,
        trailing: Semantics(
          liveRegion: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 18, color: tok.sub),
              const SizedBox(width: 6),
              Text(text, style: TextStyle(fontSize: Fs.sub, color: tok.sub)),
            ],
          ),
        ),
      ),
      if (problems.isNotEmpty)
        SetRow(
          title: l.syncProblem,
          subtitle: problems.join('\n'),
          inline: true,
          trailing: AppIcon(Ic.alert, size: 22, color: tok.sub),
        ),
      SetRow(title: l.connectOtherDb, chevron: true, onTap: app.openSetup),
      SetRow(
        title: sql?.user ?? app.user?.email ?? '',
        subtitle: l.signOutKeepsData,
        trailing: AppButton(label: l.signOut, icon: Ic.logout, kind: BtnKind.tonal, onTap: app.signOut),
      ),
    ];
  }

  /// Windows, Plugin „Flick“: Anbindung an den Launcher Flick (`lib/services/flick_export.dart`).
  List<Widget> _flickRows(BuildContext context, AppServices app) {
    final l = context.l;
    final s = app.settings;
    return [
      CapsHeading(l.flickHeading),
      SetRow(
        title: l.flickToday,
        subtitle: l.flickTodaySub,
        inline: true,
        trailing: AppSwitch(value: s.flick, label: l.flickToday, onChanged: (v) => s.updateDevice((x) => x.flick = v)),
      ),
      SetRow(
        title: l.flickCopy,
        subtitle: l.flickCopySub,
        chevron: true,
        onTap: () => copyFlickShortcutsAndGuide(context),
      ),
    ];
  }

  List<Widget> _localRows(BuildContext context, AppServices app) {
    final l = context.l;
    final tok = context.tok;
    return [
      SetRow(
        title: l.setupLocalTitle,
        subtitle: l.noSyncOtherDevices,
        inline: true,
        trailing: AppIcon(Ic.phone, size: 22, color: tok.sub),
      ),
      SetRow(title: l.connectToDb, subtitle: l.connectToDbSub, chevron: true, onTap: app.openSetup),
    ];
  }
}

/// Zeile „Updates“: zeigt die Version, sucht beim Antippen nach einer neueren und installiert sie.
class _UpdateRow extends StatelessWidget {
  const _UpdateRow({required this.updater});
  final Updater updater;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final available = updater.state == UpdateState.available;
    final status = switch (updater.state) {
      UpdateState.idle => l.updateVersion(updater.currentVersion),
      UpdateState.upToDate => l.updateCurrent(updater.currentVersion),
      UpdateState.checking => l.updateChecking,
      UpdateState.available => l.updateAvailable(updater.found?.version ?? ''),
      UpdateState.downloading => l.updateDownloading((updater.progress * 100).floor()),
      UpdateState.installing => updater.asksUser ? l.updateConfirm : l.updateInstalling,
      UpdateState.failed => updater.rejected ? l.updateRejected : l.updateFailed,
    };
    return Semantics(
      liveRegion: true,
      child: SetRow(
        title: l.updates,
        subtitle: status,
        onTap: updater.busy || available ? null : updater.check,
        trailing: available ? AppButton(label: l.updateInstall, kind: BtnKind.tonal, onTap: updater.install) : null,
      ),
    );
  }
}

/// Theme-Vorschau-Kärtchen in einer waagrecht scrollbaren Reihe (.themes/.theme-card).
/// Ist ein Theme aus dem Marktplatz eingeschaltet, ist hier keines gewählt; Antippen schaltet es aus.
class _Themes extends StatelessWidget {
  const _Themes({required this.app});
  final AppServices app;

  @override
  Widget build(BuildContext context) {
    final tok = context.tok;
    final l = context.l;
    final dk = tok.dark;
    final settings = app.settings;
    final current = app.marketTheme == null ? themeOf(settings.theme).id : null;
    return Semantics(
      container: true,
      label: l.theme,
      child: SizedBox(
        // Die Zeile für den Namen wächst mit der Schriftgröße des Systems mit.
        height: 70 * 4 / 3 + 6 + MediaQuery.textScalerOf(context).scale(20) + 18,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
          itemCount: appThemes.length,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (context, i) {
            final t = appThemes[i];
            final on = t.id == current;
            final bg = dk ? mix(darkBase, t.primary, 0.08) : mix(t.primary, white, 0.95);
            final card = dk ? mix(darkBase, t.primary, 0.16) : white;
            final name = themeName(l, t.id);
            return Pressable(
              onTap: () {
                for (final e in app.catalog.of(ExtKind.theme)) {
                  if (settings.isOn(e.id)) app.setExtensionOn(e, false);
                }
                settings.update((s) => s.theme = t.id);
              },
              selected: on,
              semanticLabel: name,
              excludeChildSemantics: true,
              radius: BorderRadius.circular(Sizes.rTheme),
              child: SizedBox(
                width: 70,
                child: Column(
                  children: [
                    AnimatedContainer(
                      duration: Motion.fast,
                      width: 70,
                      height: 70 * 4 / 3,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(Sizes.rTheme),
                        boxShadow: on
                            ? [
                                BoxShadow(color: t.primary, spreadRadius: 4.5),
                                BoxShadow(color: tok.bg, spreadRadius: 2.5),
                              ]
                            : null,
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(Sizes.rTheme),
                        child: ThemePreview(primary: t.primary, bg: bg, card: card, edge: tok.lineSoft),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: Fs.meta, fontWeight: FontWeight.w500, color: on ? tok.text : tok.sub),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Unterseite „Kategorien“ in den Optionen.
class CategoriesPage extends StatelessWidget {
  const CategoriesPage({super.key, required this.ui});
  final UiState ui;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.store,
      builder: (context, _) {
        final l = context.l;
        final tok = context.tok;
        final f = Fmt.of(context);
        final store = app.store;
        return Column(
          children: [
            TopBar(
              title: l.categories,
              backLabel: l.back,
              onBack: () => ui.set((s) {
                s.enterDir = -1;
                s.cats = false;
              }),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.only(bottom: ShellLayout.bottomOf(context)),
                children: [
                  for (final c in store.categories)
                    SetRow(
                      title: c.name,
                      subtitle: f.categoryInfo(c.offset, store.openCount(c.id), c.listFrom),
                      leading: Dot(tok.item(c.color).c, size: 14),
                      chevron: true,
                      onTap: () => Sheets(context, ui).category(c),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
