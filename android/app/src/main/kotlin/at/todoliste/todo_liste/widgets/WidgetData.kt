package at.todoliste.todo_liste.widgets

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.util.Log
import at.todoliste.todo_liste.R
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

/**
 * Eine offene Aufgabe, wie die App sie ins Widget schreibt.
 * [day] ist der Tag, ab dem sie in der Liste steht (Abgabe minus Vorlauf der Kategorie),
 * [due] der Abgabetag.
 */
data class WTask(
    val title: String,
    val day: Int,
    val due: Int,
    val minutes: Int?,
    val color: Int,
    val cat: String,
)

/**
 * Eine Kategorie (für die Auswahl „nur diese Kategorien“ je Widget). [listFrom] ist ihre
 * Einstellung „In Aufgaben zeigen“ (`ListFrom` in lib/data/models.dart: always, week, tomorrow,
 * today, never). [more]: Die App hat nicht alle künftigen Aufgaben mitgeschickt; die erste
 * fehlende steht ab diesem Tag in der Liste (null = alle da).
 */
data class WCat(val id: String, val name: String, val listFrom: String = "always", val more: Int? = null)

/** Eine Gewohnheit mit den erledigten Tagen der letzten zwei Wochen. */
data class WHabit(val id: String, val name: String, val color: Int, val days: Set<Int>)

/** Was ein Listen-Widget zeigt; [tasks] ist bei Gewohnheiten leer. [missing]: Es gibt mehr, als die App mitschickt. */
class WContent(val count: String, val empty: String, val tasks: List<WTask>, val missing: Boolean = false)

/**
 * Zusammenfassung der App-Daten für die Widgets.
 *
 * Die Flutter-App legt sie als JSON in ihren Einstellungen ab (lib/services/home_widgets.dart).
 * „Heute“ steht absichtlich nicht drin: Das Widget rechnet selbst, damit es auch nach
 * Mitternacht stimmt, wenn die App nicht läuft.
 */
