package at.todoliste.todo_liste.widgets

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.RelativeSizeSpan
import android.text.style.StyleSpan
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import androidx.annotation.ChecksSdkIntAtLeast
import androidx.annotation.RequiresApi
import at.todoliste.todo_liste.MainActivity
import at.todoliste.todo_liste.R
import org.json.JSONException
import org.json.JSONObject

/** Welche Liste ein Listen-Widget zeigt. */
enum class ListMode { TODAY, UPCOMING, HABITS }

/** Zeichnet alle Widgets neu – nach jeder Änderung in der App und wenn Android es verlangt. */
object Widgets {
    const val EXTRA_ACTION = "widget_action"
    const val ACTION_NEW_TASK = "new_task"
    const val EXTRA_MODE = "mode"
    const val EXTRA_ID = "widget_id"
    const val EXTRA_HABIT = "habit_id"
    const val EXTRA_HABIT_DAY = "habit_day"
    const val EXTRA_COUNT = "count_only"

    private val listWidgets: Map<Class<*>, ListMode> = mapOf(
        TodayWidget::class.java to ListMode.TODAY,
        UpcomingWidget::class.java to ListMode.UPCOMING,
        HabitsWidget::class.java to ListMode.HABITS,
    )

    /** Die Daten, mit denen die Widgets zuletzt gezeichnet wurden (einheitlich geschrieben). */
    private var drawn: String? = null

    /** Dunkelmodus des Systems beim letzten vollständigen Zeichnen (null: noch nie gezeichnet). */
    private var drawnNight: Boolean? = null

