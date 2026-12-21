package at.todoliste.todo_liste.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import at.todoliste.todo_liste.R

/**
 * Liefert die Zeilen der Listen-Widgets bis Android 11 (Android holt sie über diesen Dienst).
 * Ab Android 12 schickt [Widgets] dieselben Zeilen gleich im Update mit, siehe [Widgets.rows].
 */
class WidgetListService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory {
        val mode = try {
            ListMode.valueOf(intent.getStringExtra(Widgets.EXTRA_MODE) ?: "")
        } catch (e: IllegalArgumentException) {
            ListMode.TODAY
        }
        val id = intent.getIntExtra(Widgets.EXTRA_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        if (intent.getBooleanExtra(Widgets.EXTRA_COUNT, false)) return CountFactory(applicationContext, id)
        return Factory(applicationContext, mode, id)
    }

    /** Der Zähler „1/2“ im Kopf des Gewohnheiten-Widgets: eine Liste mit genau einer Zeile. */
    class CountFactory(private val context: Context, private val widgetId: Int) : RemoteViewsFactory {
        private lateinit var data: WidgetData
        private lateinit var look: WidgetLook

        override fun onCreate() = onDataSetChanged()

        override fun onDataSetChanged() {
            data = WidgetData.load(context)
            look = WidgetLook(context, WidgetConfig.load(context, widgetId), data)
        }

        override fun onDestroy() {}
        override fun getCount(): Int = 1

        override fun getViewAt(position: Int): RemoteViews =
            RemoteViews(context.packageName, R.layout.widget_count_item).also {
                it.setTextViewText(R.id.count_text, Widgets.habitCount(data))
                look.text(it, R.id.count_text) { p -> p.accent }
                it.setOnClickFillInIntent(R.id.count_text, Intent())
            }

        override fun getLoadingView(): RemoteViews = RemoteViews(context.packageName, R.layout.widget_count_item)
        override fun getViewTypeCount(): Int = 1
        override fun getItemId(position: Int): Long = 0
        override fun hasStableIds(): Boolean = true
    }