class WidgetData private constructor(
    private val allTasks: List<WTask>,
    private val categories: List<WCat>,
    val habits: List<WHabit>,
    private val labels: Map<String, String>,
    private val weekdays: List<String>,
    private val months: List<String>,
    /** Sprache der App: Deutsch „18. Nov.“, Englisch „Nov 18“, sonst „18 nov.“. */
    private val lang: String,
    private val accentLight: Int?,
    private val accentDark: Int?,
    /** Erster Tag der Woche wie in der App (0 = Montag) – für „Diese Woche“. */
    private val weekFirst: Int,
    /** Texte aus den Android-Ressourcen (Systemsprache) für ältere Daten ohne [labels]. */
    private val resText: (Int) -> String,
) {
    /**
     * „Jetzt“, einmal beim Laden gelesen: Tag, Überfällig und nächster Wecker rechnen alle damit.
     * Läse jede Stelle die Uhr selbst, könnte Mitternacht dazwischen liegen (gestriger Tag mit
     * heutiger Uhrzeit verglichen).
     */
    private val clock: Calendar = Calendar.getInstance()
    val today: Int = dayIndex(clock)
    private val nowMinutes = clock.get(Calendar.HOUR_OF_DAY) * 60 + clock.get(Calendar.MINUTE)
    private val english = lang == "en"

    /** Ein Tag mitten im Satz („hasta mañana“): Spanisch, Französisch, Italienisch klein – wie Fmt.inText. */
    private fun inText(s: String): String = if (english || lang == "de") s else s.replaceFirstChar { it.lowercase() }

    /** Text aus der App; fehlt er (ältere Daten), die Ressource [fallback] (R.string.…) in der Systemsprache. */
    fun label(key: String, fallback: Int): String = labels[key] ?: resText(fallback)

    /** Die gewählten Kategorien, die es noch gibt (gelöschte zählen nicht mehr). */
    private fun chosen(cats: Set<String>): List<WCat> = categories.filter { it.id in cats }

    /**
     * Offene Aufgaben dieses Widgets: nur die gewählten Kategorien – oder, ohne Auswahl, alle,
     * die auch in der Aufgabenliste der App stehen („In Aufgaben zeigen“ der Kategorie). Wie in
     * der App gilt diese Einstellung nicht, wenn eine Kategorie ausdrücklich gewählt ist.
     */
    fun tasks(cats: Set<String>): List<WTask> {
        val ids = chosen(cats).map { it.id }.toSet()
        if (ids.isNotEmpty()) return allTasks.filter { it.cat in ids }
        val from = categories.associate { it.id to it.listFrom }
        return allTasks.filter { shownInList(from[it.cat] ?: "always", section(it)) }
    }

    /** Abschnitt der Aufgabenliste: 0 überfällig, 1 heute, 2 morgen, 3 diese Woche, 4 später (wie `sectionOf`). */
    private fun section(t: WTask): Int {
        if (isLate(t)) return 0
        val d = t.day - today
        val weekPos = Math.floorMod(Math.floorMod(today + 3, 7) - weekFirst, 7)
        return when {
            d <= 0 -> 1
            d == 1 -> 2
            d <= 6 - weekPos -> 3
            else -> 4
        }
    }

    /** Wie `shownInList` in lib/util/task_logic.dart (beide gleich halten). */
    private fun shownInList(from: String, section: Int): Boolean = when (from) {
        "never" -> false
        "week" -> section <= 3
        "tomorrow" -> section <= 2
        "today" -> section <= 1
        else -> true
    }

    /** Letzter Tag, den „Demnächst“ mit diesem Zeitraum zeigt (null = alles). */
    fun rangeEnd(range: WidgetRange): Int? = when (range) {
        WidgetRange.DAYS3 -> today + 3
        WidgetRange.WEEK -> today + 7
        WidgetRange.WEEKS2 -> today + 14
        WidgetRange.MONTH -> {
            // Derselbe Tag im nächsten Monat; gibt es den nicht (31.), dann der letzte.
            val (y, m, d) = civilFromDays(today)
            val (ny, nm) = if (m == 12) y + 1 to 1 else y to m + 1
            val last = daysFromCivil(if (nm == 12) ny + 1 else ny, if (nm == 12) 1 else nm + 1, 1) - 1
            minOf(daysFromCivil(ny, nm, d), last)
        }
        WidgetRange.ALL -> null
    }

    /** Aufgaben für „Demnächst“: bis zum Ende des Zeitraums fällig; Überfälliges immer. */
    fun upcoming(cats: Set<String>, range: WidgetRange): List<WTask> {
        val end = rangeEnd(range) ?: return tasks(cats)
        return tasks(cats).filter { it.due <= end }
    }

    /**
     * Inhalt eines Listen-Widgets – für Widget, Zeilen und Vorschau derselbe. Fehlen in „Demnächst“
     * Aufgaben, steht hinter der Zahl ein „+“: „60+“ statt einer zu kleinen Zahl.
     */
    fun content(mode: ListMode, cats: Set<String>, range: WidgetRange): WContent = when (mode) {
        ListMode.TODAY -> dueToday(cats).let { WContent(it.size.toString(), nothingDue, it) }
        ListMode.UPCOMING -> {
            val tasks = upcoming(cats, range)
            val missing = upcomingMissing(cats, range)
            WContent(if (missing) "${tasks.size}+" else tasks.size.toString(), nothingDue, tasks, missing)
        }
        ListMode.HABITS -> WContent(Widgets.habitCount(this), label("noHabits", R.string.widget_fb_no_habits), emptyList())
    }

    private val nothingDue: String
        get() = label("nothingDue", R.string.widget_fb_nothing_due)

    /**
     * Ob für eine gezeigte Kategorie Aufgaben fehlen, die in den Zeitraum fallen könnten: Die App
     * schickt je Kategorie nur eine begrenzte Zahl künftiger Aufgaben mit.
     */
    private fun upcomingMissing(cats: Set<String>, range: WidgetRange): Boolean {
        val end = rangeEnd(range)
        val shown = chosen(cats).ifEmpty { categories.filter { it.listFrom != "never" } }
        // Fehlende Aufgaben stehen frühestens ab `more` in der Liste und sind frühestens dann fällig.
        return shown.any { c -> c.more != null && (end == null || c.more <= end) }
    }

    /** „bis Fr 27. Nov.“ für neben „Demnächst“ (leer bei „Alles“). */
    fun rangeLabel(range: WidgetRange): String {
        val end = rangeEnd(range) ?: return ""
        val (_, m, d) = civilFromDays(end)
        val wd = weekdays.getOrNull(Math.floorMod(end + 3, 7)) ?: ""
        val mon = months.getOrNull(m - 1).orEmpty()
        val date = when {
            english -> "$wd $mon $d"
            lang == "de" -> "$wd $d. $mon"
            else -> "${inText(wd)} $d $mon"
        }
        // Ältere Daten ohne den Text: lieber nichts als ein deutsches „bis“ in einer anderen Sprache.
        val until = labels["untilDate"] ?: return ""
        return until.replace("{}", date.trim())
    }

    /** Was heute in der Liste der App steht: Überfälliges und alles, was heute dran ist. */
    fun dueToday(cats: Set<String>): List<WTask> = tasks(cats).filter { it.day <= today }

    /** Überfällig wie in der App: erst wenn die Abgabe vorbei ist (ohne Uhrzeit gilt der ganze Tag). */
    fun isLate(t: WTask): Boolean {
        if (t.due < today) return true
        val m = t.minutes ?: return false
        return t.due == today && m <= nowMinutes
    }

    /**
     * Wann sich die Widgets das nächste Mal von selbst ändern: sobald die Uhrzeit einer Aufgabe
     * von heute vorbei ist (dann ist sie überfällig), spätestens um Mitternacht.
     *
     * Mit dem Kalender gerechnet, nicht „Mitternacht + Minuten“: An den Tagen der Zeitumstellung
     * hat der Tag 23 bzw. 25 Stunden (wie `nextListChange` in lib/util/task_logic.dart).
     */
    fun nextChangeMillis(): Long {
        val c = clock.clone() as Calendar
        val next = allTasks.filter { it.due == today }.mapNotNull { it.minutes }.filter { it > nowMinutes }.minOrNull()
        if (next == null) {
            c.add(Calendar.DAY_OF_MONTH, 1)
            c.set(Calendar.HOUR_OF_DAY, 0)
            c.set(Calendar.MINUTE, 0)
        } else {
            c.set(Calendar.HOUR_OF_DAY, next / 60)
            c.set(Calendar.MINUTE, next % 60)
        }
        c.set(Calendar.SECOND, 5)
        c.set(Calendar.MILLISECOND, 0)
        return c.timeInMillis
    }

    /** Die gewählten Kategorien für hinter den Titel, z. B. „ · Test, Termin“ (leer: alle). */
    fun titleSuffix(cats: Set<String>): String {
        val names = chosen(cats).map { it.name }
        return if (names.isEmpty()) "" else " · " + names.joinToString(", ")
    }

    /** Das heutige Datum für neben „Heute“: „18. NOV.“ bzw. „NOV 18“ (ohne Jahr). */
    fun dateLabel(): String {
        val (_, m, d) = civilFromDays(today)
        val locale = Locale.forLanguageTag(lang)
        // Ältere Zusammenfassung ohne Monatsnamen: die von Android nehmen.
        val name = months.getOrNull(m - 1)?.takeIf { it.isNotEmpty() }
            ?: java.text.DateFormatSymbols.getInstance(locale).shortMonths.getOrNull(m - 1).orEmpty()
        val month = name.uppercase(locale)
        return when {
            english -> "$month $d"
            lang == "de" -> "$d. $month"
            else -> "$d $month"
        }
    }

    /** Akzentfarbe des App-Themes für hell bzw. dunkel (null: noch keine Daten von der App). */
    fun accent(dark: Boolean): Int? = if (dark) accentDark else accentLight

    /**
     * „Heute“, „Morgen“, „Gestern“, sonst „Mo 24.11.“ (de), „Mo 11/24“ (en) bzw. „Lu 24/11“ (es/fr/it).
     * Wie `Fmt.day` in Dart, dort über `weekdayShortWithDate` – das Muster „{weekday} {date}“ ist hier
     * fest nachgebaut (test/widget_formats_test.dart prüft, dass alle Sprachen es so haben).
     */
    fun dayLabel(day: Int): String = when (day - today) {
        0 -> label("today", R.string.widget_fb_today)
        1 -> label("tomorrow", R.string.widget_fb_tomorrow)
        -1 -> label("yesterday", R.string.widget_fb_yesterday)
        else -> {
            val (_, m, d) = civilFromDays(day)
            val wd = weekdays.getOrNull(Math.floorMod(day + 3, 7)) ?: ""
            when {
                english -> "$wd $m/$d"
                lang == "de" -> "$wd $d.$m."
                else -> "$wd $d/$m"
            }
        }
    }

    fun timeLabel(minutes: Int): String = "%02d:%02d".format(Locale.ROOT, minutes / 60, minutes % 60)

    /**
     * Zweite Zeile einer Aufgabe: „bis: “ und der Abgabetag mit Uhrzeit. Was heute fällig ist,
     * zeigt nur die Uhrzeit („bis: 23:00“). Ohne Uhrzeit steht mit [withDay] (Widget
     * „Demnächst“) „bis: Heute“ da, im Widget „Heute“ nichts.
     */
    fun subLabel(t: WTask, withDay: Boolean): String {
        val time = t.minutes?.let(::timeLabel)
        val day = if (t.due != today || (withDay && time == null)) dayLabel(t.due) else null
        // Fest nachgebaut wie `dayWithTime` („{day}, {time}“, geprüft in test/widget_formats_test.dart).
        val due = listOfNotNull(day, time).joinToString(", ")
        val parts = ArrayList<String>()
        if (isLate(t)) parts += label("overdue", R.string.widget_fb_overdue)
        if (due.isNotEmpty()) parts += label("until", R.string.widget_fb_until).replace("{}", inText(due))
        return parts.joinToString(" · ")
    }

    companion object {
        /** Datei und Schlüssel, unter denen das Flutter-Paket shared_preferences speichert. */
        private const val PREFS = "FlutterSharedPreferences"
        private const val KEY = "flutter.widget.v1"
        private const val TAG = "WidgetData"

        /** Die Zusammenfassung als JSON-Text, wie die App sie zuletzt geschrieben hat. */
        fun raw(context: Context): String? =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)

        /**
         * Nur für „Gewohnheit im Widget abhaken“: Haken sofort zeigen, bis die App nachzieht. `commit()`
         * statt `apply()`, weil der Aufrufer wissen muss, ob es gespeichert wurde.
         */
        @SuppressLint("ApplySharedPref")
        private fun save(context: Context, json: String): Boolean =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, json).commit()

        /**
         * Dreht in der gespeicherten Zusammenfassung „erledigt“ an [today] für die Gewohnheit [habitId]
         * um und speichert sie (Format von `habits[].days` wie in home_widgets.dart, nur hier gelesen
         * und geschrieben). Liefert den neuen Zustand; null, wenn es die Gewohnheit nicht (mehr) gibt,
         * die Daten unlesbar sind oder [today] kein Tag ist. Mit [persist] vor dem Speichern (z. B. den
         * Merkzettel schreiben); liefert es false, bleibt die Anzeige unverändert.
         */
        fun toggleHabit(context: Context, habitId: String, today: String, persist: (Boolean) -> Boolean): Boolean? {
            val day = parseDay(today) ?: return null
            val snap = try {
                JSONObject(raw(context) ?: return null)
            } catch (e: JSONException) {
                return null
            }
            val habits = snap.optJSONArray("habits") ?: return null
            for (i in 0 until habits.length()) {
                val h = habits.optJSONObject(i) ?: continue
                if (h.optString("id") != habitId) continue
                val old = h.optJSONArray("days") ?: JSONArray()
                // Als Tag vergleichen, nicht als Text – wie parse() die Tage liest.
                val others = (0 until old.length()).map(old::optString).filter { parseDay(it) != day }
                val done = others.size == old.length()
                // Neuester Tag zuerst, wie die App schreibt (home_widgets.dart): Zieht die App den
                // Haken nach, ist das JSON gleich, und Widgets.updateAll muss nicht neu zeichnen.
                val days = JSONArray()
                if (done) days.put(isoDay(day))
                others.forEach(days::put)
                h.put("days", days)
                if (!persist(done)) return null
                return if (save(context, snap.toString())) done else null
            }
            return null
        }

        fun load(context: Context): WidgetData {
            val raw = raw(context)
            val resText: (Int) -> String = { context.getString(it) }
            return try {
                parse(JSONObject(raw ?: "{}"), resText)
            } catch (e: Exception) {
                // Kaputte oder alte Daten: leeres Widget statt Absturz – aber im Logcat sichtbar.
                // Nur die Art des Fehlers, nie den Inhalt (er enthält Aufgabentitel).
                Log.w(TAG, "Widget-Daten unlesbar: ${e.javaClass.simpleName}")
                parse(JSONObject(), resText)
            }
        }

        private fun parse(o: JSONObject, resText: (Int) -> String): WidgetData {
            val tasks = ArrayList<WTask>()
            o.optJSONArray("tasks")?.let { a ->
                for (i in 0 until a.length()) {
                    val t = a.optJSONObject(i) ?: continue
                    val due = parseDay(t.optString("d")) ?: continue
                    tasks += WTask(
                        title = t.optString("t"),
                        day = parseDay(t.optString("s")) ?: due,
                        due = due,
                        minutes = if (t.isNull("m")) null else t.optInt("m"),
                        color = parseColor(t.optString("c")) ?: Color.GRAY,
                        cat = t.optString("k"),
                    )
                }
            }
            val cats = ArrayList<WCat>()
            o.optJSONArray("cats")?.let { a ->
                for (i in 0 until a.length()) {
                    val c = a.optJSONObject(i) ?: continue
                    cats += WCat(
                        c.optString("id"),
                        c.optString("n"),
                        c.optString("l").ifEmpty { "always" },
                        parseDay(c.optString("more")),
                    )
                }
            }
            val habits = ArrayList<WHabit>()
            o.optJSONArray("habits")?.let { a ->
                for (i in 0 until a.length()) {
                    val h = a.optJSONObject(i) ?: continue
                    val days = HashSet<Int>()
                    h.optJSONArray("days")?.let { d ->
                        for (j in 0 until d.length()) parseDay(d.optString(j))?.let(days::add)
                    }
                    habits += WHabit(h.optString("id"), h.optString("n"), parseColor(h.optString("c")) ?: Color.GRAY, days)
                }
            }
            val labels = HashMap<String, String>()
            o.optJSONObject("labels")?.let { l -> l.keys().forEach { k -> labels[k] = l.optString(k) } }
            val wd = ArrayList<String>()
            o.optJSONArray("wd")?.let { a -> for (i in 0 until a.length()) wd += a.optString(i) }
            val mon = ArrayList<String>()
            o.optJSONArray("mon")?.let { a -> for (i in 0 until a.length()) mon += a.optString(i) }
            return WidgetData(
                allTasks = tasks,
                categories = cats,
                habits = habits,
                labels = labels,
                weekdays = wd,
                months = mon,
                lang = o.optString("lang").ifEmpty { "de" },
                accentLight = parseColor(o.optString("accent")),
                accentDark = parseColor(o.optString("accentDark")),
                weekFirst = o.optInt("wf", 0).coerceIn(0, 6),
                resText = resText,
            )
        }

        private fun parseColor(hex: String): Int? = try {
            if (hex.isEmpty()) null else Color.parseColor(hex)
        } catch (e: IllegalArgumentException) {
            null
        }

        /** „2026-11-18“ → fortlaufende Tagesnummer (Tage seit 1.1.1970). */
        private fun parseDay(iso: String): Int? {
            val p = iso.split("-")
            if (p.size != 3) return null
            val y = p[0].toIntOrNull() ?: return null
            val m = p[1].toIntOrNull() ?: return null
            val d = p[2].toIntOrNull() ?: return null
            return daysFromCivil(y, m, d)
        }

        /** Fortlaufende Tagesnummer → „2026-11-18“. */
        fun isoDay(day: Int): String {
            val (y, m, d) = civilFromDays(day)
            return "%04d-%02d-%02d".format(Locale.ROOT, y, m, d)
        }

        /** Der heutige Tag als „2026-11-18“ (Zeitzone des Geräts). */
        fun todayIso(): String = isoDay(dayIndex(Calendar.getInstance()))

        private fun dayIndex(c: Calendar): Int =
            daysFromCivil(c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH))

        // Kalenderrechnung ohne Zeitzonen (Algorithmus von Howard Hinnant).
        private fun daysFromCivil(year: Int, m: Int, d: Int): Int {
            val y = if (m <= 2) year - 1 else year
            val era = Math.floorDiv(y, 400)
            val yoe = y - era * 400
            val doy = (153 * (m + (if (m > 2) -3 else 9)) + 2) / 5 + d - 1
            val doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
            return era * 146097 + doe - 719468
        }

        private fun civilFromDays(days: Int): Triple<Int, Int, Int> {
            val z = days + 719468
            val era = Math.floorDiv(z, 146097)
            val doe = z - era * 146097
            val yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
            val doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
            val mp = (5 * doy + 2) / 153
            val d = doy - (153 * mp + 2) / 5 + 1
            val m = if (mp < 10) mp + 3 else mp - 9
            val y = yoe + era * 400 + (if (m <= 2) 1 else 0)
            return Triple(y, m, d)
        }
    }
}