    private fun systemNight(context: Context): Boolean =
        (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    /** Gleicher Inhalt = gleicher Text, egal ob die App oder das Widget das JSON geschrieben hat. */
    private fun normalized(raw: String?): String? = try {
        raw?.let { JSONObject(it).toString() }
    } catch (e: JSONException) {
        raw
    }

    /**
     * Zeichnet alle Widgets neu. Der Startbildschirm baut ein Widget dabei komplett neu auf
     * (bei Samsung flackert die Liste kurz) – darum mit [onlyIfChanged] nichts tun, wenn die
     * Daten schon so angezeigt werden (z. B. nachdem im Widget selbst abgehakt wurde).
     */
    fun updateAll(context: Context, onlyIfChanged: Boolean = false) {
        val now = normalized(WidgetData.raw(context))
        if (onlyIfChanged && now != null && now == drawn) return
        drawn = now
        drawnNight = systemNight(context)
        val mgr = AppWidgetManager.getInstance(context)
        val data = WidgetData.load(context)
        var any = false
        for (cls in listWidgets.keys + CountWidget::class.java) {
            val ids = mgr.getAppWidgetIds(ComponentName(context, cls))
            draw(context, mgr, cls, ids, data)
            any = any || ids.isNotEmpty()
        }
        scheduleRefresh(context, if (any) data.nextChangeMillis() else null)
    }

    /**
     * Android verlangt neue Zeilen für einzelne Widgets einer Art (beim Hinzufügen und im
     * 30-Minuten-Takt, der für jede Art eigens läuft): nur diese zeichnen, nicht alle anderen mit.
     */
    fun update(context: Context, provider: Class<*>, ids: IntArray) {
        if (ids.isEmpty()) return
        val data = WidgetData.load(context)
        draw(context, AppWidgetManager.getInstance(context), provider, ids, data)
        scheduleRefresh(context, data.nextChangeMillis())
    }

    private fun draw(context: Context, mgr: AppWidgetManager, provider: Class<*>, ids: IntArray, data: WidgetData) {
        val kind = listWidgets[provider]
        for (id in ids) if (kind != null) updateList(context, mgr, id, kind, data) else updateCount(context, mgr, id, data)
    }

    /**
     * Bis Android 11 kann ein Widget im Modus „System“ nicht selbst zwischen hell und dunkel
     * wechseln: Die Farben werden beim Zeichnen fest gesetzt (WidgetLook), und Android meldet
     * einem Widget das Umschalten nicht. Die App ruft das darum auf, wenn sie das Umschalten
     * bemerkt oder wieder nach vorne kommt; gezeichnet wird nur, wenn sich der Modus geändert hat.
     */
    fun nightModeChanged(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return
        val before = drawnNight ?: return
        if (before != systemNight(context)) updateAll(context)
    }

    /**
     * Die Widgets zeichnen sonst nur neu, wenn die App Daten schreibt (oder alle 30 Minuten).
     * Damit eine Aufgabe pünktlich auf „überfällig“ springt und um Mitternacht der neue Tag
     * stimmt, weckt Android die Widgets zu diesem Zeitpunkt ([at] = null: keine Widgets mehr).
     * Ungenauer Wecker: braucht keine Berechtigung und weckt das Telefon nicht extra auf.
     * Android erlaubt dafür höchstens „innerhalb von 10 Minuten“ – so spät kann es also werden.
     */
    private fun scheduleRefresh(context: Context, at: Long?) {
        val alarm = context.getSystemService(AlarmManager::class.java) ?: return
        val refresh = PendingIntent.getBroadcast(
            context,
            4,
            Intent(context, WidgetRefreshReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        // Nie in der Vergangenheit: Der Wecker löste sonst sofort aus und plante sich wieder ein.
        if (at == null) {
            alarm.cancel(refresh)
        } else {
            alarm.setWindow(AlarmManager.RTC, maxOf(at, System.currentTimeMillis() + 60_000L), 10 * 60_000L, refresh)
        }
    }

    /**
     * Im Widget wurde eine Gewohnheit abgehakt: nur die Zeilen und den Zähler der
     * Gewohnheiten-Widgets neu füllen. Das Widget selbst bleibt stehen, nichts flackert, und
     * die Tipp-Animation (Kreis wächst, Splash) läuft ungestört zu Ende.
     *
     * Der Zähler „1/2“ ist dafür eine eigene Liste mit einer Zeile: Jede andere Änderung an der
     * Kopfzeile (auch updateAppWidget nur für den Text) lässt den Samsung-Startbildschirm das
     * ganze Widget neu aufbauen – dann ist die Liste kurz leer.
     *
     * [before] ist die Zusammenfassung vor dem Abhaken. Hat die App sie gerade erst neu
     * geschrieben (ihr „update“ ist noch unterwegs), zeigen die anderen Widgets noch den alten
     * Stand: Dann gilt nichts als gezeichnet, und das nächste „update“ zeichnet alles neu.
     */
    fun habitToggled(context: Context, before: String?) {
        val mgr = AppWidgetManager.getInstance(context)
        // Jedes Listen-Widget kann auf „Gewohnheiten“ gestellt sein, nicht nur das Gewohnheiten-Widget.
        val ids = listWidgets.flatMap { (cls, kind) ->
            mgr.getAppWidgetIds(ComponentName(context, cls)).filter {
                (WidgetConfig.load(context, it).content ?: kind) == ListMode.HABITS
            }
        }.toIntArray()
        if (rowsInline) {
            // Die Zeilen reisen im Update mit (siehe rows): Es gibt keine Liste zum Nachladen,
            // also das Widget neu zeichnen. Leer wird es dabei nicht, die Zeilen sind ja schon da.
            val data = WidgetData.load(context)
            for (id in ids) updateList(context, mgr, id, ListMode.HABITS, data)
        } else {
            @Suppress("DEPRECATION")
            mgr.notifyAppWidgetViewDataChanged(ids, R.id.list)
            @Suppress("DEPRECATION")
            mgr.notifyAppWidgetViewDataChanged(ids, R.id.count_list)
        }
        drawn = if (drawn != null && drawn == normalized(before)) normalized(WidgetData.raw(context)) else null
    }

    /**
     * Welche Art Widget [id] ist – Namen wie `WidgetKind` in lib/services/widget_config.dart.
     * null, wenn es das Widget nicht (mehr) gibt oder die Klasse hier fehlt (neue Widget-Art:
     * auch [listWidgets] und das Dart-Enum ergänzen).
     */
    fun kindOf(context: Context, id: Int): String? =
        when (AppWidgetManager.getInstance(context).getAppWidgetInfo(id)?.provider?.className) {
            TodayWidget::class.java.name -> "today"
            UpcomingWidget::class.java.name -> "upcoming"
            HabitsWidget::class.java.name -> "habits"
            CountWidget::class.java.name -> "count"
            else -> null
        }

    /**
     * Alle Widgets, die gerade auf dem Startbildschirm liegen, als `{id, kind}` – für die Seite
     * „Widgets“ in den Optionen. Manche Startbildschirme (z. B. ColorOS) bieten beim Gedrückthalten
     * keine „Einstellungen“ an; dort ist das der einzige Weg zu ihnen. `kind` ist, was das Widget
     * gerade zeigt: Ein Listen-Widget kann in seinen Einstellungen auf einen anderen Inhalt gestellt sein.
     */
    fun placed(context: Context): List<Map<String, Any>> {
        val mgr = AppWidgetManager.getInstance(context)
        return (listWidgets.keys + CountWidget::class.java)
            .flatMap { mgr.getAppWidgetIds(ComponentName(context, it)).asList() }
            .sorted()
            .mapNotNull { id ->
                kindOf(context, id)?.let { kind ->
                    val shows = if (kind == "count") kind else WidgetConfig.load(context, id).content?.name?.lowercase() ?: kind
                    mapOf("id" to id, "kind" to shows)
                }
            }
    }

    /** Öffnet die Einstellungen des Widgets [id] (aus der App heraus); false, wenn es das Widget nicht gibt. */
    fun configure(context: Context, id: Int): Boolean {
        if (kindOf(context, id) == null) return false
        context.startActivity(
            Intent(context, WidgetConfigActivity::class.java).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id),
        )
        return true
    }

    fun habitCount(data: WidgetData): String =
        "${data.habits.count { data.today in it.days }}/${data.habits.size}"

    /** Zeichnet ein Listen-Widget; [kind] ist seine Art, gezeigt wird, was die Einstellungen sagen. */
    fun updateList(context: Context, mgr: AppWidgetManager, id: Int, kind: ListMode, data: WidgetData) {
        val v = RemoteViews(context.packageName, R.layout.widget_list)
        val cfg = WidgetConfig.load(context, id)
        val mode = cfg.content ?: kind
        val look = WidgetLook(context, cfg, data)
        val (title, count, empty) = when (mode) {
            ListMode.TODAY -> Triple(
                data.label("today", R.string.widget_fb_today),
                data.dueToday(cfg.cats).size.toString(),
                data.label("nothingDue", R.string.widget_fb_nothing_due),
            )
            ListMode.UPCOMING -> Triple(
                data.label("upcoming", R.string.widget_fb_upcoming),
                data.upcomingCount(cfg.cats, cfg.range),
                data.label("nothingDue", R.string.widget_fb_nothing_due),
            )
            ListMode.HABITS -> Triple(
                data.label("habits", R.string.widget_fb_habits),
                habitCount(data),
                data.label("noHabits", R.string.widget_fb_no_habits),
            )
        }
        look.background(v)
        // Titel fett; daneben kleiner das Datum („Heute“) bzw. das Ende des Zeitraums („Demnächst“),
        // dahinter die gewählten Kategorien.
        val heading = SpannableStringBuilder(title)
        val beside = when (mode) {
            ListMode.TODAY -> data.dateLabel()
            ListMode.UPCOMING -> data.rangeLabel(cfg.range)
            ListMode.HABITS -> ""
        }
        if (beside.isNotEmpty()) {
            heading.append(' ')
            val from = heading.length
            heading.append(beside)
            heading.setSpan(RelativeSizeSpan(0.8f), from, heading.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        // Leere Spans lehnt Android ab (mit Fehlerzeile im Log): nur setzen, wo Text steht.
        if (title.isNotEmpty()) heading.setSpan(StyleSpan(Typeface.BOLD), 0, title.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        val suffix = if (mode != ListMode.HABITS) data.titleSuffix(cfg.cats) else ""
        if (suffix.isNotEmpty()) {
            val from = heading.length
            heading.append(suffix)
            heading.setSpan(StyleSpan(Typeface.BOLD), from, heading.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        v.setTextViewText(R.id.title, heading)
        look.text(v, R.id.title) { it.text }
        v.setTextViewText(R.id.count, count)
        look.text(v, R.id.count) { it.accent }
        v.setTextViewText(R.id.empty, empty)
        look.text(v, R.id.empty) { it.sub }
        look.tint(v, R.id.plus) { it.accent }
        v.setContentDescription(R.id.plus, data.label("newTask", R.string.widget_new_task))
        v.setViewVisibility(R.id.plus, if (mode == ListMode.HABITS) View.GONE else View.VISIBLE)

        if (rowsInline) {
            v.setRemoteAdapter(R.id.list, rows(WidgetListService.Factory(context, mode, id, MAX_ROWS)))
        } else {
            // Jede Liste braucht eine eigene Adresse, sonst teilt Android sie zwischen den Widgets.
            val service = Intent(context, WidgetListService::class.java)
                .putExtra(EXTRA_MODE, mode.name)
                .putExtra(EXTRA_ID, id)
                .setData(Uri.parse("todoliste://widget/${mode.name}/$id"))
            @Suppress("DEPRECATION")
            v.setRemoteAdapter(R.id.list, service)
        }
        v.setEmptyView(R.id.list, R.id.empty)

        // Gewohnheiten: Zähler als eigene kleine Liste (siehe habitToggled).
        val habits = mode == ListMode.HABITS
        v.setViewVisibility(R.id.count, if (habits) View.GONE else View.VISIBLE)
        v.setViewVisibility(R.id.count_list, if (habits) View.VISIBLE else View.GONE)
        if (habits) {
            if (rowsInline) {
                v.setRemoteAdapter(R.id.count_list, rows(WidgetListService.CountFactory(context, id)))
            } else {
                val counter = Intent(context, WidgetListService::class.java)
                    .putExtra(EXTRA_MODE, mode.name)
                    .putExtra(EXTRA_ID, id)
                    .putExtra(EXTRA_COUNT, true)
                    .setData(Uri.parse("todoliste://widget/${mode.name}/$id/count"))
                @Suppress("DEPRECATION")
                v.setRemoteAdapter(R.id.count_list, counter)
            }
            v.setPendingIntentTemplate(R.id.count_list, openApp(context, null, mutable = true))
        }

        v.setOnClickPendingIntent(R.id.header, openApp(context, null))
        v.setOnClickPendingIntent(R.id.empty, openApp(context, null))
        v.setOnClickPendingIntent(R.id.plus, openApp(context, ACTION_NEW_TASK))
        // Zeile antippen: Aufgaben öffnen die App, Gewohnheiten werden gleich im Widget abgehakt.
        v.setPendingIntentTemplate(
            R.id.list,
            if (mode == ListMode.HABITS) toggleHabit(context) else openApp(context, null, mutable = true),
        )

        mgr.updateAppWidget(id, v)
        if (rowsInline) return
        @Suppress("DEPRECATION")
        mgr.notifyAppWidgetViewDataChanged(id, R.id.list)
        @Suppress("DEPRECATION")
        if (habits) mgr.notifyAppWidgetViewDataChanged(id, R.id.count_list)
    }

    /**
     * Ab Android 12 kommen die Zeilen gleich mit dem Update, statt dass der Startbildschirm sie
     * über [WidgetListService] bei der App abholt. Der ColorOS-Startbildschirm wartet sonst beim
     * Neuzeichnen auf die App, die er im Hintergrund eingefroren hat – und zeigt das Update nie
     * (weder neue Einstellungen noch neue Aufgaben). Bis Android 11 gibt es nur den Dienst.
     */
    @get:ChecksSdkIntAtLeast(api = Build.VERSION_CODES.S)
    private val rowsInline = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S

    /**
     * Höchstens so viele Zeilen schickt ein Update mit: Alles reist in einer Nachricht an den
     * Startbildschirm, und die hat eine feste Größengrenze. Sind es mehr, sagt die letzte Zeile
     * „+ N weitere“ (siehe [WidgetListService.Factory]).
     */
    private const val MAX_ROWS = 100

    /** Die Zeilen der [factory] zum Mitschicken (nur ab Android 12, siehe [rowsInline]). */
    @RequiresApi(Build.VERSION_CODES.S)
    private fun rows(factory: RemoteViewsService.RemoteViewsFactory): RemoteViews.RemoteCollectionItems {
        factory.onCreate()
        val items = RemoteViews.RemoteCollectionItems.Builder()
            .setHasStableIds(factory.hasStableIds())
            .setViewTypeCount(factory.viewTypeCount)
        for (i in 0 until factory.count) items.addItem(factory.getItemId(i), factory.getViewAt(i))
        return items.build()
    }

    fun updateCount(context: Context, mgr: AppWidgetManager, id: Int, data: WidgetData) {
        val v = RemoteViews(context.packageName, R.layout.widget_count)
        val cfg = WidgetConfig.load(context, id)
        val look = WidgetLook(context, cfg, data)
        val due = data.dueToday(cfg.cats)
        val overdue = due.count(data::isLate)
        look.background(v)
        v.setTextViewText(R.id.number, due.size.toString())
        look.text(v, R.id.number) { it.accent }
        v.setTextViewText(R.id.label, data.label("today", R.string.widget_fb_today))
        look.text(v, R.id.label) { it.text }
        look.text(v, R.id.extra) { it.overdue }
        v.setViewVisibility(R.id.extra, if (overdue > 0) View.VISIBLE else View.GONE)
        v.setTextViewText(R.id.extra, "${data.label("overdue", R.string.widget_fb_overdue)}: $overdue")
        v.setOnClickPendingIntent(R.id.root, openApp(context, null))
        mgr.updateAppWidget(id, v)
    }

    /** Vorlage für die Zeilen des Gewohnheiten-Widgets; welche Gewohnheit, trägt die Zeile ein. */
    private fun toggleHabit(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context,
        3,
        Intent(context, HabitToggleReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
    )

    /**
     * Öffnet die App; mit [action] „new_task“ gleich mit dem Sheet für eine neue Aufgabe.
     * CLEAR_TOP (mit singleTop) bringt die laufende App über onNewIntent nach vorne – und schließt
     * dabei, was im selben Task darüber liegt, z. B. den offenen Installer eines Updates (Dart
     * bekommt dann „abgebrochen“, das Update bleibt bereit).
     */
    private fun openApp(context: Context, action: String?, mutable: Boolean = false): PendingIntent {
        val intent = Intent(context, MainActivity::class.java)
            .setAction("at.todoliste.todo_liste.WIDGET_${action ?: "open"}")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        if (action != null) intent.putExtra(EXTRA_ACTION, action)
        // Die Vorlage für Listenzeilen muss veränderbar sein, weil Android die Zeile einträgt.
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (mutable) PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_IMMUTABLE)
        return PendingIntent.getActivity(context, if (mutable) 2 else if (action == null) 0 else 1, intent, flags)
    }
}

/**
 * Der Wecker aus [Widgets.updateAll] – und das System nach einer verstellten Uhrzeit oder Zeitzone
 * (`TIME_SET`, `TIMEZONE_CHANGED`, siehe Manifest): alle Widgets neu zeichnen, Wecker neu planen.
 */
class WidgetRefreshReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Widgets.updateAll(context.applicationContext)
}

abstract class BaseWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, mgr: AppWidgetManager, ids: IntArray) = Widgets.update(context, javaClass, ids)

    /** Widget vom Startbildschirm entfernt: seine Einstellungen löschen. */
    override fun onDeleted(context: Context, ids: IntArray) = WidgetConfig.delete(context, ids)
}

/** Überfällige und heute fällige Aufgaben. */
class TodayWidget : BaseWidget()

/** Alle offenen Aufgaben nach Fälligkeit. */
class UpcomingWidget : BaseWidget()

/** Gewohnheiten mit Haken für heute. */
class HabitsWidget : BaseWidget()

/** Zahl der heute offenen Aufgaben. */
class CountWidget : BaseWidget()