    /**
     * Die Zeilen eines Listen-Widgets. Gibt es mehr als [limit], zeigt die letzte Zeile statt
     * einer Aufgabe „+ N weitere“. Ein Tipp darauf öffnet die App – außer bei Gewohnheiten: Deren
     * Zeilen können nur abhaken, dort bleibt sie ohne Funktion.
     */
    class Factory(
        private val context: Context,
        private val mode: ListMode,
        private val widgetId: Int,
        private val limit: Int = Int.MAX_VALUE,
    ) : RemoteViewsFactory {
        private lateinit var data: WidgetData
        private lateinit var look: WidgetLook
        private var tasks: List<WTask> = emptyList()

        /** Die App hat nicht alle Aufgaben mitgeschickt: Die Zahl in „+ N weitere“ ist zu klein. */
        private var missing = false

        override fun onCreate() = onDataSetChanged()

        override fun onDataSetChanged() {
            val cfg = WidgetConfig.load(context, widgetId)
            data = WidgetData.load(context)
            look = WidgetLook(context, cfg, data)
            tasks = when (mode) {
                ListMode.TODAY -> data.dueToday(cfg.cats)
                ListMode.UPCOMING -> data.upcoming(cfg.cats, cfg.range)
                ListMode.HABITS -> emptyList()
            }
            missing = mode == ListMode.UPCOMING && data.upcomingMissing(cfg.cats, cfg.range)
        }

        override fun onDestroy() {}

        private val all: Int
            get() = if (mode == ListMode.HABITS) data.habits.size else tasks.size

        override fun getCount(): Int = minOf(all, limit)

        /** Zeilen, die nicht mehr hineinpassen – die letzte Zeile nennt dann ihre Zahl (mit sich selbst). */
        private val hidden: Int
            get() = if (all > limit) all - limit + 1 else 0

        override fun getViewAt(position: Int): RemoteViews {
            val v = RemoteViews(context.packageName, R.layout.widget_row)
            look.text(v, R.id.text) { it.text }
            // Android füllt dieselbe Zeile wieder, die vorher „lädt“ gezeigt hat: Streifen wieder zeigen.
            v.setViewVisibility(R.id.bar, View.VISIBLE)
            if (hidden > 0 && position == limit - 1) {
                val n = if (missing) "$hidden+" else hidden.toString()
                v.setTextViewText(R.id.text, data.label("more", R.string.widget_fb_more).replace("{}", n))
                v.setViewVisibility(R.id.bar, View.INVISIBLE)
                v.setViewVisibility(R.id.sub, View.GONE)
                v.setViewVisibility(R.id.mark, View.GONE)
                v.setInt(R.id.row, "setBackgroundResource", if (mode == ListMode.HABITS) 0 else R.drawable.widget_row_ripple)
                v.setContentDescription(R.id.row, null)
                v.setOnClickFillInIntent(R.id.row, Intent())
                return v
            }
            if (mode == ListMode.HABITS) {
                val h = data.habits.getOrNull(position) ?: return v
                val done = data.today in h.days
                v.setTextViewText(R.id.text, h.name)
                v.setInt(R.id.bar, "setColorFilter", h.color)
                v.setViewVisibility(R.id.sub, View.GONE)
                v.setViewVisibility(R.id.mark, View.VISIBLE)
                v.setInt(R.id.row, "setBackgroundResource", 0)
                v.setImageViewResource(R.id.mark, if (done) R.drawable.widget_check else R.drawable.widget_circle)
                look.tint(v, R.id.mark) { if (done) h.color else it.sub }
                // Der Zustand steht nur im Symbol (für den Bildschirmleser ausgeblendet): darum hier sagen.
                val state = if (done) data.label("habitDone", R.string.widget_fb_habit_done) else data.label("habitOpen", R.string.widget_fb_habit_open)
                v.setContentDescription(R.id.row, state.replace("{}", h.name))
            } else {
                val t = tasks.getOrNull(position) ?: return v
                val sub = data.subLabel(t, withDay = mode == ListMode.UPCOMING)
                v.setTextViewText(R.id.text, t.title)
                v.setInt(R.id.bar, "setColorFilter", t.color)
                v.setTextViewText(R.id.sub, sub)
                v.setViewVisibility(R.id.sub, if (sub.isEmpty()) View.GONE else View.VISIBLE)
                val late = data.isLate(t)
                look.text(v, R.id.sub) { if (late) it.overdue else it.sub }
                v.setViewVisibility(R.id.mark, View.GONE)
                // Aufgaben öffnen die App: Splash über die ganze Zeile.
                v.setInt(R.id.row, "setBackgroundResource", R.drawable.widget_row_ripple)
                // Zeilen werden wiederverwendet: keine Beschreibung einer Gewohnheit stehen lassen.
                v.setContentDescription(R.id.row, null)
            }
            // Tippen auf die Zeile füllt die Vorlage des Widgets aus: Aufgaben öffnen die App,
            // Gewohnheiten werden abgehakt (dafür steht hier, welche gemeint ist).
            val fill = Intent()
            // Mit dem Tag, den die Zeile zeigt: Nach Mitternacht kann sie noch „gestern“ zeigen.
            if (mode == ListMode.HABITS) data.habits.getOrNull(position)?.let {
                fill.putExtra(Widgets.EXTRA_HABIT, it.id).putExtra(Widgets.EXTRA_HABIT_DAY, WidgetData.isoDay(data.today))
            }
            v.setOnClickFillInIntent(R.id.row, fill)
            return v
        }

        // Solange Android die Zeilen holt, leere Zeilen zeigen statt „Wird geladen…“.
        override fun getLoadingView(): RemoteViews = RemoteViews(context.packageName, R.layout.widget_row).also {
            it.setViewVisibility(R.id.bar, View.INVISIBLE)
            it.setViewVisibility(R.id.sub, View.GONE)
        }
        override fun getViewTypeCount(): Int = 1
        override fun getItemId(position: Int): Long = position.toLong()
        override fun hasStableIds(): Boolean = false
    }
}
