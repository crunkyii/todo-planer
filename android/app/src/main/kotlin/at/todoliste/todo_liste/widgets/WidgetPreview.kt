package at.todoliste.todo_liste.widgets

import android.content.Context
import at.todoliste.todo_liste.R
import org.json.JSONException

/**
 * Der echte Inhalt für die Vorschau im Einstellungsfenster: was das Widget mit den noch nicht
 * gespeicherten Einstellungen zeigen würde. Gerechnet wird mit denselben Funktionen wie im Widget
 * ([WidgetData]), damit Dart die Auswahl der Aufgaben nicht nachbauen muss.
 */
object WidgetPreview {
    /** So viele Zeilen zeigt die Vorschau (`WidgetPreviewData.maxRows` in lib/services/widget_config.dart). */
    private const val ROWS = 2

    /**
     * Zahl, erste Zeilen und der Text für die leere Liste – gelesen von `WidgetPreviewData.fromMap`
     * in Dart. [kind] ist die Art des Widgets (siehe [Widgets.kindOf]), [json] die Einstellungen.
     * null, solange die App noch keine Daten geschrieben hat.
     */
    @Throws(JSONException::class)
    fun of(context: Context, kind: String, json: String): Map<String, Any>? {
        val cfg = WidgetConfig.fromJson(json)
        if (WidgetData.raw(context) == null) return null
        val data = WidgetData.load(context)
        if (kind == "count") return answer(data.dueToday(cfg.cats).size.toString())
        return when (cfg.content ?: ListMode.valueOf(kind.uppercase())) {
            ListMode.TODAY -> data.dueToday(cfg.cats).let { tasks ->
                answer(tasks.size.toString(), taskRows(data, tasks, withDay = false), nothingDue(data))
            }
            ListMode.UPCOMING -> answer(
                data.upcomingCount(cfg.cats, cfg.range),
                taskRows(data, data.upcoming(cfg.cats, cfg.range), withDay = true),
                nothingDue(data),
            )
            ListMode.HABITS -> answer(
                Widgets.habitCount(data),
                data.habits.take(ROWS).map {
                    mapOf("title" to it.name, "color" to it.color, "done" to (data.today in it.days))
                },
                data.label("noHabits", R.string.widget_fb_no_habits),
            )
        }
    }

    private fun answer(count: String, rows: List<Map<String, Any>> = emptyList(), empty: String = ""): Map<String, Any> =
        mapOf("count" to count, "rows" to rows, "empty" to empty)

    private fun nothingDue(data: WidgetData): String = data.label("nothingDue", R.string.widget_fb_nothing_due)

    private fun taskRows(data: WidgetData, tasks: List<WTask>, withDay: Boolean): List<Map<String, Any>> =
        tasks.take(ROWS).map {
            mapOf(
                "title" to it.title,
                "sub" to data.subLabel(it, withDay),
                "color" to it.color,
                "late" to data.isLate(it),
            )
        }
}
