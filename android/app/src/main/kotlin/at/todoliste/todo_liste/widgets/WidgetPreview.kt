package at.todoliste.todo_liste.widgets

import android.content.Context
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
        val mode = cfg.content ?: ListMode.valueOf(kind.uppercase())
        val content = data.content(mode, cfg.cats, cfg.range)
        val rows = if (mode == ListMode.HABITS) {
            data.habits.take(ROWS).map {
                mapOf("title" to it.name, "color" to it.color, "done" to (data.today in it.days))
            }
        } else {
            taskRows(data, content.tasks, withDay = mode == ListMode.UPCOMING)
        }
        return answer(content.count, rows, content.empty)
    }

    private fun answer(count: String, rows: List<Map<String, Any>> = emptyList(), empty: String = ""): Map<String, Any> =
        mapOf("count" to count, "rows" to rows, "empty" to empty)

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
